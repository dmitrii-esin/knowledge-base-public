#!/usr/bin/env python3
"""Check that wikilinks in the wiki resolve to files in the repository.

A `[[note#Heading]]` link must also name a heading in that note (D66). Anchors are
compared the way Obsidian 1.13.7 does (`resolveSubpath`, read from the app bundle on
2026-09-26): punctuation in ANCHOR_PUNCT becomes a space, runs of spaces collapse,
case is ignored. So `#29. Eval Stack` matches `### 29\\. Eval Stack`, and a colon in
either drops out. Block references (`#^id`) are not checked.

`--staged` (the pre-commit hook) reads wiki files and target existence from the git
index, not the working tree, so a partly staged commit is judged by what it commits
(D70).
"""

from __future__ import annotations

import io
import re
import subprocess
import sys
from pathlib import Path


WIKILINK_RE = re.compile(r"\[\[([^\]\n]+)\]\]")
FENCE_RE = re.compile(r"^[ \t]*(`{3,}|~{3,})")
OPTIONAL_ROOT_TARGETS = ("AGENTS.md", ".agents/")
ANCHOR_PUNCT = re.compile(r"[!\"#$%&()*+,.:;<=>?@^`{|}~/\[\]\\]")
ATX_RE = re.compile(r"^ {0,3}#{1,6}[ \t]+(.*?)[ \t#]*$")
SETEXT_RE = re.compile(r"^ {0,3}(=+|-+)[ \t]*$")


class Files:
    """Read from the working tree, or from the git index when staged (D70)."""

    def __init__(self, repo_root: Path, staged: bool = False) -> None:
        self.root = repo_root
        self.staged = staged
        self.index: set[str] = set()
        self.blobs: dict[str, str] = {}
        if not staged:
            return
        listed = subprocess.run(["git", "ls-files", "-z"], cwd=repo_root,
                                capture_output=True, check=True).stdout
        self.index = {p for p in listed.decode("utf-8").split("\0") if p}
        wanted = sorted(p for p in self.index if p.startswith("wiki/") and p.endswith(".md"))
        batch = subprocess.run(["git", "cat-file", "--batch"], cwd=repo_root, check=True,
                               input="".join(f":{p}\n" for p in wanted).encode("utf-8"),
                               capture_output=True).stdout
        pos = 0
        for rel in wanted:
            header_end = batch.index(b"\n", pos)
            size = int(batch[pos:header_end].split()[2])
            start = header_end + 1
            self.blobs[rel] = batch[start:start + size].decode("utf-8")
            pos = start + size + 1

    def rel(self, path: Path) -> str:
        return path.relative_to(self.root).as_posix()

    def is_file(self, path: Path) -> bool:
        if not self.staged:
            return path.is_file()
        try:
            return self.rel(path) in self.index
        except ValueError:
            return False

    def read(self, path: Path) -> str:
        if not self.staged:
            return path.read_text(encoding="utf-8")
        rel = self.rel(path)
        if rel not in self.blobs:
            self.blobs[rel] = subprocess.run(["git", "show", f":{rel}"], cwd=self.root,
                                             capture_output=True, check=True).stdout.decode("utf-8")
        return self.blobs[rel]

    def wiki_markdown(self, wiki_root: Path) -> list[Path]:
        if not self.staged:
            return sorted(wiki_root.rglob("*.md"))
        return [self.root / p for p in sorted(self.index) if p.startswith("wiki/") and p.endswith(".md")]


FILES: Files | None = None


def iter_unfenced_lines(path: Path):
    """Yield source lines outside Markdown fenced code blocks."""
    fence_char: str | None = None
    fence_length = 0
    text = FILES.read(path) if FILES else path.read_text(encoding="utf-8")

    # StringIO with universal newlines splits exactly as iterating the open file did
    # (form feeds and U+2028 stay inside their line).
    for line_number, line in enumerate(io.StringIO(text, newline=None), start=1):
        fence = FENCE_RE.match(line)
        if fence:
            marker = fence.group(1)
            if fence_char is None:
                fence_char = marker[0]
                fence_length = len(marker)
            elif marker[0] == fence_char and len(marker) >= fence_length:
                fence_char = None
                fence_length = 0
            continue

        if fence_char is None:
            yield line_number, line


def normalize_target(raw_target: str) -> str:
    """Remove alias, heading, surrounding whitespace, and an optional .md suffix."""
    target = raw_target.split("|", 1)[0].split("#", 1)[0].strip()
    target = target.removeprefix("./").lstrip("/")
    return target[:-3] if target.endswith(".md") else target


def anchor_key(text: str) -> str:
    return " ".join(ANCHOR_PUNCT.sub(" ", text).split()).casefold()


_HEADINGS: dict[Path, set[str]] = {}


def heading_keys(path: Path) -> set[str]:
    """Normalized ATX and setext headings outside fenced blocks, cached per file."""
    if path not in _HEADINGS:
        keys, previous = set(), ""
        for _, line in iter_unfenced_lines(path):
            line = line.rstrip("\n")
            atx = ATX_RE.match(line)
            if atx:
                keys.add(anchor_key(atx.group(1)))
            elif SETEXT_RE.match(line) and previous.strip():
                keys.add(anchor_key(previous))
            previous = line
        _HEADINGS[path] = keys
    return _HEADINGS[path]


def anchor_of(raw_target: str) -> str:
    """The heading part of a link, or "" for none and for a block reference."""
    head = raw_target.split("|", 1)[0]
    if "#" not in head:
        return ""
    anchor = head.split("#", 1)[1].strip()
    if anchor.startswith("^"):
        return ""
    # Nested form [[note#H1#H2]]: the last heading is the one Obsidian jumps to.
    return anchor.rsplit("#", 1)[-1].strip()


def resolved_file(repo_root: Path, target: str) -> Path | None:
    for candidate in candidate_paths(repo_root, target):
        if FILES.is_file(candidate):
            return candidate
    return None


def is_optional_target(target: str) -> bool:
    return target == "AGENTS" or target.startswith(".agents/")


def candidate_paths(repo_root: Path, target: str) -> tuple[Path, ...]:
    if target == "index" or target == "wiki/index":
        return (repo_root / "wiki/index.md",)

    if target == "log" or target == "wiki/log":
        return (repo_root / "wiki/log.md",)

    if target.startswith("wiki/"):
        return (repo_root / f"{target}.md",)

    if target.startswith("maps/"):
        return (repo_root / "wiki" / f"{target}.md",)

    if target.startswith("meta/"):
        return (repo_root / "wiki" / f"{target}.md",)

    if target.startswith("sources/"):
        return (repo_root / f"{target}.md",)

    return (
        repo_root / "wiki/nodes" / f"{target}.md",
        repo_root / "wiki/maps" / f"{target}.md",
        repo_root / "wiki/meta" / f"{target}.md",
    )


def target_exists(repo_root: Path, target: str) -> bool:
    if is_optional_target(target):
        relative_target = f"{target}.md" if target == "AGENTS" else target
        optional_path = repo_root / relative_target
        return optional_path.exists() or target.startswith(OPTIONAL_ROOT_TARGETS)

    return any(FILES.is_file(candidate) for candidate in candidate_paths(repo_root, target))


def main() -> int:
    global FILES
    repo_root = Path(__file__).resolve().parent.parent
    wiki_root = repo_root / "wiki"
    log_path = wiki_root / "log.md"
    missing_count = 0
    FILES = Files(repo_root, staged="--staged" in sys.argv[1:])

    for path in FILES.wiki_markdown(wiki_root):
        if path == log_path:
            continue

        for line_number, line in iter_unfenced_lines(path):
            # Strip inline code spans so prose like `[[wikilinks]]` is not treated as a link.
            scrubbed = re.sub(r"`[^`]*`", "", line)
            for match in WIKILINK_RE.finditer(scrubbed):
                # Skip Obsidian image embeds ![[...]] (not navigational wikilinks).
                if match.start() > 0 and scrubbed[match.start() - 1] == "!":
                    continue
                target = normalize_target(match.group(1))
                display_path = path.relative_to(repo_root)
                if target and not target_exists(repo_root, target):
                    print(f"{display_path}:{line_number} -> [[{match.group(1)}]]")
                    missing_count += 1
                    continue
                anchor = anchor_of(match.group(1))
                if not anchor:
                    continue
                linked = path if not target else resolved_file(repo_root, target)
                if linked is None or anchor_key(anchor) in heading_keys(linked):
                    continue
                print(f"{display_path}:{line_number} -> [[{match.group(1)}]] (no such heading)")
                missing_count += 1

    if missing_count:
        print(f"FAIL: {missing_count} broken wikilink(s)")
        return 1

    print("PASS: all wiki links resolve")
    return 0


if __name__ == "__main__":
    sys.exit(main())
