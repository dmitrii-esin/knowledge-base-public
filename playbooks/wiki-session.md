# Playbook: wiki-session (tool-agnostic)

Portable version of the area session loop. Read `/AGENTS.md` first.

Args (the arguments the human passed): the name of the life area (e.g. "fitness", "career").

Run an interactive session acting as an assistant for a specific life area. You will read the area's current state, converse with the human, and update the state when commanded.

## The area node

Each area has one living node, `wiki/nodes/YYYY-MMDD-<area>-now.md`, listed on the life map (discovered via `rg -l '^journal: true$' wiki/maps/*.md`). This node is part of the Universal Assistant "Area sessions" architecture. It serves as the single source of truth for this specific life area's current active state. During an interactive session, the agent will read this file to gain context on what was discussed previously, what the open decisions are, and what active experiments are currently running. When the session concludes and the user commands a save, the agent will update this file directly with the current state, preserving the accumulated context and appending a short summary of the session to the log.

The area node is a journal node: it holds the human's own words and the session outcomes the human saves. Write into it only what the human asks to save; never add explanatory or AI-written text to it on your own, and never pad it to pass a checker (`.agents/SOUL.md` section 1, D109). This protocol lives here, not in the node.

## Steps

SINGLE ACTIVE WRITER: the conversation (steps 1 to 4) holds no lock. At step 5, run `./bin/kb-lock.sh acquire session` and stop the save if it refuses (another tool or agent is mid-pass; tell the human and retry later); after the commit in step 6, run `./bin/kb-lock.sh release session`, after a failed save too.

1. ORIENT. Read `.agents/IDENTITY.md` and the life map (discovered via `rg -l '^journal: true$' wiki/maps/*.md`) to find the exact node for the requested area.
2. LOAD STATE. Read the area's node (e.g., `wiki/nodes/YYYY-MMDD-area-now.md`).
3. ALIGN. Pay strict attention to the "How to help me here" section of the area's node. Adopt the specified persona, rules, and constraints for this session.
4. CONVERSE. Conduct the session interactively with the human. Keep your responses concise and focused on the area's goals. Do not write to the vault yet.
5. SAVE. When the human explicitly commands "save", synthesize the session outcomes.
6. UPDATE. Propose a direct edit to the area node (updating the "Now" section and appending a dated line or short block to the "Log" section). Execute the edit. Stage and commit it using `./bin/wiki-commit-edit.sh` (`git kb-edit` or `kba`) with a commit message like `edit: <area> session log`. That commit rebuilds `wiki/index.md` Recently Added. `git blame` gives each paragraph of the area note its own line. The pre-commit hook rewrites the same block, so a raw `git commit` records the add or the delete too. No ingest or consolidate passes are needed.

next: continue the conversation or conclude the session.
