# Code review Extension for Spec Kit

Post-implementation code review with specialized agents for code quality, comments, tests, error handling, type design, and simplification. Orchestrates 6 focused review agents into a single consolidated report with severity-based grouping and actionable remediation guidance.

## Features

- **Coordinator** (`/speckit.reviewnext.run`): Orchestrates all agents, produces a consolidated report
- **Code Reviewer** (`/speckit.reviewnext.code`): Project guideline compliance, bug detection, code quality
- **Comment Analyzer** (`/speckit.reviewnext.comments`): Comment accuracy, documentation completeness, comment rot
- **Test Analyzer** (`/speckit.reviewnext.tests`): Behavioral coverage, critical gap identification, test resilience
- **Error Handling Reviewer** (`/speckit.reviewnext.errors`): Silent failure detection, catch block analysis, error logging
- **Type Design Analyzer** (`/speckit.reviewnext.types`): Encapsulation, invariant expression, usefulness, and enforcement
- **Code Simplifier** (`/speckit.reviewnext.simplify`): Clarity analysis, unnecessary complexity, redundant abstractions

## Installation

This is a fork published under a distinct namespace (`reviewnext`) so it can be
installed **alongside** the upstream `review` extension in the same project for
testing.

```bash
# Local development (recommended for this fork)
specify extension add --dev /path/to/spec-kit-review

# Or from the fork repository directly
specify extension add reviewnext --from https://github.com/dlecan/spec-kit-review/archive/refs/heads/main.zip
```

Verify installation:

```bash
specify extension list
# Should show (alongside the upstream "review" extension, if installed):
#  ✓ Review Extension (fork reviewnext) (v1.0.1)
#     Post-implementation comprehensive code review with specialized agents for code quality, comments, tests, error handling, type design, and simplification.
#     Commands: 7 | Hooks: 1 | Status: Enabled
```

## Usage

### Full Coordinated Review

Run all specialized agents against your changes and get a consolidated report:

```
/speckit.reviewnext.run
```

All commands (coordinator and individual agents) use the built-in `detect-changed-files` script to automatically identify what to review when no files are specified:
- **Feature branch**: Committed changes since the merge base with the default branch (main/master), plus any uncommitted work
- **Default branch**: Only uncommitted work (staged and unstaged changes)

You can skip the script entirely by telling the agent what to review:

```
/speckit.reviewnext.run only staged changes
/speckit.reviewnext.run only files in src/utils/
```

### Targeted Review

Run only specific agents by passing aspect names:

```
/speckit.reviewnext.run tests errors      # Only test and error handling analysis
/speckit.reviewnext.run code              # Only code quality review
/speckit.reviewnext.run comments simplify # Only comment analysis and simplification suggestions
```

Built-in aspects: `code`, `comments`, `tests`, `errors`, `types`, `simplify` (plus `all`). The coordinator discovers aspects dynamically from the extension manifest, so any custom aspect you add (see [Adding a custom review aspect](#adding-a-custom-review-aspect)) becomes a valid argument automatically.

### Execution: parallelism & isolation

Two independent dimensions control **how** a full review runs (they don't change **which** aspects run):

- **mode** — `sequential` (default) runs aspects one at a time so you can act on each report as it arrives; `parallel` launches all applicable aspects at once for faster, all-at-once results.
- **isolation** — `inline` (default) runs each aspect in the main review context; `subagent` runs each aspect in its own isolated context (when the host supports it) and surfaces **only its report** back, keeping the files it reads out of the main context. This avoids saturating the main context on large PRs. Hosts that don't support isolated sub-tasks fall back to `inline` automatically.

Set defaults in config (see [Execution settings](#execution-settings)) or override per run with CLI keywords. Precedence is **CLI arguments > config > defaults**:

```
/speckit.reviewnext.run all parallel              # mode = parallel
/speckit.reviewnext.run sequential                # mode = sequential
/speckit.reviewnext.run all parallel isolated     # parallel + isolated sub-contexts
/speckit.reviewnext.run inline                     # force main-context execution
/speckit.reviewnext.run tests errors parallel      # parallel targeted review
```

Keywords: `parallel` / `sequential` set the mode; `isolated` / `inline` set the isolation. They are recognized as execution modifiers, never as aspect names.

### Direct Agent Invocation

Run any agent directly for focused, deep analysis:

```
/speckit.reviewnext.code       # Code quality review
/speckit.reviewnext.comments   # Comment accuracy analysis
/speckit.reviewnext.tests      # Test coverage analysis
/speckit.reviewnext.errors     # Error handling review
/speckit.reviewnext.types      # Type design analysis
/speckit.reviewnext.simplify   # Code simplification suggestions
```

Each agent auto-detects changed files independently when invoked directly.

## Report Output

The consolidated report includes:

- **Critical Issues**: Must-fix issues identified by agents — file, line, description
- **Important Issues**: Should-fix issues — file, line, description
- **Suggestions**: Nice-to-have improvements — file, line, description
- **Strengths**: What's well-done in the PR
- **Recommended Action**: Prioritized remediation steps

Every aspect emits its findings into these same buckets (`Critical`, `Important`, `Suggestions`, `Strengths`), so the coordinator merges them mechanically — whether an aspect ran inline or in an isolated sub-context where only its report is returned.

## Configuration

### Project Guidelines

If project-specific guidelines exist (`.specify/memory/constitution.md`, `CLAUDE.md`, `.github/copilot-instructions.md`, or equivalent), agents use them as additional review criteria for project-specific conventions and standards.

### Aspect Toggles

Copy [`config-template.yml`](config-template.yml) to `.specify/extensions/reviewnext/review-config.yml` to control which aspects run during a full `/speckit.reviewnext.run`. The `agents:` block is an **open map** — any `<aspect>: <bool>` key is accepted:

```yaml
agents:
  simplify: false     # skip an aspect during full review
  database: false     # works for custom aspects too
```

- An omitted aspect falls back to its own default (`review_aspect.enabled_by_default`).
- Unknown keys are tolerated and ignored.
- Toggles apply only to the full review. A directly-invoked aspect command, or an aspect named explicitly as an argument (e.g. `/speckit.reviewnext.run database`), runs regardless of its toggle.

### Execution settings

The optional `execution:` block in the same config file sets the default dispatch behavior (see [Execution: parallelism & isolation](#execution-parallelism--isolation)). Omitting it reproduces the historical behavior (`sequential`, `inline`):

```yaml
execution:
  mode: parallel        # sequential (default) | parallel
  isolation: subagent   # inline (default) | subagent
```

CLI keywords (`parallel`/`sequential`, `isolated`/`inline`) override these per run.

### Adding a custom review aspect

The coordinator is **data-driven** — adding an aspect never requires editing `commands/run.md`. To add an aspect (e.g. `database`):

1. **Create `commands/database.md`** with a `review_aspect` block in its frontmatter:

   ```yaml
   ---
   description: Database review — schema/migration safety, indexing, query patterns.
   scripts:
     sh: scripts/bash/detect-changed-files.sh
     ps: scripts/powershell/detect-changed-files.ps1
   review_aspect:
     name: database
     enabled_by_default: true
     triggers:
       globs: ["**/*.sql", "**/migrations/**"]
       always: false
   ---
   ```

   - `name` defaults to the file name without extension.
   - `enabled_by_default` defaults to `true`.
   - `triggers.always` defaults to `false`; set `true` to run on every diff.
   - `triggers.globs` lists path globs; the aspect is applicable when at least one glob matches a changed file.
   - If the whole `triggers` block is omitted, the aspect behaves as `always: true`.
   - The entire `review_aspect` block is **optional** — omit it to get all defaults (enabled, always-applicable, name from file). The six bundled aspects ship without it; add the block only to scope an aspect to globs, change its default state, or rename it.

2. **Register it in `extension.yml`** under `provides.commands`:

   ```yaml
   - name: "speckit.reviewnext.database"
     file: "commands/database.md"
     description: "Database review — schema/migration safety, indexing, query patterns"
   ```

That's it — `/speckit.reviewnext.run` now discovers, toggles, and triggers the new aspect automatically.

**Glob semantics** (matched deterministically by `detect-changed-files`): `**/` matches zero or more path segments, `**` matches any characters including `/`, `*` matches within a single path segment, and `?` matches a single non-`/` character.

## Environment Requirements

- **git**: Required for change detection
- **spec-kit**: >= 0.1.0

## Token Usage

> **Heads up:** A full coordinated review (`/speckit.reviewnext.run`) dispatches 6 specialized agents, each of which reads the changed files independently. This can be token-intensive on larger PRs. To reduce costs, run targeted reviews (`/speckit.reviewnext.run code errors`) instead of the full suite.

## Recommended Workflow

```
1. Implement changes:       /speckit.implement
2. Run full review:         /speckit.reviewnext.run
3. Fix critical issues
4. Re-run targeted review:  /speckit.reviewnext.run code errors
5. Verify fixes resolved
6. Create PR
```

## Integration with Verify Extension

If you also use the [Verify Extension](https://github.com/ismaelJimenez/spec-kit-verify) (`spec-kit-verify`), the recommended workflow is:

```
1. Implement changes:       /speckit.implement
2. Verify spec alignment:   /speckit.verify.run
3. Run PR review:           /speckit.reviewnext.run
4. Fix issues and iterate
```

The verify extension validates that your implementation matches specification artifacts (spec.md, plan.md, tasks.md). The review extension then performs broader code quality analysis. When both are installed, the verify extension offers a handoff to run the review automatically after verification completes.

## Troubleshooting

### Issue: Command not available

**Solutions:**

1. Check extension is installed: `specify extension list`
2. Restart AI agent
3. Reinstall extension: `specify extension add --dev /path/to/spec-kit-review`

### Issue: `Validation Error: Invalid alias 'speckit.review'`

**Solution:** Upgrade to v1.0.1 or later and invoke the coordinator with `/speckit.reviewnext.run`. Spec Kit now enforces three-segment alias names, so `/speckit.review` is no longer accepted by the validator.

### Issue: "Not a git repository" error

**Solution:** The review extension requires git for change detection. Initialize a git repository with `git init` or run commands from within an existing repo.

### Issue: "No changes detected"

**Solution:** Make some code changes first. On a feature branch, commit changes. On the default branch, stage or modify files.

## Acknowledgments

The first version of this extension was modeled after the [PR Review Toolkit](https://github.com/anthropics/claude-code/tree/main/plugins/pr-review-toolkit) plugin for Claude Code by Anthropic.

## License

MIT License — see [LICENSE](LICENSE) file

## Support

- Issues: [https://github.com/ismaelJimenez/spec-kit-review/issues](https://github.com/ismaelJimenez/spec-kit-review/issues)
- Spec Kit Docs: [https://github.com/github/spec-kit](https://github.com/github/spec-kit)

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for version history.

Extension Version: 1.0.1 · Spec Kit: >=0.1.0
