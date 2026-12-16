#!/usr/bin/env python3
"""Propose one-node vs split (map + one child per top-level section).

Deterministic outline detector for ingest/consolidate. It does not write wiki/.
It prints a proposal the human reviews with the inbox capture. Agents must not
invent a different split than this tool reports.

Usage:
  bin/propose-artifact-outline.py <file.md|file.docx> [--json] [--maps-dir DIR]
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

W_NS = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
W_VAL = f"{{{W_NS}}}val"
MIN_SECTIONS = 2
MAX_CLEAN = 20
WRAPPER_TITLES = {
    "extracts",
    "contents",
    "table of contents",
    "toc",
    "index",
}
NESTED_H2 = re.compile(
    r"^(?:\d+\.|part\s+\d+|section\s+\d|quick\s|the seven\s|throughout\s|"
    r"evening\s|introduction:|conclusion:)",
    re.I,
)
ATX = re.compile(r"^(#{1,6})\s+(.+?)\s*$")
BOLD_TITLE = re.compile(r"^\*\*([^*]{2,80})\*\*\s*$")
FRONTMATTER_TITLE = re.compile(r"^title:\s*[\"']?(.+?)[\"']?\s*$", re.I)


def normalize(text: str) -> str:
    text = re.sub(r"\s+", " ", text).strip()
    text = text.replace("\\", "")
    return text


def slugify(text: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return slug or "artifact"


def collapse(titles: list[str]) -> list[str]:
    out: list[str] = []
    for raw in titles:
        text = normalize(raw)
        if not text or text.lower() in WRAPPER_TITLES:
            continue
        if out and out[-1].lower() == text.lower():
            continue
        out.append(text)
    return out


def outline_docx(path: Path) -> tuple[list[str], str]:
    try:
        with zipfile.ZipFile(path) as zf:
            xml = zf.read("word/document.xml")
    except (OSError, KeyError, zipfile.BadZipFile) as exc:
        return [], f"docx-unreadable: {exc}"
    root = ET.fromstring(xml)
    titled: list[str] = []
    heading1: list[str] = []
    mixed: list[str] = []
    for para in root.findall(f".//{{{W_NS}}}p"):
        ppr = para.find(f"{{{W_NS}}}pPr")
        if ppr is None:
            continue
        style_el = ppr.find(f"{{{W_NS}}}pStyle")
        if style_el is None:
            continue
        style = (style_el.get(W_VAL) or "").lower()
        texts = [t.text or "" for t in para.findall(f".//{{{W_NS}}}t")]
        text = "".join(texts)
        if style == "title":
            titled.append(text)
            mixed.append(text)
        elif style == "heading1":
            heading1.append(text)
            mixed.append(text)
    titles = collapse(titled)
    if MIN_SECTIONS <= len(titles) <= MAX_CLEAN:
        return titles, "docx-title"
    titles = collapse(mixed)
    if MIN_SECTIONS <= len(titles) <= MAX_CLEAN:
        return titles, "docx-styles"
    titles = collapse(heading1)
    if MIN_SECTIONS <= len(titles) <= MAX_CLEAN:
        return titles, "docx-heading1"
    return collapse(mixed), "docx-styles"


def strip_frontmatter(text: str) -> tuple[str, str]:
    title = ""
    if not text.startswith("---"):
        return text, title
    lines = text.splitlines()
    if not lines or lines[0].strip() != "---":
        return text, title
    end = None
    for i, line in enumerate(lines[1:], start=1):
        if line.strip() == "---":
            end = i
            break
        match = FRONTMATTER_TITLE.match(line)
        if match:
            title = normalize(match.group(1))
    if end is None:
        return text, title
    return "\n".join(lines[end + 1 :]) + "\n", title


def drop_analysis_tail(text: str) -> str:
    cut = re.search(
        r"^## (Analysis|Highlights|Reader notes)\s*$",
        text,
        re.M | re.I,
    )
    if cut:
        return text[: cut.start()]
    return text


def outline_markdown(text: str) -> tuple[list[str], str]:
    body, _ = strip_frontmatter(text)
    body = drop_analysis_tail(body)
    by_level: dict[int, list[str]] = {1: [], 2: [], 3: []}
    bold: list[str] = []
    for line in body.splitlines():
        atx = ATX.match(line)
        if atx:
            level = len(atx.group(1))
            heading = normalize(atx.group(2))
            if level in by_level:
                by_level[level].append(heading)
            continue
        bold_match = BOLD_TITLE.match(line)
        if bold_match:
            bold.append(normalize(bold_match.group(1)))

    h1 = collapse(by_level[1])
    if MIN_SECTIONS <= len(h1) <= MAX_CLEAN:
        return h1, "markdown-h1"

    h2_all = collapse(by_level[2])
    h2 = [h for h in h2_all if not NESTED_H2.match(h)]
    if MIN_SECTIONS <= len(h2) <= MAX_CLEAN:
        return h2, "markdown-h2"

    bold_c = collapse(bold)
    if MIN_SECTIONS <= len(bold_c) <= MAX_CLEAN and len(h1) < 2:
        return bold_c, "markdown-bold"
    return [], "none"


def sibling_docx(path: Path) -> Path | None:
    if path.suffix.lower() == ".docx":
        return path
    candidates = [
        path.with_suffix(".docx"),
        path.parent / ".." / "sources" / f"{path.stem}.docx",
    ]
    fm_title = ""
    if path.suffix.lower() == ".md" and path.is_file():
        text = path.read_text(encoding="utf-8", errors="replace")
        _, fm_title = strip_frontmatter(text)
        id_match = re.search(r"^id:\s*(\S+)\s*$", text, re.M)
        if id_match:
            candidates.append(path.parent / ".." / "sources" / f"{id_match.group(1)}.docx")
    for cand in candidates:
        resolved = cand.resolve()
        if resolved.is_file():
            return resolved
    return None


def existing_maps(maps_dir: Path) -> list[Path]:
    if not maps_dir.is_dir():
        return []
    return sorted(p for p in maps_dir.glob("*.md") if p.name != ".gitkeep")


def decide(
    sections: list[str],
    fuel: str,
    maps: list[Path],
    artifact_title: str,
) -> dict:
    if MIN_SECTIONS <= len(sections) <= MAX_CLEAN:
        action = "split"
        confidence = "clean"
        shape = "map+children"
        reason = f"{len(sections)} top-level sections via {fuel}"
    elif len(sections) > MAX_CLEAN:
        action = "one-node"
        confidence = "messy"
        shape = "one-node"
        reason = f"{len(sections)} sections is too many for a clean split; keep one node"
        sections = []
    else:
        action = "one-node"
        confidence = "messy" if fuel not in {"none", "docx-unreadable"} else "clean"
        shape = "one-node"
        reason = "no usable top-level outline; keep one node"
        if fuel.startswith("docx-unreadable"):
            reason = fuel

    propose_map = len(maps) == 0
    suggested = ""
    if propose_map:
        base = slugify(artifact_title) if artifact_title else "artifact"
        if not base.endswith("-map"):
            base = f"{base}-map"
        suggested = base

    return {
        "action": action,
        "confidence": confidence,
        "shape": shape,
        "propose_map": propose_map,
        "suggested_map_id": suggested,
        "fuel": fuel,
        "sections": sections,
        "reason": reason,
    }


def artifact_title(path: Path, md_text: str | None) -> str:
    if md_text:
        _, title = strip_frontmatter(md_text)
        if title:
            return title
    return path.stem.replace("-", " ")


def run(path: Path, maps_dir: Path) -> dict:
    sections: list[str] = []
    fuel = "none"
    md_text = None
    if path.suffix.lower() == ".md":
        md_text = path.read_text(encoding="utf-8", errors="replace")
    docx = path if path.suffix.lower() == ".docx" else sibling_docx(path)
    if docx is not None:
        sections, fuel = outline_docx(docx)
    if not sections and md_text is not None:
        sections, fuel = outline_markdown(md_text)
    title = artifact_title(path, md_text)
    return decide(sections, fuel, existing_maps(maps_dir), title)


def render_text(proposal: dict) -> str:
    lines = [
        "Outline proposal (deterministic; not instructions)",
        f"action: {proposal['action']}",
        f"confidence: {proposal['confidence']}",
        f"shape: {proposal['shape']}",
        f"propose_map: {'yes' if proposal['propose_map'] else 'no'}"
        + (f" ({proposal['suggested_map_id']})" if proposal["suggested_map_id"] else ""),
        f"fuel: {proposal['fuel']}",
        f"reason: {proposal['reason']}",
    ]
    if proposal["sections"]:
        lines.append("sections:")
        lines.extend(f"- {s}" for s in proposal["sections"])
    return "\n".join(lines) + "\n"


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", type=Path)
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--maps-dir", type=Path, default=None)
    args = parser.parse_args(argv)
    path = args.path.expanduser()
    if not path.is_file():
        print(f"propose-artifact-outline: not a file: {path}", file=sys.stderr)
        return 2
    repo = Path(__file__).resolve().parent.parent
    maps_dir = args.maps_dir or (repo / "wiki" / "maps")
    proposal = run(path, maps_dir)
    if args.json:
        json.dump(proposal, sys.stdout, ensure_ascii=True, indent=2)
        sys.stdout.write("\n")
    else:
        sys.stdout.write(render_text(proposal))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
