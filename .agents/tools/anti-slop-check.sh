#!/usr/bin/env bash
# anti-slop-check.sh
# Deterministic pre-gate for banned punctuation and tokens.
#
# Exemptions (quoted or preserved source, not vault-authored prose):
#   - Fenced code blocks (``` or ~~~), inline `code` spans, and the generated
#     `<!-- kb-recent:begin ... -->` index block (which mirrors journal paragraphs
#     and preserve-structure titles already governed on their own nodes)
#   - As-is / preserve-structure nodes: frontmatter `preserve_structure: true`
#     or a `preserve-structure` tag. Real human prose kept verbatim by
#     `wiki-ingest --as-is` must not be rewritten to satisfy this gate.
#   - Journal nodes, the human's own words (D61, D109): tagged `journal`, or in wiki/nodes/
#     and linked from a map whose frontmatter says `journal: true` (the same discovery
#     hollow-node-check.sh and check-verbatim-edits.py use). A `third-party` tag wins (D65).
#     Human, 2026-10-04: personal notes are never checked for AI slop or enhanced with AI
#     text unless the human asks.
# See SOUL.md sections 1 and 3.

set -euo pipefail

TARGET="${1:-wiki}"
FAIL=0
SKIPPED=0

if [ ! -e "$TARGET" ]; then
    echo "FAIL: anti-slop target does not exist: $TARGET" >&2
    exit 1
fi

echo "Running anti-slop checks on $TARGET (fenced blocks, code spans, preserve-structure and journal nodes exempt)..."

# Banned tokens. Keep the pattern simple to avoid catastrophic backtracking. A hyphen counts as
# part of the word (D79): "non-essential" is not the filler word "essential", and flagging it
# pushed a Distilled block into a line the verbatim gate then would not let anyone correct.
TOKENS='(?<![\w-])(delve|tapestry|fostering|foster|furthermore|moreover|crucial|essential|seamless|robust|leverage|realm|embark|testament|boasts|unleash|elevate)(?![\w-])|(?<![\w-])(in summary|in conclusion|navigate the landscape|dive into|it.s worth noting|in today.s world|here is|here.s a|i hope this helps|let.s|let me)(?![\w-])'

# True when the file's YAML frontmatter marks it as as-is preserved structure.
#
# F11: frontmatter is only frontmatter when the document OPENS with it. Treating the
# first `---` anywhere as the opening fence meant a file with no frontmatter that used
# `---` as a horizontal rule, and later said "preserve-structure" in prose, exempted
# itself from every banned-token check. No wiki/ node was affected (every node opens with
# frontmatter on line 1), but docs/ and playbooks/ are checked with the same function.
is_preserve_structure() {
    local f="$1"
    awk '
        BEGIN { fm = 0 }
        NR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
        NR == 1 { exit }
        fm == 1 && /^---[[:space:]]*$/ { exit }
        fm == 1 {
            if ($0 ~ /^preserve_structure:[[:space:]]*true([[:space:]]|#.*)?$/) found = 1
            if ($0 ~ /(^|[^-[:alnum:]])preserve-structure([^-[:alnum:]]|$)/) found = 1
        }
        END { exit(found ? 0 : 1) }
    ' "$f"
}

# Basenames linked from every map flagged `journal: true`. Keep in lockstep with
# hollow-node-check.sh and check-verbatim-edits.py journal_node_stems.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
JOURNAL_STEMS="$(
    for m in "$REPO_ROOT"/wiki/maps/*.md; do
        [ -f "$m" ] || continue
        awk 'NR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
             fm && /^---[[:space:]]*$/ { exit }
             fm && /^journal:[[:space:]]*true[[:space:]]*$/ { found = 1 }
             END { exit(found ? 0 : 1) }' "$m" || continue
        grep -o '\[\[[^]|#]*' "$m" | sed 's/^\[\[//; s|.*/||'
    done | sort -u
)"

# Frontmatter tag test (only when the document opens with frontmatter): 0 when tags name $2.
has_tag() {
    awk -v tag="$2" '
        NR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
        NR == 1 { exit }
        fm && /^---[[:space:]]*$/ { exit }
        fm && /^tags:/ {
            line = $0; sub(/^tags:[[:space:]]*/, "", line); gsub(/[][ \t]/, "", line)
            n = split(line, parts, ",")
            for (i = 1; i <= n; i++) if (parts[i] == tag) found = 1
        }
        END { exit(found ? 0 : 1) }
    ' "$1"
}

has_non_me_author() {
    awk '
        NR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
        NR == 1 { exit }
        fm && /^---[[:space:]]*$/ { exit }
        fm && /^author:[[:space:]]*(ai|other)([[:space:]]|#.*)?$/ { found = 1 }
        END { exit(found ? 0 : 1) }
    ' "$1"
}

is_journal_node() {
    local f="$1"
    has_tag "$f" third-party && return 1
    has_non_me_author "$f" && return 1
    has_tag "$f" journal && return 0
    case "$f" in */wiki/nodes/*|wiki/nodes/*) ;; *) return 1 ;; esac
    [ -n "$JOURNAL_STEMS" ] && printf '%s\n' "$JOURNAL_STEMS" | grep -qxF "$(basename "$f" .md)"
}

STRIPPED="$(mktemp)"
trap 'rm -f "$STRIPPED"' EXIT
: > "$STRIPPED"

while IFS= read -r -d '' f; do
    if is_preserve_structure "$f"; then
        echo "SKIP: preserve-structure $f"
        SKIPPED=$((SKIPPED + 1))
        continue
    fi
    if is_journal_node "$f"; then
        echo "SKIP: journal $f"
        SKIPPED=$((SKIPPED + 1))
        continue
    fi
    awk -v f="$f" '
        /^[[:space:]]*(```|~~~)/ { infence = !infence; next }
        /^[[:space:]]*<!-- kb-recent:begin/ { inrecent = 1; next }
        /^[[:space:]]*<!-- kb-recent:end/ { inrecent = 0; next }
        infence || inrecent { next }
        {
            line = $0
            gsub(/`[^`]*`/, "", line)
            printf "%s:%d:%s\n", f, NR, line
        }
    ' "$f" >> "$STRIPPED" || true
done < <(find "$TARGET" -name '*.md' -type f -print0 | sort -z)

if [ "$SKIPPED" -gt 0 ]; then
    echo "Exempted $SKIPPED preserve-structure or journal file(s)."
fi

# Prefer rg --pcre2, but only when that flag actually works. Some packaged
# ripgreps (notably some GitHub Actions images) ship without PCRE2; using
# `if command -v rg` alone then skips both checks and reports a false PASS.
# KB_SLOP_FORCE_PERL=1 forces the perl path so the smoke suite can test it on a Mac (D111).
RG_PCRE2=0
if [ "${KB_SLOP_FORCE_PERL:-0}" != 1 ] && command -v rg >/dev/null 2>&1 && printf 'a\n' | rg --pcre2 -q 'a' 2>/dev/null; then
    RG_PCRE2=1
fi

if [ "$RG_PCRE2" -eq 1 ]; then
    # ripgrep (no -n: each line already carries file:line)
    if rg --pcre2 '[\x{2014}\x{2013}]' "$STRIPPED"; then
        echo "FAIL: banned dashes found"
        FAIL=1
    fi
    if rg -i --pcre2 "$TOKENS" "$STRIPPED"; then
        echo "FAIL: banned token found"
        FAIL=1
    fi
else
    # fallback: perl for dashes and token word boundaries (portable; avoids ERE \b).
    # -CSD decodes the input as UTF-8; without it perl reads bytes, never matches U+2013 or
    # U+2014, and CI (no PCRE2) passed em dashes the Mac failed (D111).
    # Capture once: `perl | grep -q` under pipefail turns false when grep exits first.
    DASH_HITS="$(perl -CSD -ne 'print if /[\x{2013}\x{2014}]/' "$STRIPPED")"
    if [ -n "$DASH_HITS" ]; then
        printf '%s\n' "$DASH_HITS"
        echo "FAIL: banned dashes found"
        FAIL=1
    fi
    TOKEN_HITS="$(perl -CSD -ne 'print if /(?<![\w-])(delve|tapestry|fostering|foster|furthermore|moreover|crucial|essential|seamless|robust|leverage|realm|embark|testament|boasts|unleash|elevate)(?![\w-])|(?<![\w-])(in summary|in conclusion|navigate the landscape|dive into|it.s worth noting|in today.s world|here is|here.s a|i hope this helps|let.s|let me)(?![\w-])/i' "$STRIPPED")"
    if [ -n "$TOKEN_HITS" ]; then
        printf '%s\n' "$TOKEN_HITS"
        echo "FAIL: banned token found"
        FAIL=1
    fi
fi

if [ $FAIL -eq 0 ]; then
    echo "PASS: tokens and punctuation clean"
fi

exit $FAIL
