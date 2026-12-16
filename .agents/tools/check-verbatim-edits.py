#!/usr/bin/env python3
"""check-verbatim-edits.py: prove an edit to a verbatim node only added structure.

SOUL.md section 1 lets long preserve_structure bodies gain authored headings and
lets any node gain See also links, but never reworded, reordered, or deleted
body text. Journal-map nodes are the exception: they are living notes, so a body
edit is in scope for the human and this checker SKIPs them (D59). Discovery is
the same as wiki-query: any map whose frontmatter has `journal: true`. Imported
artifacts that are not on a journal map stay locked. So does a journal-map node
tagged `third-party` (D65: another author's article or report is not the human's
living text). The tag is read at the base revision, so adding it passes and a
direct edit that removes it is still checked.

This checker compares files against a git revision (default HEAD)
with `git diff -U0` and allows only:
  - added blank lines
  - added heading lines (## to ######) outside fenced code and frontmatter
  - added lines that contain a [[wikilink]] (See also bullets)
  - a deleted standalone title line re-added as a heading with the same words
    (markup-only promotion, for example **Title** -> ## Title)
  - changed or deleted lines inside a `> Distilled:` block (D79): the block is an
    agent-written summary on top of the verbatim body, not source text, so it
    can be corrected; added block lines still need a [[wikilink]]
  - a whole-line markdown image whose local target resolves nowhere, replaced by
    a line holding exactly its alt text (D80): the picture never reached the
    vault, so only its caption words were ever kept, and they stay
  - a frontmatter scalar that only gained or lost its surrounding quotes, with
    the key and the unquoted value byte-identical (a YAML-syntax repair). Any
    other frontmatter change, including a changed value, still fails.
It also flags em or en dashes in newly authored lines.

A file that does not exist at the base revision is OUT OF SCOPE: there is no
previous body to preserve, so check() returns None and main() prints SKIP. It
must never return a problem string for that case (D48: it did, and the hook
turned it into a block on every newly created preserve_structure node).

`--consolidate` (D75) is the rule for a consolidate commit, which may legitimately
APPEND body text: every added line passes, but a changed or deleted body line
fails unless the same commit adds a `sources/` snapshot that the node cites (the
re-ingest route that restored D67's mindmap). Frontmatter may change, except that
`preserve_structure: true` may not be dropped.

`--deleted` (D75) checks nodes the commit deletes (a rename counts as a delete):
a locked verbatim node may go only if the commit's `wiki/log.md` lines name it.
Supersede, never silently delete.

`--cached` (the pre-commit hook) compares the base revision with the git index
instead of the working tree, so a partly staged commit is judged by what it
commits (D70).

Usage: .agents/tools/check-verbatim-edits.py [--cached] [--consolidate | --deleted] [--base REV] wiki/nodes/a.md [...]
Exit:  0 when every file passes, 1 on any failure, 2 on usage error.
"""
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HEADING = re.compile(r"^#{2,6}\s+\S")
HUNK = re.compile(r"^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@")
PRESERVE_FLAG = re.compile(r"^preserve_structure:\s*true\s*$")
AUTHOR_FLAG = re.compile(r"^author:\s*(me|me-rewrite|ai|other)\s*$")
NON_ME_AUTHOR = re.compile(r"(?m)^author:\s*(ai|other)\s*$")
DASHES = ("–", "—")
JOURNAL_FLAG = re.compile(r"(?m)^journal:\s*true\s*$")
WIKILINK_TARGET = re.compile(r"\[\[([^\]|#]+)")
THIRD_PARTY = re.compile(r"(?m)^tags:.*[\[,\s]third-party\s*[,\]]|^\s*-\s*third-party\s*$")
# One level of brackets inside the alt text, as in "Dynamo [4],".
IMAGE_LINE = re.compile(r'^\s*!\[((?:[^\[\]]|\[[^\[\]]*\])*)\]\(\s*([^)\s]+)(?:\s+"[^"]*")?\s*\)\s*$')


def norm(text):
    t = re.sub(r"^#{1,6}\s+", "", text.strip())
    t = t.strip("*_ ").rstrip(":").strip("*_ ")
    return re.sub(r"\s+", " ", t).casefold()


FM_KV = re.compile(r"^(\s*[A-Za-z_][\w.-]*):\s*(.*?)\s*$")


def fm_kv(text):
    """Return (key, value-with-surrounding-quotes-stripped) for a frontmatter line."""
    match = FM_KV.match(text)
    if not match:
        return None
    key, value = match.group(1).strip(), match.group(2)
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        value = value[1:-1]
    return key, value


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True, check=False)


def frontmatter(text):
    if not text.startswith("---"):
        return ""
    end = text.find("\n---", 3)
    if end < 0:
        return ""
    return text[3:end]


def journal_node_stems():
    """Basenames linked from every map flagged `journal: true` (no hardcoded path)."""
    stems = set()
    maps_dir = ROOT / "wiki" / "maps"
    if not maps_dir.is_dir():
        return stems
    for path in sorted(maps_dir.glob("*.md")):
        text = path.read_text(encoding="utf-8")
        if not JOURNAL_FLAG.search(frontmatter(text)):
            continue
        for match in WIKILINK_TARGET.finditer(text):
            stems.add(Path(match.group(1).strip()).name)
    return stems


def is_third_party(rel, base):
    shown = git("show", f"{base}:{rel}")
    if shown.returncode != 0:
        return False
    fm = frontmatter(shown.stdout)
    return bool(THIRD_PARTY.search(fm) or NON_ME_AUTHOR.search(fm))


def is_journal_node(rel, base="HEAD"):
    return Path(rel).stem in journal_node_stems() and not is_third_party(rel, base)


CACHED = False
CONSOLIDATE = False


def current_text(path):
    """The file as it will be committed (--cached) or as it is on disk."""
    if CACHED:
        return git("show", f":{path}").stdout
    return (ROOT / path).read_text(encoding="utf-8")


def distilled_lines(text):
    """1-based line numbers of every `> Distilled:` block (its blockquote run)."""
    lines, found, inside = text.split("\n"), set(), False
    for i, line in enumerate(lines, start=1):
        if line.startswith("> Distilled:"):
            inside = True
        elif inside and not line.startswith(">"):
            inside = False
        if inside:
            found.add(i)
    return found


def regions(path):
    """Return (frontmatter_lines, fenced_lines) as sets of 1-based line numbers."""
    return regions_of(current_text(path))


def regions_of(text):
    lines = text.split("\n")
    front, fenced = set(), set()
    if lines and lines[0].strip() == "---":
        front.add(1)
        for i in range(1, len(lines)):
            front.add(i + 1)
            if lines[i].strip() == "---":
                break
    in_fence = False
    for i, line in enumerate(lines, start=1):
        if line.lstrip().startswith(("```", "~~~")):
            fenced.add(i)
            in_fence = not in_fence
        elif in_fence:
            fenced.add(i)
    return front, fenced


def added_sources():
    """Stems of sources/ files this change adds (staged, or on disk outside the hook)."""
    if CACHED:
        out = git("diff", "--cached", "--name-only", "--diff-filter=A", "--", "sources/").stdout
    else:
        out = git("diff", "HEAD", "--name-only", "--diff-filter=A", "--", "sources/").stdout
        out += git("ls-files", "--others", "--exclude-standard", "--", "sources/").stdout
    return {Path(p).stem for p in out.splitlines() if p.strip()}


def image_resolves(node, target):
    """True unless target is a local path that names no file (same candidates as
    check-self-containment.sh). A hotlink or absolute path counts as resolving: it is
    not a dead local picture, so it never qualifies for the caption swap."""
    clean = target.split("#")[0].split("?")[0]
    if not clean or re.match(r"^(https?:|file:|/|~/|[A-Za-z]:[\\/])", clean):
        return True
    cands = [os.path.join(os.path.dirname(node), clean), clean]
    if clean.startswith("assets/"):
        cands.append("wiki/" + clean)
    if clean.startswith("media/"):
        cands.append("sources/" + clean)
    for cand in cands:
        rel = os.path.normpath(cand)
        if (ROOT / rel).exists() or git("cat-file", "-e", f":{rel}").returncode == 0:
            return True
    return False


def cites_new_snapshot(path):
    text = current_text(path)
    return any(stem in text for stem in added_sources())


def check_deleted(path, base):
    shown = git("show", f"{base}:{path}")
    if shown.returncode != 0 or not any(
            PRESERVE_FLAG.match(line) for line in frontmatter(shown.stdout).splitlines()):
        return None  # not a verbatim node at the base: out of scope
    log = git("diff", *(["--cached"] if CACHED else []), base, "-U0", "--", "wiki/log.md").stdout
    logged = [line[1:] for line in log.splitlines() if line.startswith("+") and not line.startswith("+++")]
    if any(Path(path).stem in line for line in logged):
        return []
    return [f"verbatim node deleted or renamed without a log line naming {Path(path).stem} "
            "(supersede, never silently delete; or name it in this commit's wiki/log.md line)"]


def check(path, base):
    if git("cat-file", "-e", f"{base}:{path}").returncode != 0:
        return None  # new file: nothing to compare, so nothing to preserve
    out = git("diff", *(["--cached"] if CACHED else []), base, "-U0", "--", path).stdout
    if not out.strip():
        return []
    added, deleted, new_ln, seen_hunk, prev, nonl_deleted = [], [], 0, False, "", None
    old_ln = 0
    for line in out.splitlines():
        match = HUNK.match(line)
        if match:
            old_ln, new_ln, seen_hunk, prev = int(match.group(1)), int(match.group(2)), True, ""
            continue
        if not seen_hunk:
            continue
        if line.startswith("\\"):
            if prev == "-" and deleted:
                nonl_deleted = deleted[-1]
            continue
        if line.startswith("+"):
            added.append((new_ln, line[1:]))
            new_ln += 1
            prev = "+"
        elif line.startswith("-"):
            deleted.append((old_ln, line[1:]))
            old_ln += 1
            prev = "-"
    # A file without a final newline shows its last line as deleted and re-added.
    same_line = set()
    if nonl_deleted is not None:
        for ln, text in added:
            if text == nonl_deleted[1]:
                same_line.add(ln)
                deleted.remove(nonl_deleted)
                break
    added = [(ln, text) for ln, text in added if ln not in same_line]
    # D80: a dead picture turned into its own alt text is not a rewording.
    captions = {}
    for ln, text in added:
        if text.strip():
            captions.setdefault(text.strip(), []).append(ln)
    uncaptioned, kept = set(), []
    for old, text in deleted:
        match = IMAGE_LINE.match(text)
        alt = match.group(1).strip() if match else ""
        if alt and captions.get(alt) and not image_resolves(path, match.group(2)):
            uncaptioned.add(captions[alt].pop())
        else:
            kept.append((old, text))
    deleted = kept
    added = [(ln, text) for ln, text in added if ln not in uncaptioned]
    front, fenced = regions(path)
    pool = {}
    for ln, text in added:
        if HEADING.match(text):
            pool.setdefault(norm(text), []).append(ln)
    requote_pool = {}
    for ln, text in added:
        if ln in front:
            kv = fm_kv(text)
            if kv:
                requote_pool.setdefault(kv, []).append(ln)
    base_front, _ = regions_of(git("show", f"{base}:{path}").stdout)
    problems, promoted, requoted, unexplained = [], set(), set(), []
    for old, text in deleted:
        kv = fm_kv(text)
        if kv and requote_pool.get(kv):
            requoted.add(requote_pool[kv].pop())
            continue
        if old in base_front and AUTHOR_FLAG.match(text):
            continue
        key = norm(text)
        if key and pool.get(key):
            promoted.add(pool[key].pop())
        else:
            unexplained.append((old, text))
    # D79: a correction inside a Distilled block is not a verbatim change.
    if unexplained:
        base_distilled = distilled_lines(git("show", f"{base}:{path}").stdout)
        unexplained = [(old, text) for old, text in unexplained if old not in base_distilled]
    if CONSOLIDATE:
        # Additions pass. A changed or deleted body line needs a cited new snapshot.
        snapshot = cites_new_snapshot(path) if unexplained else False
        for old, text in unexplained:
            if old in base_front and not PRESERVE_FLAG.match(text):
                continue
            if not snapshot:
                problems.append(f"changed or deleted line in a consolidate (add a sources/ snapshot "
                                f"the node cites, or only append): {text[:120]}")
        return problems
    for _, text in unexplained:
        problems.append(f"changed or deleted line: {text[:140]}")
    for ln, text in added:
        where = f"line {ln}"
        if ln in front:
            # D112: adding `preserve_structure: true` only strengthens the lock, never a loss.
            # Task #44: adding or updating `author:` labels provenance without touching verbatim prose.
            if ln not in requoted and not PRESERVE_FLAG.match(text) and not AUTHOR_FLAG.match(text):
                problems.append(f"{where}: frontmatter edited: {text[:100]}")
            continue
        if ln in promoted or HEADING.match(text):
            if ln in fenced:
                problems.append(f"{where}: heading inside a fenced block: {text[:100]}")
            if ln in promoted:
                continue
        elif text.strip() and "[[" not in text:
            problems.append(f"{where}: added line is neither a heading nor a link: {text[:100]}")
        if any(ch in text for ch in DASHES):
            problems.append(f"{where}: em or en dash in authored line: {text[:100]}")
    return problems


def main(argv):
    global CACHED, CONSOLIDATE
    base, deleted_mode = "HEAD", False
    while argv and argv[0].startswith("--"):
        if argv[0] == "--cached":
            CACHED, argv = True, argv[1:]
        elif argv[0] == "--consolidate":
            CONSOLIDATE, argv = True, argv[1:]
        elif argv[0] == "--deleted":
            deleted_mode, argv = True, argv[1:]
        elif argv[0] == "--base" and len(argv) >= 2:
            base, argv = argv[1], argv[2:]
        else:
            print(__doc__)
            return 2
    if not argv:
        print(__doc__)
        return 2
    failed = 0
    for raw in argv:
        path = Path(raw).resolve()
        rel = str(path.relative_to(ROOT)) if path.is_absolute() and ROOT in path.parents else raw
        if is_journal_node(rel, base):
            print(f"SKIP {rel} (journal node; living body, verbatim gate does not apply)")
            continue
        problems = check_deleted(rel, base) if deleted_mode else check(rel, base)
        if problems is None:
            why = "not a verbatim node" if deleted_mode else "no previous body to preserve"
            print(f"SKIP {rel} (new at {base}; {why})" if not deleted_mode else f"SKIP {rel} ({why} at {base})")
            continue
        if problems:
            failed = 1
            print(f"FAIL {rel}")
            for problem in problems[:20]:
                print(f"  {problem}")
            if len(problems) > 20:
                print(f"  ... {len(problems) - 20} more")
        else:
            print(f"PASS {rel}")
    return failed


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
