#!/usr/bin/env bash
# check-self-containment.sh
#
# Enforces the vault's self-containment rule: the knowledge base MUST stand on its own and
# never depend on data that lives outside the repo. An image is either extracted and stored
# beside the text, or replaced by a textual summary, a markdown table, or a Mermaid diagram.
# A link to somewhere else is provenance, never the carrier of the knowledge.
#
# Codes:
#   SELF-HOTLINK  (BLOCKING in wiki/)  an embedded image whose src is an http(s)/file/abs path.
#   SELF-DEADREF  (BLOCKING in wiki/)  an embedded image whose relative path does not resolve.
#   SELF-EXTURL   (report-only)        count of external URLs in prose.
#   SELF-LINKONLY (BLOCKING in wiki/)  a node whose knowledge is only external links.
#
# Image syntax covered: inline Markdown, Obsidian image embeds, HTML img src.
# Reference-style Markdown images are not checked (documented limitation).
#
# Two-tier: wiki/ gates the commit; sources/inbox report-only when staged.
#
# Usage:
#   check-self-containment.sh --staged   # staged files only (pre-commit)
#   check-self-containment.sh --repo     # wiki/ product gate (wiki-lint, kb check)
#
# Uses `set -uo` (no `-e`) so findings can accumulate instead of aborting on the first grep miss.

set -uo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO_ROOT" || exit 1

MODE="${1:---repo}"
BLOCK=0

file_content() {
    case "$MODE" in
        --staged) git cat-file -p ":$1" 2>/dev/null ;;
        *)        cat "$1" 2>/dev/null ;;
    esac
}

# Collapse a/b/../c to a/c so git cat-file paths match the index/HEAD.
canon_repo_path() {
    local rest="$1" seg result=""
    rest="${rest#./}"
    while [ -n "$rest" ]; do
        case "$rest" in
            */*) seg="${rest%%/*}"; rest="${rest#*/}" ;;
            *)   seg="$rest"; rest="" ;;
        esac
        case "$seg" in
            ''|.) ;;
            ..)  result="${result%/*}" ;;
            *)   if [ -z "$result" ]; then result="$seg"; else result="$result/$seg"; fi ;;
        esac
    done
    printf '%s\n' "$result"
}

path_exists() {
    local p
    p="$(canon_repo_path "$1")"
    case "$MODE" in
        --staged)
            # Staged blob, else already-committed HEAD path (assets often unchanged).
            git cat-file -e ":$p" 2>/dev/null || git cat-file -e "HEAD:$p" 2>/dev/null
            ;;
        *) [ -e "$p" ] || [ -e "$1" ] ;;
    esac
}

# Emit image refs (one per line) from a markdown file via a single awk pass.
# Avoids slurping multi-MB provenance into bash strings.
stream_image_refs() {
    local f="$1"
    file_content "$f" | awk '
        /^[[:space:]]*(```|~~~)/ { inf = !inf; next }
        inf { next }
        {
            # Inline code spans show the syntax, they embed nothing (D82): drop them first.
            src = $0
            gsub(/``([^`]|`[^`])*``/, "", src)
            gsub(/`[^`]*`/, "", src)
            line = src
            # Alt text may hold one level of brackets ("Dynamo [4],"); `[^]]*` stopped at the
            # first `]`, so such an embed was never resolved (D80).
            while (match(line, /!\[([^][]|\[[^][]*\])*\]\([^)]+\)/)) {
                ref = substr(line, RSTART, RLENGTH)
                sub(/^!\[([^][]|\[[^][]*\])*\]\(/, "", ref)
                sub(/\)$/, "", ref)
                sub(/[[:space:]]+"[^"]*"$/, "", ref)
                print ref
                line = substr(line, RSTART + RLENGTH)
            }
            line = src
            while (match(line, /!\[\[[^]]+\]\]/)) {
                ref = substr(line, RSTART, RLENGTH)
                sub(/^!\[\[/, "", ref)
                sub(/\]\]$/, "", ref)
                sub(/\|.*$/, "", ref)
                lower = tolower(ref)
                if (lower ~ /\.(png|jpe?g|webp|gif|svg)$/ || lower ~ /(^|\/)(assets|media)\//)
                    print ref
                line = substr(line, RSTART + RLENGTH)
            }
            line = src
            while (match(tolower(line), /<img[ \t][^>]*src[ \t]*=[ \t]*("[^"]*"|'\''[^'\'']*'\''|[^ \t>]+)/)) {
                # Re-match on original line for case-preserving extract
                if (match(line, /[sS][rR][cC][ \t]*=[ \t]*("[^"]*"|'\''[^'\'']*'\''|[^ \t>]+)/)) {
                    ref = substr(line, RSTART, RLENGTH)
                    sub(/^[sS][rR][cC][ \t]*=[ \t]*/, "", ref)
                    gsub(/^["'\'']|["'\'']$/, "", ref)
                    print ref
                }
                break
            }
        }
    '
}

resolve_image_ref() {
    local f="$1" ref="$2" clean dir
    clean="${ref%%#*}"
    clean="${clean%%\?*}"
    case "$clean" in
        http://*|https://*|file:*|/*|\~/*|[A-Za-z]:[\\/]*) return 1 ;;
        '') return 0 ;;
    esac
    dir="$(dirname "$f")"
    if path_exists "$dir/$clean" || path_exists "$clean"; then
        return 0
    fi
    case "$clean" in
        assets/*) path_exists "wiki/$clean" && return 0 ;;
        media/*)  path_exists "sources/$clean" && return 0 ;;
    esac
    return 1
}

LIST_TMP="$(mktemp)"
trap 'rm -f "$LIST_TMP"' EXIT

case "$MODE" in
  --staged)
    if ! git diff --cached --name-only -z --diff-filter=ACMR -- '*.md' >"$LIST_TMP"; then
      echo "FAIL [SELF]: unable to list staged markdown (git diff failed)." >&2
      exit 1
    fi
    ;;
  --repo)
    if ! find wiki -name '*.md' -type f -print0 2>/dev/null >"$LIST_TMP"; then
      : >"$LIST_TMP"
    fi
    ;;
  *) echo "usage: $0 [--staged|--repo]" >&2; exit 2 ;;
esac

echo "Checking self-containment (${MODE#--} state)..."
if [ ! -s "$LIST_TMP" ]; then
  echo "PASS [SELF]: no markdown files in scope."
  exit 0
fi

HOTLINK=0; DEADREF=0; EXTURL=0; LINKONLY=0

while IFS= read -r -d '' f; do
    [ -z "$f" ] && continue
    case "$MODE" in --repo) [ -f "$f" ] || continue ;; esac
    case "$f" in wiki/*) GATED=1 ;; *) GATED=0 ;; esac

    while IFS= read -r path; do
        [ -z "$path" ] && continue
        case "$path" in
            http://*|https://*|file:*|/*|\~/*|[A-Za-z]:[\\/]*)
                HOTLINK=$((HOTLINK+1))
                if [ "$GATED" = "1" ]; then
                    echo "  SELF-HOTLINK $f: embedded image loaded from outside the repo: $path" >&2
                    BLOCK=1
                else
                    echo "  [report] SELF-HOTLINK $f: $path"
                fi
                ;;
            data:*|'#'*) ;;
            *)
                if ! resolve_image_ref "$f" "$path"; then
                    DEADREF=$((DEADREF+1))
                    if [ "$GATED" = "1" ]; then
                        echo "  SELF-DEADREF $f: embedded image does not resolve in ${MODE#--} state: $path" >&2
                        BLOCK=1
                    else
                        echo "  [report] SELF-DEADREF $f: $path"
                    fi
                fi
                ;;
        esac
    done < <(stream_image_refs "$f")

    n="$(file_content "$f" | awk '/^[[:space:]]*(```|~~~)/{inf=!inf; next} !inf{print}' \
          | grep -oE 'https?://[^ )>"]+' | wc -l | tr -d ' ')"
    EXTURL=$((EXTURL+n))

    if [ "$GATED" = "1" ] && [ "$n" -ge 3 ]; then
        stripped="$(file_content "$f" | awk 'NR==1 && $0=="---" {fm=1; next} fm && $0=="---" {fm=0; next} fm{next} {print}')"
        held="$(printf '%s\n' "$stripped" \
                 | sed -E 's#https?://[^ )>"]+##g; s#\[\[[^]]*\]\]##g' \
                 | tr -cd '[:alnum:][:space:]' | tr -s '[:space:]' ' ' | wc -c | tr -d ' ')"
        urlchars="$(printf '%s\n' "$stripped" | grep -oE 'https?://[^ )>"]+' | tr -d '[:space:]' | wc -c | tr -d ' ')"
        total=$(( held + urlchars ))
        [ "$total" -lt 1 ] && total=1
        pct=$(( urlchars * 100 / total ))
        if [ "$held" -lt 400 ] || [ "$pct" -ge 25 ]; then
            LINKONLY=$((LINKONLY+1))
            echo "  SELF-LINKONLY $f: $n external URLs, only $held chars of knowledge under them, URLs are ${pct}% of the body" >&2
            BLOCK=1
        fi
    fi
done < "$LIST_TMP"

if [ "$MODE" = "--staged" ]; then
    DELETED_TMP="$(mktemp)"
    if ! git diff --cached --name-status -z --diff-filter=DR >"$DELETED_TMP"; then
      echo "FAIL [SELF]: unable to list staged deletions (git diff failed)." >&2
      rm -f "$DELETED_TMP"
      exit 1
    fi
    # name-status -z: records are status\0path\0 (or status\0old\0new\0 for renames).
    while IFS= read -r -d '' status; do
        IFS= read -r -d '' path1 || break
        old=""
        case "$status" in
            D) old="$path1" ;;
            R*)
              old="$path1"
              IFS= read -r -d '' path2 || true
              ;;
        esac
        case "$old" in
            wiki/assets/*|sources/media/*) ;;
            *) continue ;;
        esac
        oldbase="${old##*/}"
        while IFS= read -r -d '' f; do
            [ -z "$f" ] && continue
            while IFS= read -r path; do
                [ -z "$path" ] && continue
                clean="${path%%#*}"; clean="${clean%%\?*}"
                if [ "$clean" = "$old" ] || [ "${clean##*/}" = "$oldbase" ]; then
                    DEADREF=$((DEADREF+1))
                    echo "  SELF-DEADREF $f: staged deletion/rename leaves an image reference to $old" >&2
                    BLOCK=1
                    break 2
                fi
            done < <(stream_image_refs "$f")
        done < <(git ls-files -z -- 'wiki/*.md' 'wiki/nodes/*.md' 'wiki/maps/*.md' 'wiki/meta/*.md' 'wiki/index.md' 'wiki/log.md')
    done < "$DELETED_TMP"
    rm -f "$DELETED_TMP"
fi

echo "---"
echo "self-containment: hotlinked images $HOTLINK, dead image refs $DEADREF, external URLs $EXTURL (report-only), link-only nodes $LINKONLY"

if [ "$BLOCK" = "1" ]; then
    cat >&2 <<'EOM'
FAIL [SELF]: wiki/ depends on data outside the repo.
  The knowledge base must stand alone.
  For SELF-HOTLINK / SELF-DEADREF, fix by one of:
    - extract the image and commit it to wiki/assets/ (bin/optimize-image.sh, <= 2 MiB), then embed the local path with alt text; or
    - replace the image with a textual summary, a markdown table, or a Mermaid diagram, which is PREFERRED for anything diagram-able.
  For SELF-LINKONLY, there are exactly two acceptable outcomes and no third:
    - ABSORB the knowledge into the node as text, a table or a Mermaid diagram, so it survives losing internet access; or
    - SKIP the artifact entirely and record the decision in TODO.md.
  Do NOT create a pointer node, and do NOT use a '> Stub:' body to park a list of URLs.
  A link is legitimate only as provenance beside content the vault already holds in full.
EOM
    exit 1
fi

echo "PASS [SELF]: wiki/ is self-contained (no hotlinked or dead image embeds, no link-only nodes)."
exit 0
