---
name: wiki-image
description: Add image assets (screenshots, photos, diagrams that cannot be Mermaid, charts) to wiki nodes or store provenance images from a source. Use when a node genuinely needs a raster/vector image rather than text or Mermaid. Images are a supplement layer only, never a substitute for [[wikilinks]] or prose, and are governed by the asset policy in AGENTS.md.
---

# Wiki Image Management

## When to use
- You need to embed a raster/vector image (PNG, JPG, WebP, SVG, GIF) that cannot be expressed as text or Mermaid.
- The user provides a screenshot, photo, or exact-render chart that must be preserved.

## When NOT to use
- The visual can be built with Mermaid (use `wiki-diagram`).
- The image exceeds size ceilings (2 MiB for raster) or is a banned format (e.g. data URI, PDF, PSD).

## Decide first: text, Mermaid, or image?

Climb this ladder and stop at the first that carries the knowledge. Prefer the cheapest, most antifragile rung.

| The knowledge is… | Use | Why |
|-------------------|-----|-----|
| A claim, fact, list, table | plain `.md` prose/table | Greppable, linkable, tiny, survives every tool |
| A process, hierarchy, state machine, relationship | **Mermaid** (`.agents/skills/wiki-diagram`) | Text-in-`.md`, diffable, renders in Obsidian + GitHub |
| A screenshot, photo, UI, a chart whose exact rendering matters, a diagram that will not reduce to Mermaid | **image asset** (this skill) | The pixels are irreducible |
| A whole slide deck / paper | extract text to `.md`; keep the original under `sources/` only if the ingest retain card is `retain` | Knowledge as text; original only when extraction is lossy or `--as-is` |

If a raster image is really a diagram, redraw it as Mermaid instead. Text beats pixels.

## Formats, locations, sizes (hard rules)

- **Allowed formats:** `.png` `.jpg`/`.jpeg` `.webp` `.svg` `.gif`. Convert `.heic`/`.tiff`/`.bmp` to `.png`/`.jpg` at ingest (they are blocked): `sips -s format png in.heic --out out.png` (`-s format jpeg` for photos; sips ships with macOS). Prefer **SVG** for anything vector (it is text: tiny, diffable, exempt from the size cap).
- **Locations (only two):** `wiki/assets/` for a curated image embedded in a node; `sources/media/` for a provenance image extracted from or accompanying a source. An image anywhere else fails the hook.
- **Size:** raster <= 2 MiB per file (SVG exempt). Run `bin/optimize-image.sh <path> [max-px]` first (macOS `sips`, zero dependency; optional `oxipng`/`jpegoptim` if installed).
- **Over the ceiling (or non-durable / banned binary):** there is **no third outcome**. Either **ABSORB** the knowledge into greppable `.md` (prose, markdown table, or Mermaid, preferred for anything diagram-able) and keep any external URL as provenance only, **or SKIP** the artifact and record the skip in `/TODO.md`. Never leave knowledge as a link-only pointer to an external image.
- **Plain git blobs only. NEVER git-LFS or git-annex** (a live-server dependency is anti-antifragile and breaks mobile git, C1/C4).

## Guardrails

- An image SUPPLEMENTS the `[[wikilink]]` graph and the prose, never replaces them. Add one only where the node already meets link-density and the density floor on its text alone. **No image-only nodes**: an image never satisfies link-density and never counts toward the density floor.
- **Alt text / caption is mandatory and load-bearing.** Write what the image shows as if the reader cannot see it, so the knowledge stays greppable and survives a reader that does not render images. The alt text passes the same anti-slop gate (banned tokens/punctuation) as prose. `/wiki-lint` flags missing alt (MISSING-ALT); bare wiki-embeds without a caption fail that bar.
- Provenance images derived by OCR/VLM feed nodes marked `status: speculative` (VLMs silently omit content).
- Name files stably: `YYYY-MMDD-slug-description.png`. A renamed asset breaks embeds silently.

## Embed syntax

**Preferred**: portable Markdown with descriptive alt text (survives GitHub, VS Code, Obsidian):

```markdown
![CAP theorem: pick two of consistency, availability, partition-tolerance; the diagram places each database in one of the three pairwise regions](../assets/2026-0723-cap-theorem.png)
```

Obsidian wiki-embed is allowed only when an adjacent caption carries the same descriptive load (lint treats bare `![[...]]` as MISSING-ALT):

```markdown
![[assets/2026-0723-cap-theorem.png]]

*CAP theorem regions: each database sits in one pairwise CA/CP/AP region.*
```

Place the image inside the relevant `## Section` of a node (e.g. a `## Diagram` or `## Evidence` block), never as the node's only content. Keep the surrounding prose carrying the actual claims.

## Workflow (ingest or consolidate)

1. Decide the image is genuinely needed (ladder above). If not, write text or Mermaid.
2. If the file is over ceiling or cannot be stored: absorb knowledge as text/table/Mermaid **or** skip and log in `TODO.md` (never link-only knowledge).
3. Copy the file to `wiki/assets/` (curated) or `sources/media/` (provenance) with a stable dated name.
4. `bin/optimize-image.sh wiki/assets/<file>` to shrink under 2 MiB.
5. Embed with descriptive alt text (preferred form above); write the node's prose so it stands without the image.
6. The pre-commit hook enforces location/type/size; `/wiki-lint` flags a missing alt text, an oversize image, or an orphan asset. Never bypass with `--no-verify`.
