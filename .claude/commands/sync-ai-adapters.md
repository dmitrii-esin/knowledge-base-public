---
description: Scan AI instruction/skill surfaces and regenerate thin AGENTS.md adapters for all tools. Autonomous writes.
allowed-tools: Read, Bash, Grep, Glob
---

Execute `playbooks/sync-ai-adapters.md` step by step (or `./bin/sync-ai-adapters.sh` for the deterministic parts).

Default: `scan` then `check`. If `$ARGUMENTS` contains `generate` or `apply`, generate after a dry-run preview, then proceed to commit autonomously.
