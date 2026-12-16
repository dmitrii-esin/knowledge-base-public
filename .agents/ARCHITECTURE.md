# ARCHITECTURE.md

On-demand reference for the vault's layout, layer rules, loop index, and enforcement surface. `AGENTS.md` is the always-loaded contract and points here; this file is NOT resident and is read just in time.

Nothing here overrides `AGENTS.md`. Procedure lives in the playbook that owns the loop, writing quality in `.agents/SOUL.md`. This file only says where things are and which gate covers them.

## Three-layer model

| Layer | Path | Rule |
|-------|------|------|
| Raw Sources | `/sources/` | Immutable. Converted `.md` plus originals when retain says `retain` (lossy or `--as-is`). Lossless text defaults to markdown-only. Provenance images in `sources/media/` when pixels are irreducible. Never edited. |
| Wiki | `/wiki/` | Mutable. LLM-maintained, autonomous execution allowed. Graph plus curated `wiki/assets/`. |
| Schema | `/.agents/` | Governs the AI. The contract itself sits at the repo root. |

Do not recreate `/archive/` or `docs/project-history/`. Recovery tags: `archive/pre-rebuild-2026-08-15`, `archive/project-history-2026-08-23`.

## Folder map

```
/sources/              immutable provenance (.md + originals under size caps)
  /sources/media/      provenance images (png/jpg/webp/svg/gif)
/inbox/                ADD-only captures
  /inbox/processed/    consolidated captures
/wiki/                 index.md, log.md, maps/, nodes/, assets/
/playbooks/            tool-agnostic loop specs
/.agents/              SOUL.md IDENTITY.md ARCHITECTURE.md MEMORY.md memory/
                       rules/ (Antigravity workspace rule; NOT a loop directory)
                       SUBAGENT-POLICY.md
                       skills/ (convert: defuddle/pdf/docx/youtube; authoring:
                       obsidian-markdown, wiki-diagram, wiki-image)
                       tools/ eval/
/.claude/             commands/ (thin pointers to playbooks), skills/ (symlinks into .agents/skills/)
CLAUDE.md .cursor/ .github/ .agents/rules/   generated adapters (bin/sync-ai-adapters.sh)
                       .cursor/commands/*.md are generated from .claude/commands/;
                       GEMINI.md and .gemini/ retired 2026-09-28 (D78)
/.githooks/            pre-commit, post-commit (activate with bin/install-hooks.sh)
/bin/                  finalize, smoke, version, hooks, kb, kb-wiki.py (search, stale, clusters), proposers, ai-memory,
                       check-links.py, sync-ai-adapters.sh (both load-bearing in pre-commit)
/docs/                 protocols, trackers, proposals, verification; never wiki
/raw/                  gitignored scratch; NEVER a capture source
AGENTS.md TODO.md VERSION CHANGELOG.md README.md .gitignore
```

Capture dir is `/inbox/` ONLY. `/raw/` is never read, consolidated, or treated as a source.

## Loop index

Each loop: a spec in `/playbooks/`, plus a thin slash command in `/.claude/commands/` for Claude. In any non-Claude tool: "Execute `playbooks/wiki-<loop>.md` step by step." Optional `./bin/kb` fronts ingest, research, refresh, consolidate, query, lint, crystallize, and adapters. It never chains ingest into consolidate.

| Loop | Playbook | What |
|------|----------|------|
| ingest | `playbooks/wiki-ingest.md` | MODE required (`--as-is` / `--distill` / `--atomize`); no default. Step 1c prints ICE + retain cards. Helpers: `bin/propose-admission.py`, `bin/propose-artifact-outline.py`. ADD-only. |
| consolidate | `playbooks/wiki-consolidate.md` | Inbox only. Search before create. One primary action (NEW / APPEND / SPLIT / COMBINE / SKIP) plus listed additive cross-updates. One atomic commit via `bin/wiki-finalize-consolidation.sh`. |
| query | `playbooks/wiki-query.md` | Query-lite default. Grep + links. Never auto-write. `--challenge "<idea>"` argues against an idea from the human's own record, with citations. |
| research | `playbooks/wiki-research.md` | Gap snapshot, <=10 fetches, inbox + `docs/proposals/`. Ends its pass before consolidate. |
| refresh | `playbooks/wiki-refresh.md` | Re-fetch URLs on a named node into inbox. Never silent wiki edit. |
| lint | `playbooks/wiki-lint.md` | Wiki health. Applies fixes and commits autonomously. |
| eval | `playbooks/wiki-eval.md` | Query-lite vs `.agents/eval/query-golden/`. Read-only. |
| adapters | `playbooks/sync-ai-adapters.md` | Thin pointers to the contract. Never copy the contract body into adapters. |
| crystallize | `playbooks/wiki-crystallize.md` | Targets daily memory + `wiki/log.md` only. |
| emerge | `playbooks/wiki-emerge.md` | Unnamed patterns in recent activity (default 30 days), each backed by 2+ files or dates. Read-only by default; writes one `inbox/` capture only if the human asks. |
| launcher | `playbooks/kb-launcher.md` | `./bin/kb <verb>`, a short dispatcher that hands a loop's playbook to an AI CLI, plus `check` and `hooks` with no AI. Never commits, never auto-approves, adds no gates beyond the ingest mode. |
| memory-import | `playbooks/wiki-memory-import.md` | AI exports (Claude, Gemini, Grok, ChatGPT, Cursor) read by the agent itself, one conversation at a time; an export over about 1 MB is split first (throwaway script, or `bin/ai-memory-gemini.py` / `bin/ai-memory-cursor.py`), then distilled into inbox captures. Raw exports stay outside git. ADD-only; ends its pass before consolidate. |
| session | `playbooks/wiki-session.md` | Interactive assistant for one life area; reads the area's living journal node and, on "save" only, updates Now + Log with `kba` under the `session` writer lock. No ingest, no consolidate. |

### Why admission is scoped to two loops

The admission/retain STOP historically covered `ingest` and `memory-import` because those take in an external original. Reading it as a blanket inbox gate hid three non-compliant loops (research, refresh, emerge) until the 2026-09-17 audit, defect D39. They now proceed autonomously.

Optional on ingest and consolidate: `--deep-learning` forces the interrogation gate (3 synthesis questions answered by the human, body built from those answers only) and forced chunking (the human names 2 related nodes). Shallow answers drop the capture. Specs live in the two playbooks.

## Assets (text-first, not text-only)

Images only in `wiki/assets/` or `sources/media/`. Source documents only under `sources/`. Raster <= 2 MiB (SVG exempt). Documents <= 10 MiB. No git-LFS, no base64 data-URIs in `.md`. Optimize with `bin/optimize-image.sh`. `.canvas` files and Obsidian Bases stay optional and are not in this repo. Over-ceiling, video, audio, archives, executables, and non-durable image formats stay external. Enforcement: `.agents/tools/check-asset-invariants.sh` and `.agents/tools/check-self-containment.sh`.

## Discovery (No-RAG)

`wiki/index.md` ## Recently Added is git's record of the lines, newest first. In a journal node, `git blame` dates each paragraph, including a paragraph that is not under `## Entries`. Any other node is one line, dated by the newest `git log` commit that touches the file. `./bin/kb-wiki.py recent --write` rebuilds the worktree block. `--check` fails unless the block matches. The pre-commit hook runs `recent --stage` when a commit adds, edits, or deletes a file under `wiki/nodes/` or `wiki/maps/`, or stages `wiki/index.md`, so a manual `git commit`, a script, or any agent records the add or the delete in that same commit. `bin/wiki-commit-edit.sh` and `bin/wiki-finalize-consolidation.sh` still rebuild before they commit. `kb check` runs `--check` on the worktree.

Sanctioned layer: grep/ripgrep + `index.md` / maps + `[[wikilinks]]`. Banned: embeddings, vector DBs, chunk-retrieval. `bin/kb-wiki.py search` (`./bin/kb search`) is inside the layer: BM25 ranking of whole files by the same words grep matches, computed in memory on each call, no index on disk, no model. On the 20 golden questions it puts the expected node in the top 3 for 17 against 10 for word-count grep (`bin/kb-wiki.py bench`, #42); it costs about 0.5 s at 160 files and about 3.7 s at 1,600. Scaling ladder (#42): past about 1,000 nodes, or when `kb search` passes 2 s, move the same BM25 to a stdlib SQLite FTS5 cache in `.kb-state/` (gitignored, rebuilt from the files, grep fallback); semantic search only if a real query still misses after that, at tens of thousands of nodes, and it still falls back to grep. `qmd` and other embedding tools may run host-side outside git; no loop depends on them.

## Forcing layer

- **Finalize:** `bin/wiki-finalize-consolidation.sh` (never hand-typed git plumbing).
- **Writer lock:** write playbooks hold `bin/kb-lock.sh` (gitignored `.kb-state/writer.lock.d`) for the pass; a second writer is refused. Cooperative: a tool that skips the playbook step is not stopped.
- **Agent shells:** `.agents/tools/deny-skip-hooks.py` parses a shell command and blocks `--no-verify`, `git commit -n`, a `core.hooksPath` override, and `git commit-tree` (the last two skip post-commit too). Cursor runs it from `.cursor/hooks.json` (`beforeShellExecution`); Claude Code runs it as a `PreToolUse` hook in `.claude/settings.json` (`--claude`, D90) and keeps prefix deny rules as a backstop. Grok loads both files in a trusted folder (not yet seen working live); Antigravity runs it from `.agents/hooks.json` (`PreToolUse`, matcher `run_command`, `--antigravity`), shipped with `"enabled": false` until a live test shows its `{}` allow output leaves the approval flow unchanged (#39, D107). A raw terminal can still pass them; `.githooks/post-commit` logs only a `--no-verify` commit, to `.kb-state/bypass.log`.
- **Pre-commit:** `.githooks/pre-commit` via `bin/install-hooks.sh` once per clone. Always: when a node, map, or `wiki/index.md` is staged, `kb-wiki.py recent --stage` refreshes ## Recently Added from the staged files (INV-RECENT); then consolidation (INV-MOVE, INV-ATOMIC, INV-LOG, INV-RECENT), assets, conversion, self-containment. If `wiki/maps/`, `playbooks/`, `.agents/`, or `AGENTS.md` is staged: journal-map discovery (JOURNAL-EMPTY, JOURNAL-ORPHAN). It reads the staged index, never unstaged files (`--staged`, D88). (The `wiki/index.md` node counts and their checker were dropped on 2026-10-06, #33.) If `wiki/` staged: `bin/check-links.py`, and every staged map must contain a Mermaid block. On a modified node that HEAD marks verbatim (the `preserve_structure: true` field or the `preserve-structure` tag, D112) and that is not linked from a `journal: true` map: VERBATIM, `.agents/tools/check-verbatim-edits.py` (D40); journal-map nodes are living notes and the checker skips them (D59), except nodes tagged `third-party` at HEAD (D65). A DIRECT edit may add only blank lines, headings, and `[[wikilink]]` lines (adding `preserve_structure: true`, a quote-only frontmatter repair, a correction inside a `> Distilled:` block, D79, and a picture that resolves nowhere turned into a line of its own alt text, D80, are allowed); a consolidation may also append body text, and changes a line only with a new `sources/` snapshot the node cites (D75). A deleted or renamed-away verbatim node needs a `wiki/log.md` line naming it (D75). If the contract, an adapter, a slash command, a playbook, this file, `README.md`, or the generator is staged: `bin/sync-ai-adapters.sh check`, which also fails on a playbook a command or the loop index names but that does not exist, on a playbook with no command (D92, D105), and on an `AGENTS.md` over 10,000 characters, Grok CLI's cap (D106). The APPROVAL token gate (D42) was removed on 2026-09-20 for autonomous execution; every other class above still FAILS CLOSED. Density floor is lint/doctor/smoke.
- **Staleness and supersedes:** `bin/kb-wiki.py stale` (in `kb check`, not in the hook) fails on a wiki path git history proves renamed or deleted, unless the line pins the commit, and on a supersede cycle, self-supersede, or bad `valid until` date; `--age` reports prose age that ignores frontmatter and link edits (lint step 2d). `conflicts` and `clusters` are report-only aids for consolidate and lint.
- **Health:** `./bin/kb check` runs every checker the hook runs plus the link, adapter, and stale-path checks (exit 1 on a failure); `--full` adds required paths, executable bits, the intake tools, and graph insights (#33 folded `kb-doctor.sh` into it). `./bin/kb-smoke-test.sh` tests the checkers themselves; `./bin/sync-ai-adapters.sh check` holds the always-read contract budget (10,000 characters, D106). CI runs `bin/kb check` on every push, and the smoke suite whenever the forcing layer, the contract, a playbook, or the eval set changes (`.github/workflows/smoke.yml`, D108).

## Schema cadence

Schema releases ship at most once a month unless a checker is red or a hook blocks a legitimate commit. Prose drift is fixed in place without a release. The knowledge-versus-meta commit budget (2026-09-26) was dropped by the human on 2026-10-05: it counted commits, not need, and blocked every tooling task, deletions included, whenever the inbox was empty. The guard against tooling growth is the ladder below plus the human's pick on each tooling task.

Before any new script, checker, hook, playbook step, or loop, stop at the first rung that works: (1) name the real failure it fixes, or skip it; (2) extend an existing `bin/` script, `.agents/tools/` checker, or playbook step; (3) use `git`, `rg`, or POSIX tools as they are; (4) add one line to an existing playbook; (5) only then a new file, shipped with one runnable check in `bin/kb-smoke-test.sh`. This is Search before create applied to tooling.

## Bulk ingest

Mandatory for any batch (folder, archive, migration). The operative spec is `playbooks/wiki-ingest.md` step 2; a living tracker goes under `docs/`.

- External staging only (`~/kb-migrate-staging/wave-YYYYMMDD-N`). Never ingest from `raw/` or a cloud-synced folder.
- <= 15 files per wave. Consolidate and commit autonomously before the next wave. The cap keeps a bad batch revertable in one commit.
- Ingest and consolidate stay separate. State MODE and ICE/retain per file.
- Every inbox capture is re-read at consolidate (search-before-create), not waved through.
- Search-before-create. Writing quality: `.agents/SOUL.md`.
- Large sheets: short `> Stub:` node for shape/purpose, never an inline dump. A bare URL list is absorbed for surrounding teaching text or SKIPPED, never stubbed.

## Data model detail

Knowledge node frontmatter (`concept` | `entity` | `source` | `prompt`):

```yaml
id: 2026-0618-river-systems
title: River Systems
type: concept
author: other
created: 2026-06-18
source: "[[sources/2026-0618-...]]"
tags: [hydrology]
```

`author` is REQUIRED on every `wiki/nodes/*.md` file and omitted on hubs (`map` | `index` | `log`). Enum: `me` (the human's own words, including formatting-only fixes), `me-rewrite` (the human's own retelling/summary of another author's work), `ai` (text produced or rewritten by an AI, including agent-distilled syntheses, AI memory imports, and research passes), `other` (another human author's text kept verbatim or extracted). Mixed nodes take the value of whoever wrote most of the body (excluding the agent-written header block, `> Distilled:`, and `## See also`) and note the exception in the header. Journal maps (`journal: true`) hold `author: me` or `me-rewrite` only (unless tagged `third-party`).

Inbox-only optional fields: `content_hash`, `preserve_structure`, `admission`, `retain_original`, `retain_reason`. Hubs (`map` | `index` | `log`): `id`, `title`, `type`, `created`, `tags`; omit `source` and `author`. A map MAY carry `journal: true`, the only frontmatter field any loop keys on: it marks the map as part of the human's journal, and query and emerge build their journal-first search set from every map that has it. Add it when a journal map is split off; `.agents/tools/check-journal-maps.sh` fails the commit if the flagged set is empty, reaches no nodes, or reaches an `author: ai|other` node without `third-party`. Ledgers go under `docs/`, never `/wiki/`. Never recreate `wiki/meta/`. `sources/` files need no wiki frontmatter.

`status` is OPTIONAL: add it only where a claim is contested, medical, or verified. When present it is an ENUM: **verified** (>=2 independent sources or human-confirmed), **claimed** (one uncontradicted source), **speculative** (inferred or weak; OCR defaults here). LEGACY (F5): 114 nodes carry `status: claimed` from the 2026-08 backfill, written before the field became optional. Leave them alone: stripping the key from 102 `preserve_structure` nodes is a frontmatter edit the verbatim gate blocks, and the value is not wrong, only unnecessary. The same legacy covers the older maps, `wiki/index.md` and `wiki/log.md`, whose `status:` predates the hub field list; strip it on a hub's next real edit, never as a sweep of its own. Do not add `status` to a new node unless the rule above applies. `type: meta` is invalid under `wiki/`. Per-node-type templates and the prompt-node shape: `.agents/SOUL.md` section 4.
