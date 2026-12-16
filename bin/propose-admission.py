#!/usr/bin/env python3
"""Propose ingest retain (and a shape hint). Does not judge ICE.

Deterministic peek for wiki-ingest step 1c. Prints kind, size, ceiling,
suggested_retain, and suggested_shape. ICE (admit/refuse) is judged by the agent per step 1c.
Never writes wiki/ or sources/.

Usage:
  bin/propose-admission.py <path-or-url> [--json]
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from urllib.parse import urlparse

DOC_CEILING = 10 * 1024 * 1024
IMG_CEILING = 2 * 1024 * 1024

LOSSY_DOC = {".pdf", ".docx", ".doc", ".pptx", ".ppt", ".xlsx", ".xls", ".csv", ".epub"}
MARKDOWN = {".md", ".txt", ".markdown"}
HTML = {".html", ".htm"}
IMAGE = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg"}
EXTERNAL_BIN = {
    ".mp4",
    ".mov",
    ".mp3",
    ".m4a",
    ".wav",
    ".zip",
    ".tar",
    ".gz",
    ".7z",
    ".exe",
    ".heic",
    ".tiff",
    ".tif",
    ".bmp",
    ".psd",
}
YOUTUBE = re.compile(
    r"(?:youtube\.com/(?:watch|shorts|embed)|youtu\.be/)",
    re.I,
)


def is_url(raw: str) -> bool:
    return raw.startswith("http://") or raw.startswith("https://")


def kind_url(raw: str) -> str:
    if YOUTUBE.search(raw):
        return "youtube"
    return "web"


def kind_file(suffix: str) -> str:
    if suffix in MARKDOWN:
        return "markdown"
    if suffix in HTML:
        return "html"
    if suffix in LOSSY_DOC:
        return "document"
    if suffix in IMAGE:
        return "image"
    if suffix in EXTERNAL_BIN:
        return "binary"
    return "other"


def over_ceiling(kind: str, size: int | None) -> bool:
    if size is None:
        return False
    if kind == "document":
        return size > DOC_CEILING
    if kind == "image":
        return size > IMG_CEILING
    if kind == "binary":
        return True
    return False


def suggest(kind: str, size: int | None) -> tuple[str, str, str]:
    """Return (suggested_retain, suggested_shape, reason)."""
    if kind == "youtube":
        return (
            "md-only",
            "atomize",
            "transcript + info.json; video stays external",
        )
    if kind == "web":
        return (
            "md-only",
            "distill",
            "lossless web extract; html is chrome",
        )
    if kind == "html":
        return (
            "md-only",
            "distill",
            "converted markdown is the knowledge; do not keep html",
        )
    if kind == "markdown":
        return (
            "md-only",
            "ask",
            "already text; original file is the markdown",
        )
    if kind == "binary" or (kind in {"document", "image"} and over_ceiling(kind, size)):
        return (
            "external",
            "ask",
            "over ceiling or non-durable binary; extract markdown or skip",
        )
    if kind == "document":
        return (
            "retain",
            "as-is",
            "lossy office/pdf layout; keep original only if extraction is lossy or as-is",
        )
    if kind == "image":
        return (
            "retain",
            "ask",
            "pixels may be irreducible; drop if text or mermaid can carry it",
        )
    return ("ask", "ask", "unknown kind; the agent picks retain and prints it; the mode is the human's")


def peek(target: str) -> dict:
    size = None
    path_exists = False
    if is_url(target):
        kind = kind_url(target)
        host = urlparse(target).netloc or ""
    else:
        path = Path(target).expanduser()
        path_exists = path.is_file()
        suffix = path.suffix.lower() if path_exists or path.suffix else Path(target).suffix.lower()
        kind = kind_file(suffix)
        if path_exists:
            size = path.stat().st_size
        host = ""
    retain, shape, reason = suggest(kind, size)
    return {
        "target": target,
        "kind": kind,
        "host": host,
        "exists": path_exists if not is_url(target) else True,
        "size_bytes": size,
        "over_ceiling": over_ceiling(kind, size),
        "suggested_retain": retain,
        "suggested_shape": shape,
        "ice": "agent",
        "reason": reason,
    }


def render_text(proposal: dict) -> str:
    size = proposal["size_bytes"]
    size_s = "n/a" if size is None else str(size)
    return "\n".join(
        [
            "Admission/retain proposal (deterministic; ICE is not this tool)",
            f"kind: {proposal['kind']}",
            f"size_bytes: {size_s}",
            f"over_ceiling: {'yes' if proposal['over_ceiling'] else 'no'}",
            f"suggested_shape: {proposal['suggested_shape']}",
            f"suggested_retain: {proposal['suggested_retain']}",
            "ice: AGENT (earn-a-node + half-life; the agent prints admit or refuse, then proceeds)",
            f"reason: {proposal['reason']}",
        ]
    ) + "\n"


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)
    target = args.target.strip()
    if not target:
        print("propose-admission: empty target", file=sys.stderr)
        return 2
    if not is_url(target):
        path = Path(target).expanduser()
        if path.exists() and not path.is_file():
            print(f"propose-admission: not a file: {path}", file=sys.stderr)
            return 2
    proposal = peek(target)
    if args.json:
        json.dump(proposal, sys.stdout, indent=2)
        sys.stdout.write("\n")
    else:
        sys.stdout.write(render_text(proposal))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
