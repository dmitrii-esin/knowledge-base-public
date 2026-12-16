---
name: defuddle
description: Extract clean markdown content from web pages using Defuddle CLI, removing clutter and navigation to save tokens. Use instead of WebFetch when the user provides a URL to read or analyze, for online documentation, articles, blog posts, or any standard web page. Do NOT use for URLs ending in .md (those are already markdown; use WebFetch directly).
compatibility: Requires the defuddle npm package and network access
---

# Defuddle

Use Defuddle CLI to extract clean readable content from web pages. Prefer over WebFetch for standard web pages: it removes navigation, ads, and clutter, reducing token usage.

## When to use
- The user gives a normal web URL (docs, article, blog) to read or ingest.
- You need clean markdown from HTML without nav/ads clutter.

## When NOT to use
- The URL already ends in `.md` (fetch the markdown directly).
- The source is YouTube, a PDF, or an office file. For INGEST, `playbooks/wiki-ingest.md` step 3 is the one routing table (YouTube: the `youtube` skill; PDF and office: `./bin/markitdown`).
- defuddle returns only a site menu: curl the HTML and strip tags instead (seen on some static sites).

If not installed: `npm install -g defuddle`

## Usage

Always use `--md` for markdown output:

```bash
defuddle parse <url> --md
```

Save to file:

```bash
defuddle parse <url> --md -o content.md
```

Extract specific metadata:

```bash
defuddle parse <url> -p title
defuddle parse <url> -p description
defuddle parse <url> -p domain
```

## Output formats

| Flag | Format |
|------|--------|
| `--md` | Markdown (default choice) |
| `--json` | JSON with both HTML and markdown |
| (none) | HTML |
| `-p <name>` | Specific metadata property |
