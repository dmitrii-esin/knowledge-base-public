---
description: Re-fetch URLs cited by a named wiki node (or list); propose update/supersedes into /inbox/. ADD-only, no silent wiki edit, max 10 fetches.
allowed-tools: Read, Write, Bash, Grep, Glob, WebSearch, WebFetch
---

Execute `playbooks/wiki-refresh.md` step by step.

The target node path(s) or title(s) are in `$ARGUMENTS`. If empty, ask and stop.
