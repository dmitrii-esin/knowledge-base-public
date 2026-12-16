# Changelog

All notable changes to this vault's **schema and tooling** (not every wiki node) are recorded here.

Format follows [Keep a Changelog](https://keepachangelog.com/). Version numbers follow [SemVer](https://semver.org/):

- **MAJOR** — breaking change to the operating contract, folder map, or loop semantics that agents or humans must re-learn.
- **MINOR** — new loop, playbook, guard, or adapter capability; backward-compatible.
- **PATCH** — fixes, docs, and non-breaking hygiene.

The version string lives in the root `VERSION` file (single line). Git release tags are `vMAJOR.MINOR.PATCH` (for example `v1.0.0`) and should match `VERSION`. Print or bump with `./bin/kb-version.sh`.

Wiki knowledge content is versioned by **git history**, not by this number. Do not bump for ordinary ingest/consolidate of notes.

## [Unreleased]

### Changed

- `bin/kb-wiki.py recent`: ## Recently Added is git's record of the lines. `git blame` dates each paragraph of a journal note, including a paragraph outside `## Entries`. `git log` dates every other node as one line. `--check` fails unless the block matches. `recent --stage` rewrites the staged block.
- `.githooks/pre-commit`: runs `recent --stage` when a commit adds, edits, or deletes a file under `wiki/nodes/` or `wiki/maps/`, or stages `wiki/index.md`. A manual commit, a script, or any agent records the add or the delete in that same commit.

## [4.9.0] - 2026-11-09

Public sync on 2026-12-15. This public template jumps from 2.4.4 to 4.9.0 in one step. The detailed per-release notes stay in the maintainer's private vault, because they cite private notes. Summary of what changed since 2.4.4:

### Added

- One health command in the `./bin/kb` launcher: `kb check` runs every hook checker plus links, adapters and the eval golden cases (CI is one step); `kb check --full` adds required paths, executable bits and intake tools.
- `bin/kb-wiki.py`: BM25 ranked search (`kb search`), git-aware staleness (`stale`), `related`, `conflicts`, `clusters`, and the generated "Recently Added" list and Library Tree in `wiki/index.md` (`recent`, `tree`).
- Authorship frontmatter on knowledge nodes: `author: me | me-rewrite | ai | other`.
- Journal maps (`journal: true`): nodes in the owner's own words are never padded or slop-checked; `.agents/tools/check-journal-maps.sh`.
- Verbatim gate for `preserve_structure` nodes (`.agents/tools/check-verbatim-edits.py`).
- New loops: `wiki-session` (life-area sessions), `wiki-emerge` (unnamed patterns), `wiki-memory-import` (import what an AI provider learned about you), and query `--challenge` mode.
- Writer lock (`bin/kb-lock.sh`), post-commit bypass log, and hook-bypass guards for agent shells (`.agents/tools/deny-skip-hooks.py`, `.claude/settings.json`, `.cursor/hooks.json`, `.agents/hooks.json`).
- Smoke suite in CI (`.github/workflows/smoke.yml`), pinned intake tools (`bin/intake-tools.txt`, `bin/markitdown`), Cursor commands and `.cursor/rules/knowledge-base.mdc`, Antigravity rule `.agents/rules/kb.md`.

### Removed

- Retired tools: `push-mirror.sh`, `uninstall-shell-aliases.sh`, `check-schema-surface.sh`, `obsidian-check.sh`, `kb-doctor.sh` (folded into `kb check --full`), the `run-wiki-*.sh` wrappers (use `./bin/kb <verb>`), the launcher libraries `bin/lib/kb-actions.sh`, `kb-gates.sh`, `kb-hints.sh`, `kb-providers.sh`, `kb-state.sh`, `kb-ui.sh` and `wiki-run-helper.sh`, the `wiki-diff` and `wiki-eval-judge` playbooks, the `session-crystallize` skill, `GEMINI.md` and `.gemini/`.
