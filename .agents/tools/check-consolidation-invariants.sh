#!/usr/bin/env bash
# check-consolidation-invariants.sh
# Deterministic guard for the consolidation failures that markdown cannot prevent:
#   INV-MOVE   : a consolidated capture must be MOVED to inbox/processed/, never left
#                (or re-added) at the inbox top level. Catches "log says moved, file still there".
#   INV-ATOMIC : a consolidation commit touches ONLY wiki/, sources/, inbox/ . Catches the
#                non-atomic bundle (e.g. docs/ audit reports riding along in one commit).
#   INV-RECENT : the recent block must match the files. The pre-commit hook refreshes it
#                (`kb-wiki.py recent --stage`) on any node, map, or index change; this
#                checker still fails a consolidation whose staged block is stale.
#
# Two modes:
#   --repo    (default)  Scan the working tree / committed state. Used by wiki-lint and kb check.
#   --staged             Scan `git diff --cached`. Used by the pre-commit hook.
#
# Exit 0 = clean, non-zero = one or more invariants failed.

# Uses `set -uo` instead of `set -euo` so grep/checker failures don't abort the script prematurely
set -uo pipefail

MODE="${1:---repo}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"
FAIL=0

# Paths a consolidation commit is allowed to touch.
is_allowed_path() {
    case "$1" in
        wiki/*|sources/*|inbox/*) return 0 ;;
        *) return 1 ;;
    esac
}

has_consolidate_log_line() {
    # Log line format: ## [YYYY-MM-DD] consolidate | <summary>
    git diff --cached -U0 -- wiki/log.md 2>/dev/null \
        | grep -E '^\+' | grep -qE '^\+#+ \[[0-9-]+\] +consolidate +\|'
}

looks_like_consolidation() {
    # Staged wiki + inbox together is the consolidation transaction shape
    # (ingest stages sources+inbox without wiki; lint may touch wiki without inbox).
    local staged="$1"
    printf '%s\n' "$staged" | grep -qE '^wiki/' || return 1
    printf '%s\n' "$staged" | grep -qE '^inbox/' || return 1
    return 0
}

worktree_top_level_captures() {
    shopt -s nullglob
    local f
    for f in inbox/*.md; do
        printf '%s\n' "$f"
    done
    shopt -u nullglob
}

repo_check() {
    echo "Checking consolidation invariants (repo state)..."

    # INV-MOVE (repo): any capture still at the inbox top level whose basename already
    # appears in wiki/log.md is a botched move — the log claims it was consolidated but
    # the file was never moved to processed/.
    shopt -s nullglob
    local pending=0
    for f in inbox/*.md; do
        pending=$((pending + 1))
        local base
        base="$(basename "$f")"
        if [ -f wiki/log.md ] && grep -qF -- "$base" wiki/log.md; then
            echo "FAIL [INV-MOVE]: $f is still at inbox top level but is already referenced in wiki/log.md."
            echo "               A consolidated capture must be: git mv $f inbox/processed/$base"
            FAIL=1
        fi
    done
    shopt -u nullglob

    if [ "$pending" -gt 0 ] && [ "$FAIL" -eq 0 ]; then
        echo "INFO: $pending capture(s) pending at inbox top level (not yet consolidated). This is fine."
    fi

    # INV-RECENT (repo): wiki/index.md recent absorbed items list must be up to date.
    if [ -f wiki/index.md ] && ! python3 "$REPO_ROOT/bin/kb-wiki.py" recent --check >/dev/null 2>&1; then
        echo "FAIL [INV-RECENT]: wiki/index.md recent absorbed items list is out of date."
        echo "               Update with: bin/kb-wiki.py recent --write"
        FAIL=1
    fi

    if [ "$FAIL" -eq 0 ]; then
        echo "PASS: inbox/log consistent (no capture claimed-consolidated but left behind)."
    fi
}

staged_check() {
    echo "Checking consolidation invariants (staged commit)..."

    local list_tmp staged="" p
    list_tmp="$(mktemp)"
    if ! git diff --cached --name-only -z >"$list_tmp"; then
        echo "FAIL [INV-ATOMIC]: unable to list staged files (git diff failed)." >&2
        rm -f "$list_tmp"
        FAIL=1
        return
    fi
    while IFS= read -r -d '' p; do
        [ -z "$p" ] && continue
        staged="${staged}${p}"$'\n'
    done < "$list_tmp"
    rm -f "$list_tmp"

    local has_log=0
    if has_consolidate_log_line; then
        has_log=1
    fi

    local looks=0
    if looks_like_consolidation "$staged"; then
        looks=1
    fi

    if [ "$looks" -eq 1 ] && [ "$has_log" -eq 0 ]; then
        echo "FAIL [INV-LOG]: staged wiki/ + inbox/ changes look like a consolidation, but wiki/log.md"
        echo "               has no new '## [YYYY-MM-DD] consolidate | ...' line."
        echo "               Append the log line (or unstage unrelated paths). Omitting it used to"
        echo "               disable INV-MOVE / INV-ATOMIC entirely."
        FAIL=1
        # Still run move/atomic checks so the human sees the full picture.
    fi

    if [ "$has_log" -eq 0 ] && [ "$looks" -eq 0 ]; then
        echo "PASS: not a consolidation commit (no staged consolidate log line and no wiki+inbox pair); invariants N/A."
        return
    fi

    # INV-MOVE (staged): no capture may be staged at the inbox TOP LEVEL.
    local topcaptures
    topcaptures="$(printf '%s\n' "$staged" | grep -E '^inbox/[^/]+\.md$' || true)"
    if [ -n "$topcaptures" ]; then
        echo "FAIL [INV-MOVE]: consolidation commit stages capture(s) at the inbox top level:"
        printf '%s\n' "$topcaptures" | sed 's/^/               /'
        echo "               Move each with: git mv inbox/X.md inbox/processed/X.md (use bin/wiki-finalize-consolidation.sh)."
        FAIL=1
    fi

    # INV-MOVE (worktree): any remaining top-level capture must leave with the pass.
    local leftover
    leftover="$(worktree_top_level_captures)"
    if [ -n "$leftover" ]; then
        echo "FAIL [INV-MOVE]: consolidation commit leaves capture(s) at the inbox top level in the worktree:"
        printf '%s\n' "$leftover" | sed 's/^/               /'
        echo "               Move each with bin/wiki-finalize-consolidation.sh before committing."
        FAIL=1
    fi

    # INV-ATOMIC (staged): every staged path must be under wiki/ , sources/ , or inbox/ .
    local stray=""
    while IFS= read -r p; do
        [ -z "$p" ] && continue
        if ! is_allowed_path "$p"; then
            stray="${stray}${p}"$'\n'
        fi
    done <<< "$staged"
    if [ -n "$stray" ]; then
        echo "FAIL [INV-ATOMIC]: consolidation commit bundles paths outside wiki/ sources/ inbox/ :"
        printf '%s' "$stray" | sed 's/^/               /'
        echo "               Split unrelated changes (docs/, playbooks/, bin/, .agents/, README) into their own commit."
        FAIL=1
    fi

    # INV-RECENT (staged): wiki/index.md recent absorbed items list must be up to date.
    if [ -f wiki/index.md ]; then
        if ! python3 "$REPO_ROOT/bin/kb-wiki.py" recent --check --staged; then
            echo "FAIL [INV-RECENT]: staged wiki/index.md recent absorbed items list is out of date."
            echo "               Update with: bin/kb-wiki.py recent --write && git add wiki/index.md"
            FAIL=1
        fi
    fi

    if [ "$FAIL" -eq 0 ]; then
        echo "PASS: consolidation commit is atomic and all captures were moved to processed/."
    fi
}

case "$MODE" in
    --repo|repo)     repo_check ;;
    --staged|staged) staged_check ;;
    *)
        echo "Usage: $0 [--repo|--staged]" >&2
        exit 2
        ;;
esac

exit $FAIL
