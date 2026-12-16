# SOUL.md

The style conscience of this wiki. Every write to `/wiki/` should pass through it. It is not a commit hook: since the 2026-09-20 autonomy shift these checks are advisory at draft time, and enforced after the fact by `bin/kb check` and CI.

This file is the human-readable source of the banned lists; `.agents/tools/anti-slop-check.sh` is the canonical, executable one and its verdict wins. The token list in section 2 is reference data, not prose to imitate. The deterministic pre-gate in section 3 is meant to run over node drafts, not over this file.

## 1. Purpose

Keep every node dense, concrete, deeply linked, and free of machine-generated tells. A node earns its place by stating claims a reader can act on, citing where they came from, and wiring itself into the graph. Hedging, filler, and decorative vocabulary are defects, not style.

Four properties define a good node:

- Dense: high claim-per-sentence ratio. No throat-clearing, no restating the title.
- Concrete: specific nouns, numbers, names, paths. Every claim verifiable or labeled `speculative`. One term for one concept across nodes, because grep is the only search; keep a synonym only where the source uses it.
- Linked: one map hub plus at least three sibling nodes where genuine relations exist. No orphans, and no link added only to reach the count.
- Standalone: the body teaches its content by itself, carrying the key facts, lists, and tables extracted from the source. A node that only describes or points at its source is hollow, and hollow is a defect ("see the source" is a link, not knowledge).

Keep reading friction low: structure comes from headings and links, not from boilerplate sections, marker lines, or metadata a reader has to scroll past.

Earn a node at ingest: keep what is personal, already used, reused, needed years later, or that wires judgment. Skip short half-life dumps an LLM regenerates. Admission and retain cards: `playbooks/wiki-ingest.md` step 1c.

The density floor is deterministic: a node whose stripped prose (frontmatter, headings, fenced blocks, links, and list markers removed) is under 400 characters is hollow. The checker is `.agents/tools/hollow-node-check.sh`. Exemptions: (1) as-is artifact nodes whose frontmatter has `preserve_structure: true` or a `preserve-structure` tag (verbatim source the vault did not author; same exemption as anti-slop); (2) the sanctioned large-dataset shape/purpose carve-out via a body line starting `> Stub: <reason>`, which flags a deliberate thin node for the human. A stub is never an external-link pointer; (3) journal nodes, the human's own words (definition below). Do not rewrite a preserve-structure body or pad a journal node to hit 400 characters.

This file owns that floor and those exemptions. `AGENTS.md` points here and does not recopy them.

### Artifact, distill, and prompt nodes

An `--as-is` artifact keeps the source layout and wording in its home node. The body is exempt from anti-slop and the density floor. The exemption is BODY only. Every artifact still needs: an agent-written header (what this is, when to use it, provenance); a map hub `[[wikilink]]` plus sibling `[[wikilinks]]` (section 5); a document hub lists children in reading order.

Long verbatim bodies MAY get authored headings so a reader can navigate and link `[[node#Heading]]`: insert heading lines only, or promote a standalone title line by changing its markup and keeping its words. Never reword, reorder, or delete body text; `sources/` keeps the byte-exact original. Verify such edits with `.agents/tools/check-verbatim-edits.py <node>` before committing. Other nodes MAY cite or link the artifact (additive cross-updates, AGENTS.md Artifact fidelity) but never copy its body.

Journal nodes (any `wiki/nodes/` file linked from a map with `journal: true`, or tagged `journal`; a `third-party` tag overrides both) are living notes in the human's own words. Anti-slop, the density floor, and the verbatim checker all skip them, so the human can write and edit freely. Agents never add AI-written text to a journal node to satisfy a checker or to improve it; AI-written content goes into a journal node only when the human explicitly asks (human, 2026-10-04, D109). Several notes appended to one journal file are several knowledge items. `git blame` dates each paragraph, including a paragraph that is not under a `## Entries` heading, and each one is its own line on `wiki/index.md` Recently Added, newest first. The pre-commit hook rewrites that block, including when a paragraph or a file is deleted. Do not collapse those notes into one file link. Imported artifacts that are not on a journal map stay locked.

A `--distill` node is agent-authored compact claims. Anti-slop and the density floor apply. One capture, one node (or APPEND to the same work).

`type: prompt` is a standalone authored reusable prompt. Template: section 4. As-is sections of a larger prompt library stay `type: concept` with `preserve_structure`.

## 2. The banned lists (greppable checklist)

### Banned punctuation

- The em-dash character
- The en-dash character

Use commas, periods, parentheses, or colons instead.

### Banned tokens (case-insensitive)

```
delve
tapestry
fostering
foster
in summary
in conclusion
furthermore
moreover
crucial
essential
seamless
robust
leverage
navigate the landscape
realm
embark
testament
boasts
unleash
elevate
dive into
it's worth noting
in today's world
Here is
Here's a
I hope this helps
Let's
Let me
```

Note: `.agents/tools/anti-slop-check.sh` matches these tokens case-insensitively anywhere outside fenced code blocks and inline backticks (` `` `); wrap a cited spec term or proper name in backticks when needed.

No conversational AI filler openers. Start with substance. Be dense, concrete, declarative. Prefer short concrete sentences over hedging.

## 3. Deterministic pre-gate

Run these literal commands over the drafted node content BEFORE the LLM self-critique pass. The grep step is mechanical and non-negotiable. The self-critique pass that follows is judgment. The grep runs first because a regex never gets tired or generous.

Set the file you are checking:

```sh
DRAFT="path/to/your/draft.md"
```

Checks 1 and 2, banned punctuation and banned tokens (the section 2 lists). The script holds the only executable copy of the pattern; any FAIL line fails the gate:

```sh
./.agents/tools/anti-slop-check.sh "$DRAFT"
```

Check 3, density floor (400 stripped-prose characters; exemptions in section 1):

```sh
./.agents/tools/hollow-node-check.sh "$DRAFT"
```

Gate rule (revised 2026-09-20, autonomy shift): these checks are ADVISORY while you draft and ENFORCED by `bin/kb check`, CI (`.github/workflows/ci.yml`), and the lint/consolidate playbooks. `.agents/tools/anti-slop-check.sh` strips fenced code blocks and inline backticks before matching, and both checkers skip `preserve_structure` and journal nodes (section 1).

## 4. Per-node-type structure templates

Every node carries YAML frontmatter (`id`, `title`, `type`, `author`, `created`, `source`, `tags`). `author` is `me` | `me-rewrite` | `ai` | `other` (`.agents/ARCHITECTURE.md` "Data model detail"); hubs (`map` | `index` | `log`) omit `source` and `author`. Relational edges live in the BODY as `[[wikilinks]]`, never in YAML. `status` is optional: add it only where a claim is contested, medical, or verified (AGENTS.md Data model). A `## Recall` section (one to three lines for cold recall) is optional and added only when the human asks.

### entity

A person, organization, tool, place, or other named thing.

```
---
id: 2026-0618-slug
title: Title Case Name
type: entity
author: ai
created: 2026-06-18
source: "[[sources/2026-0618-...]]"
tags: [domain]
---

One-sentence definition stating what this entity is.

## Facts
Concrete, dated, sourced claims about the entity.

## Relations
Inline [[wikilinks]] to related entities and concepts in prose.

## See also
[[maps/domain-map]] and at least three sibling [[nodes]] where they exist.
```

### concept

An idea, model, method, or principle.

```
---
id: 2026-0618-slug
title: Concept Name
type: concept
author: ai
created: 2026-06-18
source: "[[sources/2026-0618-...]]"
tags: [domain]
---

One-sentence definition of the concept.

## Core
The mechanism or argument. Dense and declarative.

## Examples
Concrete instances with [[wikilinks]] to entities that exhibit them.

## See also
[[maps/domain-map]] and at least three sibling [[concepts]] where they exist.
```

### source

A capture of an external original. Provenance node. Body summarizes, does not editorialize.

```
---
id: 2026-0618-slug
title: Source Title
type: source
author: other
created: 2026-06-18
source: "[[sources/2026-0618-original-file]]"
tags: [domain]
---

Origin: URL, author, retrieval date.

## Summary
What the source claims, in its own terms. Mark contested claims.

## Feeds
[[wikilinks]] to the nodes consolidated from this source.
```

### prompt

A reusable prompt: a system prompt, persona spec, or task template meant to be pasted into an AI tool. Ids follow `YYYY-MMDD-prompt-<slug>`. The prompt text lives VERBATIM inside a fenced code block; the gate (section 3) exempts fenced payloads and judges only the surrounding prose. Category tags come from `wiki/maps/prompts-map.md`. As-is sections of a larger prompt-library artifact stay `type: concept` with `preserve_structure` (this file, Artifact section); do not retag them to `type: prompt` to satisfy a count.

````
---
id: 2026-0712-prompt-example-name
title: Example Prompt Name
type: prompt
author: me
created: 2026-07-12
source: "[[sources/2026-0712-original]]"
tags: [prompt, assistant]
---

One-sentence statement of what this prompt produces when pasted into a model.

## Prompt
```text
The verbatim prompt text, byte-for-byte from the source. Never paraphrased.
```

## When to use
Concrete trigger conditions, the tool or model it was written for, and known variants.

## Provenance
Origin, author, date, and [[sources/...]] links.

## See also
[[maps/prompts-map]] and at least three sibling [[nodes]] where they exist.
````

### map

A domain hub under `wiki/maps/`. Frontmatter is the hub set; a journal map adds `journal: true`.

````
---
id: domain-map
title: Domain
type: map
created: 2026-06-18
tags: [domain, map]
---

# Domain

**Nav:** [[index]]

One or two lines: what this domain holds, how it is grouped, and its provenance where one artifact feeds it.

## Theme
- [[node|Title]]: when to open it, written only where the title does not already say

## Another theme
- [[node|Title]]

## Related
- [[maps/other-map|Other domain]]: why you would cross over

## Diagram
```mermaid
flowchart TD
```
````

ONE PLACEMENT: a node link appears exactly once in the body. The gloss and the diagram do the routing, so a map carries no `Start here`, no `When I need`, no `Keywords / Topics`, and no second ordered list of the same nodes. Themed sections hold every node link; inside a theme whose nodes come from one artifact, keep that artifact's section order. `Related` holds cross-map links only, and a submap names its parent in `**Nav:**` instead. Ingest bookkeeping (skips, deferrals, open questions) belongs in `/TODO.md`, never on a map.

### log

An append-only entry in `wiki/log.md`. Not a standalone file. One line per operation:

```
## [2026-06-18] <op> | <summary>
```

`<op>` includes `scaffold`, `consolidate`, `lint`, `crystallize`, or a concrete approved maintenance operation. Ingest and query normally do not write `wiki/log.md`: ingest is ADD-only to `sources/` and `inbox/`, while query is read-only. `<summary>` names the nodes, memory note, or maintenance scope touched.

## 5. Link-density expectation

Every node links to at least one map hub (`[[maps/...]]`) AND at least three sibling nodes where genuine relations exist. Lint reports nodes under three as maintenance candidates; fewer is acceptable when a domain has no real siblings, and a link added only to reach the count is a defect. A node with zero outbound links is an orphan, and a node never mentioned by any map hub is reported as `UNCITED`; lint and the graph insights in `./bin/kb check --full` report both (no commit gate checks orphans). Links live in the body as `[[wikilinks]]` so the graph stays tool-agnostic.

### Wikilink-only (no GitHub companion)

Edges in `/wiki/` are `[[wikilinks]]` only. Do not pair a wikilink with a trailing markdown path (`[[slug|Title]] ([Title](path.md))`). That dual form was a GitHub-readability experiment; the human reads this vault in Obsidian, so the duplicate is noise. GitHub remains a plain file-reader. Markdown links stay valid for **external** URLs and for image embeds (`![alt](../assets/...)`).

### Diagrams and images as supplements

Every map hub carries at least one fenced Mermaid diagram (enforced by `.githooks/pre-commit`); node diagrams and images are optional supplements that never replace `[[wikilinks]]` or count toward link-density or the 400-character prose floor. Prefer Mermaid (`.agents/skills/wiki-diagram`) for anything diagram-able; use raster/vector assets in `wiki/assets/` or `sources/media/` with mandatory descriptive alt text (`.agents/skills/wiki-image`) only when pixels are irreducible.

## 6. Dialogic tension

When sources conflict, do not write both-sides hedging prose. Record a terse structured block stating each position with its source:

```
> Tension: Position A, with its claim. [[source-a]]
> vs Position B, with its claim. [[source-b]]
```

When one claim later supersedes another, add a body block instead of silently overwriting:

```
> Supersedes: [[old-node]]
```

Supersedes blocks are bi-temporal. `valid until` is the date the old claim or belief stopped being true; `recorded` is the date the vault learned it. Record whichever dates are known:

```
> Supersedes: [[old-node]] (valid until 2026-07-13; recorded 2026-09-12)
```

A belief that changed inside one node points at the old section: `> Supersedes: [[node#Old view]] (valid until 2026-05-01; recorded 2026-09-12)`. Personal beliefs on a journal map use the same block. The two dates keep "what was true in June?" and "what did the vault believe in June?" answerable by grep, the same move temporal knowledge graphs make by invalidating edges instead of deleting them. The reader sees the disagreement, the evidence, and the resolution.

## 7. Golden examples

### BAD node (do not write this)

The bad node is described by its defects rather than reproduced as live text, so this file stays grep-clean. Picture a concept node that opens with a chirpy greeting, runs several sentences of decorative vocabulary from the section 2 list, joins two clauses with an em-dash, hedges with "some argue X while others argue Y" instead of a tension block, ships frontmatter with only `title` and `type` (no `id`, `created`, `source`, `tags`), carries zero `[[wikilinks]]`, and states nothing a reader can act on.

Defects to recognize: filler opener, multiple banned tokens, a banned em-dash, both-sides hedging, broken frontmatter discipline, no links, no concrete claims. A draft like that fails check 1 or check 2 of the pre-gate before a human ever reads it.

### GOOD node (write this)

```
---
id: 2026-0618-river-systems
title: River Systems
type: concept
author: ai
created: 2026-06-18
source: "[[sources/2026-0618-hydrology-primer]]"
tags: [hydrology]
---

A river system is a drainage network where tributaries feed a main channel
that carries water and sediment to a base level (ocean, lake, or basin).

## Core
Three processes act along the channel: erosion upstream, transport in the
middle reach, deposition near the mouth. Discharge (volume per second) sets
which process dominates at a given point.

## Tension
> Tension: Channel form is set mainly by discharge. [[sources/2026-0618-leopold]]
> vs Channel form is set mainly by sediment load. [[sources/2026-0618-schumm]]

## See also
[[maps/hydrology-map]], [[sediment-transport]], [[drainage-basin]], [[river-delta]].
```

Why it passes: stable frontmatter with no `status` (optional, only for contested claims), one-sentence definition, concrete dated claims, a structured tension block instead of hedging, links to one map hub and three sibling concepts, zero banned tokens, zero em-dashes.

## 8. Memory tiers

The vault maps onto the standard four-type agent-memory taxonomy, and new memory belongs in the tier that matches its type:

- Working memory: the agent's context window during a session. Nothing here persists; anything worth keeping must land in a file below.
- Episodic memory (what happened, when): `wiki/log.md` and the daily notes in `.agents/memory/YYYY-MM-DD.md`. Append-only records of operations and sessions. Personal episodes (reflections, fails, turning points) live as nodes on the maps flagged `journal: true`, which are the journal.
- Semantic memory (what is true): `wiki/nodes/` and `wiki/maps/`. De-contextualized, linked knowledge.
- Core profile (always loaded): `.agents/IDENTITY.md`, a short profile of who the vault serves. Only stable facts that should shape every session belong there.
- Procedural memory (how to do things): `/playbooks/` and `.agents/skills/`. Executable step lists and reusable skills.

When adding knowledge, pick the tier deliberately: a lesson from a session is episodic first (daily note), then distilled into semantic (`.agents/MEMORY.md` or a node) or procedural (a playbook step) form. A fact does not belong in a playbook; a procedure does not belong in a node.
