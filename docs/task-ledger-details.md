# Task ledger: details

Detail for the flat ledger in [`TODO.md`](../TODO.md): one section per open task, the open defects with evidence and fix, standing rules, the human answers log, and the session-start steps. Governed by "Ongoing-work tracking" in `AGENTS.md`. Keep it in step with `TODO.md` in the same pass.

This public template starts with no tasks or defects.

## Standing rules

(none yet)

## Open defects

(none yet)

## Human answers log

(none yet)

## Accepted losses and sanctioned skips

(none yet)

## Session start

Permanent steps for any tool (Claude Code, Antigravity, Grok, Cursor) when the human says "check
TODO", "what's next", or "do the next task". Never
copy them into a prompt; edit them here when the procedure changes.

0. CHECK. Stop and report if any line is off.

   | Command | Expect |
   |---|---|
   | `git fetch ; git status -sb` | clean tree; `master` level with `origin/master` |
   | `git log --oneline -5` | the newest commits, for context |
   | `gh run list --branch master --limit 2` | the newest CI runs on `master` are green |
   | `./bin/kb hooks` | "Hooks are active." |
   | `./bin/kb-lock.sh status` | "free" |
   | `./bin/sync-ai-adapters.sh check` | every line PASS |
   | `./bin/kb-smoke-test.sh` | FAIL=0 |
   | `./bin/kb check` | 0 fail (journal notes are exempt: never pad or edit them unasked) |

1. INBOX FIRST. If `inbox/` holds captures, consolidate them before anything else. If the human
   brings material, run that loop from its playbook.
2. PICK. Read `TODO.md` "Waiting on you", then the task table. Take the first task in track A whose
   human step is answered; if track A waits on the human, take the first task in track B. Read only
   "Standing rules" and that task's section in this file; git history keeps closed tasks.
3. WORK. Follow the task's table top to bottom: one commit per step that has a "Done when"; run the
   smoke suite before each tooling commit. Never remove knowledge from `wiki/`.
4. RULES. Never bypass the hook (`AGENTS.md` "The hook is the forcing layer"), never `git add -A`.
   `AGENTS.md` changes only after the human's yes on the diff. Never run `agy` headless near this
   repo. At most 2 helpers at once. Hold `./bin/kb-lock.sh` for any write loop. Log every new failure
   as the next defect in `TODO.md` and this file in the same pass. Push only on the human's yes.
5. END. Update `TODO.md` and this file in the same pass, so the next session needs nothing else.
   Report as a table: done, failed or skipped, and what the human must decide.
