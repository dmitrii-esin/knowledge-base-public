# Properties (Frontmatter) Reference

## Vault overlay (this knowledge base)

Generic Obsidian examples below are **not** the vault data model. For `/wiki/` nodes and `.agents/memory/` daily notes, follow root `AGENTS.md` / `.agents/SOUL.md`:

- `status` is an optional ENUM (`verified` | `claimed` | `speculative`, added only when contested, medical, or verified): never a float, never `in-progress`.
- Relations live in the **body** as `[[wikilinks]]` (or `> Supersedes:` blocks). Never put graph edges in YAML (`related:`, etc.).
- Canonical knowledge-node shape: `id`, `title`, `type`, `author` (`me` | `me-rewrite` | `ai` | `other`), `created`, `source` (scalar), `tags`, plus optional `status`. Hubs (`map`/`index`/`log`) omit `source` and `author`. Two optional flags carry real behaviour and must not be dropped when authoring: `journal: true` on a map puts it in the journal set that query and emerge search (`AGENTS.md` data model; a map without it is invisible to those loops), and `preserve_structure: true` on a verbatim node exempts it from the density floor and puts it behind the pre-commit verbatim gate. Absorption and maintenance ledgers live under `docs/`, never in `/wiki/` (see AGENTS.md Data model). Crystallize dailies use `type: log`, `status: verified`.

Use the generic Obsidian examples only when editing non-vault Obsidian notes outside this repo's wiki contract.

---

Properties use YAML frontmatter at the start of a note:

```yaml
---
title: My Note Title
date: 2024-01-15
tags:
  - project
  - important
aliases:
  - My Note
  - Alternative Name
cssclasses:
  - custom-class
status: in-progress
rating: 4.5
completed: false
due: 2024-02-01T14:30:00
---
```

## Property Types

| Type | Example |
|------|---------|
| Text | `title: My Title` |
| Number | `rating: 4.5` |
| Checkbox | `completed: true` |
| Date | `date: 2024-01-15` |
| Date & Time | `due: 2024-01-15T14:30:00` |
| List | `tags: [one, two]` or YAML list |
| Links | `related: "[[Other Note]]"` |

## Default Properties

- `tags` - Note tags (searchable, shown in graph view)
- `aliases` - Alternative names for the note (used in link suggestions)
- `cssclasses` - CSS classes applied to the note in reading/editing view

## Tags

```markdown
#tag
#nested/tag
#tag-with-dashes
#tag_with_underscores
```

Tags can contain: letters (any language), numbers (not first character), underscores `_`, hyphens `-`, forward slashes `/` (for nesting).

In frontmatter:

```yaml
---
tags:
  - tag1
  - nested/tag2
---
```
