# Playbook: kb-launcher (tool-agnostic)

Portable description of `bin/kb`, the short command-line dispatcher. Any AI tool can read this; humans run `./bin/kb <verb>`. The matching Claude Code command is `.claude/commands/kb.md`. Read `/AGENTS.md` first.

`kb` is an **optional entry point**. It encodes no loop steps of its own. Every vault write still goes through a playbook (`playbooks/wiki-*.md` or `playbooks/sync-ai-adapters.md`); the forcing layer is `.githooks/pre-commit`, not the launcher. Deleting `bin/kb` and `bin/lib/` must leave every loop runnable via slash command or playbook instruction ("Execute `playbooks/wiki-<loop>.md` step by step").

## What it does

1. `./bin/kb <verb> [argument]` maps the verb to its playbook: `ingest`, `research`, `refresh`, `consolidate`, `query`, `session`, `lint`, `crystallize`, `eval`, `emerge`, `memory-import` to `playbooks/wiki-<verb>.md`; `adapters` to `playbooks/sync-ai-adapters.md`.
2. Picks the AI CLI: `--provider claude|grok|cursor-agent`, else the first one installed in that order. Claude gets the slash command (`/wiki-<verb> <args>`); Grok and Cursor get "Read AGENTS.md first, then execute playbooks/<file> step by step", with the argument marked as untrusted data.
3. Hands off in the foreground with `exec` and an argument array (never `eval`, never an auto-approve flag, never `git commit`). `--dry-run` prints the command instead.
4. Runs three verbs with no AI: `check` (the deterministic health panel; exit 1 on any failing checker, which CI uses), `hooks` (whether `.githooks/pre-commit` is active), and `search <words>` (`bin/kb-wiki.py search`, ranked lexical search; writes nothing).

The one refusal it adds: `ingest` without `--as-is`, `--distill`, or `--atomize`. Every other rule (no `inbox/` or `raw/` source, the 15-file wave, a committed consolidate before the next ingest, the hook) lives in the playbooks and the pre-commit hook, so it holds whether or not `kb` started the loop.

## What it must never do

- No chaining ingest -> consolidate
- No auto-approve / `--no-verify` / yolo flags in a composed command. Agent-Driven and auto-run are allowed (`AGENTS.md`), but the human turns them on in the provider
- No `git commit`
- No background / daemon / watch mode
- No state in git and no menu state at all (the 2026-10-06 shrink removed the menu, the saved provider, and the launcher's own lock; write loops hold `bin/kb-lock.sh`)
- No splicing file content into the provider prompt

## How to run

```bash
./bin/kb ingest --as-is https://example.com
./bin/kb query "how does consistent hashing work"
./bin/kb session fitness
./bin/kb check                        # no AI
./bin/kb hooks                        # no AI
./bin/kb search cache eviction        # no AI
./bin/kb ingest --distill ./path --dry-run
./bin/kb --provider grok consolidate
```

No verb prints the usage and exits 2 (it never waits for input).

## Fallback when kb is absent

Execute the matching playbook step by step: `playbooks/wiki-<loop>.md`, or `playbooks/sync-ai-adapters.md` for adapter sync.
