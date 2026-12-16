#!/usr/bin/env bash
# check-journal-maps.sh
# Guards the journal discovery contract (AGENTS.md "Session start", TODO #18).
#
# Loops must DISCOVER the journal from `journal: true` frontmatter, never hard-code a map path.
# Two ways that silently breaks, both of which this checker turns into a hard failure:
#   JOURNAL-EMPTY  no map carries the flag, so every journal-first search returns nothing
#   JOURNAL-ORPHAN the flagged maps exist but reach no node files, so the search set is empty
# It also REPORTS (never fails on) a playbook that still names a map path literally.

#
# --staged (what the pre-commit hook passes, D88) reads the maps and the node list from the
# index, so the verdict is about the commit, not about unstaged files on disk.

set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT" || exit 1

STAGED=0
case "${1:-}" in
    --staged) STAGED=1 ;;
    "") ;;
    *) echo "usage: $0 [--staged]" >&2; exit 2 ;;
esac

if [ "$STAGED" -eq 1 ]; then
    echo "Checking journal-map discovery (staged commit)..."
    maps=$(git ls-files -- 'wiki/maps/*.md' | while read -r m; do
        git show ":$m" 2>/dev/null | grep -qx 'journal: true' && echo "$m"; done)
    if [ -z "$maps" ]; then
        echo "FAIL [JOURNAL-EMPTY]: no staged map under wiki/maps/ carries 'journal: true'."
        echo "  Every journal-first search in wiki-query and wiki-emerge would return nothing."
        exit 1
    fi
    nodes=$(printf '%s\n' "$maps" | while read -r m; do [ -n "$m" ] && git show ":$m" | grep -o '\[\[[^]|#]*'; done \
        | sed 's/^.*\[\[//' | sort -u \
        | while read -r n; do f="wiki/nodes/$(basename "$n").md"; git cat-file -e ":$f" 2>/dev/null && echo "$f"; done | sort -u)
    n_maps=$(printf '%s\n' "$maps" | grep -c . || true)
    n_nodes=$(printf '%s\n' "$nodes" | grep -c . || true)
    if [ "$n_nodes" -eq 0 ]; then
        echo "FAIL [JOURNAL-ORPHAN]: $n_maps flagged map(s) reach 0 staged node files."
        exit 1
    fi
    bad_author=0
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        fm="$(git show ":$f" 2>/dev/null | awk 'NR == 1 && /^---[[:space:]]*$/ { fm = 1; next } fm && /^---[[:space:]]*$/ { fm = 0; next } fm { print }')"
        printf '%s\n' "$fm" | grep -qE '^tags:.*([[ ,]third-party[],]|third-party$)' && continue
        a="$(printf '%s\n' "$fm" | awk '/^author:[[:space:]]*/ { sub(/^author:[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); gsub(/^["'\'']|["'\'']$/, ""); print; exit }')"
        if [ "$a" = "ai" ] || [ "$a" = "other" ]; then
            echo "FAIL [JOURNAL-AUTHOR]: $f is on a journal: true map with author: $a (journal holds own words: me or me-rewrite)."
            bad_author=1
        fi
    done <<< "$nodes"
    [ "$bad_author" -eq 0 ] || exit 1
    echo "PASS [JOURNAL]: $n_maps journal map(s) reach $n_nodes node file(s) (staged)."
    exit 0
fi

echo "Checking journal-map discovery (repo state)..."

# Some CI images ship without ripgrep. Without this guard an absent rg reads as an empty
# flag set and the checker blocks the commit with a wrong diagnosis (JOURNAL-EMPTY).
# Same fail-loudly-not-falsely stance as anti-slop-check.sh and content-hash.sh.
# KB_NO_RG=1 forces the fallback so the smoke test can pin it without touching PATH.
if [ -z "${KB_NO_RG:-}" ] && command -v rg >/dev/null 2>&1; then
    jgrep() { rg -l '^journal: true$' "$@"; }
    lgrep() { rg -o '\[\[[^|\]#]+' "$@"; }
    hgrep() { rg -n 'wiki/maps/[a-z0-9-]+-map\.md' "$@"; }
    hfilter() { rg -v "$1"; }
else
    echo "  note: ripgrep not installed; using grep fallbacks."
    jgrep() { grep -l -x 'journal: true' "$@"; }
    lgrep() { grep -o '\[\[[^]|#]*' "$@"; }  # ']' first: POSIX bracket literal
    hgrep() { grep -rn -E 'wiki/maps/[a-z0-9-]+-map\.md' "$@"; }
    hfilter() { grep -v "$1"; }
fi

maps=$(jgrep wiki/maps/*.md 2>/dev/null || true)
if [ -z "$maps" ]; then
    echo "FAIL [JOURNAL-EMPTY]: no map under wiki/maps/ carries 'journal: true'."
    echo "  Every journal-first search in wiki-query and wiki-emerge would return nothing."
    echo "  Add 'journal: true' to the frontmatter of each map that is part of the journal."
    exit 1
fi

# lgrep is a shell function, so it must stay in-process: xargs would spawn a subprocess
# that has never heard of it. Keep the path list in the pipe, never in an unquoted variable.
nodes=$(printf '%s\n' "$maps" | while read -r m; do [ -n "$m" ] && lgrep "$m"; done \
    | sed 's/^.*\[\[//' | sort -u \
    | while read -r n; do f="wiki/nodes/$(basename "$n").md"; [ -f "$f" ] && echo "$f"; done | sort -u)
n_maps=$(printf '%s\n' "$maps" | grep -c . || true)
n_nodes=$(printf '%s\n' "$nodes" | grep -c . || true)

if [ "$n_nodes" -eq 0 ]; then
    echo "FAIL [JOURNAL-ORPHAN]: $n_maps flagged map(s) reach 0 node files."
    echo "  The journal-first search set is empty. Check the wikilinks on those maps."
    exit 1
fi
bad_author=0
while IFS= read -r f; do
    [ -n "$f" ] || continue
    fm="$(awk 'NR == 1 && /^---[[:space:]]*$/ { fm = 1; next } fm && /^---[[:space:]]*$/ { exit } fm { print }' "$f")"
    printf '%s\n' "$fm" | grep -qE '^tags:.*([[ ,]third-party[],]|third-party$)' && continue
    a="$(printf '%s\n' "$fm" | awk '/^author:[[:space:]]*/ { sub(/^author:[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); gsub(/^["'\'']|["'\'']$/, ""); print; exit }')"
    if [ "$a" = "ai" ] || [ "$a" = "other" ]; then
        echo "FAIL [JOURNAL-AUTHOR]: $f is on a journal: true map with author: $a (journal holds own words: me or me-rewrite)."
        bad_author=1
    fi
done <<< "$nodes"
[ "$bad_author" -eq 0 ] || exit 1

# Report-only: a playbook that still hard-codes a map path is the bug TODO #18 fixed.
# Scan every schema surface, not just playbooks/: .agents/SOUL.md carried the coupling past
# the 4.1.0 sweep precisely because this scan could not see it.
# wiki-eval.md is exempt: its map paths are golden-set fixtures, not a loop's search set.
hits=$(hgrep playbooks/ .agents/ .claude/commands/ 2>/dev/null | hfilter '<name>' | hfilter 'wiki-eval\.md:' | hfilter 'query-golden' | hfilter 'check-eval-faithfulness' | hfilter 'SOUL\.md:.*prompts-map' | hfilter '\.agents/memory/' || true)
if [ -n "$hits" ]; then
    echo "REPORT [JOURNAL-HARDCODE]: a playbook names a map path literally; prefer discovery."
    printf '%s\n' "$hits" | sed 's/^/    /'
fi

echo "PASS [JOURNAL]: $n_maps journal map(s) reach $n_nodes node file(s)."
exit 0
