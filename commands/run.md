---
description: Comprehensive code review using specialized agents — orchestrates code, comments, tests, errors, types, and simplify aspects with configurable execution (sequential/parallel, inline/isolated).
scripts:
  sh: scripts/bash/detect-changed-files.sh
  ps: scripts/powershell/detect-changed-files.ps1
---

# Comprehensive PR Review

Run a comprehensive pull request review using multiple specialized agents, each focusing on a different aspect of code quality.

**Review Aspects (optional):** "$ARGUMENTS"

## Review Workflow:

1. **Load Configuration & Discover Aspects**

   This step is **data-driven** — never hardcode the list of aspects. Build it at runtime:

   - **Discover aspects** from the extension manifest `extension.yml`:
     - Read `provides.commands` and keep every command whose `name` matches `speckit.reviewnext.<aspect>`, **excluding** `speckit.reviewnext.run` itself.
     - The aspect identifier is the last dotted segment of the command name (e.g. `speckit.reviewnext.database` → `database`).
     - `extension.yml` is the **source of authority**: a command must be registered there to be discoverable/invocable.
   - **Read each aspect's trigger metadata** from the optional `review_aspect` block in the frontmatter of its command file (the `file` referenced in the manifest, e.g. `commands/<aspect>.md`). The block is **opt-in** — only add it to customize an aspect. Apply these defaults for any missing field:
     - `name` → defaults to the command file name without extension.
     - `enabled_by_default` → defaults to `true`.
     - `triggers.always` → defaults to `false`.
     - `triggers.globs` → defaults to an empty list.
     - **If the entire `triggers` block is absent**, treat the aspect as `always: true` (preserves the historical "run all" behavior).
     - **If the entire `review_aspect` block is absent** (as for the aspects shipped with this extension), all of the above defaults apply: `name` = file name, `enabled_by_default` = `true`, and `always: true`.
   - **Load the config toggle map**: read `.specify/extensions/reviewnext/review-config.yml` (if it exists) and extract its `agents:` map. This is an **open map** — any `<aspect>: <bool>` key is accepted, and keys that don't correspond to a discovered aspect are tolerated and ignored.
   - **Determine effective enablement** for each discovered aspect:
     - If the config `agents` map has a key for the aspect, use that boolean.
     - Otherwise, use the aspect's `enabled_by_default` from its frontmatter.
   - Aspects whose effective enablement is `false` **MUST** be excluded from this run (unless explicitly requested as an argument — see step 2). Do not launch them.

2. **Determine Review Scope**
   - Parse arguments to see if user requested specific review aspects.
   - **Ignore execution-modifier keywords** (`parallel`, `sequential`, `isolated`, `inline`) when parsing aspects — they control *how* the review runs, not *which* aspects, and are resolved in step 6. They never name an aspect.
   - If specific aspects were requested, run exactly those — config toggles do **not** apply (explicit user request overrides config).
   - Default (no arguments): Run all applicable reviews that are enabled in config.

3. **Available Review Aspects:**

   The set of available aspects is exactly the set **discovered in step 1** — do not rely on a hardcoded list. Each discovered aspect can be requested by its identifier (the last segment of its `speckit.reviewnext.<aspect>` command name); its purpose is described in the `description` field of its command frontmatter.

   - **all** - Run all applicable reviews (default)

   > Adding a new aspect (e.g. `database`) requires only creating `commands/<aspect>.md` with a `review_aspect` block and registering it in `extension.yml` — this command picks it up automatically with no edits here.

4. **Identify Changed Files**

   - If the user provided a file list or explicit instructions on how to retrieve files (e.g., only staged, only unstaged, a specific folder, etc.), follow those instructions directly.
   - Otherwise, you **MUST** execute the `{SCRIPT}` with `--json` to detect changed files. **Do not** attempt to detect changes by running `git` commands directly, reading git state manually, or using any other method — always delegate to the script.
     - The script automatically picks the best detection mode:
       - **Mode A (feature branch):** diffs the current branch against the default branch (`main`/`master`) from the merge-base, plus any staged and unstaged changes.
       - **Mode B (working directory):** falls back to staged + unstaged changes when there is no feature branch (e.g., working directly on the default branch).
     - JSON output: `{"branch", "default_branch", "mode", "changed_files": [...]}`
   - **Note**: The folder containing the script may be excluded from version control or hidden by search indexing. You must still locate and execute it — do not skip it or substitute your own file-detection logic.

5. **Determine Applicable Reviews**

   Evaluate applicability **per aspect** using the trigger metadata from step 1 and the `changed_files` from step 4 — do not use a hardcoded mapping of aspect → file type.

   For each aspect that is **enabled** (per step 1) or **explicitly requested** (per step 2):
   - If `triggers.always` is `true`, **or** the aspect has no `triggers` block at all → the aspect is **applicable** regardless of the diff.
   - Otherwise (`triggers.globs` defined) → the aspect is applicable if **at least one** of its globs matches **at least one** entry in `changed_files`.

   To evaluate the glob-based aspects **deterministically**, re-run the `{SCRIPT}` with `--json` and one `--match <aspect>:<glob>` flag per (aspect, glob) pair, then read the returned `applicable_aspects` map (each value is a boolean). Example:

   ```
   {SCRIPT} --json --match database:'**/*.sql' --match database:'**/migrations/**' --match docs:'**/*.md'
   # → {... "applicable_aspects": {"database": true, "docs": false}}
   ```

   Applicability rules:
   - An aspect **explicitly requested** by the user (step 2) is launched **even if** it is not applicable to the diff and even if disabled in config (explicit request overrides everything).
   - An enabled aspect that is **not applicable** to the diff is skipped; note it in the final summary (e.g., "types: skipped (no matching changes)").
   - An aspect **disabled** by config (and not explicitly requested) is skipped; note it in the final summary (e.g., "simplify: skipped (disabled in config)").

6. **Resolve Execution Settings & Dispatch**

   This step decides **how** the applicable aspects from step 5 are run. It is
   independent of **which** aspects run (that was resolved in steps 1–5).

   **a. Resolve execution settings** — precedence is **CLI arguments > config > defaults**:
   - **Defaults**: `mode = sequential`, `isolation = inline`. These reproduce the historical behavior.
   - **Config**: read the optional `execution:` block from `.specify/extensions/reviewnext/review-config.yml`. Any value present in `execution.mode` / `execution.isolation` overrides the default.
   - **CLI arguments** (highest precedence): if "$ARGUMENTS" contains any of the keywords below, they override config/defaults. These keywords are **execution modifiers, not aspect identifiers** — strip them from the arguments before resolving the aspect list in step 2, so they are never treated as an aspect name.
     - `parallel` → `mode = parallel` (existing keyword, preserved)
     - `sequential` → `mode = sequential`
     - `isolated` → `isolation = subagent`
     - `inline` → `isolation = inline`

   **b. Dispatch** each applicable aspect by invoking its `speckit.reviewnext.<aspect>` command on the changed files, according to `mode`:
   - **`sequential`**: run aspects one at a time; each report completes before the next begins. Easier to follow and act on.
   - **`parallel`**: launch all applicable aspects simultaneously; collect their reports as they return. Faster for a comprehensive review of a large PR.

   **c. Apply `isolation`** to each dispatched aspect:
   - **`inline`**: run the aspect in the current (main) review context — the historical behavior.
   - **`subagent`**: if the host supports isolated sub-tasks (the host self-assesses this capability), run each aspect in its **own isolated context** so the files it reads stay out of the main context, and surface **only its structured report** (per the report contract below) back to the main context for merging. If the host does **not** support isolated sub-tasks, **fall back to `inline`** automatically.

   > **Report contract (required for step 7 merging).** Regardless of `mode` or `isolation`, every aspect command MUST emit its findings classified into the standard buckets — **Critical**, **Important**, **Suggestions**, **Strengths** — each with a `[file:line]` reference. Under `subagent` isolation this report is the *only* thing that returns to the main context, so the merge in step 7 depends on it entirely.

   > **Host-agnostic by design.** "Isolated sub-task" is intentionally generic — do **not** assume any specific agent mechanism, and do not hardcode one here. Each host maps `isolation: subagent` onto whatever isolated-execution primitive it provides, or falls back to `inline` when it has none.

7. **Aggregate Results**

   Merge the per-aspect reports produced in step 6 — whether they ran inline or
   were surfaced from isolated sub-agents — into one consolidated view. Because
   every aspect emits the standard buckets (per the report contract in step 6),
   merging is mechanical: concatenate findings by bucket across aspects.
   - **Critical Issues** (must fix before merge)
   - **Important Issues** (should fix)
   - **Suggestions** (nice to have)
   - **Strengths** (what's good)

   Under `subagent` isolation, work **only** from the returned reports — the file
   contents the sub-agents read are intentionally not present in the main context.

8. **Provide Action Plan**

   Organize findings:
   ```markdown
   # PR Review Summary

   ## Critical Issues (X found)
   - [agent-name]: Issue description [file:line]

   ## Important Issues (X found)
   - [agent-name]: Issue description [file:line]

   ## Suggestions (X found)
   - [agent-name]: Suggestion [file:line]

   ## Strengths
   - What's well-done in this PR

   ## Recommended Action
   1. Fix critical issues first
   2. Address important issues
   3. Consider suggestions
   4. Re-run review after fixes
   ```

## Usage Examples:

**Full review (default):**
```
/speckit.reviewnext.run
```

**Specific aspects:**
```
/speckit.reviewnext.run tests errors
# Reviews only test coverage and error handling

/speckit.reviewnext.run comments
# Reviews only code comments

/speckit.reviewnext.run simplify
# Reports simplification suggestions (advisory only — does not modify code)
```

**Execution modifiers** (combine freely; override `execution:` config and defaults):
```
/speckit.reviewnext.run all parallel
# Launches all aspects in parallel (mode = parallel)

/speckit.reviewnext.run sequential
# Forces one-at-a-time dispatch (mode = sequential)

/speckit.reviewnext.run all parallel isolated
# Parallel + each aspect in its own isolated context, only reports return
# (mode = parallel, isolation = subagent; falls back to inline if unsupported)

/speckit.reviewnext.run inline
# Forces aspects to run in the main context (isolation = inline)
```

## Agent Descriptions:

**comment**:
- Verifies comment accuracy vs code
- Identifies comment rot
- Checks documentation completeness

**tests**:
- Reviews behavioral test coverage
- Identifies critical gaps
- Evaluates test quality

**errors**:
- Finds silent failures
- Reviews catch blocks
- Checks error logging

**types**:
- Analyzes type encapsulation
- Reviews invariant expression
- Rates type design quality

**code**:
- Checks project-specific guidelines (`.specify/memory/constitution.md`, `CLAUDE.md`, `.github/copilot-instructions.md`, or equivalent) compliance
- Detects bugs and issues
- Reviews general code quality

**simplify**:
- Identifies simplification opportunities (clarity, complexity, redundancy)
- Reports suggestions against project standards
- Advisory only — does not modify code
- Findings feed the standard report buckets like every other aspect

## Tips:

- **Run early**: Before creating PR, not after
- **Focus on changes**: Agents analyze diff by default
- **Address critical first**: Fix high-priority issues before lower priority
- **Re-run after fixes**: Verify issues are resolved
- **Use specific reviews**: Target specific aspects when you know the concern

## Notes:

- Agents run autonomously and return detailed reports
- Each agent focuses on its specialty for deep analysis
- Results are actionable with specific file:line references
- Agents use appropriate models for their complexity