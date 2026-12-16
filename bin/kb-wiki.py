#!/usr/bin/env python3
"""Deterministic wiki helpers for task #42 (search, staleness, conflicts, map structure).

Stdlib only, runs on Python 3.9+, reads the working tree and git, and writes nothing (bench --scale
uses a temporary directory it deletes).
Every subcommand is lexical or graph arithmetic: no embeddings, no vectors, no model
calls (AGENTS.md C5). rg, index.md, maps, and [[wikilinks]] stay the sanctioned
discovery layer; these are ranked or computed views over the same plain text.

  search   QUERY...        BM25 ranked lexical search over wiki/ (title, headings, body)
  related  FILE            nodes that share the most vocabulary with FILE (search before create)
  conflicts FILE           claim lines in those nodes that may contradict FILE (consolidate step 5)
  stale    [--age]         dead repo paths proven by git history, supersede-chain faults;
                           --age adds the content-age report (lint step 2d)
  clusters [--suggest F]   link-graph communities vs the authored maps; map suggestion for F
  bench    [--scale N]     golden-set recall: grep baseline vs BM25; timing at N x the corpus
  recent   [--limit N]     stack of nodes and ## Entries notes, newest first (0 = all);
                           --write updates the worktree, --stage refreshes the git index,
                           --check fails when the block is stale
  tree     [--write]       index, maps, nodes Mermaid tree; --write updates wiki/index.md

Exit codes: 0 clean or report-only, 1 a gated finding (stale), 2 usage error.
"""

from __future__ import annotations

import argparse
import datetime
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path

# KB_WIKI_ROOT points the tool at another checkout (the smoke suite builds a tiny one).
ROOT = Path(os.environ.get("KB_WIKI_ROOT") or Path(__file__).resolve().parent.parent).resolve()
WIKILINK_RE = re.compile(r"(!?)\[\[([^\]\n]+)\]\]")
FENCE_RE = re.compile(r"^[ \t]*(`{3,}|~{3,})")
HEADING_RE = re.compile(r"^ {0,3}#{1,6}[ \t]+(.*?)[ \t#]*$")
WORD_RE = re.compile(r"[^\W_]+", re.UNICODE)
CYRILLIC_RE = re.compile(r"[\u0400-\u04ff]")

STOP = set("""
a an and are as at be been but by can could did do does for from had has have how i if in into is
it its me my no not of on or our so than that the their them then there these they this to too
up was we were what when where which who why will with would you your about after all also any
just more most much only other over own same some such very via vs per get got use used using
и в во не что он на я с со как а то все она так его но да ты к у же вы за бы по только ее мне
было вот от меня еще нет о из ему теперь когда даже ну вдруг ли если уже или ни быть был него
до вас нибудь опять уж вам ведь там потом себя ничего ей может они тут где есть надо ней для мы
тебя их чем была сам чтоб без будто чего раз тоже себе под будет ж тогда кто этот того потому
этого какой совсем ним здесь этом один почти мой тем чтобы нее сейчас были куда зачем всех
никогда можно при наконец два об другой хоть после над больше тот через эти нас про всего них
какая много разве три эту моя впрочем хорошо свою этой перед иногда лучше чуть том нельзя такой
им более всегда конечно всю между это мои мой моих
""".split())

RU_ENDINGS = sorted("""
иями ями ами ией иях ого его ому ему ыми ими ешь ишь ете ите ует ают яют ают ала ила ыла ена
ено ены ая яя ое ее ые ие ый ий ой ом ем ам ям ах ях ию ью ия ья ей ов ев ть ти ся сь ет ут ют
ит ат ят ал ил ыл ла ли ло а я о е ы и у ю ь й
""".split(), key=len, reverse=True)


# ---------------------------------------------------------------- text and tokens

def fold(text: str) -> str:
    """Casefold and drop combining marks (accents; e-umlaut; the breve of the short i)."""
    text = unicodedata.normalize("NFKD", text.casefold())
    return "".join(ch for ch in text if not unicodedata.combining(ch))


_STEMS: dict[str, str] = {}


def stem(word: str) -> str:
    """Light stemmer: English plural and -ing/-ed; Russian ending dropped (wiki-query step 1)."""
    hit = _STEMS.get(word)
    if hit is not None:
        return hit
    out = word
    if CYRILLIC_RE.search(word):
        for end in RU_ENDINGS:
            if out.endswith(end) and len(out) - len(end) >= 3:
                out = out[: -len(end)]
                break
    elif word.isalpha() and len(word) > 3:
        if out.endswith("ies") and len(out) > 4:
            out = out[:-3] + "y"
        elif out.endswith("sses"):
            out = out[:-2]
        elif out.endswith("ing") and len(out) > 5:
            out = out[:-3]
        elif out.endswith("ed") and len(out) > 4:
            out = out[:-2]
        elif out.endswith("es") and len(out) > 4 and out[-3] in "sxz":
            out = out[:-2]
        elif out.endswith("s") and not out.endswith(("ss", "us", "is")):
            out = out[:-1]
    _STEMS[word] = out
    return out


def tokens(text: str, keep_stop: bool = False) -> list[str]:
    out = []
    for w in WORD_RE.findall(fold(text)):
        if not keep_stop and (w in STOP or len(w) < 2):
            continue
        out.append(stem(w))
    return out


def split_frontmatter(text: str) -> tuple[dict[str, str], str, int]:
    """Flat `key: value` frontmatter, the body, and the body's first line number."""
    if not text.startswith("---\n"):
        return {}, text, 1
    end = text.find("\n---", 4)
    if end < 0:
        return {}, text, 1
    meta = {}
    for line in text[4:end].splitlines():
        if ":" in line and not line.startswith((" ", "-", "\t")):
            key, _, value = line.partition(":")
            meta[key.strip()] = value.strip().strip('"').strip("'")
    nl = text.find("\n", end + 4)
    body = text[nl + 1:] if nl >= 0 else ""
    return meta, body, text[: nl + 1].count("\n") + 1


def unfenced(lines: list[str]):
    """Yield (index, line, in_fence) for each line."""
    fence = None
    for i, line in enumerate(lines):
        m = FENCE_RE.match(line)
        if m:
            marker = m.group(1)
            if fence is None:
                fence = marker
            elif marker[0] == fence[0] and len(marker) >= len(fence):
                fence = None
            yield i, line, True
            continue
        yield i, line, fence is not None


# ---------------------------------------------------------------- the wiki as data

class Doc:
    __slots__ = ("rel", "kind", "meta", "title", "body", "body_line", "lines", "links",
                 "tf", "length")

    def __init__(self, rel: str, text: str) -> None:
        self.rel = rel
        self.kind = "map" if rel.startswith("wiki/maps/") else (
            "index" if rel == "wiki/index.md" else "node")
        self.meta, self.body, self.body_line = split_frontmatter(text)
        self.title = self.meta.get("title") or Path(rel).stem
        self.lines = text.splitlines()
        self.links: list[str] = []
        self.tf: Counter | None = None
        self.length = 0

    @property
    def verbatim(self) -> bool:
        return (self.meta.get("preserve_structure", "").lower() == "true"
                or "preserve-structure" in self.meta.get("tags", ""))

    @property
    def name(self) -> str:
        return Path(self.rel).stem

    def index_terms(self) -> None:
        heads = []
        for _, line, fenced in unfenced(self.body.splitlines()):
            m = None if fenced else HEADING_RE.match(line)
            if m:
                heads.append(m.group(1))
        body_terms = tokens(self.body)
        tf = Counter(body_terms)
        for t in tokens(self.title + " " + self.name.replace("-", " ")):
            tf[t] += 3          # BM25F-lite: a title hit counts as three body hits
        for t in tokens(" ".join(heads)):
            tf[t] += 2          # a heading hit counts as two
        self.tf = tf
        self.length = max(len(body_terms), 1)


def resolve(target: str, names: dict[str, str]) -> str | None:
    """Map a wikilink target to a repo path, the way bin/check-links.py does."""
    t = target.split("|", 1)[0].split("#", 1)[0].strip()
    if t.startswith("./"):
        t = t[2:]
    t = t.lstrip("/")
    if t.endswith(".md"):
        t = t[:-3]
    if not t:
        return None
    if t in ("index", "wiki/index"):
        return "wiki/index.md"
    if t in ("log", "wiki/log"):
        return "wiki/log.md"
    if t.startswith("wiki/"):
        return f"{t}.md"
    if t.startswith("maps/"):
        return f"wiki/{t}.md"
    if t.startswith("sources/"):
        return f"{t}.md"
    return names.get(t)


class Wiki:
    def __init__(self, root: Path = ROOT, texts: dict[str, str] | None = None) -> None:
        self.root = root
        self.docs: dict[str, Doc] = {}
        if texts is None:
            texts = {}
            paths = sorted((root / "wiki" / "nodes").glob("*.md")) + \
                sorted((root / "wiki" / "maps").glob("*.md"))
            if (root / "wiki" / "index.md").is_file():
                paths.append(root / "wiki" / "index.md")
            for p in paths:
                rel = p.relative_to(root).as_posix()
                texts[rel] = p.read_text(encoding="utf-8", errors="replace")
        for rel in sorted(texts):
            if not rel.endswith(".md"):
                continue
            if not (rel.startswith("wiki/nodes/") or rel.startswith("wiki/maps/") or rel == "wiki/index.md"):
                continue
            self.docs[rel] = Doc(rel, texts[rel])
        self.names = {}
        for rel in self.docs:
            if rel.startswith("wiki/maps/"):
                self.names.setdefault(Path(rel).stem, rel)
        for rel in self.docs:
            if rel.startswith("wiki/nodes/"):
                self.names[Path(rel).stem] = rel   # nodes win, as in check-links.py
        for d in self.docs.values():
            for _, line, _ in unfenced(d.lines):
                for m in WIKILINK_RE.finditer(re.sub(r"`[^`]*`", "", line)):
                    if m.group(1):
                        continue
                    r = resolve(m.group(2), self.names)
                    if r and r in self.docs and r != d.rel:
                        d.links.append(r)
        self.maps_of: dict[str, list[str]] = defaultdict(list)
        for d in self.docs.values():
            if d.kind == "map":
                for r in dict.fromkeys(d.links):
                    if self.docs[r].kind == "node":
                        self.maps_of[r].append(d.rel)
        self._indexed = False
        self.df: Counter = Counter()
        self.avg = 1.0

    def nodes(self) -> list[Doc]:
        return [d for d in self.docs.values() if d.kind == "node"]

    def build_index(self) -> None:
        if self._indexed:
            return
        for d in self.docs.values():
            d.index_terms()
            self.df.update(d.tf.keys())
        self.avg = sum(d.length for d in self.docs.values()) / max(len(self.docs), 1)
        self._indexed = True

    def bm25(self, query_terms: list[str], k1: float = 1.2, b: float = 0.75,
             exclude: set[str] | None = None) -> list[tuple[float, Doc]]:
        self.build_index()
        n = len(self.docs)
        weights = Counter(query_terms)
        idf = {t: math.log(1 + (n - self.df[t] + 0.5) / (self.df[t] + 0.5)) for t in weights}
        scored = []
        for d in self.docs.values():
            if exclude and d.rel in exclude:
                continue
            s = 0.0
            norm = k1 * (1 - b + b * d.length / self.avg)
            for t, qw in weights.items():
                f = d.tf.get(t)
                if f:
                    s += qw * idf[t] * f * (k1 + 1) / (f + norm)
            if s > 0:
                scored.append((s, d))
        scored.sort(key=lambda x: (-x[0], x[1].rel))
        return scored


def best_line(d: Doc, terms: set[str]) -> tuple[int, str]:
    best, best_n = (0, ""), 0
    start = d.body_line - 1
    for i, line, fenced in unfenced(d.lines[start:]):
        hit = len(terms & set(tokens(line)))
        if hit > best_n:
            best, best_n = (i + start + 1, line.strip()), hit
    return best


def clip(s: str, n: int = 150) -> str:
    s = re.sub(r"\s+", " ", s)
    return s if len(s) <= n else s[: n - 1] + "…"


def short_map(rel: str) -> str:
    return Path(rel).stem.replace("-map", "")


# ---------------------------------------------------------------- search, related, conflicts

def cmd_search(args) -> int:
    wiki = Wiki()
    q = tokens(" ".join(args.query))
    if not q:
        print("kb-wiki search: no searchable words in the query (all stopwords?)", file=sys.stderr)
        return 2
    hits = wiki.bm25(q)[: args.n]
    if args.json:
        print(json.dumps([{"path": d.rel, "score": round(s, 3), "title": d.title,
                           "maps": wiki.maps_of.get(d.rel, [])} for s, d in hits], ensure_ascii=False))
        return 0
    if args.files:
        print("\n".join(d.rel for _, d in hits))
        return 0
    if not hits:
        print("no match; widen the words, try the other language's stem, or rg -i a fragment")
        return 0
    qs = set(q)
    for rank, (s, d) in enumerate(hits, 1):
        maps = ", ".join(short_map(m) for m in wiki.maps_of.get(d.rel, [])) or d.kind
        print(f"{rank:2}. {s:5.1f}  {d.rel}  [{maps}]")
        print(f"      {clip(d.title, 90)}")
        ln, line = best_line(d, qs)
        if line:
            print(f"      :{ln} {clip(line)}")
    return 0


def query_terms_for(path: Path, wiki: Wiki, k: int = 30) -> list[str]:
    """The k most distinctive terms of a file (tf x idf), as a long query."""
    wiki.build_index()
    meta, body, _ = split_frontmatter(path.read_text(encoding="utf-8", errors="replace"))
    tf = Counter(tokens(body))
    n = len(wiki.docs)
    scored = sorted(tf, key=lambda t: (-(1 + math.log(tf[t])) * math.log(1 + n / (1 + wiki.df[t])), t))
    # The title names the work; its words decide "same work?" (APPEND) better than rare body
    # words, which mostly match the long archive nodes. So each title word counts three times.
    title = tokens(meta.get("title", "") + " " + path.stem.split("-", 2)[-1].replace("-", " "))
    return scored[:k] + list(dict.fromkeys(title)) * 3


def rel_of(path: Path) -> str:
    try:
        return path.resolve().relative_to(ROOT).as_posix()
    except ValueError:
        return path.as_posix()


def related(path: Path, wiki: Wiki, n: int) -> list[tuple[float, Doc]]:
    terms = query_terms_for(path, wiki)
    hits = wiki.bm25(terms, exclude={rel_of(path)})
    return [(sc, d) for sc, d in hits if d.kind == "node"][:n]


def cmd_related(args) -> int:
    wiki = Wiki()
    path = Path(args.file)
    if not path.is_file():
        print(f"kb-wiki related: no such file: {path}", file=sys.stderr)
        return 2
    hits = related(path, wiki, args.n)
    if not hits:
        print("no related node: a NEW node is plausible (still grep synonyms, step 2)")
        return 0
    top = hits[0][0]
    for s, d in hits:
        maps = ", ".join(short_map(m) for m in wiki.maps_of.get(d.rel, [])) or "no map"
        print(f"{s / top:4.2f}  {d.rel}  [{maps}]  {clip(d.title, 70)}")
    return 0


NEG_RE = re.compile(r"\b(not|never|no|none|cannot|can't|don't|doesn't|isn't|aren't|won't|without|"
                    r"avoid|stop|не|нет|никогда|нельзя|без)\b", re.I)
NUM_RE = re.compile(r"(?<![\w.])\d+(?:[.,]\d+)?\s*(?:%|ms|s|kb|mb|gb|tb|x|k|m)?(?![\w])", re.I)


META_LINE_RE = re.compile(r"\[\[sources/|provenance|^\W*(mode|source|admission|retain)\b|\[\[[^\]]+\]\]\s*:", re.I)
YEARISH_RE = re.compile(r"^(19|20)\d\d$|^\d{4}$")


def numbers(s: str) -> set[str]:
    return {n.strip() for n in NUM_RE.findall(s.lower()) if not YEARISH_RE.match(n.strip())}


def claim_lines(lines: list[str], start: int = 0):
    for i, line, fenced in unfenced(lines[start:]):
        s = line.strip()
        if fenced or len(s) < 25 or s.startswith(("#", "|---", "---", "```", "![")) or META_LINE_RE.search(s):
            continue
        yield i + start + 1, s


def cmd_conflicts(args) -> int:
    """Candidate contradictions: line pairs that share vocabulary but differ in numbers or polarity."""
    wiki = Wiki()
    path = Path(args.file)
    if not path.is_file():
        print(f"kb-wiki conflicts: no such file: {path}", file=sys.stderr)
        return 2
    text = path.read_text(encoding="utf-8", errors="replace")
    _, _, body_line = split_frontmatter(text)
    mine = []
    for ln, s in claim_lines(text.splitlines(), body_line - 1):
        t = set(tokens(s))
        if len(t) >= 4:
            mine.append((ln, s, t, numbers(s), bool(NEG_RE.search(s))))
    found = []
    for _, d in related(path, wiki, args.n):
        for ln, s in claim_lines(d.lines, d.body_line - 1):
            t = set(tokens(s))
            if len(t) < 4:
                continue
            nums, neg = numbers(s), bool(NEG_RE.search(s))
            for mln, ms, mt, mnums, mneg in mine:
                shared = mt & t
                jac = len(shared) / len(mt | t)
                if len(shared) < 4 or jac < args.min_overlap or ms == s:
                    continue
                why = []
                if mnums and nums and mnums != nums:
                    why.append("numbers differ: " + ",".join(sorted(mnums)) + " vs " + ",".join(sorted(nums)))
                if mneg != neg:
                    why.append("polarity differs")
                if why:
                    found.append((jac, mln, ms, d.rel, ln, s, "; ".join(why)))
    found.sort(key=lambda x: (-x[0], x[3], x[4]))
    seen, shown = set(), 0
    for jac, mln, ms, rel, ln, s, why in found:
        if (mln, rel) in seen:
            continue
        seen.add((mln, rel))
        shown += 1
        print(f"CANDIDATE ({why}; overlap {jac:.2f})")
        print(f"  new  {rel_of(path)}:{mln}  {clip(ms, 130)}")
        print(f"  live {rel}:{ln}  {clip(s, 130)}")
        if shown >= args.limit:
            break
    print(f"kb-wiki conflicts: {shown} candidate(s) from the {args.n} most related nodes. "
          "A candidate is a reading list, not a verdict: decide Supersedes, Tension, or no conflict.")
    return 0


# ---------------------------------------------------------------- staleness

HASH_RE = re.compile(r"(?<![\w/])[0-9a-f]{7,40}(?![\w/])")
PATH_SKIP_RE = re.compile(r"[*<>{}$]|YYYY|MMDD|\.\.\.|XX")


def git(*args: str) -> str:
    return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True,
                          check=True).stdout


class History:
    """Tracked paths now, every path ever tracked, and the newest rename or delete of each."""

    def __init__(self) -> None:
        self._commits: dict[str, bool] = {}
        self.tracked = set(git("ls-files", "-z").split("\0")) - {""}
        self.dirs = {p[: i + 1] for p in self.tracked for i, c in enumerate(p) if c == "/"}
        self.events: dict[str, tuple[str, str, str, str]] = {}   # old -> (kind, new, commit, date)
        self.ever = set(self.tracked)
        commit = date = ""
        out = git("log", "-M", "--name-status", "--format=@%h %as", "--diff-filter=ADR", "HEAD")
        for line in out.splitlines():
            if line.startswith("@"):
                commit, date = line[1:].split(" ", 1)
                continue
            parts = line.split("\t")
            if not parts[0]:
                continue
            kind = parts[0][0]
            if kind == "R" and len(parts) == 3:
                self.ever.update(parts[1:])
                self.events.setdefault(parts[1], ("renamed", parts[2], commit, date))
            elif kind == "D" and len(parts) == 2:
                self.ever.add(parts[1])
                self.events.setdefault(parts[1], ("deleted", "", commit, date))
            elif kind == "A" and len(parts) == 2:
                self.ever.add(parts[1])
        self.ever_dirs = {p[: i + 1] for p in self.ever for i, c in enumerate(p) if c == "/"}
        tops = {p.split("/", 1)[0] for p in self.ever}
        self.top_dirs = sorted(t for t in tops if any(p.startswith(t + "/") for p in self.ever))
        self.top_files = sorted(t for t in tops if t in self.ever and "." in t)

    def is_commit(self, h: str) -> bool:
        if h in self._commits:
            return self._commits[h]
        r = subprocess.run(["git", "cat-file", "-e", f"{h}^{{commit}}"], cwd=ROOT, capture_output=True)
        self._commits[h] = r.returncode == 0
        return self._commits[h]

    def exists(self, p: str) -> bool:
        return p in self.tracked or (p.rstrip("/") + "/") in self.dirs or (ROOT / p).exists()

    def follow(self, p: str) -> tuple[str, str, str, str] | None:
        """The newest event for a path, following a rename chain to where it lives now."""
        ev = self.events.get(p)
        hops = 0
        while ev and ev[0] == "renamed" and not self.exists(ev[1]) and ev[1] in self.events and hops < 20:
            nxt = self.events[ev[1]]
            ev = (nxt[0], nxt[1], nxt[2], nxt[3]) if nxt[0] == "deleted" else ("renamed", nxt[1], nxt[2], nxt[3])
            hops += 1
        return ev


def path_regex(hist: History) -> re.Pattern:
    dirs = "|".join(re.escape(d) for d in hist.top_dirs if d not in (".git",))
    files = "|".join(re.escape(f) for f in hist.top_files)
    alts = [f"(?:{dirs})/[\\w.@+/-]*"] if dirs else []
    if files:
        alts.append(f"(?:{files})(?![\\w.-])")
    return re.compile(r"(?<![\w./~@-])(" + "|".join(alts) + ")")


def stale_paths(wiki: Wiki, hist: History) -> list[dict]:
    rx = path_regex(hist)
    out = []
    for d in wiki.docs.values():
        for i, line, _ in unfenced(d.lines):
            if i < d.body_line - 1:
                continue
            scrub = WIKILINK_RE.sub(" ", line)       # wikilinks are bin/check-links.py's job
            scrub = re.sub(r"https?://\S+", " ", scrub)
            pins = [h for h in HASH_RE.findall(scrub) if hist.is_commit(h)]
            for m in rx.finditer(scrub):
                p = m.group(1).rstrip(".,:;)'\"")
                if PATH_SKIP_RE.search(p) or p.endswith("/") and p.count("/") == 1 and hist.exists(p):
                    continue
                if hist.exists(p) or hist.exists(p.rstrip("/")):
                    continue
                ev = hist.follow(p) or hist.follow(p.rstrip("/"))
                was_dir = (p.rstrip("/") + "/") in hist.ever_dirs
                if ev:
                    kind, new, commit, date = ev
                elif was_dir:
                    kind, new, commit, date = "deleted", "", "", ""
                else:
                    kind, new, commit, date = "unknown", "", "", ""
                if kind == "renamed" and not hist.exists(new):
                    kind = "deleted"
                if pins and kind != "unknown":
                    kind = "pinned"     # history on purpose: the line names the commit to recover it
                gated = kind not in ("unknown", "pinned") and d.kind != "node" or (
                    kind not in ("unknown", "pinned") and not d.verbatim and not is_journal_node(wiki, d))
                out.append({"file": d.rel, "line": i + 1, "path": p, "kind": kind, "to": new,
                            "commit": commit, "date": date, "gated": gated})
    return out


_JOURNAL: set[str] | None = None


def is_journal_node(wiki: Wiki, d: Doc) -> bool:
    global _JOURNAL
    if _JOURNAL is None:
        _JOURNAL = set()
        for m in wiki.docs.values():
            if m.kind == "map" and m.meta.get("journal", "").lower() == "true":
                _JOURNAL.update(m.links)
    return d.rel in _JOURNAL


SUPERSEDES_RE = re.compile(r"^>\s*\**Supersedes:?\**:?\s*(.*)$", re.I)
VALID_RE = re.compile(r"valid until\s+(\S+)", re.I)


def supersede_faults(wiki: Wiki) -> tuple[list[dict], dict[str, list[str]]]:
    edges: dict[str, list[str]] = defaultdict(list)        # newer -> older
    faults = []
    for d in wiki.docs.values():
        for i, line, fenced in unfenced(d.lines):
            m = None if fenced else SUPERSEDES_RE.match(line.strip())
            if not m:
                continue
            for lm in WIKILINK_RE.finditer(m.group(1)):
                r = resolve(lm.group(2), wiki.names)
                if r == d.rel:
                    faults.append({"file": d.rel, "line": i + 1, "code": "SELF",
                                   "msg": "a node supersedes itself"})
                elif r and m.group(1).lstrip().startswith("[[") and lm.start() == len(m.group(1)) - len(m.group(1).lstrip()):
                    # `> Supersedes: [[old]] ...` retires the whole node; `> Supersedes: a claim in
                    # [[old]]` retires one reading of it, and the node itself stays current.
                    edges[d.rel].append(r)
            v = VALID_RE.search(m.group(1))
            if v and not re.fullmatch(r"\d{4}-\d{2}-\d{2}[;,)]?", v.group(1)):
                faults.append({"file": d.rel, "line": i + 1, "code": "DATE",
                               "msg": f"'valid until {v.group(1)}' is not YYYY-MM-DD"})
    # cycles: A supersedes B ... supersedes A
    state: dict[str, int] = {}

    def visit(n: str, stack: list[str]) -> None:
        state[n] = 1
        for m in edges.get(n, []):
            if state.get(m) == 1:
                cyc = stack[stack.index(m):] + [m] if m in stack else [n, m]
                faults.append({"file": n, "line": 0, "code": "CYCLE",
                               "msg": "supersede cycle: " + " -> ".join(cyc)})
            elif m not in state:
                visit(m, stack + [m])
        state[n] = 2

    for n in sorted(edges):
        if n not in state:
            visit(n, [n])
    return faults, edges


def superseded_citations(wiki: Wiki, edges: dict[str, list[str]]) -> list[dict]:
    older_to_newer = defaultdict(list)
    for newer, olds in edges.items():
        for o in olds:
            older_to_newer[o].append(newer)
    out = []
    for d in wiki.docs.values():
        for target in sorted(set(d.links)):
            newers = older_to_newer.get(target)
            if not newers or d.rel in newers or target == d.rel:
                continue
            if any(n in d.links for n in newers):
                continue          # it already cites the replacement too
            out.append({"file": d.rel, "old": target, "new": newers})
    return out


FM_LINE_RE = re.compile(r"^[+-](id|title|type|created|source|tags|status|preserve_structure|journal|aliases)\s*:")


def norm_change(line: str) -> str:
    line = WIKILINK_RE.sub(lambda m: m.group(2).split("|")[-1], line[1:])
    return re.sub(r"[\W_]+", "", fold(line))


def content_age(wiki: Wiki, min_chars: int = 80) -> dict[str, str]:
    """Date of the newest commit that changed a node's prose, ignoring frontmatter, link
    rewrites, whitespace, and punctuation (sweeps refresh plain mtimes; this does not)."""
    out = git("log", "--no-renames", "-p", "--unified=0", "--no-color", "--format=@%as",
              "HEAD", "--", "wiki/nodes")
    last: dict[str, str] = {}
    date, cur = "", None
    plus: list[str] = []
    minus: list[str] = []

    def flush() -> None:
        if cur and cur not in last:
            a, r = Counter(plus), Counter(minus)
            changed = sum(len(x) * c for x, c in (a - r).items()) + sum(len(x) * c for x, c in (r - a).items())
            if changed >= min_chars:
                last[cur] = date

    for line in out.splitlines():
        if line.startswith("@") and not line.startswith("@@"):
            flush()
            cur, plus, minus = None, [], []
            date = line[1:]
        elif line.startswith("diff --git"):
            flush()
            cur, plus, minus = None, [], []
            m = re.search(r" b/(wiki/nodes/\S+\.md)$", line)
            cur = m.group(1) if m else None
        elif line.startswith(("+++", "---")):
            continue
        elif cur and line[:1] in "+-" and not FM_LINE_RE.match(line):
            n = norm_change(line)
            if n:
                (plus if line[0] == "+" else minus).append(n)
    flush()
    return last


def source_drift(wiki: Wiki, hist: History) -> list[dict]:
    """A node whose source: snapshot has a newer dated snapshot of the same slug in sources/."""
    by_slug = defaultdict(list)
    for p in hist.tracked:
        m = re.match(r"sources/(\d{4}-\d{4})-(.+)\.md$", p)
        if m:
            by_slug[m.group(2)].append(p)
    out = []
    for d in wiki.nodes():
        src = d.meta.get("source", "")
        m = re.search(r"sources/(\d{4}-\d{4})-([^\]|#]+?)(?:\.md)?(?:[\]|#]|$)", src)
        if not m:
            continue
        newer = sorted(p for p in by_slug.get(m.group(2), []) if p > f"sources/{m.group(1)}-{m.group(2)}.md")
        cited = "\n".join(d.lines)
        newer = [p for p in newer if p[:-3] not in cited]
        if newer:
            out.append({"file": d.rel, "source": f"sources/{m.group(1)}-{m.group(2)}.md", "newer": newer})
    return out


def cmd_stale(args) -> int:
    wiki = Wiki()
    try:
        hist = History()
    except (subprocess.CalledProcessError, FileNotFoundError):
        print("kb-wiki stale: needs git and a clone of this repo (history proves a path dead); skipped",
              file=sys.stderr)
        return 2
    if git("rev-parse", "--is-shallow-repository").strip() == "true":
        print("kb-wiki stale: WARNING shallow clone: renames and deletions older than the fetched "
              "history are not seen (git fetch --unshallow for a full check)", file=sys.stderr)
    fails = 0
    paths = stale_paths(wiki, hist)
    shown = [p for p in paths if p["kind"] not in ("unknown", "pinned") or args.verbose]
    for p in shown:
        tag = "STALE-PATH" if p["gated"] else {"unknown": "UNTRACKED-PATH", "pinned": "PINNED-PATH"}.get(
            p["kind"], "NOTE-PATH")
        fails += p["gated"]
        detail = {"renamed": f"renamed to {p['to']} in {p['commit']} ({p['date']})",
                  "deleted": f"deleted in {p['commit']} ({p['date']})" if p["commit"] else "folder removed",
                  "unknown": "never tracked here (another project's path?)",
                  "pinned": "gone, but the line pins the commit that holds it"}[p["kind"]]
        print(f"{tag}: {p['file']}:{p['line']} `{p['path']}` {detail}")
    faults, edges = supersede_faults(wiki)
    for f in faults:
        fails += 1
        print(f"SUPERSEDE-{f['code']}: {f['file']}{':' + str(f['line']) if f['line'] else ''} {f['msg']}")
    for c in superseded_citations(wiki, edges):
        print(f"CITES-SUPERSEDED: {c['file']} links [[{Path(c['old']).stem}]], superseded by "
              + ", ".join(f"[[{Path(n).stem}]]" for n in c["new"]) + " (report only)")
    for s in source_drift(wiki, hist):
        print(f"SOURCE-DRIFT: {s['file']} cites {s['source']}; newer snapshot "
              + ", ".join(s["newer"]) + " is not cited (re-consolidate or note why; report only)")
    if args.age:
        months = args.months
        cutoff = time.strftime("%Y-%m-%d", time.localtime(time.time() - months * 30.44 * 86400))
        ages = content_age(wiki)
        rows = []
        for d in wiki.nodes():
            if d.meta.get("status") == "verified":
                continue
            when = ages.get(d.rel) or d.meta.get("created", "")
            if when and when < cutoff:
                rows.append((when, d.rel))
        for when, rel in sorted(rows):
            print(f"STALE-CONTENT: {rel} (prose last changed {when}; review, supersede, or leave)")
        print(f"kb-wiki stale --age: {len(rows)} node(s) with no prose change since {cutoff} "
              f"({months} months; frontmatter, link, and whitespace edits do not count)")
    print(f"kb-wiki stale: {fails} gated finding(s)")
    return 1 if fails else 0


# ---------------------------------------------------------------- clusters

def louvain(adj: dict[str, dict[str, float]]) -> list[dict[str, str]]:
    """Deterministic Louvain (sorted visiting order). Returns one node->community map per level."""
    levels = []
    graph = {n: dict(nb) for n, nb in adj.items()}
    member = {n: n for n in graph}
    while True:
        m2 = sum(sum(nb.values()) for nb in graph.values())
        if m2 == 0:
            break
        comm = {n: n for n in graph}
        deg = {n: sum(nb.values()) for n, nb in graph.items()}
        tot = dict(deg)
        moved = True
        rounds = 0
        while moved and rounds < 50:
            moved, rounds = False, rounds + 1
            for n in sorted(graph):
                c0 = comm[n]
                links = defaultdict(float)
                for nb, w in graph[n].items():
                    if nb != n:
                        links[comm[nb]] += w
                tot[c0] -= deg[n]
                best, gain = c0, links.get(c0, 0.0) - tot[c0] * deg[n] / m2
                for c in sorted(links):
                    g = links[c] - tot[c] * deg[n] / m2
                    if g > gain + 1e-12:
                        best, gain = c, g
                tot[best] += deg[n]
                if best != c0:
                    comm[n], moved = best, True
        if all(comm[n] == n for n in graph) or len(set(comm.values())) == len(graph):
            break
        member = {orig: comm[c] for orig, c in member.items()}
        levels.append(dict(member))
        new = {c: defaultdict(float) for c in set(comm.values())}   # keep isolated communities
        for n, nb in graph.items():
            for m, w in nb.items():
                new[comm[n]][comm[m]] += w
        graph = {c: dict(nb) for c, nb in new.items()}
    return levels


def node_graph(wiki: Wiki) -> dict[str, dict[str, float]]:
    adj: dict[str, dict[str, float]] = {d.rel: {} for d in wiki.nodes()}
    for d in wiki.nodes():
        for t in set(d.links):
            if t in adj and t != d.rel:
                adj[d.rel][t] = adj[d.rel].get(t, 0) + 1
                adj[t][d.rel] = adj[t].get(d.rel, 0) + 1
    return adj


def nmi(a: dict[str, str], b: dict[str, str]) -> float:
    keys = sorted(set(a) & set(b))
    n = len(keys)
    if not n:
        return 0.0
    ca, cb, cab = Counter(a[k] for k in keys), Counter(b[k] for k in keys), Counter((a[k], b[k]) for k in keys)
    h = lambda c: -sum(v / n * math.log(v / n) for v in c.values())
    mi = sum(v / n * math.log((v / n) / (ca[x] / n * cb[y] / n)) for (x, y), v in cab.items())
    ha, hb = h(ca), h(cb)
    return mi / math.sqrt(ha * hb) if ha and hb else 0.0


def suggest_maps(wiki: Wiki, neighbours: dict[str, float]) -> list[tuple[float, str]]:
    score = Counter()
    for nb, w in neighbours.items():
        maps = wiki.maps_of.get(nb, [])
        for m in maps:
            score[m] += w / len(maps)
    total = sum(score.values()) or 1
    return sorted(((v / total, m) for m, v in score.items()), key=lambda x: (-x[0], x[1]))


def cmd_clusters(args) -> int:
    wiki = Wiki()
    if args.suggest:
        path = Path(args.suggest)
        if not path.is_file():
            print(f"kb-wiki clusters: no such file: {path}", file=sys.stderr)
            return 2
        rel = rel_of(path)
        nb: dict[str, float] = Counter()
        doc = wiki.docs.get(rel) or Doc(rel, path.read_text(encoding="utf-8", errors="replace"))
        if rel not in wiki.docs:
            for _, line, _ in unfenced(doc.lines):
                for m in WIKILINK_RE.finditer(line):
                    r = resolve(m.group(2), wiki.names)
                    if r in wiki.docs and wiki.docs[r].kind == "node":
                        nb[r] += 1.0
        else:
            for t in doc.links:
                if wiki.docs[t].kind == "node":
                    nb[t] += 1.0
            for d in wiki.nodes():
                if rel in d.links:
                    nb[d.rel] += 1.0
        how = "links"
        if not nb:
            how = "vocabulary (no links yet)"
            hits = related(path, wiki, 8)
            top = hits[0][0] if hits else 1
            for s, d in hits:
                nb[d.rel] += (s / top) ** 2     # the nearest node dominates; weak hits barely vote
        ranked = suggest_maps(wiki, nb)
        print(f"suggested map(s) for {rel}, from its {how}:")
        for share, m in ranked[:3]:
            print(f"  {share:4.0%}  {m}")
        if not ranked:
            print("  none: its neighbours sit on no map; pick one by hand or start a domain map")
        here = wiki.maps_of.get(rel)
        if here:
            print("  now on: " + ", ".join(here))
        return 0

    adj = node_graph(wiki)
    levels = louvain(adj)
    comm = levels[0] if levels else {n: n for n in adj}
    primary = {}
    for n in adj:
        maps = wiki.maps_of.get(n)
        if maps:
            primary[n] = sorted(maps)[0]
    groups = defaultdict(list)
    for n, c in comm.items():
        groups[c].append(n)
    label = {}
    for c, members in groups.items():
        cnt = Counter(m for n in members for m in wiki.maps_of.get(n, []))
        label[c] = cnt.most_common(1)[0][0] if cnt else "(no map)"
    agree = sum(1 for n, ms in wiki.maps_of.items() if n in comm and label[comm[n]] in ms)
    on_map = sum(1 for n in adj if wiki.maps_of.get(n))
    isolated = [n for n, nb in adj.items() if not nb]
    q_nmi = nmi(comm, primary)
    if args.json:
        print(json.dumps({"nodes": len(adj), "communities": len(groups), "levels": len(levels),
                          "agreement": agree / max(on_map, 1), "nmi": q_nmi,
                          "groups": {label[c] + "#" + str(i): sorted(v) for i, (c, v) in
                                     enumerate(sorted(groups.items(), key=lambda x: -len(x[1])))}},
                         ensure_ascii=False, indent=1))
        return 0
    print(f"link graph: {len(adj)} nodes, {sum(len(v) for v in adj.values()) // 2} undirected edges, "
          f"{len(isolated)} with no node-to-node link")
    print(f"communities (Louvain level 1): {len(groups)}; levels: {len(levels)}")
    print(f"agreement with the authored maps: {agree}/{on_map} nodes sit on the map their community "
          f"mostly belongs to; NMI {q_nmi:.2f}")
    print()
    if args.markdown:
        print("## Computed index (report only; the authored maps stay the source of truth)\n")
    multi = sorted((c for c in groups if len(groups[c]) > 1), key=lambda c: (-len(groups[c]), label[c]))
    for c in multi:
        members = sorted(groups[c])
        head = f"### {short_map(label[c])} ({len(members)} nodes)" if args.markdown else \
            f"[{short_map(label[c])}] {len(members)} nodes"
        print(head)
        for n in members:
            if args.markdown:
                print(f"- [[{Path(n).stem}|{wiki.docs[n].title}]]")
            elif args.verbose:
                print(f"    {n}")
        if args.markdown:
            print()
    print()
    drift = []
    for n in sorted(adj):
        maps = wiki.maps_of.get(n, [])
        if not maps:
            drift.append(f"NO-MAP: {n} is on no map (consolidate step 4)")
            continue
        if len(groups[comm[n]]) < 3:
            continue
        sug = suggest_maps(wiki, adj[n])
        if sug and sug[0][0] >= 0.6 and sug[0][1] not in maps and len(adj[n]) >= 3:
            drift.append(f"MAP-DRIFT: {n} is on {', '.join(short_map(m) for m in maps)}; "
                         f"{sug[0][0]:.0%} of its links point into {short_map(sug[0][1])} "
                         "(add a cross-link line there, or leave)")
    for m in sorted(d.rel for d in wiki.docs.values() if d.kind == "map"):
        members = [n for n in dict.fromkeys(wiki.docs[m].links) if wiki.docs[n].kind == "node"]
        if len(members) >= args.split_at:
            sub = {n: {k: w for k, w in adj[n].items() if k in members} for n in members}
            lv = louvain(sub)
            parts = Counter(lv[0].values()) if lv else Counter()
            big = [p for p, k in parts.items() if k >= 3]
            drift.append(f"SPLIT-CANDIDATE: {m} lists {len(members)} nodes (AGENTS.md: split near ~30); "
                         f"its own links fall into {len(big)} group(s) of 3+")
    print("\n".join(drift) if drift else "no drift: every node is on a map and agrees with its links")
    return 0


# ---------------------------------------------------------------- bench

def grep_rank(question: str, root: Path, use_rg: bool) -> tuple[list[str], int]:
    """What an agent's grep does: each content word, case-insensitive, files ranked by words hit."""
    words = [w for w in WORD_RE.findall(question.lower()) if w not in STOP and len(w) >= 3]
    hits = Counter()
    for w in words:
        if use_rg:
            r = subprocess.run(["rg", "-l", "-i", "-F", w, "wiki/nodes", "wiki/maps", "wiki/index.md"],
                               cwd=root, capture_output=True, text=True)
            files = r.stdout.split()
        else:
            files = [p.relative_to(root).as_posix() for p in sorted((root / "wiki").rglob("*.md"))
                     if p.name != "log.md" and w in p.read_text(encoding="utf-8", errors="replace").lower()]
        hits.update(f for f in set(files) if not f.endswith("wiki/log.md"))
    ranked = sorted(hits, key=lambda f: (-hits[f], f))
    return ranked, len(ranked)


def cmd_bench(args) -> int:
    cases = json.loads((ROOT / ".agents/eval/query-golden/cases.json").read_text(encoding="utf-8"))["cases"]
    use_rg = shutil.which("rg") is not None
    t0 = time.perf_counter()
    wiki = Wiki()
    wiki.build_index()
    t_index = time.perf_counter() - t0
    rows, sums = [], Counter()
    for c in cases:
        want = [p for p in c["expected_paths"] if p.startswith("wiki/nodes/")] or c["expected_paths"]
        g, gsize = grep_rank(c["question"], ROOT, use_rg)
        b = [d.rel for _, d in wiki.bm25(tokens(c["question"]))]
        rank = lambda lst: min((lst.index(p) + 1 for p in want if p in lst), default=0)
        rg_, rb = rank(g), rank(b)
        for name, r in (("grep", rg_), ("bm25", rb)):
            for k in (1, 3, 5):
                sums[f"{name}@{k}"] += 1 if 0 < r <= k else 0
        sums["grep_set"] += gsize
        rows.append((c["id"], rg_, gsize, rb, c["question"]))
    n = len(cases)
    print("| case | grep rank | grep candidates | BM25 rank | question |")
    print("|---|---|---|---|---|")
    for cid, rg_, gs, rb, q in rows:
        print(f"| {cid} | {rg_ or 'miss'} | {gs} | {rb or 'miss'} | {clip(q, 60)} |")
    print()
    print(f"cases {n}; grep ({'rg' if use_rg else 'python'}) hit@1/3/5: "
          f"{sums['grep@1']}/{sums['grep@3']}/{sums['grep@5']}; BM25 hit@1/3/5: "
          f"{sums['bm25@1']}/{sums['bm25@3']}/{sums['bm25@5']}; mean grep candidate set "
          f"{sums['grep_set'] / n:.1f} files; BM25 index build {t_index * 1000:.0f} ms over {len(wiki.docs)} files")
    if args.scale > 1:
        bench_scale(wiki, args.scale, use_rg)
    return 0


def bench_scale(wiki: Wiki, scale: int, use_rg: bool) -> None:
    """Copy the wiki N times into a temp dir and time rg, in-memory BM25, and SQLite FTS5."""
    q = "how do caches expire or evict data"
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        for i in range(scale):
            for d in wiki.docs.values():
                dst = base / f"c{i}" / d.rel
                dst.parent.mkdir(parents=True, exist_ok=True)
                dst.write_text("\n".join(d.lines), encoding="utf-8")
        size = sum(p.stat().st_size for p in base.rglob("*.md"))
        files = scale * len(wiki.docs)
        out = [f"scale x{scale}: {files} files, {size / 1e6:.1f} MB"]
        if use_rg:
            t = time.perf_counter()
            subprocess.run(["rg", "-l", "-i", "-F", "evict", str(base)], capture_output=True)
            out.append(f"rg -l -i one word {1000 * (time.perf_counter() - t):.0f} ms")
        t = time.perf_counter()
        docs = []
        for p in sorted(base.rglob("*.md")):
            d = Doc(p.relative_to(base).as_posix(), p.read_text(encoding="utf-8"))
            d.index_terms()
            docs.append(d)
        build = time.perf_counter() - t
        out.append(f"BM25 tokenize+index {build:.2f} s (paid on every call: no index on disk)")
        try:
            import sqlite3
            db = sqlite3.connect(":memory:")
            db.execute("create virtual table f using fts5(path, title, body, tokenize='unicode61 remove_diacritics 2')")
            t = time.perf_counter()
            db.executemany("insert into f values (?,?,?)", ((d.rel, d.title, d.body) for d in docs))
            fb = time.perf_counter() - t
            t = time.perf_counter()
            db.execute("select path from f where f match ? order by bm25(f) limit 10",
                       (" OR ".join(w for w in q.split() if w not in STOP),)).fetchall()
            out.append(f"FTS5 build {fb:.2f} s, query {1000 * (time.perf_counter() - t):.1f} ms")
        except Exception as exc:     # an sqlite3 built without FTS5
            out.append(f"FTS5 unavailable: {exc}")
        print("; ".join(out))


# ---------------------------------------------------------------- recent

RECENT_BEGIN = "<!-- kb-recent:begin (generated by ./bin/kb-wiki.py recent --write; do not edit) -->"
RECENT_END = "<!-- kb-recent:end -->"
# ## Recently Added is git's record of the lines, rendered into the index.
# `git blame` dates every paragraph in a journal node, wherever it sits in the
# file. A paragraph outside `## Entries` is still a line. Any other node is one
# line, dated by the commit that last touched it (`git log`). `--limit 0` means
# no cap. `--stage` rewrites the staged block so the commit matches that record.
RECENT_LIMIT = 0
_UNCOMMITTED_TS = 10**12
_UNCOMMITTED_DATE = "9999-12-31"


def clean_label(text: str) -> str:
    t = text.replace("\u2014", ":").replace("\u2013", "-")
    return re.sub(r"\s+", " ", t).strip()


def _clean_entry_label(text: str) -> str:
    t = clean_label(text)
    t = t.replace("[", "(").replace("]", ")").replace("|", "-")
    t = re.sub(r"^\s*#{1,6}\s+", "", t)
    t = re.sub(r"\*\*([^*]+)\*\*", r"\1", t)
    t = re.sub(r"\s+", " ", t).strip()
    if len(t) > 95:
        t = t[:92].rstrip() + "..."
    return t


def _short_node_title(title: str) -> str:
    t = _clean_entry_label(title)
    t = re.sub(r"^Personal notes\s*[:\-]\s*", "", t)
    if t.startswith("Meeting new people ("):
        t = "Meeting new people"
    return t


def _map_link_for(wiki: Wiki, doc: Doc) -> str:
    maps = wiki.maps_of.get(doc.rel, [])
    if not maps:
        return ""
    m_doc = wiki.docs.get(maps[0])
    m_stem = Path(maps[0]).stem
    m_title = clean_label(m_doc.title) if m_doc else m_stem
    return f"[[maps/{m_stem}|{m_title}]]"


def index_texts(root: Path) -> dict[str, str]:
    """Markdown under wiki/ as the index will commit it. One git batch, no per-file blame."""
    listed = subprocess.run(
        ["git", "ls-files", "-s", "-z", "--", "wiki/nodes", "wiki/maps", "wiki/index.md"],
        cwd=root, capture_output=True, check=False,
    )
    if listed.returncode != 0:
        return {}
    specs: list[tuple[str, str]] = []
    for rec in listed.stdout.split(b"\0"):
        if not rec:
            continue
        meta, _, name_b = rec.partition(b"\t")
        if not name_b.endswith(b".md"):
            continue
        parts = meta.split()
        if len(parts) < 2:
            continue
        specs.append((parts[1].decode(), name_b.decode()))
    if not specs:
        return {}
    proc = subprocess.run(
        ["git", "cat-file", "--batch"],
        cwd=root,
        input=b"".join(sha.encode() + b"\n" for sha, _ in specs),
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        return {}
    out: dict[str, str] = {}
    data = proc.stdout
    i = 0
    for _sha, name in specs:
        nl = data.find(b"\n", i)
        if nl < 0:
            break
        bits = data[i:nl].decode().split()
        i = nl + 1
        if len(bits) < 3 or bits[1] == "missing":
            continue
        size = int(bits[-1])
        out[name] = data[i:i + size].decode("utf-8", "replace")
        i += size + 1
    return out


def splice_recent(text: str, block: str) -> str | None:
    if RECENT_BEGIN not in text or RECENT_END not in text:
        return None
    head, rest = text.split(RECENT_BEGIN, 1)
    _existing, tail = rest.split(RECENT_END, 1)
    return head + block + tail


def _wall_date(ts: int, tz: str) -> str:
    """Committer wall date. `committer-time` is UTC; `committer-tz` is the offset."""
    if len(tz) < 5 or tz[0] not in "+-":
        tz = "+0000"
    sign = 1 if tz[0] == "+" else -1
    shift = sign * (int(tz[1:3]) * 3600 + int(tz[3:5]) * 60)
    return datetime.datetime.fromtimestamp(ts + shift, datetime.timezone.utc).strftime("%Y-%m-%d")


def _blame_lines(root: Path, rel: str, text: str) -> dict[int, tuple[int, str]]:
    """1-based line -> (unix ts, YYYY-MM-DD) from `git blame`. New lines sort first."""
    proc = subprocess.run(
        ["git", "blame", "--line-porcelain", "--contents", "-", "--", rel],
        cwd=root, input=text, capture_output=True, text=True, check=False,
    )
    out: dict[int, tuple[int, str]] = {}
    if proc.returncode != 0 or not proc.stdout:
        return out
    sha = ""
    ts = 0
    tz = "+0000"
    line_no = 0
    for bl in proc.stdout.splitlines():
        if re.match(r"^[0-9a-f]{40} \d+ \d+", bl):
            parts = bl.split()
            sha = parts[0]
            line_no = int(parts[2])
            ts = 0
            tz = "+0000"
        elif bl.startswith("committer-time "):
            ts = int(bl.split()[1])
        elif bl.startswith("committer-tz "):
            tz = bl.split()[1]
        elif bl.startswith("\t") and line_no:
            if sha == "0" * 40:
                out[line_no] = (_UNCOMMITTED_TS, _UNCOMMITTED_DATE)
            else:
                out[line_no] = (ts, _wall_date(ts, tz))
            line_no = 0
    return out


def _last_touch(root: Path) -> dict[str, tuple[int, str]]:
    """Path -> (ts, date) of the newest commit that touches it. One `git log`."""
    proc = subprocess.run(
        ["git", "log", "--format=COMMIT|%ct|%cs", "--name-only", "--", "wiki/nodes"],
        cwd=root, capture_output=True, text=True, check=False,
    )
    found: dict[str, tuple[int, str]] = {}
    if proc.returncode != 0:
        return found
    ts = 0
    date = ""
    for line in proc.stdout.splitlines():
        if line.startswith("COMMIT|"):
            _, ts_s, date = line.split("|", 2)
            ts = int(ts_s)
        elif line.startswith("wiki/nodes/") and line.endswith(".md") and line not in found:
            found[line] = (ts, date)
    return found


def _tag_set(doc: Doc) -> set[str]:
    return set(re.findall(r"[A-Za-z0-9-]+", doc.meta.get("tags", "")))


def _journal_rels(wiki: Wiki) -> set[str]:
    rels: set[str] = set()
    for m in wiki.docs.values():
        if m.kind == "map" and m.meta.get("journal", "").lower() == "true":
            rels.update(m.links)
    return rels


def _is_recent_journal(wiki: Wiki, doc: Doc, on_journal_map: set[str]) -> bool:
    """A personal note. Paragraphs are the items. A third-party article stays one line."""
    tags = _tag_set(doc)
    if "third-party" in tags:
        return False
    return "journal" in tags or doc.rel in on_journal_map


def _paragraph_label(lines: list[str]) -> str:
    """First prose line. A block that is only a heading is a section marker, not a note."""
    for ln in lines:
        if re.match(r"^#{1,6}\s+\S", ln) or re.match(r"^\s*---\s*$", ln):
            continue
        return _clean_entry_label(ln)
    return ""


def _paragraphs(doc: Doc) -> list[tuple[int, list[int], str]]:
    """Body paragraphs as (first line, all line numbers, label). `---` and fences are not notes."""
    paras: list[tuple[int, list[int], str]] = []
    cur: list[str] = []
    cur_lines: list[int] = []
    in_fence = False
    start = max(doc.body_line - 1, 0)

    def flush() -> None:
        if not cur:
            return
        label = _paragraph_label(cur)
        if len(label) >= 2 and not re.match(r"^-{3,}$", label):
            paras.append((cur_lines[0], list(cur_lines), label))

    for idx in range(start, len(doc.lines)):
        ln = doc.lines[idx]
        if FENCE_RE.match(ln):
            in_fence = not in_fence
            flush()
            cur, cur_lines = [], []
            continue
        if in_fence or not ln.strip() or re.match(r"^\s*---\s*$", ln):
            flush()
            cur, cur_lines = [], []
            continue
        if not cur_lines:
            cur_lines.append(idx + 1)
        else:
            cur_lines.append(idx + 1)
        cur.append(ln)
    flush()
    return paras


def _stack_line(date: str, doc: Doc, wiki: Wiki, label: str) -> str:
    short_t = _short_node_title(doc.title)
    shown = label if label == short_t else f"{short_t}: {label}"
    target = f"[[{doc.name}|{shown}]]"
    map_link = _map_link_for(wiki, doc)
    msuf = f" (map: {map_link})" if map_link else ""
    display = date if date != _UNCOMMITTED_DATE else datetime.date.today().isoformat()
    return f"- **{display}**: {target}{msuf}"


def recent_markdown(wiki: Wiki, limit: int = RECENT_LIMIT) -> str:
    """Journal paragraphs dated by git blame; every other node is one line from git log."""
    on_map = _journal_rels(wiki)
    touched = _last_touch(wiki.root)
    items: list[tuple[str, int, str, int, str]] = []
    for doc in wiki.nodes():
        text = "\n".join(doc.lines) + "\n"
        if _is_recent_journal(wiki, doc, on_map):
            blamed = _blame_lines(wiki.root, doc.rel, text)
            paras = _paragraphs(doc)
            if paras:
                for first, line_nos, label in paras:
                    ts, date = 0, doc.meta.get("created") or doc.name[:10]
                    for n in line_nos:
                        nts, ndate = blamed.get(n, (_UNCOMMITTED_TS, _UNCOMMITTED_DATE))
                        if nts >= ts:
                            ts, date = nts, ndate
                    items.append((date, ts, doc.rel, first, _stack_line(date, doc, wiki, label)))
                continue
        ts, date = touched.get(doc.rel, (_UNCOMMITTED_TS, _UNCOMMITTED_DATE))
        if doc.rel not in touched:
            date = _UNCOMMITTED_DATE
            ts = _UNCOMMITTED_TS
        items.append((date, ts, doc.rel, 0, _stack_line(date, doc, wiki, _short_node_title(doc.title))))
    # Newest date, then newest commit, then the later paragraph in the file.
    items.sort(key=lambda x: (x[0], x[1], x[2], x[3]), reverse=True)
    lines = [x[4] for x in items]
    if limit and limit > 0:
        lines = lines[:limit]
    return "\n".join(lines)


def recent_block_current(existing: str, full: str, limit: int) -> bool:
    """True only when the index block lists the same items, in the same order.

    A shorter prefix is not enough: notes left off the stack are a stale index.
    """
    existing_lines = [ln for ln in existing.splitlines() if ln.strip()]
    full_lines = [ln for ln in full.splitlines() if ln.strip()]
    if limit and limit > 0:
        full_lines = full_lines[:limit]
    return existing_lines == full_lines


def stage_recent(block: str) -> int:
    """Put `block` into the staged wiki/index.md and the same region of the worktree file.

    The committed stack then matches the staged nodes and maps. A note added or
    deleted in the index cannot commit while the list still shows the old set.
    """
    rel = "wiki/index.md"
    staged = index_texts(ROOT).get(rel)
    if staged is None:
        print("recent: staged wiki/index.md is missing", file=sys.stderr)
        return 1
    new = splice_recent(staged, block)
    if new is None:
        print("recent: staged wiki/index.md has no kb-recent markers", file=sys.stderr)
        return 1
    path = ROOT / rel
    if path.is_file():
        work = path.read_text(encoding="utf-8")
        work_new = splice_recent(work, block)
        if work_new is not None and work_new != work:
            path.write_text(work_new, encoding="utf-8")
    if new == staged:
        return 0
    hashed = subprocess.run(
        ["git", "hash-object", "-w", "--stdin"],
        cwd=ROOT, input=new.encode(), capture_output=True, check=False,
    )
    if hashed.returncode != 0:
        print("recent: could not store the refreshed index blob", file=sys.stderr)
        return 1
    sha = hashed.stdout.decode().strip()
    upd = subprocess.run(
        ["git", "update-index", "--cacheinfo", f"100644,{sha},{rel}"],
        cwd=ROOT, check=False,
    )
    if upd.returncode != 0:
        print("recent: could not stage the refreshed wiki/index.md", file=sys.stderr)
        return 1
    print("recent: refreshed staged wiki/index.md", file=sys.stderr)
    return 0


def cmd_recent(args) -> int:
    use_index = bool(getattr(args, "staged", False) or getattr(args, "stage", False))
    wiki = Wiki(texts=index_texts(ROOT)) if use_index else Wiki()
    full = recent_markdown(wiki, limit=args.limit)
    block = f"{RECENT_BEGIN}\n{full}\n{RECENT_END}"
    if getattr(args, "stage", False):
        return stage_recent(block)
    if not (args.write or args.check):
        print(block)
        return 0
    path = ROOT / "wiki" / "index.md"
    if use_index:
        text = index_texts(ROOT).get("wiki/index.md")
        if text is None:
            print("recent: staged wiki/index.md is missing", file=sys.stderr)
            return 1
    else:
        text = path.read_text(encoding="utf-8")

    new = splice_recent(text, block)
    if new is None:
        print("recent: wiki/index.md has no kb-recent markers", file=sys.stderr)
        return 1
    if args.check:
        existing = text.split(RECENT_BEGIN, 1)[1].split(RECENT_END, 1)[0]
        if not recent_block_current(existing.strip("\n"), full, args.limit):
            target_desc = "staged wiki/index.md" if use_index else "wiki/index.md"
            print(f"recent: {target_desc} recent list is out of date; run ./bin/kb-wiki.py recent --write")
            return 1
        print("recent: up to date")
        return 0
    if new != text:
        path.write_text(new, encoding="utf-8")
        print("recent: wiki/index.md updated")
    else:
        print("recent: up to date")
    return 0


# ---------------------------------------------------------------- tree

TREE_BEGIN = "<!-- kb-tree:begin (generated by ./bin/kb-wiki.py tree --write; do not edit) -->"
TREE_END = "<!-- kb-tree:end -->"


def tree_label(text: str, n: int = 48) -> str:
    t = text.split(" \u2014 ", 1)[-1].replace("\u2014", ":").replace("\u2013", "-")
    t = re.sub(r"[()\[\]{}\"`<>#;]", " ", t)
    t = re.sub(r"\s+", " ", t).strip(" :")
    return t if len(t) <= n else t[: n - 3].rstrip() + "..."


def tree_mermaid(wiki: Wiki) -> str:
    """Index, maps, nodes as a strict tree. A node on several maps sits under the
    first one in index order; nodes on no map are left out (lint ISOLATE covers them)."""
    index = wiki.docs.get("wiki/index.md")
    order = []
    if index:
        in_domains = False
        for line in index.lines:
            if line.startswith("## Domains"):
                in_domains = True
                continue
            elif in_domains and line.startswith("## "):
                in_domains = False
                continue
            if in_domains:
                for m in WIKILINK_RE.finditer(line):
                    r = resolve(m.group(2), wiki.names)
                    if r and r in wiki.docs and wiki.docs[r].kind == "map" and r not in order:
                        order.append(r)
    if not order:
        order = [r for r in dict.fromkeys(index.links if index else []) if wiki.docs[r].kind == "map"]
    order += sorted(r for r, d in wiki.docs.items() if d.kind == "map" and r not in order)
    placed: set[str] = set()
    out = ["```mermaid", "mindmap", "  root((Index))"]
    for mi, m in enumerate(order, 1):
        out.append(f"    m{mi}[{tree_label(wiki.docs[m].title)}]")
        for ni, n in enumerate(r for r in dict.fromkeys(wiki.docs[m].links)
                               if wiki.docs[r].kind == "node" and r not in placed):
            placed.add(n)
            out.append(f"      m{mi}n{ni + 1}({tree_label(wiki.docs[n].title)})")
    out.append("```")
    return "\n".join(out)


def cmd_tree(args) -> int:
    wiki = Wiki()
    block = f"{TREE_BEGIN}\n{tree_mermaid(wiki)}\n{TREE_END}"
    if not (args.write or args.check):
        print(block)
        return 0
    path = ROOT / "wiki" / "index.md"
    text = path.read_text(encoding="utf-8")
    if TREE_BEGIN not in text or TREE_END not in text:
        print("tree: wiki/index.md has no kb-tree markers", file=sys.stderr)
        return 1
    head, rest = text.split(TREE_BEGIN, 1)
    new = head + block + rest.split(TREE_END, 1)[1]
    if args.check:
        if new != text:
            print("tree: wiki/index.md tree is out of date; run ./bin/kb-wiki.py tree --write")
            return 1
        print("tree: up to date")
        return 0
    if new != text:
        path.write_text(new, encoding="utf-8")
        print("tree: wiki/index.md updated")
    else:
        print("tree: up to date")
    return 0


# ---------------------------------------------------------------- main

def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="kb-wiki.py", description=__doc__.split("\n\n")[0])
    sub = ap.add_subparsers(dest="cmd")
    s = sub.add_parser("search", help="BM25 ranked lexical search over wiki/")
    s.add_argument("query", nargs="+")
    s.add_argument("-n", type=int, default=8)
    s.add_argument("--json", action="store_true")
    s.add_argument("--files", action="store_true", help="paths only, one per line")
    r = sub.add_parser("related", help="nodes sharing the most vocabulary with FILE")
    r.add_argument("file")
    r.add_argument("-n", type=int, default=8)
    c = sub.add_parser("conflicts", help="claim lines that may contradict FILE")
    c.add_argument("file")
    c.add_argument("-n", type=int, default=6, help="related nodes to scan")
    c.add_argument("--limit", type=int, default=15)
    c.add_argument("--min-overlap", type=float, default=0.3)
    t = sub.add_parser("stale", help="dead repo paths and supersede faults (gated); --age report")
    t.add_argument("--age", action="store_true")
    t.add_argument("--months", type=int, default=6)
    t.add_argument("-v", "--verbose", action="store_true", help="also list never-tracked paths")
    k = sub.add_parser("clusters", help="link communities vs the authored maps")
    k.add_argument("--suggest", metavar="FILE")
    k.add_argument("--markdown", action="store_true")
    k.add_argument("--json", action="store_true")
    k.add_argument("--split-at", type=int, default=28)
    k.add_argument("-v", "--verbose", action="store_true")
    b = sub.add_parser("bench", help="golden-set recall, grep vs BM25; --scale N timing")
    b.add_argument("--scale", type=int, default=1)
    rc = sub.add_parser("recent", help="nodes plus ## Entries notes, newest first; --write / --stage / --check")
    rc.add_argument("--limit", "-n", type=int, default=RECENT_LIMIT,
                    help="max lines (0 = every item, the index default)")
    rc.add_argument("--write", action="store_true", help="rewrite the worktree block from the worktree files")
    rc.add_argument("--check", action="store_true")
    rc.add_argument("--staged", action="store_true", help="read nodes, maps, and index.md from the git index")
    rc.add_argument("--stage", action="store_true", help="refresh the staged wiki/index.md block from the index")
    tr = sub.add_parser("tree", help="index, maps, nodes Mermaid tree; --write updates wiki/index.md")
    tr.add_argument("--write", action="store_true")
    tr.add_argument("--check", action="store_true")
    args = ap.parse_args(argv)
    if not args.cmd:
        ap.print_help()
        return 2
    os.chdir(ROOT)
    return {"search": cmd_search, "related": cmd_related, "conflicts": cmd_conflicts,
            "stale": cmd_stale, "clusters": cmd_clusters, "bench": cmd_bench,
            "recent": cmd_recent, "tree": cmd_tree}[args.cmd](args)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except BrokenPipeError:
        sys.exit(0)
