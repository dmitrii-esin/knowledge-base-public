---
name: pdf
description: Use this skill to work on PDF files themselves - extracting text or tables for analysis, combining or splitting PDFs, rotating pages, adding watermarks, creating PDFs, filling forms, encrypting or decrypting, and extracting images. Ingesting a PDF into the vault is routed by playbooks/wiki-ingest.md step 3, not by this skill.
license: Anthropic skill terms; no local LICENSE.txt in this vault
compatibility: The Python recipes need pypdf and pdfplumber (not in Homebrew python3; run them with uv run --with pypdf --with pdfplumber). The command-line recipes need poppler only
---

# PDF Processing Guide

## Overview

This guide covers common PDF processing operations using Python libraries and command-line tools. Companion files (REFERENCE.md, FORMS.md) were not shipped with this vault installation; use the recipes below and system tools (`pdftotext`, `pdfimages`, `pdftoppm`, `qpdf`, `pdfinfo`) for anything not covered here. For form filling, use pypdf's form-interaction API (`reader.get_form_text_fields()`, `writer.update_page_form_field_values()`).

## When to use
- You need to extract text or tables for analysis, or merge, split, rotate, fill, or protect PDF files.
- For INGEST, the converter is chosen by `playbooks/wiki-ingest.md` step 3 (the one routing table); this skill is for working on the file itself.
- Scanned PDF (no text layer): `pdftoppm -r 300 -png in.pdf page`, then `tesseract page-1.png out -l eng` per page; mark the capture `status: speculative`. Extract text with `pdftotext -layout -nopgbrk` (without `-nopgbrk` every page ends in a form feed that can break a markdown fence).

## When NOT to use
- The document is a .docx or other office format (use `docx` instead).
- The file is an image (use OCR or `wiki-image`).

## CLI & Python Reference

Prefer `poppler` CLI tools when installed; use `uv run --with pypdf --with pdfplumber` for Python operations:

```bash
# Extract text preserving layout without page-break form feeds (mandatory for markdown fences)
pdftotext -layout -nopgbrk input.pdf output.txt

# Extract embedded raster figures (keep only irreducible images per D96)
pdfimages -png input.pdf sources/media/YYYY-MMDD-slug

# OCR a scanned PDF (no text layer -> mark capture status: speculative)
pdftoppm -r 300 -png input.pdf page && tesseract page-1.png out -l eng

# Inspect metadata / page count
pdfinfo input.pdf
```

```python
# Merge, split, rotate, or read form fields via uv run --with pypdf --with pdfplumber python3 -c "..."
from pypdf import PdfReader, PdfWriter
import pdfplumber

reader = PdfReader("document.pdf")
# Form fields: reader.get_form_text_fields()
# Tables: with pdfplumber.open("document.pdf") as pdf: tables = [p.extract_tables() for p in pdf.pages]
```
