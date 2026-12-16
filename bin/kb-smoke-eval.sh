#!/usr/bin/env bash
# kb-smoke-eval.sh
# Isolated tests for /wiki-eval. Does not modify kb-smoke-test.sh (its own PASS count stays).
# From repo root: ./bin/kb-smoke-eval.sh

# -h/--help prints this header and exits before any action (2026-09-21 audit: --help used to run the real action).
case "${1:-}" in -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; exit 0 ;; esac

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

CHECK="$REPO_ROOT/.agents/tools/check-eval-faithfulness.py"
CASES="$REPO_ROOT/.agents/eval/query-golden/cases.json"
PASS=0
FAIL=0

ok()  { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1"; }

if [ ! -f "$CHECK" ]; then
  echo "FAIL: missing $CHECK" >&2
  exit 1
fi
# D93: report a lost executable bit instead of repairing it in the live repo.
if [ ! -x "$CHECK" ]; then
  echo "FAIL: $CHECK is not executable (git tracks it as 100755; restore with: git checkout -- $CHECK)" >&2
  exit 1
fi

echo "=== kb-smoke-eval ==="

set +e
"$CHECK" --self-test >/dev/null
ST_RC=$?
set -e
if [ "$ST_RC" -eq 0 ]; then
  ok "self-test"
else
  bad "self-test (rc=$ST_RC)"
fi

LIVE_ANS="$(mktemp -d "${TMPDIR:-/tmp}/wiki-eval-live.XXXXXX")"
cleanup() { rm -rf "$LIVE_ANS"; }
trap cleanup EXIT

cat > "$LIVE_ANS/q-001.md" <<'EOF'
---
case_id: q-001
cited_paths:
  - wiki/maps/example-topics-map.md
  - wiki/nodes/2026-1215-example-atomic-notes.md
---

An atomic note holds one idea; a note with two ideas is split.
EOF

set +e
"$CHECK" --root "$REPO_ROOT" --cases "$CASES" --answers-dir "$LIVE_ANS" --only q-001 >/dev/null
LIVE_RC=$?
set -e
if [ "$LIVE_RC" -eq 0 ]; then
  ok "live fixture q-001"
else
  bad "live fixture q-001 (rc=$LIVE_RC)"
fi

# D68: all golden cases, not only q-001, must still be answerable from the live wiki.
set +e
"$CHECK" --root "$REPO_ROOT" --cases "$CASES" --check-cases >/dev/null
CASES_RC=$?
set -e
if [ "$CASES_RC" -eq 0 ]; then
  ok "golden set matches the wiki (all cases)"
else
  bad "golden set drifted from the wiki (rc=$CASES_RC; run $CHECK --check-cases)"
fi

echo "=== kb-smoke-eval summary: PASS=$PASS FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ]
