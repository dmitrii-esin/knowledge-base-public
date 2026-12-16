#!/usr/bin/env python3
"""Score wiki-eval answers against the query golden set.

Lexical only. No embeddings. Does not write wiki/.

Usage (from repo root):
  .agents/tools/check-eval-faithfulness.py --list
  .agents/tools/check-eval-faithfulness.py --cases .agents/eval/query-golden/cases.json \\
      --answers-dir DIR
  .agents/tools/check-eval-faithfulness.py --self-test
  .agents/tools/check-eval-faithfulness.py --check-cases
      Every expected path exists and every required claim is still a substring of
      one of them (D68: q-009 went stale when its map was reworded).

Answer file (.md or .txt) named <case_id>.md:

    ---
    case_id: q-001
    cited_paths:
      - wiki/nodes/example.md
      - wiki/maps/example-map.md
    ---

    query-lite answer body
"""

from __future__ import annotations

import argparse
import json
import sys
import tempfile
from pathlib import Path


CODES = (
    "EVAL-NO-ANSWER",
    "EVAL-BAD-ANSWER",
    "EVAL-DEADREF",
    "EVAL-MISS-PATH",
    "EVAL-MISS-CLAIM",
    "EVAL-FORBIDDEN",
    "EVAL-STALE-CASE",
)


def repo_root_from_script() -> Path:
    return Path(__file__).resolve().parents[2]


def load_cases(path: Path) -> list[dict]:
    data = json.loads(path.read_text(encoding="utf-8"))
    cases = data.get("cases")
    if not isinstance(cases, list) or not cases:
        raise SystemExit(f"FAIL: no cases in {path}")
    return cases


def normalize_wiki_path(raw: str) -> str | None:
    p = raw.strip().strip("`").strip("<>").rstrip(")")
    if p.startswith("./"):
        p = p[2:]
    p = p.lstrip("/")
    if not p or ".." in Path(p).parts:
        return None
    if not (p.startswith("wiki/") or p.startswith("sources/")):
        return None
    return p


def parse_answer(text: str) -> tuple[str | None, list[str], list[str]]:
    """Return (case_id, cited_paths, errors)."""
    errors: list[str] = []
    case_id = None
    cited: list[str] = []
    lines = text.splitlines()
    if lines and lines[0].strip() == "---":
        body: list[str] = []
        in_list = False
        for line in lines[1:]:
            if line.strip() == "---":
                break
            body.append(line)
        i = 0
        while i < len(body):
            line = body[i]
            if line.startswith("case_id:"):
                case_id = line.split(":", 1)[1].strip().strip("'\"")
                in_list = False
            elif line.strip() == "cited_paths:" or line.startswith("cited_paths:"):
                in_list = True
                rest = line.split(":", 1)[1].strip()
                if rest and rest != "[]":
                    errors.append("EVAL-BAD-ANSWER: cited_paths must be a YAML list")
            elif in_list:
                stripped = line.strip()
                if stripped.startswith("- "):
                    raw = stripped[2:].strip().strip("'\"")
                    norm = normalize_wiki_path(raw)
                    if norm is None:
                        errors.append(f"EVAL-BAD-ANSWER: invalid cited path {raw!r}")
                    else:
                        cited.append(norm)
                elif stripped == "" or stripped.startswith("#"):
                    pass
                else:
                    in_list = False
            i += 1
    else:
        for line in lines:
            if line.startswith("CITED:"):
                raw = line.split(":", 1)[1].strip()
                norm = normalize_wiki_path(raw)
                if norm is None:
                    errors.append(f"EVAL-BAD-ANSWER: invalid cited path {raw!r}")
                else:
                    cited.append(norm)
            elif line.startswith("CASE:"):
                case_id = line.split(":", 1)[1].strip()
    if not cited and not errors:
        errors.append("EVAL-BAD-ANSWER: no cited_paths")
    return case_id, cited, errors


def find_answer(answers_dir: Path, case_id: str) -> Path | None:
    for ext in (".md", ".txt"):
        p = answers_dir / f"{case_id}{ext}"
        if p.is_file():
            return p
    return None


def file_contains(root: Path, rel: str, claim: str) -> bool:
    path = root / rel
    if not path.is_file():
        return False
    text = path.read_text(encoding="utf-8")
    return claim.casefold() in text.casefold()


def score_case(root: Path, case: dict, answers_dir: Path) -> list[str]:
    findings: list[str] = []
    case_id = case["id"]
    answer_path = find_answer(answers_dir, case_id)
    if answer_path is None:
        return [f"EVAL-NO-ANSWER: {case_id} (missing {case_id}.md in {answers_dir})"]

    _aid, cited, parse_errors = parse_answer(answer_path.read_text(encoding="utf-8"))
    findings.extend(parse_errors)
    cited_set = list(dict.fromkeys(cited))

    for rel in cited_set:
        if not (root / rel).is_file():
            findings.append(f"EVAL-DEADREF: {case_id} cited missing {rel}")

    for expected in case.get("expected_paths") or []:
        if expected not in cited_set:
            findings.append(f"EVAL-MISS-PATH: {case_id} did not cite {expected}")

    live_files = [rel for rel in cited_set if (root / rel).is_file()]
    for claim in case.get("required_claims") or []:
        if not any(file_contains(root, rel, claim) for rel in live_files):
            findings.append(f"EVAL-MISS-CLAIM: {case_id} claim not in cited files: {claim!r}")

    for banned in case.get("must_not_paths") or []:
        if banned in cited_set:
            findings.append(f"EVAL-FORBIDDEN: {case_id} cited {banned}")

    return findings


def print_list(cases: list[dict]) -> int:
    for case in cases:
        print(f"{case['id']}\t{case['question']}")
    print(f"cases: {len(cases)}")
    return 0


def run_score(root: Path, cases: list[dict], answers_dir: Path, only: set[str] | None) -> int:
    selected = [c for c in cases if only is None or c["id"] in only]
    if only:
        missing = only - {c["id"] for c in selected}
        if missing:
            print(f"FAIL: unknown case id(s): {', '.join(sorted(missing))}", file=sys.stderr)
            return 2
    fail = 0
    for case in selected:
        findings = score_case(root, case, answers_dir)
        if findings:
            fail += 1
            print(f"FAIL {case['id']}: {case['question']}")
            for line in findings:
                print(f"  {line}")
        else:
            print(f"PASS {case['id']}")
    print(f"eval-faithfulness: {len(selected)} cases, {len(selected) - fail} pass, {fail} fail")
    return 1 if fail else 0


def write_answer(path: Path, case_id: str, cited: list[str], body: str = "ok") -> None:
    lines = ["---", f"case_id: {case_id}", "cited_paths:"]
    for rel in cited:
        lines.append(f"  - {rel}")
    lines.extend(["---", "", body, ""])
    path.write_text("\n".join(lines), encoding="utf-8")


def self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="wiki-eval-") as tmp:
        root = Path(tmp)
        node = root / "wiki" / "nodes" / "demo.md"
        node.parent.mkdir(parents=True)
        node.write_text("The demo claim lives here.\n", encoding="utf-8")
        cases = [
            {
                "id": "q-pass",
                "question": "pass",
                "expected_paths": ["wiki/nodes/demo.md"],
                "required_claims": ["The demo claim lives here."],
            },
            {
                "id": "q-miss-claim",
                "question": "missing claim",
                "expected_paths": ["wiki/nodes/demo.md"],
                "required_claims": ["this string is not in the node"],
            },
            {
                "id": "q-miss-path",
                "question": "missing path",
                "expected_paths": ["wiki/nodes/demo.md", "wiki/maps/missing-map.md"],
                "required_claims": ["The demo claim lives here."],
            },
            {
                "id": "q-deadref",
                "question": "deadref",
                "expected_paths": ["wiki/nodes/demo.md"],
                "required_claims": ["The demo claim lives here."],
            },
        ]
        answers = root / "answers"
        answers.mkdir()
        write_answer(answers / "q-pass.md", "q-pass", ["wiki/nodes/demo.md"])
        write_answer(answers / "q-miss-claim.md", "q-miss-claim", ["wiki/nodes/demo.md"])
        write_answer(answers / "q-miss-path.md", "q-miss-path", ["wiki/nodes/demo.md"])
        write_answer(
            answers / "q-deadref.md",
            "q-deadref",
            ["wiki/nodes/demo.md", "wiki/nodes/nope.md"],
        )

        def codes(case_id: str) -> list[str]:
            case = next(c for c in cases if c["id"] == case_id)
            return score_case(root, case, answers)

        if codes("q-pass"):
            print("FAIL: q-pass should be clean", file=sys.stderr)
            return 1
        if not any(x.startswith("EVAL-MISS-CLAIM") for x in codes("q-miss-claim")):
            print("FAIL: expected EVAL-MISS-CLAIM", file=sys.stderr)
            return 1
        if not any(x.startswith("EVAL-MISS-PATH") for x in codes("q-miss-path")):
            print("FAIL: expected EVAL-MISS-PATH", file=sys.stderr)
            return 1
        if not any(x.startswith("EVAL-DEADREF") for x in codes("q-deadref")):
            print("FAIL: expected EVAL-DEADREF", file=sys.stderr)
            return 1
        empty = root / "empty"
        empty.mkdir()
        if not any(x.startswith("EVAL-NO-ANSWER") for x in score_case(root, cases[0], empty)):
            print("FAIL: expected EVAL-NO-ANSWER", file=sys.stderr)
            return 1
        print("PASS: self-test (EVAL-MISS-CLAIM, EVAL-MISS-PATH, EVAL-DEADREF, EVAL-NO-ANSWER)")
        return 0


def check_cases(root: Path, cases: list[dict]) -> int:
    """Golden-set drift: a case the live wiki can no longer satisfy scores a right answer as wrong."""
    findings: list[str] = []
    for case in cases:
        paths = case.get("expected_paths") or []
        for rel in paths:
            if not (root / rel).is_file():
                findings.append(f"EVAL-STALE-CASE: {case['id']} expects missing {rel}")
        for claim in case.get("required_claims") or []:
            if not any(file_contains(root, rel, claim) for rel in paths):
                findings.append(f"EVAL-STALE-CASE: {case['id']} claim {claim!r} is in none of {paths}")
    for finding in findings:
        print(finding)
    if findings:
        print(f"FAIL: {len(findings)} stale golden-set finding(s)")
        return 1
    print(f"PASS: {len(cases)} golden cases still match the wiki")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Score wiki-eval answers (lexical faithfulness).")
    parser.add_argument("--cases", default=".agents/eval/query-golden/cases.json")
    parser.add_argument("--answers-dir")
    parser.add_argument("--root", help="Repo root for resolving cited paths (default: vault root).")
    parser.add_argument("--only", nargs="*", help="Restrict to these case ids.")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--check-cases", action="store_true",
                        help="Check the golden set itself against the live wiki (no answers needed).")
    args = parser.parse_args()

    if args.self_test:
        return self_test()

    root = Path(args.root).resolve() if args.root else repo_root_from_script()
    cases_path = Path(args.cases)
    if not cases_path.is_absolute():
        cases_path = root / cases_path
    cases = load_cases(cases_path)
    if args.list:
        return print_list(cases)
    if args.check_cases:
        return check_cases(root, cases)
    if not args.answers_dir:
        parser.error("--answers-dir is required unless --list or --self-test")
    answers_dir = Path(args.answers_dir)
    if not answers_dir.is_absolute():
        answers_dir = root / answers_dir
    only = set(args.only) if args.only else None
    return run_score(root, cases, answers_dir, only)


if __name__ == "__main__":
    sys.exit(main())
