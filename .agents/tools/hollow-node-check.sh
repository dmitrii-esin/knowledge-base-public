#!/usr/bin/env bash
# hollow-node-check.sh
# Deterministic density floor for wiki nodes (R0 of the T9 density repair).
#
# A node is HOLLOW when its stripped prose is under the threshold (default 400
# characters). Stripping removes: YAML frontmatter, headings, fenced code
# blocks, inline code spans, wikilinks/markdown links, list markers, and
# blockquote structure lines (> Stub:/Supersedes:/Tension:). What remains is
# the prose that actually teaches something.
#
# Exemptions (not vault-authored prose, or a deliberate thin node):
#   - As-is / preserve-structure nodes: frontmatter `preserve_structure: true`
#     or a `preserve-structure` tag. Same exemption as anti-slop-check.sh.
#     Rewriting a verbatim --as-is body to hit 400 chars would destroy the loop.
#   - A body line starting '> Stub: <reason>' with a non-empty reason. Per
#     AGENTS.md absorb-or-skip, this is the sanctioned dataset-shape/purpose
#     carve-out (or other explicit thin-hub reasons), never a parking lot for
#     external URL lists.
#   - Journal nodes, the human's own words (D109, human 2026-10-04: "My personal
#     notes is my personal notes, they should not be checked ... or enhanced with
#     AI generated content automatically unless I asked"). A journal node is
#     tagged `journal`, or sits in wiki/nodes/ and is linked from a map whose
#     frontmatter says `journal: true` (the discovery check-verbatim-edits.py and
#     wiki-query use). A node tagged `third-party` is never a journal node (D65).
#     The floor is for agent-authored notes; a living journal note starts small,
#     and padding it to pass this check is what D109 removed.
#
# Usage: .agents/tools/hollow-node-check.sh [file-or-dir ...]
#        (default target: wiki/nodes)
#        HOLLOW_THRESHOLD=400 overrides the floor.
# Exit:  1 if any unmarked hollow node found, else 0.

set -euo pipefail

THRESHOLD="${HOLLOW_THRESHOLD:-400}"
if [ $# -gt 0 ]; then TARGETS=("$@"); else TARGETS=(wiki/nodes); fi

HOLLOW=0
STUBS=0
PRESERVED=0
JOURNAL=0
CHECKED=0
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# Basenames linked from every map flagged `journal: true`. Keep in lockstep with
# anti-slop-check.sh and check-verbatim-edits.py journal_node_stems.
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

# Frontmatter tag test: 0 when the tags line names $2.
has_tag() {
  awk -v tag="$2" '
    NR == 1 && /^---[[:space:]]*$/ { fm = 1; next }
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

# True when the file's YAML frontmatter marks it as as-is preserved structure.
# Keep in lockstep with anti-slop-check.sh is_preserve_structure.
is_preserve_structure() {
  local f="$1"
  awk '
    BEGIN { fm = 0 }
    /^---[[:space:]]*$/ {
      if (fm == 0) { fm = 1; next }
      exit
    }
    fm == 1 {
      if ($0 ~ /^preserve_structure:[[:space:]]*true([[:space:]]|#.*)?$/) found = 1
      if ($0 ~ /(^|[^-[:alnum:]])preserve-structure([^-[:alnum:]]|$)/) found = 1
    }
    END { exit(found ? 0 : 1) }
  ' "$f"
}

while IFS= read -r -d '' f; do
  [ -z "$f" ] && continue
  CHECKED=$((CHECKED + 1))
  if is_preserve_structure "$f"; then
    PRESERVED=$((PRESERVED + 1))
    continue
  fi
  if is_journal_node "$f"; then
    JOURNAL=$((JOURNAL + 1))
    continue
  fi
  if reason="$(grep -E '^> *Stub:[[:space:]]*.+' "$f" | head -1)"; then
    stub_text="$(printf '%s' "$reason" | sed -E 's/^> *Stub:[[:space:]]*//')"
    if [ -n "$stub_text" ]; then
      STUBS=$((STUBS + 1))
      continue
    fi
  fi
  CHARS=$(awk '
    BEGIN { infm = 0; infence = 0; total = 0 }
    NR == 1 && /^---[ \t]*$/ { infm = 1; next }
    infm && /^---[ \t]*$/    { infm = 0; next }
    infm                      { next }
    /^(```|~~~)/              { infence = !infence; next }
    infence                   { next }
    /^#/                      { next }
    /^> *(Stub|Supersedes|Tension):/ { next }
    {
      line = $0
      gsub(/!?\[\[[^\]]*\]\]/, "", line)
      gsub(/\[[^\]]*\]\([^)]*\)/, "", line)
      gsub(/`[^`]*`/, "", line)
      gsub(/^[ \t]*[-*+] /, "", line)
      gsub(/^[ \t]*[0-9]+\. /, "", line)
      gsub(/^[ \t]*> */, "", line)
      gsub(/[ \t]+/, " ", line)
      gsub(/^[ \t.,;:|-]+/, "", line)
      gsub(/[ \t.,;:|-]+$/, "", line)
      if (line ~ /[[:alnum:]]/) total += length(line)
    }
    END { print total }
  ' "$f")
  if [ "$CHARS" -lt "$THRESHOLD" ]; then
    echo "HOLLOW: $f ($CHARS prose chars, floor $THRESHOLD)"
    HOLLOW=$((HOLLOW + 1))
  fi
done < <(find "${TARGETS[@]}" -type f -name '*.md' -print0 2>/dev/null | LC_ALL=C sort -z)

if [ "$CHECKED" -eq 0 ]; then
  echo "hollow-node-check: no markdown files under: ${TARGETS[*]}"
  exit 0
fi

echo "---"
echo "hollow-node-check: $CHECKED checked, $HOLLOW hollow, $STUBS stub-marked, $PRESERVED preserve-structure, $JOURNAL journal (floor $THRESHOLD chars)"
if [ "$HOLLOW" -gt 0 ]; then
  echo "Fix: densify the body (teach the content, do not point at it), mark a deliberate thin node with '> Stub: <reason>' (dataset-shape carve-out or explicit thin-hub reason), or keep a verbatim --as-is body under preserve_structure: true / the preserve-structure tag."
  exit 1
fi
exit 0
