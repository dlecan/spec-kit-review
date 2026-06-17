# Changelog

All notable changes to this extension will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Data-driven aspect discovery: `/speckit.reviewnext.run` now derives the set of review aspects from `provides.commands` in `extension.yml` (every `speckit.reviewnext.<aspect>` except `run`), so new aspects are picked up without editing `commands/run.md`
- Declarative per-aspect triggering via an **optional** `review_aspect` frontmatter block in `commands/<aspect>.md` (`name`, `enabled_by_default`, `triggers.always`, `triggers.globs`); when the block is omitted, an aspect defaults to enabled and always-applicable, so the six bundled aspects ship without it
- Deterministic glob matching in `detect-changed-files` (bash and PowerShell) via a repeatable `--match <aspect>:<glob>` / `-Match` flag, returning an `applicable_aspects` map in `--json` output; covered by new BATS and Pester tests
- Documentation for adding a custom review aspect and for the open-map aspect toggles (README, `config-template.yml`)
- Configurable execution for `/speckit.reviewnext.run` via an optional `execution:` config block: `mode` (`sequential` default | `parallel`) and `isolation` (`inline` default | `subagent`). In `subagent` isolation each aspect runs in its own isolated context and only its report returns to the coordinator, keeping file contents out of the main context on large PRs; hosts without isolated sub-tasks fall back to `inline` automatically. New CLI keywords `sequential`, `isolated`, and `inline` join the existing `parallel`, with precedence CLI args > config > defaults
- Per-aspect "Aggregation contract" sections mapping each aspect's native output to the standard `Critical`/`Important`/`Suggestions`/`Strengths` buckets, so the coordinator merges reports reliably even when only a sub-agent's report is returned

### Changed

- `agents:` config map is now an **open map**: any `<aspect>: bool` key is accepted, unknown keys are tolerated, and an omitted aspect falls back to its frontmatter `enabled_by_default`
- `defaults.agents` in `extension.yml` is now indicative documentation only; it is no longer the authority for the aspect enum or default enablement
- `speckit.reviewnext.simplify` is now advisory/report-only — it reports simplification suggestions in the standard report buckets instead of modifying code directly, so its findings merge like every other aspect

## [1.0.1] - 2026-04-04

### Fixed

- Removed invalid alias `speckit.review` (two-segment name); the canonical command `speckit.reviewnext.run` is now the only entry point — fixes `Validation Error: Invalid alias` on `specify extension add`
- Added alias naming validation to CI workflow to catch invalid aliases before release

## [1.0.0] - 2026-03-05

### Added

- Command: `/speckit.reviewnext.run` (alias: `/speckit.review`) — coordinator that orchestrates all agents
- Command: `/speckit.reviewnext.code` — code quality reviewer (guideline compliance, bugs, security)
- Command: `/speckit.reviewnext.comments` — comment accuracy analyzer (documentation, comment rot)
- Command: `/speckit.reviewnext.tests` — test coverage analyzer (behavioral coverage, critical gaps)
- Command: `/speckit.reviewnext.errors` — error handling reviewer (silent failures, catch blocks)
- Command: `/speckit.reviewnext.types` — type design analyzer (encapsulation, invariants)
- Command: `/speckit.reviewnext.simplify` — code simplification advisor (clarity, complexity)
- Targeted review via aspect arguments (`/speckit.reviewnext.run tests errors`)

### Requirements

- Spec Kit: >=0.1.0
- git: Required for change detection
