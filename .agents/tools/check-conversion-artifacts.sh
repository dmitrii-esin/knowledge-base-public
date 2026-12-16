#!/usr/bin/env bash
# check-conversion-artifacts.sh
# Deterministic guard against document-conversion corruption leaking into the wiki.
# Docx/gdoc/pdf -> markdown conversion (pandoc, markitdown) leaks pandoc image attributes,
# dead media references, section anchors, escaped prose, and unicode control chars into text.
# Markdown contracts cannot force these out; this can. It promotes the inline /wiki-lint
# step-1c scan into a committed, hook-enforced gate. (Base64 payloads are a separate class,
# already covered by INV-ASSET-B64 in check-asset-invariants.sh; not repeated here.)
#
# Artifact classes (each a labeled finding line):
#   CONV-ATTR    pandoc image size attributes, e.g. ![](x){width="3in" height="2in"}
#   CONV-MEDIA   dangling media references, e.g. ](media/rId7.png) with no extracted image
#   CONV-ANCHOR  pandoc section anchors, e.g. ## Heading {#some-slug}
#   CONV-ESCAPE  escaped prose punctuation the converter leaked, e.g. \[ \] \* \_
#   CONV-ZWSP    zero-width space U+200B
#   CONV-NBSP    non-breaking space U+00A0
#   CONV-BOM     UTF-8 byte-order mark at file start (U+FEFF)
#   CONV-FF      form feed U+000C, a PDF page break; before a ``` line it leaves the fence open (D96)
#
# TWO-TIER SEVERITY (the load-bearing design point):
#   wiki/**.md            -> GATING. Any hit is a FAIL and blocks the commit (like INV-ASSET-*).
#                            The wiki is the product; it must stay permanently clean.
#   sources/** inbox/**   -> REPORT-ONLY. Findings are printed but never fail. These layers are
#                            immutable (sources/) or a frozen capture archive (inbox/processed/):
#                            they can never be "fixed", so blocking on them would wedge every commit.
#
# FENCE AWARENESS: the structural/mojibake classes (ATTR, MEDIA, ANCHOR) are scanned everywhere
# (a corrupted payload is corruption, not quotation). The whitespace/escape classes
# (ESCAPE, ZWSP, NBSP) are scanned ONLY outside ``` code fences, because a `type: prompt` node
# carries prompt text VERBATIM inside a fence (AGENTS.md), and a copy-pasted NBSP there is quotation,
# not corruption. BOM is a file-start check, independent of fences.
#
# Two modes (mirrors check-asset-invariants.sh / check-consolidation-invariants.sh):
#   --repo   (default)  Scan tracked files. Used by wiki-lint and kb check.
#   --staged            Scan `git diff --cached`. Used by the pre-commit hook.
#
# Exit 0 = no GATING (wiki) findings; non-zero = one or more wiki nodes carry conversion corruption.
# (Report-only findings in sources/inbox never affect the exit code.)
# Uses `set -uo` (no `-e`) so findings can accumulate instead of aborting on the first grep miss.

set -uo pipefail

MODE="${1:---repo}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"
FAIL=0

file_content() {  # $1=path ; staged blob content in --staged mode, working-tree otherwise
    case "$MODE" in
        --staged|staged) git cat-file -p ":$1" 2>/dev/null ;;
        *)               cat "$1" 2>/dev/null ;;
    esac
}

# Scan one markdown file. Prints findings; sets FAIL=1 only for wiki-tier hits.
scan_file() {
    local f="$1" tier out rc
    case "$f" in
        *.md) : ;;
        *) return 0 ;;
    esac
    case "$f" in
        wiki/*)            tier="wiki" ;;
        sources/*|inbox/*) tier="report" ;;
        *) return 0 ;;   # any other path is out of scope for conversion corruption
    esac

    # LC_ALL=C so awk treats content as raw bytes (multibyte NBSP/ZWSP/BOM match by byte sequence).
    out="$(file_content "$f" | LC_ALL=C awk -v tier="$tier" -v file="$f" '
        BEGIN {
            nbsp = "\302\240";        # U+00A0
            zwsp = "\342\200\213";    # U+200B
            bom  = "\357\273\277";    # U+FEFF
            found = 0;
            lab = (tier == "wiki") ? "FAIL" : "REPORT";
        }
        {
            line = $0;
            # Fence toggle (``` or ~~~ code fences). The fence line itself is not scanned.
            if (line ~ /^(```|~~~)/) { infence = !infence; next }

            # BOM: first line only.
            if (NR == 1 && substr(line, 1, 3) == bom) {
                printf "%s [CONV-BOM] %s:%d: UTF-8 byte-order mark at file start\n", lab, file, NR; found = 1;
            }
            # Structural / mojibake classes: scanned everywhere (fences included).
            if (line ~ /[{][^}]*(width|height)="[0-9.]/) {
                printf "%s [CONV-ATTR] %s:%d: pandoc image size attribute (drop the {...} block)\n", lab, file, NR; found = 1;
            }
            if (index(line, "\014") > 0) {
                printf "%s [CONV-FF] %s:%d: form feed U+000C (PDF page break; strip with bin/sanitize-ingest-text.sh --write)\n", lab, file, NR; found = 1;
            }
            if (line ~ /[]][(]media\/rId/) {
                printf "%s [CONV-MEDIA] %s:%d: dangling media/rId reference (image never extracted)\n", lab, file, NR; found = 1;
            }
            if (line ~ /[{]#[-a-zA-Z0-9_]+[}]/) {
                printf "%s [CONV-ANCHOR] %s:%d: pandoc section anchor (drop the {#slug})\n", lab, file, NR; found = 1;
            }
            # Whitespace / escape classes: OUTSIDE fenced verbatim payloads only.
            if (!infence) {
                if (line ~ /\\[][*_]/) {
                    printf "%s [CONV-ESCAPE] %s:%d: escaped prose punctuation from the converter\n", lab, file, NR; found = 1;
                }
                if (index(line, zwsp) > 0) {
                    printf "%s [CONV-ZWSP] %s:%d: zero-width space U+200B\n", lab, file, NR; found = 1;
                }
                if (index(line, nbsp) > 0) {
                    printf "%s [CONV-NBSP] %s:%d: non-breaking space U+00A0\n", lab, file, NR; found = 1;
                }
            }
        }
        END { exit (found ? 1 : 0) }
    ')"
    rc=$?

    if [ -n "$out" ]; then
        printf '%s\n' "$out"
        if [ "$tier" = "wiki" ] && [ "$rc" -ne 0 ]; then
            FAIL=1
        fi
    fi
}

LIST_TMP="$(mktemp)"
trap 'rm -f "$LIST_TMP"' EXIT

case "$MODE" in
    --staged|staged)
        echo "Checking conversion artifacts (staged commit)..."
        if ! git diff --cached --name-only -z --diff-filter=ACMR >"$LIST_TMP"; then
            echo "FAIL [CONV]: unable to list staged files (git diff failed)." >&2
            exit 1
        fi
        ;;
    --repo|repo)
        echo "Checking conversion artifacts (repo state)..."
        if ! git ls-files -z >"$LIST_TMP"; then
            echo "FAIL [CONV]: unable to list tracked files (git ls-files failed)." >&2
            exit 1
        fi
        ;;
    *) echo "Usage: $0 [--repo|--staged]" >&2; exit 2 ;;
esac

while IFS= read -r -d '' f; do
    [ -z "$f" ] && continue
    scan_file "$f"
done < "$LIST_TMP"

if [ "$FAIL" -eq 0 ]; then
    echo "PASS [CONV]: wiki/ is free of conversion artifacts (sources/inbox findings above, if any, are report-only)."
else
    echo "" >&2
    echo "BLOCKED [CONV]: conversion corruption in the wiki layer (above). Repair the node text or re-ingest the source cleanly." >&2
fi

exit $FAIL
