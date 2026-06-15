load "test_helper"

setup() {
    setup_temp_dir
}

teardown() {
    teardown_temp_dir
}

# Stage a file with given content (creating parent dirs) so it shows up as a
# changed file. Run from within the repo working directory.
stage_file() {
    local path="$1"
    mkdir -p "$(dirname "$path")"
    printf 'content\n' > "$path"
    git add "$path"
}

# ──────────────────────────────────────────────
# Argument validation for --match
# ──────────────────────────────────────────────

@test "--match without a value fails" {
    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --match
    assert_failure
    assert_output --partial "--match requires an argument"
}

@test "--match without a colon fails" {
    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --match "noColon"
    assert_failure
    assert_output --partial "<aspect>:<glob>"
}

@test "--match with empty aspect fails" {
    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --match ":**/*.sql"
    assert_failure
    assert_output --partial "non-empty"
}

# ──────────────────────────────────────────────
# Backward compatibility: no --match => no applicable_aspects key
# ──────────────────────────────────────────────

@test "no --match flag omits applicable_aspects key" {
    init_git_repo "$TEST_TEMP_DIR"
    cd "$TEST_TEMP_DIR"
    stage_file "src/app.js"

    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --json
    assert_success
    assert_valid_json "$output"
    refute_output --partial "applicable_aspects"
}

# ──────────────────────────────────────────────
# Glob matching against changed files
# ──────────────────────────────────────────────

@test "matches a glob-scoped aspect (sql files)" {
    init_git_repo "$TEST_TEMP_DIR"
    cd "$TEST_TEMP_DIR"
    stage_file "db/migrations/001_init.sql"

    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --json \
        --match "database:**/*.sql"
    assert_success
    assert_valid_json "$output"
    [ "$(json_field "$(echo "$output" | python3 -c 'import json,sys;print(json.dumps(json.load(sys.stdin)["applicable_aspects"]))')" "database")" = "True" ]
}

@test "non-matching aspect is false" {
    init_git_repo "$TEST_TEMP_DIR"
    cd "$TEST_TEMP_DIR"
    stage_file "db/migrations/001_init.sql"

    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --json \
        --match "frontend:src/**"
    assert_success
    aspects="$(echo "$output" | python3 -c 'import json,sys;print(json.dumps(json.load(sys.stdin)["applicable_aspects"]))')"
    [ "$(json_field "$aspects" "frontend")" = "False" ]
}

@test "multiple aspects evaluated independently in one call" {
    init_git_repo "$TEST_TEMP_DIR"
    cd "$TEST_TEMP_DIR"
    stage_file "db/migrations/001_init.sql"
    stage_file "src/components/App.tsx"
    stage_file "README.md"

    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --json \
        --match "database:**/*.sql" \
        --match "frontend:src/**" \
        --match "docs:**/*.md" \
        --match "go:**/*.go"
    assert_success
    aspects="$(echo "$output" | python3 -c 'import json,sys;print(json.dumps(json.load(sys.stdin)["applicable_aspects"]))')"
    [ "$(json_field "$aspects" "database")" = "True" ]
    [ "$(json_field "$aspects" "frontend")" = "True" ]
    [ "$(json_field "$aspects" "docs")" = "True" ]
    [ "$(json_field "$aspects" "go")" = "False" ]
}

@test "multiple globs for same aspect OR together" {
    init_git_repo "$TEST_TEMP_DIR"
    cd "$TEST_TEMP_DIR"
    stage_file "schema/migrations/v1.txt"

    # First glob (*.sql) does not match; second (**/migrations/**) does.
    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --json \
        --match "database:**/*.sql" \
        --match "database:**/migrations/**"
    assert_success
    aspects="$(echo "$output" | python3 -c 'import json,sys;print(json.dumps(json.load(sys.stdin)["applicable_aspects"]))')"
    [ "$(json_field "$aspects" "database")" = "True" ]
}

@test "single-star does not cross path separators" {
    init_git_repo "$TEST_TEMP_DIR"
    cd "$TEST_TEMP_DIR"
    stage_file "src/sub/app.js"

    # 'src/*.js' must NOT match 'src/sub/app.js' (single * is intra-segment)
    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --json \
        --match "shallow:src/*.js"
    assert_success
    aspects="$(echo "$output" | python3 -c 'import json,sys;print(json.dumps(json.load(sys.stdin)["applicable_aspects"]))')"
    [ "$(json_field "$aspects" "shallow")" = "False" ]
}

@test "double-star prefix matches files at repository root" {
    init_git_repo "$TEST_TEMP_DIR"
    cd "$TEST_TEMP_DIR"
    stage_file "queries.sql"

    # '**/*.sql' must match a root-level file (**/ allows zero segments)
    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --json \
        --match "database:**/*.sql"
    assert_success
    aspects="$(echo "$output" | python3 -c 'import json,sys;print(json.dumps(json.load(sys.stdin)["applicable_aspects"]))')"
    [ "$(json_field "$aspects" "database")" = "True" ]
}

@test "dot in glob is treated literally, not as regex wildcard" {
    init_git_repo "$TEST_TEMP_DIR"
    cd "$TEST_TEMP_DIR"
    stage_file "axb"

    # 'a.b' must NOT match 'axb' — the dot is a literal character
    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --json \
        --match "literal:a.b"
    assert_success
    aspects="$(echo "$output" | python3 -c 'import json,sys;print(json.dumps(json.load(sys.stdin)["applicable_aspects"]))')"
    [ "$(json_field "$aspects" "literal")" = "False" ]
}

# ──────────────────────────────────────────────
# No changes (exit 2) still reports aspects (all false)
# ──────────────────────────────────────────────

@test "no changes reports all aspects false with applicable_aspects key" {
    init_git_repo "$TEST_TEMP_DIR"
    cd "$TEST_TEMP_DIR"

    run bash "$SCRIPTS_DIR/detect-changed-files.sh" --json \
        --match "database:**/*.sql"
    assert_failure
    [ "$status" -eq 2 ]
    assert_valid_json "$output"
    aspects="$(echo "$output" | python3 -c 'import json,sys;print(json.dumps(json.load(sys.stdin)["applicable_aspects"]))')"
    [ "$(json_field "$aspects" "database")" = "False" ]
}
