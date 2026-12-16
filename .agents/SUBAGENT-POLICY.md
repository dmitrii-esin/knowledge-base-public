# Subagent Policy

Governs when the main agent delegates work to a background subagent, the user-facing UX, and the rule that keeps writes serialized.

## Delegate to a background subagent when

- A long or multi-URL ingest (several links, a playlist, a batch of articles).
- A large PDF or docx conversion (many pages, heavy tables, OCR).
- A broad grep sweep over a big vault where the scan itself takes a while.
- Any operation that would block the chat for more than a few seconds.

## Answer directly (no subagent) when

- A quick query the main agent can satisfy from a small slice.
- One small node edit.
- A short grep over a known map or handful of files.
- A single-source ingest that converts fast.

Default to direct. Delegate only when the work would otherwise stall the conversation.

## Two-message UX

1. Acknowledge immediately. State what is being delegated and that it runs in the background, for example: "Ingesting those 6 URLs in the background." Do not wait for the work to finish before replying.
2. Return the result when done. Report what the subagent produced (drafts, file paths, conflicts found) and hand control back to the human for the next step.

Between the two messages the chat stays usable. The user is never made to wait on a blocked turn.

## Single-writer rule

- Default: subagents DRAFT and REPORT only.
- Exception, in-place node edits. A subagent MAY edit existing `wiki/` node and map files when ALL hold:
  - the main agent assigns disjoint file scopes; no two subagents share a file;
  - at most 2 subagents run at once (TODO D20);
  - the edit is additive or structural and a checker proves it (`.agents/tools/check-verbatim-edits.py` for verbatim bodies, `bin/check-links.py` for links);
  - the main agent reviews every diff and makes the commit; the human reviews it in git history afterwards.
- Never, even under the exception: write `sources/` or `inbox/`, move an inbox item, append to `log.md` or `index.md`, create a node, stage, or commit.

## Conflict avoidance

- Run at most one ingest or conversion subagent against a given source at a time.
- If two subagents would touch overlapping nodes, the main agent serializes them: collect both drafts, apply consolidation once, then one atomic commit.
