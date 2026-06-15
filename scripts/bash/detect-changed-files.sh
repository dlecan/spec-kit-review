#!/usr/bin/env bash
# Detect changed files for code review via git diff
#
# Identifies changed files by comparing the current branch against
# the default branch plus any uncommitted work (Mode A — feature branch
# diff + working directory) or by collecting staged + unstaged changes
# (Mode B — working directory changes only).
#
# Usage: ./detect-changed-files.sh [OPTIONS]
#
# OPTIONS:
#   --json               Output in JSON format (for machine consumption)
#   --match <aspect>:<glob>
#                        Tag a glob with a review aspect; repeatable. When at
#                        least one --match is given, JSON output gains an
#                        "applicable_aspects" object mapping each aspect to a
#                        boolean (true if any of its globs matches any changed
#                        file). Multiple --match for the same aspect OR together.
#   --help, -h           Show this help message
#
# GLOB SEMANTICS (deterministic):
#   **/   zero or more path segments      *   any chars within a segment (no /)
#   **    any chars including /           ?   a single non-/ char
#
# EXIT CODES:
#   0  Changed files detected successfully
#   1  Error (git unavailable, not a git repository)
#   2  No changes detected
#
# OUTPUTS:
#   Text mode:
#     BRANCH: <current-branch>
#     DEFAULT_BRANCH: <default-branch>
#     MODE: <detection mode description>
#     CHANGED_FILES:
#       file1
#       file2
#
#   JSON mode:
#     {"branch":"...","default_branch":"...","mode":"...","changed_files":["..."]}
#   JSON mode with --match:
#     {...,"changed_files":["..."],"applicable_aspects":{"database":true}}

set -e

# --- Argument parsing ---
JSON_MODE=false
# Parallel arrays: MATCH_ASPECTS[i] is tagged with MATCH_GLOBS[i]
MATCH_ASPECTS=()
MATCH_GLOBS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --json) JSON_MODE=true ;;
        --match)
            shift
            [[ $# -eq 0 ]] && { echo "ERROR: --match requires an argument (<aspect>:<glob>)" >&2; exit 1; }
            spec="$1"
            if [[ "$spec" != *:* ]]; then
                echo "ERROR: --match expects '<aspect>:<glob>', got '$spec'" >&2; exit 1
            fi
            aspect="${spec%%:*}"
            glob="${spec#*:}"
            if [[ -z "$aspect" || -z "$glob" ]]; then
                echo "ERROR: --match expects a non-empty aspect and glob, got '$spec'" >&2; exit 1
            fi
            MATCH_ASPECTS+=("$aspect")
            MATCH_GLOBS+=("$glob")
            ;;
        --help|-h)
            cat << 'EOF'
Usage: detect-changed-files.sh [OPTIONS]

Detect changed files for code review via git diff.

OPTIONS:
  --json                   Output in JSON format
  --match <aspect>:<glob>  Tag a glob with a review aspect (repeatable).
                           Adds an "applicable_aspects" object to JSON output.
  --help, -h               Show this help message

GLOB SEMANTICS:
  **/  zero or more path segments    *  any chars within a segment (no /)
  **   any chars including /         ?  a single non-/ char

EXIT CODES:
  0  Changed files detected successfully
  1  Error (git unavailable, not a git repository)
  2  No changes detected
EOF
            exit 0
            ;;
        *) echo "ERROR: Unknown option '$1'" >&2; exit 1 ;;
    esac
    shift
done

# --- Helper: escape a string for safe JSON embedding ---
json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"   # \ → \\
    s="${s//\"/\\\"}"   # " → \\"
    s="${s//$'\t'/\\t}"    # tab → \t
    s="${s//$'\n'/\\n}"    # newline → \n
    s="${s//$'\r'/\\r}"    # carriage return → \r
    printf '%s' "$s"
}

# --- Helper: format bash array as JSON array ---
fmt_array() {
    local arr=("$@")
    if [[ ${#arr[@]} -eq 0 ]]; then echo "[]"; return; fi
    local first=true
    local result="["
    for item in "${arr[@]}"; do
        if $first; then first=false; else result+=","; fi
        result+="\"$(json_escape "$item")\""
    done
    result+="]"
    echo "$result"
}

# --- Helper: convert a glob pattern to an anchored regex ---
# Semantics: **/ -> zero+ segments, ** -> any (incl /), * -> non-/ run, ? -> one non-/
glob_to_regex() {
    local glob="$1"
    local re=""
    local n=${#glob}
    local i=0
    local c two three
    while [[ $i -lt $n ]]; do
        c="${glob:$i:1}"
        case "$c" in
            '*')
                three="${glob:$i:3}"
                two="${glob:$i:2}"
                if [[ "$three" == "**/" ]]; then
                    re+="(.*/)?"; i=$((i + 3)); continue
                elif [[ "$two" == "**" ]]; then
                    re+=".*"; i=$((i + 2)); continue
                else
                    re+="[^/]*"; i=$((i + 1)); continue
                fi
                ;;
            '?') re+="[^/]" ;;
            # Escape regex metacharacters so the rest of the glob is literal
            '.'|'+'|'('|')'|'['|']'|'{'|'}'|'^'|'$'|'|'|'\\') re+="\\$c" ;;
            *) re+="$c" ;;
        esac
        i=$((i + 1))
    done
    printf '%s' "$re"
}

# --- Helper: does a glob match a path? (returns 0 on match) ---
glob_match() {
    local glob="$1"
    local path="$2"
    local re
    re="^$(glob_to_regex "$glob")\$"
    [[ "$path" =~ $re ]]
}

# --- Helper: output error and exit ---
error_exit() {
    local message="$1"
    local code="${2:-1}"
    if $JSON_MODE; then
        printf '{"error":"%s"}\n' "$(json_escape "$message")"
    else
        echo "Error: $message" >&2
    fi
    exit "$code"
}

# --- 1a. Verify Git Availability ---
if ! command -v git >/dev/null 2>&1; then
    error_exit "git is not available. The review extension requires git to identify changed files." 1
fi

if ! git rev-parse --git-dir >/dev/null 2>&1; then
    error_exit "Not a git repository. The review extension requires git to identify changed files." 1
fi

# --- 1b. Detect Branch Context ---

# Get current branch (empty string if detached HEAD)
CURRENT_BRANCH=$(git branch --show-current 2>/dev/null || echo "")

# Determine default branch
DEFAULT_BRANCH=""

# Try symbolic-ref first
symref=$(git symbolic-ref refs/remotes/origin/HEAD 2>/dev/null || echo "")
if [[ -n "$symref" ]]; then
    DEFAULT_BRANCH="${symref##refs/remotes/origin/}"
fi

# Fallback: check origin/main
if [[ -z "$DEFAULT_BRANCH" ]]; then
    if git rev-parse --verify origin/main >/dev/null 2>&1; then
        DEFAULT_BRANCH="main"
    fi
fi

# Fallback: check origin/master
if [[ -z "$DEFAULT_BRANCH" ]]; then
    if git rev-parse --verify origin/master >/dev/null 2>&1; then
        DEFAULT_BRANCH="master"
    fi
fi

# --- 1c. Get Changed Files ---

CHANGED_FILES=()
MODE=""

if [[ -n "$CURRENT_BRANCH" && -n "$DEFAULT_BRANCH" && "$CURRENT_BRANCH" != "$DEFAULT_BRANCH" ]]; then
    # Mode A — Feature Branch
    MERGE_BASE=$(git merge-base "origin/$DEFAULT_BRANCH" HEAD 2>/dev/null || echo "")

    if [[ -n "$MERGE_BASE" ]]; then
        # Committed changes since merge-base
        COMMITTED=()
        while IFS= read -r -d '' line; do
            [[ -n "$line" ]] && COMMITTED+=("$line")
        done < <(git diff --name-only -z --diff-filter=ACMR "${MERGE_BASE}...HEAD" 2>/dev/null)

        # Staged (index) changes
        STAGED=()
        while IFS= read -r -d '' line; do
            [[ -n "$line" ]] && STAGED+=("$line")
        done < <(git diff --cached --name-only -z --diff-filter=ACMR 2>/dev/null)

        # Unstaged (working tree) changes
        UNSTAGED=()
        while IFS= read -r -d '' line; do
            [[ -n "$line" ]] && UNSTAGED+=("$line")
        done < <(git diff --name-only -z --diff-filter=ACMR 2>/dev/null)

        # Combine and deduplicate (bash 3 compatible — no associative arrays)
        CHANGED_FILES=()
        for f in "${COMMITTED[@]}" "${STAGED[@]}" "${UNSTAGED[@]}"; do
            [[ -z "$f" ]] && continue
            _dup=false
            for existing in "${CHANGED_FILES[@]}"; do
                if [[ "$existing" == "$f" ]]; then
                    _dup=true
                    break
                fi
            done
            if ! $_dup; then
                CHANGED_FILES+=("$f")
            fi
        done

        MODE="Feature branch diff (${DEFAULT_BRANCH}...HEAD) + uncommitted changes"
    else
        # merge-base failed — fall through to Mode B
        DEFAULT_BRANCH=""
    fi
fi

if [[ -z "$MODE" ]]; then
    # Mode B — Working Directory Changes
    STAGED=()
    while IFS= read -r -d '' line; do
        [[ -n "$line" ]] && STAGED+=("$line")
    done < <(git diff --cached --name-only -z --diff-filter=ACMR 2>/dev/null)

    UNSTAGED=()
    while IFS= read -r -d '' line; do
        [[ -n "$line" ]] && UNSTAGED+=("$line")
    done < <(git diff --name-only -z --diff-filter=ACMR 2>/dev/null)

    # Combine and deduplicate (bash 3 compatible — no associative arrays)
    CHANGED_FILES=()
    for f in "${STAGED[@]}" "${UNSTAGED[@]}"; do
        [[ -z "$f" ]] && continue
        _dup=false
        for existing in "${CHANGED_FILES[@]}"; do
            if [[ "$existing" == "$f" ]]; then
                _dup=true
                break
            fi
        done
        if ! $_dup; then
            CHANGED_FILES+=("$f")
        fi
    done

    MODE="Working directory changes (staged + unstaged)"
    [[ -z "$DEFAULT_BRANCH" ]] && DEFAULT_BRANCH="(unknown)"
fi

# --- 1e. Evaluate aspect applicability (Option B — deterministic glob matching) ---
# Builds APPLICABLE_SUFFIX = ',"applicable_aspects":{...}' when --match is given.
APPLICABLE_SUFFIX=""
if [[ ${#MATCH_ASPECTS[@]} -gt 0 ]]; then
    # Unique aspect names, preserving first-seen order
    ORDERED_ASPECTS=()
    for a in "${MATCH_ASPECTS[@]}"; do
        seen=false
        for e in "${ORDERED_ASPECTS[@]}"; do [[ "$e" == "$a" ]] && { seen=true; break; }; done
        $seen || ORDERED_ASPECTS+=("$a")
    done

    applicable_json="{"
    first=true
    for a in "${ORDERED_ASPECTS[@]}"; do
        matched=false
        for ((idx = 0; idx < ${#MATCH_ASPECTS[@]}; idx++)); do
            [[ "${MATCH_ASPECTS[$idx]}" == "$a" ]] || continue
            g="${MATCH_GLOBS[$idx]}"
            for f in "${CHANGED_FILES[@]}"; do
                if glob_match "$g" "$f"; then matched=true; break; fi
            done
            $matched && break
        done
        if $first; then first=false; else applicable_json+=","; fi
        if $matched; then
            applicable_json+="\"$(json_escape "$a")\":true"
        else
            applicable_json+="\"$(json_escape "$a")\":false"
        fi
    done
    applicable_json+="}"
    APPLICABLE_SUFFIX=",\"applicable_aspects\":${applicable_json}"
fi

# --- 1d. Validate Changed Files ---
if [[ ${#CHANGED_FILES[@]} -eq 0 ]]; then
    if $JSON_MODE; then
        printf '{"branch":"%s","default_branch":"%s","mode":"%s","changed_files":[],"message":"No changes detected. Nothing to review."%s}\n' \
            "$(json_escape "$CURRENT_BRANCH")" "$(json_escape "$DEFAULT_BRANCH")" "$(json_escape "$MODE")" "$APPLICABLE_SUFFIX"
    else
        echo "No changes detected. Nothing to review."
    fi
    exit 2
fi

# --- Output ---
if $JSON_MODE; then
    printf '{"branch":"%s","default_branch":"%s","mode":"%s","changed_files":%s%s}\n' \
        "$(json_escape "$CURRENT_BRANCH")" "$(json_escape "$DEFAULT_BRANCH")" "$(json_escape "$MODE")" "$(fmt_array "${CHANGED_FILES[@]}")" "$APPLICABLE_SUFFIX"
else
    echo "BRANCH: $CURRENT_BRANCH"
    echo "DEFAULT_BRANCH: $DEFAULT_BRANCH"
    echo "MODE: $MODE"
    echo "CHANGED_FILES:"
    for f in "${CHANGED_FILES[@]}"; do
        echo "  $f"
    done
fi

exit 0
