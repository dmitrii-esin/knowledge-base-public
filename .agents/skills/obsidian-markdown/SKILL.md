---
name: obsidian-markdown
description: Create and edit Obsidian Flavored Markdown with wikilinks, embeds, callouts, properties, and other Obsidian-specific syntax. Use when working with .md files in Obsidian, or when the user mentions wikilinks, callouts, frontmatter, tags, embeds, or Obsidian notes.
---

# Obsidian Flavored Markdown Skill

Create and edit valid Obsidian Flavored Markdown. Obsidian extends CommonMark and GFM with wikilinks, embeds, callouts, properties, comments, and other syntax. This skill covers only Obsidian-specific extensions -- standard Markdown (headings, bold, italic, lists, quotes, code blocks, tables) is assumed knowledge.

## Workflow: Creating an Obsidian Note

1. **Add frontmatter** with properties (title, tags, aliases) at the top of the file. See [PROPERTIES.md](references/PROPERTIES.md) for all property types.
2. **Write content** using standard Markdown for structure, plus Obsidian-specific syntax below.
3. **Link related notes** using wikilinks (`[[Note]]`) for internal vault connections, or standard Markdown links for external URLs.
4. **Embed content** from other notes, images, or PDFs using the `![[embed]]` syntax. See [EMBEDS.md](references/EMBEDS.md) for all embed types.
5. **Add callouts** for highlighted information using `> [!type]` syntax. See [CALLOUTS.md](references/CALLOUTS.md) for all callout types.
6. **Verify** the note renders correctly in Obsidian's reading view.

> When choosing between wikilinks and Markdown links: use `[[wikilinks]]` for notes within the vault (Obsidian tracks renames automatically) and `[text](url)` for external URLs only.

## Internal Links (Wikilinks)

```markdown
[[Note Name]]                          Link to note
[[Note Name|Display Text]]             Custom display text
[[Note Name#Heading]]                  Link to heading
[[Note Name#^block-id]]                Link to block
[[#Heading in same note]]              Same-note heading link
```

Vault `/wiki/` edges are wikilink-only. Do not pair a `[[wikilink]]` with a trailing markdown path for GitHub. Use `[text](url)` for external URLs only.

Define a block ID by appending `^block-id` to any paragraph:

```markdown
This paragraph can be linked to. ^my-block-id
```

For lists and quotes, place the block ID on a separate line after the block:

```markdown
> A quote block

^quote-id
```

## Embeds

Prefix any wikilink with `!` to embed its content inline:

```markdown
![[Note Name]]                         Embed full note
![[Note Name#Heading]]                 Embed section
![Descriptive alt text](../assets/2026-0723-example.png)   Preferred vault image embed
```

See [EMBEDS.md](references/EMBEDS.md) for vault asset rules and Obsidian embed syntax.

## Callouts

In `/wiki/`, always write `> Tension:` and `> Supersedes:` as plain blockquotes (checked by `.githooks/pre-commit` and `kb-wiki.py stale`), never as `> [!callout]` blocks. For general Obsidian callouts:

```markdown
> [!note]
> Basic callout.

> [!warning] Custom Title
> Callout with a custom title.

> [!faq]- Collapsed by default
> Foldable callout (- collapsed, + expanded).
```

Common types: `note`, `tip`, `warning`, `info`, `example`, `quote`, `bug`, `danger`, `success`, `failure`, `question`, `abstract`, `todo`.

See [CALLOUTS.md](references/CALLOUTS.md) for the full list with aliases, nesting, and custom CSS callouts.

## Properties (Frontmatter)

```yaml
---
id: 2026-0618-example-note
title: Example Note
type: concept
author: ai
created: 2026-06-18
source: "[[sources/2026-0618-example-note]]"
tags: [process]
---
```

Vault `/wiki/` nodes use `id`, `title`, `type`, `author`, `created`, scalar `source`, `tags`, and optional `status` (`verified|claimed|speculative`). Generic Obsidian properties (`aliases`, `cssclasses`) are documented in [PROPERTIES.md](references/PROPERTIES.md).

## Tags

```markdown
#tag                    Inline tag
#nested/tag             Nested tag with hierarchy
```

Tags can contain letters, numbers (not first character), underscores, hyphens, and forward slashes. Tags can also be defined in frontmatter under the `tags` property.

## Comments

```markdown
This is visible %%but this is hidden%% text.

%%
This entire block is hidden in reading view.
%%
```

## Obsidian-Specific Formatting

```markdown
==Highlighted text==                   Highlight syntax
```

## Math (LaTeX)

```markdown
Inline: $e^{i\pi} + 1 = 0$

Block:
$$
\frac{a}{b} = c
$$
```

## Diagrams (Mermaid)

````markdown
```mermaid
graph TD
    A[Start] --> B{Decision}
    B -->|Yes| C[Do this]
    B -->|No| D[Do that]
```
````

To link Mermaid nodes to Obsidian notes, add `class NodeId internal-link;`, where `NodeId` is the target note's filename slug (e.g. `2026-0618-workflow-clarity[Workflow Clarity]`).

## Footnotes

```markdown
Text with a footnote[^1].

[^1]: Footnote content.

Inline footnote.^[This is inline.]
```

## Complete Example

Generic Obsidian notes above may use `date:` or `status: in-progress`. **Do not copy those into `/wiki/`.** Vault nodes use the AGENTS data model (`id`, `title`, `type`, `author` as `me|me-rewrite|ai|other`, `created`, scalar `source`, `tags`, plus optional `status` as `verified|claimed|speculative` only when contested, medical, or verified).

````markdown
---
id: 2026-0618-workflow-clarity
title: Workflow Clarity
type: concept
author: ai
created: 2026-06-18
source: "[[sources/2026-0618-workflow-clarity]]"
tags: [process]
---

One-sentence definition of the concept.

## Core

The mechanism. Dense and declarative. Link the hub and a sibling: [[maps/domain-map]], [[related-concept]].

![Architecture diagram showing the ingest to consolidate path](../assets/example-architecture.png)
````

## References

- [Obsidian Flavored Markdown](https://help.obsidian.md/obsidian-flavored-markdown)
- [Internal links](https://help.obsidian.md/links)
- [Embed files](https://help.obsidian.md/embeds)
- [Callouts](https://help.obsidian.md/callouts)
- [Properties](https://help.obsidian.md/properties)
