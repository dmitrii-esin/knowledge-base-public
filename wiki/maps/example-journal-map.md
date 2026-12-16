---
id: example-journal-map
title: Example journal
type: map
status: claimed
created: 2026-12-15
tags: [map, example, journal]
journal: true
---

# Example journal

**Nav:** [[index]]

```mermaid
graph TD
    Map[Example journal] --> Journal[Example journal node]
    Journal --> Entries[Entries YYYY-MM-DD]
```

A sample journal map. Nodes linked from a map with `journal: true` hold the owner's own words: agents never pad them, never slop-check them, and never add AI-written text to them unless asked.

## How to add a note

- By hand: open the node for that life area, add the note at the end under a `## Entries YYYY-MM-DD` heading, then run `kba "what changed"`.
- Each paragraph is its own line on [[index]] Recently Added. A blank line or `---` ends a paragraph, so keep lines that belong together in one paragraph.

## Notes

- [[2026-1215-example-journal|Example journal]]: placeholder entries that show the format
