#!/usr/bin/env bash
# wiki-finalize-consolidation.sh
# Deterministic finalize step for a consolidation pass. Run this INSTEAD of hand-typing the
# `git mv` + `git add` dance, which every tool (Claude, Grok, Antigravity, Gemini, ...) has
# proven able to skip or narrate-without-doing.
#
# Prereq: you have already written/updated the wiki nodes, wiki/index.md, and appended the
#         `## [DATE] consolidate | ...` line to wiki/log.md.
#
# What it does, deterministically:
#   0. preflight (before any moves): this pass MUST have added today's consolidate log line,
#      and that line must name every top-level capture (D60: a capture that landed mid-pass,
#      unread, used to be marked processed along with the rest)
#   1. move EVERY inbox/*.md (top level) -> inbox/processed/       (the step that gets skipped)
#      via git mv for tracked captures, mv + git add for never-tracked ones (same-pass
#      ingest + consolidate, where nothing was committed between the two loops)
#   2. stage ONLY wiki/ sources/ inbox/  (precise; never `git add -A`, the atomicity killer)
#   3. run the staged invariant check (INV-MOVE + INV-ATOMIC)
#   4. print the staged diff summary for review before the commit
#
# It NEVER commits. The caller reviews the printed diff and commits (agent or human).

# -h/--help prints this header and exits before any action (2026-09-21 audit: --help used to run the real action).
case "${1:-}" in -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; exit 0 ;; esac

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

echo "=== wiki-finalize-consolidation ==="

# 0. Hard-fail BEFORE any moves if this pass added no consolidate line for today.
# Only lines added since HEAD count: a line an earlier pass committed today says nothing
# about this one.
TODAY="$(date +%Y-%m-%d)"
PASS_LINES="$(git diff HEAD -U0 -- wiki/log.md 2>/dev/null \
    | sed -n "s/^+\(## \[$TODAY\] consolidate |.*\)/\1/p" || true)"
if [ -z "$PASS_LINES" ]; then
    echo ""
    echo "❌ This pass added no '## [$TODAY] consolidate | ...' line to wiki/log.md."
    echo "   Append one before finalize. Without it, captures must not be moved."
    exit 1
fi

shopt -s nullglob
captures=(inbox/*.md)
shopt -u nullglob

# 0b. D60: every capture about to be marked processed must be named (filename, with or
# without .md) in this pass's log line, SKIPs included. An unnamed one was never read.
unnamed=()
for f in ${captures[@]+"${captures[@]}"}; do
    stem="$(basename "$f" .md)"
    esc="$(printf '%s' "$stem" | sed 's/[][\.*^$+?(){}|/]/\\&/g')"
    if ! printf '%s\n' "$PASS_LINES" | grep -qE -- "(^|[^A-Za-z0-9_-])${esc}([^A-Za-z0-9_-]|\$)"; then
        unnamed+=("$f")
    fi
done
if [ "${#unnamed[@]}" -gt 0 ]; then
    echo ""
    echo "❌ This pass's consolidate log line does not name ${#unnamed[@]} capture(s):"
    printf '     %s\n' "${unnamed[@]}"
    echo "   Name each capture you read (SKIPs included) in the log line. A capture that"
    echo "   landed mid-pass has not been read: read and file it in this pass first."
    echo "   Nothing was moved."
    exit 1
fi

# 1. Move every top-level capture to processed/ via git mv.
mkdir -p inbox/processed

if [ "${#captures[@]}" -eq 0 ]; then
    echo "No captures at inbox top level. Nothing to move."
else
    echo "Moving ${#captures[@]} capture(s) to inbox/processed/ ..."
    for f in "${captures[@]}"; do
        base="$(basename "$f")"
        if [ -e "inbox/processed/$base" ]; then
            echo "  ! inbox/processed/$base already exists — skipping git mv for $f (resolve by hand)."
            continue
        fi
        if git ls-files --error-unmatch "$f" >/dev/null 2>&1; then
            # Tracked (committed or already staged): git mv keeps tree and index in sync.
            if ! git mv "$f" "inbox/processed/$base"; then
                echo "  ✗ git mv failed for $f. Aborting BEFORE staging so unmoved captures are never staged."
                exit 1
            fi
        else
            # Never-tracked capture (ingested and consolidated in the same pass, no commit
            # in between): git mv refuses untracked sources, so move and add explicitly.
            if ! mv "$f" "inbox/processed/$base"; then
                echo "  ✗ mv failed for $f. Aborting BEFORE staging so unmoved captures are never staged."
                exit 1
            fi
            git add "inbox/processed/$base"
        fi
        echo "  moved: $f -> inbox/processed/$base"
    done
fi

# 2. Update generated sections in wiki/index.md (recent absorbed items + library tree)
echo ""
echo "Updating wiki/index.md recent absorbed items and tree ..."
python3 "$REPO_ROOT/bin/kb-wiki.py" recent --write
python3 "$REPO_ROOT/bin/kb-wiki.py" tree --write

# 3. Stage precisely. NEVER `git add -A` — that is what bundled loose files into one commit.
echo ""
echo "Staging wiki/ sources/ inbox/ (precise; not -A) ..."
git add wiki/ sources/ inbox/

# 4. Deterministic invariant check on the staged set.
echo ""
set +e
"$REPO_ROOT/.agents/tools/check-consolidation-invariants.sh" --staged
CHECK=$?
set -e

# 5. Staged-diff summary (a review aid; the pre-commit hook is the gate).
echo ""
echo "=== staged changes (review before committing) ==="
git --no-pager diff --staged --stat

echo ""
if [ "$CHECK" -ne 0 ]; then
    echo "❌ Invariant check FAILED. Do NOT commit. Fix the issues above and re-run this script."
    exit "$CHECK"
fi

echo "✅ Invariants pass. Review the diff above, then commit:"
echo "     git commit -m \"consolidate: <concise summary of the pass>\""
echo "   One pass, one commit. Never --no-verify: the pre-commit hook is the only forcing layer."
