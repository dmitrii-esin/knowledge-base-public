---
name: docx
description: "Use this skill whenever the user wants to create, read, edit, or manipulate Word documents (.docx files) themselves. Triggers include requests to produce professional documents with formatting like tables of contents, headings, page numbers, or letterheads, inserting or replacing images in documents, performing find-and-replace in Word files, working with tracked changes or comments, or converting content into a polished Word document. Ingesting a .docx into the vault is routed by playbooks/wiki-ingest.md step 3, not by this skill. Do NOT use for PDFs, spreadsheets, Google Docs, or general coding tasks unrelated to document generation."
license: Anthropic skill terms; no local LICENSE.txt in this vault
compatibility: Ingest conversion prefers markitdown (`./bin/markitdown --keep-data-uris`); pandoc is the alternative (tracked changes, .doc→.docx, or when markitdown drops tables/images). Node.js + docx package for creation; LibreOffice optional for .doc conversion and image export
---

# DOCX creation, editing, and analysis

## Overview

A .docx file is a ZIP archive containing XML files.

## When to use
- For INGEST, the converter is chosen by `playbooks/wiki-ingest.md` step 3 (the one routing table); this skill is for working on the file itself.
- You need to read, create, edit, or manipulate Microsoft Word (.docx) files.
- You need to extract formatted text, tables, or track-changes from Word documents.

## When NOT to use
- You are extracting clean plain text from a URL or raw markdown source (use `defuddle` instead).
- The document is a PDF (use `pdf` instead).

## Quick Reference

| Task | Approach |
|------|----------|
| Read/analyze content | `./bin/markitdown --keep-data-uris` (preferred for ingest); `pandoc` as alternative; or unpack for raw XML |
| Edit existing document | Unpack (`unzip`), edit `word/document.xml`, validate with `xmllint --noout`, and repack (`zip -r`) |
| Create new document | Outside the vault (C1 keeps vault notes in `.md`), use `npm install -g docx` (`docx-js`) or `pandoc input.md -o output.docx` |

### Converting .doc to .docx

Legacy `.doc` files must be converted before editing. Use pandoc (LibreOffice is not installed on the human's Mac; the `soffice` lines below apply only where it is):

```bash
# Alternative — pandoc (kept for .doc and tracked-changes workflows)
pandoc document.doc -o document.docx

# Alternative — LibreOffice CLI (if soffice is on PATH)
soffice --headless --convert-to docx document.doc
```

### Reading Content

```bash
# Preferred for ingest — tables + images (then strip data-URIs to sources/media/)
./bin/markitdown --keep-data-uris document.docx -o output.md

# Alternative — pandoc (better image-to-file extract; often worse tables)
pandoc --extract-media=sources/media --track-changes=accept document.docx -o output.md

# Tracked changes as text
pandoc --track-changes=all document.docx -o output.md

# Raw XML access (a .docx is a ZIP archive)
mkdir -p unpacked && unzip -o document.docx -d unpacked/
```

### Converting to Images

```bash
# Convert to PDF first, then to images
soffice --headless --convert-to pdf document.docx   # requires LibreOffice
pdftoppm -jpeg -r 150 document.pdf page
```

### Accepting Tracked Changes

To produce a clean document with all tracked changes accepted:

```bash
# Preferred — pandoc accepts all changes during conversion
pandoc --track-changes=accept input.docx -o output.docx

# Alternative — LibreOffice macro (if soffice is on PATH)
soffice --headless --infilter="Microsoft Word 2007-365" \
  macro:///Standard.Module1.AcceptAllChanges input.docx
```
