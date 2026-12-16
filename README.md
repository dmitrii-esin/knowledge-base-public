# Time-Antifragile Personal Knowledge Base

A single-user wiki of plain markdown: maintained by AI, gated by git hooks, reviewed by you in git history. You write or paste; the AI converts, files, and links. Everything stays readable in any text editor. Git history undoes any edit.

This public repository is a template: the method, tooling, and agent instructions, with example content only. It holds no personal notes.

**Schema version:** `4.9.0` (see [`VERSION`](VERSION), [`CHANGELOG.md`](CHANGELOG.md); `./bin/kb-version.sh`). This number tracks the **operating contract and tooling**, not individual wiki notes (those are versioned by git history).

## North Star

Three pillars. Every rule below serves them.

| Pillar | Meaning |
|---|---|
| **Single Source of Truth** | All retained knowledge lives here and stays useful offline. External links are provenance only. |
| **Time-Antifragile** | Plain markdown, `[[wikilinks]]`, git. The vault outlives tools, formats, and fashions. |
| **Reliable** | Nothing retained depends on an external artifact to make sense. Every change is one revertable git commit. |

The 7 constraints (`C1` to `C7`) that enforce them: [`AGENTS.md`](AGENTS.md). Cross-session work: [`TODO.md`](TODO.md).

**Jump to:** [How it works](#how-it-works) · [Use cases](#use-cases) · [Commands](#commands) · [Prerequisites](#prerequisites) · [Setup](#setup) · [Structure](#project-structure) · [Docs](#documentation) · [FAQ](#faq)

## How it works

### The one write path: ingest, then consolidate

Everything external enters through this pipe. Since 2026-09-20 the agent runs each pass without stopping for you and with no approval token. Two passes (ingest ends its pass; consolidate is a separate run), the pre-commit hook as the only gate, one commit. You review afterwards in git history and revert what you dislike.

```mermaid
flowchart LR
  src[URL, file, or pasted text] --> ingest[ingest, mode required]
  ingest --> ice[agent prints ICE and retain card, then proceeds]
  ice --> sources[(sources/ frozen original and .md)]
  ice --> inbox[inbox/ capture]
  inbox -.->|ingest ends its pass| cons[consolidate: one action per capture]
  cons --> wiki[(wiki/ nodes, maps, index, log)]
  wiki --> final[finalize: moves captures, stages wiki sources inbox, prints diff]
  final --> hook{{pre-commit hook: blocks bad shape}}
  hook --> commit[(one git commit)]
  commit --> you[you review in git history, revert if needed]
```

| Layer | Path | Rule |
|---|---|---|
| Raw sources | `sources/` | Immutable. Converted `.md`; original only when retain says so. |
| Staging | `inbox/` | ADD-only. Consolidate moves files to `inbox/processed/`. |
| Wiki | `wiki/` | Mutable, agent-writable. Index, log, maps, nodes, assets. |
| Schema | `AGENTS.md`, `.agents/`, `playbooks/` | Governs the AI. Agents may propose edits; contract changes stay yours. |
| Forcing layer | `bin/`, `.githooks/` | Hooks and scripts bind every tool the same way. |

Living notes already in `wiki/` skip ingest: edit the `.md`, then `kba`. Read-only loops (query, eval, emerge) write nothing.

## Use cases

Slash commands run in Claude Code and Cursor (`.cursor/commands/`), generated from the same set so they cannot drift. `./bin/kb <verb>` runs the same loop through any installed AI CLI. In any other tool: `Execute playbooks/wiki-<loop>.md step by step`. Antigravity reads the workspace rule in `.agents/rules/`. No write stops for you: the hook gates every commit and you review in git history.

| I want to | Run | What gates it |
|---|---|---|
| Keep an article as one dense note | `/wiki-ingest --distill <url>` | admission card printed, then ingest ends |
| Keep a handbook or deck as written | `/wiki-ingest --as-is <file>` | admission card printed, then ingest ends |
| Keep messy text (chat log, clip) | `/wiki-ingest --atomize <file>` | admission card printed, then ingest ends |
| File captures into the wiki | `/wiki-consolidate` | pre-commit hook, one commit |
| Find something | `/wiki-query "<question>"` | writes nothing |
| Talk to an AI assistant about a life area | `/wiki-session <area>` | edits the area's `-now.md` file |
| Publish a note you edited by hand | `kba "what changed"` | pre-commit hook |
| Refresh a note's cited URLs | `/wiki-refresh <node>` | inbox only, then refresh ends |
| Research a topic on the web | `/wiki-research "<topic>"` | inbox only, then research ends |
| Surface unnamed patterns | `/wiki-emerge --days 30` | writes nothing |
| Argue against your own idea | `/wiki-query --challenge "<idea>"` | writes nothing |
| Import what an AI knows about you | `/wiki-memory-import --provider claude <export>` | admission card printed, then import ends |
| Check vault health | `./bin/kb check` | writes nothing |
| Find a note fast, ranked | `./bin/kb search <words>` | writes nothing; lexical, no AI |

## Commands

| Command | Example | Notes |
|---|---|---|
| `./bin/kb <verb>` | `./bin/kb query "..."` | Short dispatcher: hands the verb's playbook to `claude`, `grok`, or `cursor-agent`. Never commits itself. |
| ingest | `./bin/kb ingest --as-is ~/kb-migrate-staging/handbook.pdf` | Mode required: `--as-is`, `--distill`, or `--atomize`. The playbook refuses `inbox/` and `raw/` as sources. |
| query | `./bin/kb query "what is an atomic note"` | Grep plus links. Cites paths such as `wiki/nodes/2026-1215-example-atomic-notes.md`. |
| session | `./bin/kb session fitness` | Interactive session for a life area. Agent updates `wiki/nodes/YYYY-MMDD-<area>-now.md` on save. |
| consolidate | `./bin/kb consolidate` or `/wiki-consolidate` | One action per capture: NEW, APPEND, SPLIT, COMBINE, SKIP. |
| edit | `kba "append english vocab"` | Stages `wiki/` only, one `wiki/log.md` line, hooks, push. Load alias: `source bin/kb-shell-aliases.sh`. Dry run: `./bin/wiki-commit-edit.sh -m "x" --dry-run`. |
| refresh | `./bin/kb refresh wiki/nodes/2026-1215-example-atomic-notes.md` | Proposed update lands in `inbox/`. |
| research | `./bin/kb research "spaced repetition"` | Bounded web research (`playbooks/wiki-research.md`), plus `docs/proposals/`. |
| lint / crystallize | `./bin/kb lint` · `./bin/kb crystallize` | Lint reports health. Crystallize drafts daily memory plus one log line. |
| adapters | `./bin/kb adapters` | Runs the adapter playbook; `./bin/sync-ai-adapters.sh check` is the no-AI check. |
| eval / emerge / memory-import | `./bin/kb eval` · `./bin/kb emerge` · `./bin/kb memory-import <export>` | Same as the slash commands. |
| check / hooks | `./bin/kb check` · `./bin/kb hooks` | No AI: the health panel (exit 1 on a failing checker) and the hook status. |
| search | `./bin/kb search cache eviction ttl` | No AI: BM25-ranked lexical search over `wiki/`, with the map each hit sits on and its best line. `bin/kb-wiki.py` also has `related`, `conflicts`, `stale`, `clusters`, and `bench` (`--help`). |

Verbs: ingest, research, refresh, consolidate, query, session, lint, crystallize, eval, emerge, memory-import, adapters, check, hooks, search. Flags: `--provider claude|grok|cursor-agent` (default: the first installed), `--dry-run`, `--deep-learning`. Contract: [`playbooks/kb-launcher.md`](playbooks/kb-launcher.md). The rules (no `inbox/` or `raw/` source, waved batches, consolidate before the next ingest; see `AGENTS.md`) live in the playbooks and the hook, so they hold whichever way a loop starts.

> [!IMPORTANT]
> **The hook is the forcing layer, not a human at a terminal.** Cursor auto-run and Antigravity Agent-Driven are allowed since 2026-09-20. `.githooks/pre-commit` still blocks non-atomic consolidations, bad assets, dead links and verbatim rewrites; bypassing it is a contract violation. `.githooks/post-commit` logs a `--no-verify` commit to `.kb-state/bypass.log`; a `core.hooksPath` override or `git commit-tree` skips both hooks, so agent shells refuse those instead.

## Prerequisites

| Need | Why | Install |
|---|---|---|
| git | Clone, history, the commit gate | already on the machine |
| `./bin/install-hooks.sh` | Activates `pre-commit` plus the `kb-edit` alias | once per clone, every machine |
| defuddle | Web page to markdown | `npm i -g defuddle` |
| markitdown | Office and PDF to markdown | nothing: `./bin/markitdown` runs the tested version through `uvx` ([uv](https://docs.astral.sh/uv/)) |
| yt-dlp | YouTube metadata and transcript | `uv tool install yt-dlp`; node is its JavaScript runtime |
| An AI CLI | Run loops | `claude`, `grok`, or `cursor-agent` |
| Obsidian (optional) | Reader with clickable `[[wikilinks]]` | desktop app; no plugins required |

Optional: pandoc (tracked changes, `.doc`, or when markitdown drops tables), tesseract (OCR), poppler (PDF images and text), ffmpeg (audio).

Versions: [`bin/intake-tools.txt`](bin/intake-tools.txt) lists every intake tool with the version last tested here; `./bin/intake-tools.sh check` compares it with what is installed. A newer version only warns. To upgrade: install it, convert one sample, run `./bin/intake-tools.sh record`, commit. To try a newer markitdown without editing anything: `KB_MARKITDOWN_VERSION=latest ./bin/markitdown file.pdf`.

## Setup

| Step | Command | Result |
|---|---|---|
| 1. Clone | `git clone <repo-url> && cd knowledge-base` | Repo on disk |
| 2. Activate the gate | `./bin/install-hooks.sh` | `pre-commit` plus `git kb-edit`. Skip this and the commit-time gate is gone. |
| 3. Converters | see [Prerequisites](#prerequisites) | Ingest can convert web, office, PDF, YouTube |
| 4. Desktop | Open the repo root as an Obsidian vault (never `wiki/` alone) | Start at [`wiki/index.md`](wiki/index.md) |
| 5. Phone | Read-only token, Termux clone, one-tap sync that resets local changes | [`docs/obsidian-vault-setup.md`](docs/obsidian-vault-setup.md) |

The hook always runs consolidation, asset, conversion, and self-containment checks. Staging `wiki/` also runs `bin/check-links.py` and requires a Mermaid block on every staged map. A change to a non-journal `preserve_structure` node also runs the verbatim-fidelity check: a direct edit may only add headings and links, a consolidate may also append, and deleting one needs a log line naming it (journal-map nodes are living notes). Staging the contract, an adapter, a slash command, or a playbook checks adapter drift and that every playbook a command names exists.

The phone reads a git-synced clone in Obsidian mobile (Termux on Android, Working Copy on iOS). Its sync script resets the clone to `origin/master`, so Obsidian's own config changes and accidental edits never pile up; setup and verification steps are in [`docs/obsidian-vault-setup.md`](docs/obsidian-vault-setup.md#2-phone--mobile-access). GitHub mobile reads files, but `[[wikilinks]]` are not tappable there. Never let a cloud client sync `.git/`.

## Project structure

```text
.agents/              # SOUL, IDENTITY, memory, skills, tools, policies
.claude/              # commands/ (playbook pointers), skills/ (symlinks)
.githooks/            # Tracked pre-commit (activate with bin/install-hooks.sh)
bin/                  # Guards, helpers, launcher: bin/kb
docs/                 # Protocols, proposals, verification
inbox/                # Captures waiting; processed/ after consolidate
playbooks/            # Tool-agnostic step lists for the loops
raw/                  # Local scratch (gitignored, never a capture source)
sources/              # Immutable provenance; images in sources/media/
wiki/                 # index, log, maps/, nodes/, assets/
AGENTS.md             # Operating contract every AI tool reads
CHANGELOG.md
TODO.md               # Flat cross-session ledger (detail: docs/task-ledger-details.md)
VERSION               # Schema and tooling SemVer
```

`CLAUDE.md`, `.cursor/`, `.github/`, and `.agents/rules/` are thin pointers from `bin/sync-ai-adapters.sh`.

## Documentation

| Resource | What it is |
|---|---|
| [`AGENTS.md`](AGENTS.md) | Operating contract every AI tool reads |
| [`wiki/index.md`](wiki/index.md) | Start reading the wiki |
| [`playbooks/`](playbooks/) | Loop specs every tool executes |
| [`TODO.md`](TODO.md) | Flat ledger: tasks, defects, status |
| [`docs/task-ledger-details.md`](docs/task-ledger-details.md) | Phases, defect evidence, standing rules, session-start steps |
| [`docs/obsidian-vault-setup.md`](docs/obsidian-vault-setup.md) | Desktop and phone reader setup |
| [`CHANGELOG.md`](CHANGELOG.md) / [`VERSION`](VERSION) | Schema history |

## FAQ

| Question | Answer |
|---|---|
| How do I save a thought of my own? | Edit a living node on the journal map (for example `wiki/maps/example-journal-map.md`), then run `kba "your message"`. The phone is read-only, so thoughts go in from the desktop. |
| Capture from the browser? | Clip to a folder outside the repo (for example `~/kb-migrate-staging/`), then ingest on desktop. Keep highlights as `## Highlights` or `## Reader notes`. |
| How do sections become a map? | `--as-is` writes one capture plus an outline (`one-node` or `split`) from `bin/propose-artifact-outline.py`. Dry check: `./bin/propose-artifact-outline.py path/to/file.docx`. |
| A local file changed? | Re-ingest: a new dated snapshot lands in `sources/`. Old ones stay. |
| A cited URL changed? | `/wiki-refresh` on the note, then review and consolidate. |
| Where do PDFs and images go? | Knowledge is extracted to `.md`. Source documents go in `sources/`; images in `sources/media/` or `wiki/assets/`. Size ceilings and what stays outside: "Assets" in [`.agents/ARCHITECTURE.md`](.agents/ARCHITECTURE.md). |
| YouTube? | Ingest uses the `youtube` skill (yt-dlp) and stores metadata plus transcript only. Prefer `--distill` or `--atomize`. |
| Where did my note go? | Captures move from `inbox/` to `inbox/processed/` after consolidate. Git keeps the history. |
| Obsidian plugins? | No. Dataview and graph view are optional. |
