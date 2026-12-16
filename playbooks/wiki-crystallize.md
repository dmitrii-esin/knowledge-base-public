# Playbook: wiki-crystallize (tool-agnostic)

Portable version of the end-of-session meta-learning loop. Matching Claude command: `.claude/commands/wiki-crystallize.md`. Read `/AGENTS.md` first.

Crystallize captures lessons about THIS SESSION (how the work and the system went) into two targets only: `.agents/memory/YYYY-MM-DD.md` (today's raw bottom-tier lessons) and `wiki/log.md` (one `crystallize` line recording the pass). External knowledge from `/inbox/` belongs to consolidate, never here. It does NOT write `wiki/nodes/` or `wiki/maps/`. Fold dailies up into `.agents/MEMORY.md` only if the human asks.

SINGLE ACTIVE WRITER: start with `./bin/kb-lock.sh acquire crystallize` and stop if it refuses (another tool or agent is mid-pass); end with `./bin/kb-lock.sh release crystallize`, after a failed pass too.

1. REVIEW THE SESSION. `git --no-pager log --oneline -10` and `git --no-pager diff --stat`. If you cannot summarize the session in 3 bullets, report "nothing to crystallize" and STOP.
2. SCORE AGAINST THE GATE. Keep a lesson only if it passes at least 2 of 3: specific, durable, actionable. Capture STRUCTURAL insights and workflow improvements, not a play-by-play; git already records the edit history. Drop anything below 2.
3. DEDUPE. Grep `.agents/MEMORY.md` and `.agents/memory/` for related lessons. If today's daily exists, APPEND; do not overwrite. Refine rather than near-duplicate.
4. WRITE THE DAILY NOTE. `date +%Y-%m-%d`. New file frontmatter:
   ```yaml
   id: YYYY-MMDD-daily-log
   title: <session title>
   type: log
   status: verified
   created: YYYY-MM-DD
   tags: [meta, lessons]
   ```
   Then `## Session: <one-line>` and `## Lessons captured` with one dense, concrete, declarative line per lesson. Link related nodes with `[[wikilinks]]`. No filler, no banned tokens, no dashes.
5. ANTI-SLOP PRE-GATE over what you drafted: `.agents/tools/anti-slop-check.sh .agents/memory/`. Fix every hit and re-run until clean.
6. LOG. Append ONE line to the end of `wiki/log.md` (without reading the full file into context): `## [YYYY-MM-DD] crystallize | <lessons captured, which memory file touched>`.
7. SHOW DIFF, ONE COMMIT. Stage only the two crystallize targets with `git add .agents/memory/ wiki/log.md`, then run `git --no-pager diff --staged`. Summarize, then commit autonomously: `git commit -m "crystallize: <summary>"`. The pre-commit hook is the gate; never `--no-verify`.

next: nothing pending.
