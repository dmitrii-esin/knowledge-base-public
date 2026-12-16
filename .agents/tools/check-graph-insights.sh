#!/usr/bin/env bash
# check-graph-insights.sh
# Report-only graph health signals for /wiki-lint (G1 + soft G6 UNCITED).
# Never gates a commit; always exits 0. Findings are maintenance candidates.
#
# Codes:
#   ISOLATE     wiki/nodes/*.md with fewer than GRAPH_SIBLING_MIN unique outbound links to other nodes
#   MAP-NO-DIAGRAM  wiki/maps/*-map.md without a fenced mermaid block (pre-commit blocks staged ones)
#   BRIDGE      node whose outbound links touch 2+ distinct *-map / maps/* domains
#   SPARSE-HUB  wiki/maps/*-map.md with fewer than GRAPH_SPARSE_MIN outbound links to nodes
#   UNCITED     wiki/nodes/*.md never mentioned by any map hub wikilink (soft G6)
#   ARTIFACT-RATIO  preserve_structure nodes / all nodes, plus DISTILL-CANDIDATE
#                   (verbatim nodes with the most inbound links and no Distilled line)
#
# Usage: .agents/tools/check-graph-insights.sh
# Env:   GRAPH_SPARSE_MIN  minimum node links on a map hub (default 5)
#        GRAPH_SIBLING_MIN minimum outbound node links per node (default 3)
#
# Exit:  always 0 (report-only).

# -h/--help prints this header and exits before any action (2026-09-21 audit: --help used to run the real action).
case "${1:-}" in -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; exit 0 ;; esac

# Uses `set -uo` instead of `set -euo` so grep/checker failures don't abort the script prematurely
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$REPO_ROOT" || exit 0

SPARSE_MIN="${GRAPH_SPARSE_MIN:-5}"
case "$SPARSE_MIN" in
  ''|*[!0-9]*) SPARSE_MIN=5 ;;
esac
SIBLING_MIN="${GRAPH_SIBLING_MIN:-3}"
case "$SIBLING_MIN" in
  ''|*[!0-9]*) SIBLING_MIN=3 ;;
esac

NODES_DIR="wiki/nodes"
MAPS_GLOB="wiki/maps/*-map.md"

ISOLATE=0
NODIAGRAM=0
BRIDGE=0
SPARSE=0
UNCITED=0
ARTIFACT=0
NODES_CHECKED=0
MAPS_CHECKED=0

TMPDIR_GI="$(mktemp -d "${TMPDIR:-/tmp}/graph-insights.XXXXXX")" || exit 0
trap 'rm -rf "$TMPDIR_GI"' EXIT

CITED="$TMPDIR_GI/cited.txt"
: >"$CITED"

# Print one normalized wikilink target per line from unfenced body (skip ![[embeds]]).
# Normalization: strip |alias and #heading; keep path prefix if present.
extract_wikilinks() {
  awk '
    BEGIN { infm = 0; infence = 0 }
    NR == 1 && /^---[ \t]*$/ { infm = 1; next }
    infm && /^---[ \t]*$/    { infm = 0; next }
    infm                      { next }
    /^(```|~~~)/              { infence = !infence; next }
    infence                   { next }
    {
      line = $0
      while (match(line, /!\[\[[^]]*\]\]/)) {
        line = substr(line, 1, RSTART - 1) substr(line, RSTART + RLENGTH)
      }
      while (match(line, /\[\[[^]]+\]\]/)) {
        ref = substr(line, RSTART + 2, RLENGTH - 4)
        sub(/[|#].*$/, "", ref)
        gsub(/^[ \t]+|[ \t]+$/, "", ref)
        if (ref != "") print ref
        line = substr(line, RSTART + RLENGTH)
      }
    }
  ' "$1"
}

# Basename of a wikilink target (maps/foo-map -> foo-map; ./nodes/x -> x).
link_basename() {
  local t="$1"
  t="${t##*/}"
  printf '%s\n' "$t"
}

# True if target resolves to a hub under wiki/maps/ (path prefix or basename match).
# Concept nodes whose id ends in -map (e.g. ddia-chapter-map) are NOT hubs.
is_map_target() {
  local t="$1" base
  case "$t" in
    maps/*|*/maps/*) return 0 ;;
  esac
  base="$(link_basename "$t")"
  [ -n "$base" ] && [ -f "wiki/maps/$base.md" ]
}

# Map domain key for BRIDGE (basename of the map file without .md).
map_domain_key() {
  local t="$1" base
  base="$(link_basename "$t")"
  printf '%s\n' "$base"
}

# True if target resolves to an existing wiki/nodes/*.md (or looks like a node slug).
is_node_target() {
  local t="$1" base
  base="$(link_basename "$t")"
  [ -z "$base" ] && return 1
  case "$base" in
    index|log) return 1 ;;
  esac
  case "$t" in
    maps/*|*/maps/*|meta/*|*/meta/*|sources/*|*/sources/*|assets/*|*/assets/*) return 1 ;;
  esac
  # Hub files under wiki/maps/ are not nodes, even if linked without maps/ prefix.
  if [ -f "wiki/maps/$base.md" ]; then
    return 1
  fi
  if [ -f "$NODES_DIR/$base.md" ]; then
    return 0
  fi
  # Dated node id form even if file missing (still "to a node" for sparse count)
  case "$base" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9]-*) return 0 ;;
  esac
  return 1
}

# --- Collect cited targets from every map hub (for UNCITED) ---
for map in $MAPS_GLOB; do
  [ -f "$map" ] || continue
  extract_wikilinks "$map" | while IFS= read -r ref; do
    [ -z "$ref" ] && continue
    link_basename "$ref"
  done
done | LC_ALL=C sort -u >"$CITED"

# --- Scan nodes: ISOLATE, BRIDGE ---
for f in "$NODES_DIR"/*.md; do
  [ -f "$f" ] || continue
  NODES_CHECKED=$((NODES_CHECKED + 1))
  base="$(basename "$f" .md)"

  LINKS_FILE="$TMPDIR_GI/links.$$.$NODES_CHECKED"
  extract_wikilinks "$f" | LC_ALL=C sort -u >"$LINKS_FILE"
  nnodes=$(while IFS= read -r ref; do
      [ -z "$ref" ] && continue
      is_node_target "$ref" || continue
      tb="$(link_basename "$ref")"
      [ "$tb" = "$base" ] || printf '%s\n' "$tb"
    done <"$LINKS_FILE" | LC_ALL=C sort -u | wc -l | tr -d ' ')

  if [ "${nnodes:-0}" -lt "$SIBLING_MIN" ]; then
    echo "ISOLATE: $f ($nnodes outbound node link$([ "$nnodes" -eq 1 ] && echo '' || echo 's'), floor $SIBLING_MIN)"
    echo "  SUGGEST: add genuine [[wikilinks]] to related sibling nodes (See also); leave it below the floor only if the domain has no real siblings."
    ISOLATE=$((ISOLATE + 1))
  fi

  DOMAINS_FILE="$TMPDIR_GI/domains.$$.$NODES_CHECKED"
  : >"$DOMAINS_FILE"
  while IFS= read -r ref; do
    [ -z "$ref" ] && continue
    if is_map_target "$ref"; then
      map_domain_key "$ref" >>"$DOMAINS_FILE"
    fi
  done <"$LINKS_FILE"
  ndomains=$(LC_ALL=C sort -u "$DOMAINS_FILE" | sed '/^$/d' | wc -l | tr -d ' ')
  if [ "${ndomains:-0}" -ge 2 ]; then
    domlist=$(LC_ALL=C sort -u "$DOMAINS_FILE" | sed '/^$/d' | tr '\n' ',' | sed 's/,$//')
    echo "BRIDGE: $f (domains: $domlist)"
    echo "  SUGGEST: keep if the note is intentionally cross-domain; otherwise pick one primary map hub and move secondary links into the body as related-context only."
    BRIDGE=$((BRIDGE + 1))
  fi

  # UNCITED: basename never appears as a map hub wikilink target
  if ! grep -Fxq "$base" "$CITED" 2>/dev/null; then
    echo "UNCITED: $f (not linked from any map hub)"
    echo "  SUGGEST: add a [[wikilink]] to this note from its domain map (or a submap); if obsolete, supersede or delete via a gated lint pass."
    UNCITED=$((UNCITED + 1))
  fi

  rm -f "$LINKS_FILE" "$DOMAINS_FILE"
done

# --- Scan map hubs: SPARSE-HUB ---
for map in $MAPS_GLOB; do
  [ -f "$map" ] || continue
  MAPS_CHECKED=$((MAPS_CHECKED + 1))
  if ! grep -q '^```mermaid' "$map"; then
    echo "MAP-NO-DIAGRAM: $map (no fenced mermaid block)"
    echo "  SUGGEST: add a Mermaid diagram showing how the domain fits together (reading path, decision flow, or how the parts relate)."
    NODIAGRAM=$((NODIAGRAM + 1))
  fi
  node_links=0
  while IFS= read -r ref; do
    [ -z "$ref" ] && continue
    if is_node_target "$ref"; then
      node_links=$((node_links + 1))
    fi
  done < <(extract_wikilinks "$map" | LC_ALL=C sort -u)

  if [ "$node_links" -lt "$SPARSE_MIN" ]; then
    echo "SPARSE-HUB: $map ($node_links node wikilink$([ "$node_links" -eq 1 ] && echo '' || echo 's'), floor $SPARSE_MIN)"
    echo "  SUGGEST: link more nodes from this map, or fold the hub into its parent map if the domain is intentionally tiny."
    SPARSE=$((SPARSE + 1))
  fi
done

# --- ARTIFACT-RATIO (report-only): verbatim share, then distill candidates ---
VERBATIM_LIST="$TMPDIR_GI/verbatim.txt"
: >"$VERBATIM_LIST"
for f in "$NODES_DIR"/*.md; do
  [ -f "$f" ] || continue
  if awk '
    NR == 1 && /^---[ \t]*$/ { fm = 1; next }
    fm && /^---[ \t]*$/ { exit }
    fm && /^preserve_structure:[ \t]*true([ \t]|#|$)/ { found = 1 }
    END { exit found ? 0 : 1 }
  ' "$f"; then
    ARTIFACT=$((ARTIFACT + 1))
    printf '%s\n' "$(basename "$f" .md)" >>"$VERBATIM_LIST"
  fi
done
if [ "$NODES_CHECKED" -gt 0 ]; then
  ART_PCT=$((ARTIFACT * 100 / NODES_CHECKED))
else
  ART_PCT=0
fi
echo "ARTIFACT-RATIO: ${ARTIFACT}/${NODES_CHECKED} (${ART_PCT}%)"

INBOUND_TSV="$TMPDIR_GI/inbound.tsv"
: >"$INBOUND_TSV"
while IFS= read -r base || [ -n "$base" ]; do
  [ -z "$base" ] && continue
  vf="$NODES_DIR/$base.md"
  if grep -q '^> Distilled:' "$vf" 2>/dev/null; then
    continue
  fi
  inbound=0
  if command -v rg >/dev/null 2>&1; then
    inbound="$(rg -l --glob '*.md' "\\[\\[${base}(\\||\\]\\])" wiki/nodes wiki/maps 2>/dev/null \
      | grep -v "/${base}\\.md$" | wc -l | tr -d ' ')"
  else
    inbound="$(grep -rl --include='*.md' "[[${base}" wiki/nodes wiki/maps 2>/dev/null \
      | grep -v "/${base}\\.md$" | wc -l | tr -d ' ')"
  fi
  printf '%s\t%s\n' "${inbound:-0}" "$vf" >>"$INBOUND_TSV"
done <"$VERBATIM_LIST"
if [ -s "$INBOUND_TSV" ]; then
  LC_ALL=C sort -nr "$INBOUND_TSV" | head -10 | while IFS= read -r row || [ -n "$row" ]; do
    [ -z "$row" ] && continue
    n="${row%%	*}"
    vf="${row#*	}"
    echo "DISTILL-CANDIDATE: $vf ($n inbound, no Distilled line)"
  done
fi

echo "---"
echo "graph-insights: $NODES_CHECKED nodes, $MAPS_CHECKED maps | ISOLATE $ISOLATE, MAP-NO-DIAGRAM $NODIAGRAM, BRIDGE $BRIDGE, SPARSE-HUB $SPARSE, UNCITED $UNCITED, ARTIFACT-RATIO ${ARTIFACT}/${NODES_CHECKED} (SIBLING floor $SIBLING_MIN, SPARSE floor $SPARSE_MIN)"
echo "Report-only: every finding includes a SUGGEST line; never a commit gate. Apply fixes only after human approval (lint loop)."
exit 0
