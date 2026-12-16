# Playbook: sync-ai-adapters (tool-agnostic)

Portable version of the AI-adapter sync loop. Matching Claude Code command: `.claude/commands/sync-ai-adapters.md`. Read `/AGENTS.md` first.

This loop keeps **one hand-authored contract** (`AGENTS.md`) and a set of **thin tool adapters** that only point at it. It is the vault-native form of the "rulesync / generator" idea (the universal AGENTS.md pattern): scan instruction surfaces, detect drift, regenerate thin pointers. It never copies the body of `AGENTS.md` into tool-specific files (that would create divergent contracts and raise agent cost).

WRITE REACH: `generate` may rewrite adapter files only. It never edits `/wiki/`, `/inbox/`, `/sources/`, or the body of root `AGENTS.md`. After generate, show the adapter diff and commit autonomously (step 5).

## When to run

- After editing root `AGENTS.md` adapter policy or adding a new coding tool.
- When a tool fails to load the contract (missing shim).
- On a new clone, if `./bin/sync-ai-adapters.sh check` fails.
- Periodically as a hygiene pass (same spirit as wiki-lint).

## Steps

1. **SCAN.** Inventory instruction files, skills, playbooks, and schema companions:
   ```sh
   ./bin/sync-ai-adapters.sh scan
   ```
   Read the report. Note MISSING adapters, DRIFT (fat files, absolute `@/Users/...` paths), skill counts, and any unexpected instruction filenames.

2. **CHECK.** Fail non-zero on drift (CI-friendly):
   ```sh
   ./bin/sync-ai-adapters.sh check
   ```
   If PASS, stop. No write needed.

3. **DRY-RUN GENERATE (optional).** Preview writes:
   ```sh
   ./bin/sync-ai-adapters.sh generate --dry-run
   ```

4. **GENERATE.** Rewrite expected thin adapters from templates embedded in the script:
   ```sh
   ./bin/sync-ai-adapters.sh generate
   ```
   Targets (current manifest):
   - `CLAUDE.md`: `@AGENTS.md` import (Claude Code)
   - `.cursor/rules/knowledge-base.mdc`: relative `@AGENTS.md` (portable; no absolute paths). Cursor ignores plain `.md` in `.cursor/rules` (https://cursor.com/docs/rules)
   - `.github/copilot-instructions.md`: thin Copilot pointer
   - `.agents/rules/kb.md`: Antigravity workspace rule. Antigravity also loads `AGENTS.md` itself (24,000-byte cap per rule file in Antigravity CLI 1.2.16). The tightest cap in use is Grok CLI's 10,000 characters per `AGENTS.md`: anything past it is cut off in Grok sessions (TODO D106)
   - `.cursor/commands/*.md`: generated from `.claude/commands/` so the two slash surfaces cannot drift
   - Retired 2026-09-28 (D78): `GEMINI.md` and `.gemini/`. Gemini CLI no longer signs in with a personal Google account; `check` fails if either comes back

5. **REPORT and COMMIT.** Show `git diff` for adapter paths only and summarize what changed, then commit autonomously. If `AGENTS.md` is staged, the pre-commit hook runs `./bin/sync-ai-adapters.sh check`, so the regenerated adapters MUST land in that same commit. Otherwise prefer a dedicated adapters commit, never mixed with a wiki consolidation.

6. **RE-CHECK.**
   ```sh
   ./bin/sync-ai-adapters.sh check
   ```
   Must PASS.

7. **REPORT.** Print: scan summary, check result, files written, and whether optional external rulesync is still unnecessary (default: unnecessary while all tools share one plain contract).

## What this loop does NOT do

- Does **not** auto-edit root `AGENTS.md` (hand-authored constitution).
- Does **not** rewrite `.agents/SOUL.md`, skills, or playbooks.
- Does **not** require Node/npm or `dyoshikawa/rulesync`.
- Does **not** generate divergent full-rule copies per tool (anti-pattern for this vault).
- Does **not** touch `/wiki/`, `/inbox/`, or `/sources/`.

## Optional: external rulesync (escape hatch)

If you later need **divergent** per-tool output (Cursor glob rules + Copilot `applyTo` + Windsurf triggers) from one source tree, you may use `npx rulesync` (`dyoshikawa/rulesync`) outside this vault's default path. Keep root `AGENTS.md` hand-written; use a generator only for tool-native *scoping* metadata, not for duplicating the contract. Prefer this playbook until that need is real.

## Relation to other loops

- **wiki-lint / `kb check --full`:** structural health of the wiki and repo; this loop is instruction-surface health.
- **wiki-consolidate:** never stages adapter files (`INV-ATOMIC`); adapter commits are separate.

next: after adapters pass check, run a coding tool and confirm it loads the contract; or run wiki-lint for wiki health.
