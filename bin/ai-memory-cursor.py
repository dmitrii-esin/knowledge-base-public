#!/usr/bin/env python3
"""ai-memory-cursor.py: export Cursor composer chats as PAM conversation files.

Cursor has no chat export and PAM has no Cursor converter, so this adapter reads
Cursor's local SQLite store read-only and writes one Portable AI Memory 1.0
conversation record per composer chat into OUT/conversations/. Feed OUT to
the LLM-driven playbooks/wiki-memory-import.md (bin/ai-memory-extract.py was retired in #33).

Layout it reads (checked against Cursor's globalStorage/state.vscdb, 2026-09):
  cursorDiskKV    composerData:<composerId>          name, createdAt / lastUpdatedAt (ms),
                                                     fullConversationHeadersOnly [{bubbleId, type}],
                                                     or an inline `conversation` list in older chats
  cursorDiskKV    bubbleId:<composerId>:<bubbleId>   type (1 human, 2 assistant), text, createdAt
  composerHeaders (table)                            isSubagent flag per composerId

Quit Cursor first: a running app may hold locks or unflushed writes. Stdlib only,
Python 3.9+. Message text is untrusted data: copied, never interpreted.

Usage:
  bin/ai-memory-cursor.py --out DIR [--db PATH] [--include-subagents]
  bin/ai-memory-cursor.py --inspect [--db PATH]     counts only, writes nothing
Exit: 0 ok, 1 nothing found, 2 usage or database error.
"""
import argparse
import json
import sqlite3
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import quote

DEFAULT_DB = Path.home() / "Library/Application Support/Cursor/User/globalStorage/state.vscdb"
ROLE = {1: "user", 2: "assistant"}


def connect(db):
    try:
        con = sqlite3.connect(f"file:{quote(str(db))}?mode=ro", uri=True)
        con.execute("select 1 from cursorDiskKV limit 1")
        return con
    except sqlite3.OperationalError as exc:
        print(f"WARN: read-only open failed ({exc}); retrying immutable. Quit Cursor for a consistent read.", file=sys.stderr)
        return sqlite3.connect(f"file:{quote(str(db))}?mode=ro&immutable=1", uri=True)


def loads(raw):
    if raw is None:
        return None
    try:
        return json.loads(raw)
    except (TypeError, ValueError):
        return None


def iso_ms(ms):
    try:
        return datetime.fromtimestamp(int(ms) / 1000, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except (TypeError, ValueError, OverflowError, OSError):
        return None


def kv(cur, key):
    row = cur.execute("select value from cursorDiskKV where key = ?", (key,)).fetchone()
    return loads(row[0]) if row else None


def lexical_text(rich):
    """Visible text from a Lexical editor state (Cursor's richText), when `text` is empty."""
    parts = []

    def walk(node):
        if isinstance(node, dict):
            if isinstance(node.get("text"), str):
                parts.append(node["text"])
            for child in node.get("children") or []:
                walk(child)
            if isinstance(node.get("root"), dict):
                walk(node["root"])

    walk(loads(rich) if isinstance(rich, str) else rich)
    return "".join(parts)


def subagent_ids(cur):
    try:
        return {r[0] for r in cur.execute("select composerId from composerHeaders where isSubagent = 1")}
    except sqlite3.OperationalError:
        return set()


def composer_ids(cur):
    rows = cur.execute("select key from cursorDiskKV where key like 'composerData:%'")
    return [key.split(":", 1)[1] for (key,) in rows if key]


def bubbles_for(cur, composer_id, data):
    inline = data.get("conversation")
    if isinstance(inline, list) and inline:
        for bubble in inline:
            if isinstance(bubble, dict):
                yield bubble
        return
    for head in data.get("fullConversationHeadersOnly") or []:
        if not isinstance(head, dict) or not head.get("bubbleId"):
            continue
        bubble = kv(cur, f"bubbleId:{composer_id}:{head['bubbleId']}")
        if isinstance(bubble, dict):
            bubble.setdefault("type", head.get("type"))
            bubble.setdefault("createdAt", head.get("createdAt"))
            bubble.setdefault("bubbleId", head["bubbleId"])
            yield bubble


def to_pam(composer_id, data, cur, now):
    created = iso_ms(data.get("createdAt")) or now
    messages = []
    for index, bubble in enumerate(bubbles_for(cur, composer_id, data)):
        role = ROLE.get(bubble.get("type"))
        text = (bubble.get("text") or "").strip() or lexical_text(bubble.get("richText")).strip()
        if not role or not text:
            continue
        stamp = bubble.get("createdAt")
        messages.append({
            "id": str(bubble.get("bubbleId") or f"{composer_id}-{index}"),
            "role": role,
            "content": {"type": "text", "text": text},
            "created_at": stamp if isinstance(stamp, str) and stamp else (iso_ms(stamp) or created),
            "is_thought": False,
        })
    if not messages:
        return None
    return {
        "schema": "portable-ai-memory-conversation",
        "schema_version": "1.0",
        "id": f"cursor-{composer_id}",
        "provider": {"name": "cursor", "conversation_id": composer_id},
        "title": " ".join(str(data.get("name") or "(untitled)").split()),
        "temporal": {"created_at": created, "updated_at": iso_ms(data.get("lastUpdatedAt")) or created},
        "participants": [{"role": "user"}, {"role": "assistant", "name": "Cursor"}],
        "messages": messages,
        "import_metadata": {
            "importer": "kb-ai-memory-cursor/1.0.0",
            "importer_version": "1.0.0",
            "imported_at": now,
            "source_file": "state.vscdb",
        },
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description="Export Cursor composer chats as PAM conversation files.")
    parser.add_argument("--db", type=Path, default=DEFAULT_DB, help="Cursor globalStorage/state.vscdb")
    parser.add_argument("--out", type=Path, help="bundle directory, outside the repository")
    parser.add_argument("--include-subagents", action="store_true", help="also export agent-spawned subagent chats")
    parser.add_argument("--inspect", action="store_true", help="print counts only; write nothing")
    args = parser.parse_args(argv)

    if not args.db.is_file():
        print(f"ERROR: Cursor database not found: {args.db}", file=sys.stderr)
        return 2
    if not args.inspect and args.out is None:
        print("ERROR: --out is required unless --inspect is given", file=sys.stderr)
        return 2
    repo = Path(__file__).resolve().parent.parent
    out = args.out.resolve() if args.out else None
    if out is not None and (out == repo or repo in out.parents):
        print(f"ERROR: --out must stay outside the repository; chat exports never enter git: {out}", file=sys.stderr)
        return 2

    try:
        cur = connect(args.db).cursor()
        ids = composer_ids(cur)
        skip = set() if args.include_subagents else subagent_ids(cur)
    except sqlite3.DatabaseError as exc:
        print(f"ERROR: cannot read {args.db}: {exc}", file=sys.stderr)
        return 2
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    if args.inspect:
        bubbles = cur.execute("select count(*) from cursorDiskKV where key like 'bubbleId:%'").fetchone()[0]
        days = sorted(filter(None, (iso_ms((kv(cur, f"composerData:{cid}") or {}).get("createdAt")) for cid in ids)))
        span = f"{days[0][:10]}..{days[-1][:10]}" if days else "n/a"
        print(f"composers={len(ids)} subagent_composers={len(skip & set(ids))} bubbles={bubbles} date_range={span}")
        return 0 if ids else 1

    (out / "conversations").mkdir(parents=True, exist_ok=True)
    written = empty = skipped = 0
    for cid in ids:
        if cid in skip:
            skipped += 1
            continue
        data = kv(cur, f"composerData:{cid}")
        doc = to_pam(cid, data, cur, now) if isinstance(data, dict) else None
        if doc is None:
            empty += 1
            continue
        path = out / "conversations" / f"cursor-{cid}.json"
        path.write_text(json.dumps(doc, ensure_ascii=False, indent=1), encoding="utf-8")
        written += 1
    print(f"composers={len(ids)} written={written} empty={empty} subagents_skipped={skipped} out={out}")
    return 0 if written else 1


if __name__ == "__main__":
    sys.exit(main())
