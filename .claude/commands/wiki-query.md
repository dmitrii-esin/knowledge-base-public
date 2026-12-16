---
description: Answer a question from the wiki using ripgrep and link traversal only (query-lite default). No vector or semantic search. Never auto-write; may offer inbox backfill for overview/analysis answers.
allowed-tools: Read, Bash, Glob, Grep
---

Execute `playbooks/wiki-query.md` step by step.

The question is in `$ARGUMENTS`. If empty, ask and stop.

If `$ARGUMENTS` starts with `--challenge`, run the playbook's Challenge mode on the idea text that follows.
