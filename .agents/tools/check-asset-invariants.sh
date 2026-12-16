#!/usr/bin/env bash
# check-asset-invariants.sh
# Deterministic guard for the image-and-source-original policy (AGENTS.md C1, "text-first").
# Markdown cannot force these; this can. It runs on EVERY commit (not just consolidation).
#
#   INV-ASSET-LOC  : images live ONLY in wiki/assets/ (curated) or sources/media/ (provenance);
#                    source-original documents live ONLY under sources/. A binary elsewhere fails.
#   INV-ASSET-TYPE : only durable, allowed formats may be committed at all. Video, audio, archives,
#                    executables, non-durable image formats, symlinks, and Git LFS pointers are
#                    never stored: extract A/V; convert images; commit plain blobs only.
#   INV-ASSET-SIZE : per-file ceilings keep .git lean (plain blobs, NEVER git-LFS: a live-server
#                    dependency is anti-antifragile and breaks mobile git). Raster image <= 2 MiB
#                    (SVG exempt, it is text); source document <= 10 MiB. Over ceiling -> keep the
#                    original external and reference it by link; commit the extracted .md only.
#   INV-ASSET-B64  : a base64 data-URI payload embedded in a .md file is an image asset in
#                    disguise and bypasses INV-ASSET-SIZE (found 2026-08-01: 2x28 MiB hiding in
#                    system-images.md). A data URI payload over B64_PAYLOAD_MAX chars fails even
#                    when it continues across lines; extract it or strip it, keep the prose in .md.
#
# Two modes (mirrors check-consolidation-invariants.sh):
#   --repo   (default)  Scan tracked files. Used by wiki-lint and kb check.
#   --staged            Scan `git diff --cached`. Used by the pre-commit hook.
#
# Exit 0 = clean, non-zero = one or more invariants failed.
# Checkers use `set -uo` (no `-e`) so individual grep/find failures accumulate into FAIL instead of aborting early.

set -uo pipefail

MODE="${1:---repo}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"
FAIL=0

# --- Tunable ceilings (bytes). Raise deliberately (and document why) if a real corpus needs it. ---
IMG_MAX_BYTES=2097152      # 2 MiB per raster image
DOC_MAX_BYTES=10485760     # 10 MiB per source-original document
B64_PAYLOAD_MAX=512        # payload larger than this is an embedded asset, not a tiny icon

IMAGE_EXTS="png jpg jpeg webp svg gif"
DOC_EXTS="pdf docx doc pptx ppt xlsx xls csv epub"
BLOCK_EXTS="heic tiff tif bmp psd ai sketch mp4 mov avi mkv webm mp3 m4a wav flac aac ogg zip tar gz tgz bz2 7z rar dmg iso exe dll so dylib bin"

in_set() {  # $1=needle  $2=space-delimited list
    case " $2 " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

file_size() {  # $1=path ; staged blob size in --staged mode, working-tree size otherwise
    case "$MODE" in
        --staged|staged) git cat-file -s ":$1" 2>/dev/null || echo 0 ;;
        *)               wc -c < "$1" 2>/dev/null | tr -d ' ' || echo 0 ;;
    esac
}

file_content() {  # $1=path ; staged blob content in --staged mode, working-tree otherwise
    case "$MODE" in
        --staged|staged) git cat-file -p ":$1" 2>/dev/null ;;
        *)               cat "$1" 2>/dev/null ;;
    esac
}

file_mode() {  # $1=path ; index mode (120000 is a symlink)
    git ls-files -s -- "$1" | awk 'NR == 1 { print $1 }'
}

is_lfs_pointer() {  # $1=path ; governed assets must be plain git blobs
    local first=""
    IFS= read -r first < <(file_content "$1") || true
    case "$first" in
        "version https://git-lfs.github.com/spec/v1"*) return 0 ;;
        *) return 1 ;;
    esac
}

has_large_base64_payload() {
    awk -v max="$B64_PAYLOAD_MAX" '
        function consume(text,    i, c) {
            for (i = 1; i <= length(text); i++) {
                c = substr(text, i, 1)
                if (c ~ /[A-Za-z0-9+\/=]/) count++
                else if (c ~ /[[:space:]]/) continue
                else { continuing=0; return }
                if (count > max) { found=1; return }
            }
            continuing=1
        }
        {
            if (found) next
            lower=tolower($0)
            marker=index(lower, ";base64,")
            data=index(lower, "data:")
            if (marker && data && data < marker) {
                count=0
                consume(substr($0, marker + 8))
            } else if (continuing) {
                consume($0)
            }
        }
        END { exit found ? 0 : 1 }
    '
}

check_file() {
    local f="$1" ext sz mode
    case "$f" in
        *.*) ext="$(printf '%s' "${f##*.}" | tr '[:upper:]' '[:lower:]')" ;;
        *)   ext="" ;;
    esac
    [ -z "$ext" ] && return 0   # extensionless (.gitkeep, LICENSE) -> text/other, allowed

    if in_set "$ext" "$IMAGE_EXTS"; then
        mode="$(file_mode "$f")"
        if [ "$mode" = "120000" ]; then
            echo "FAIL [INV-ASSET-TYPE]: symlink used for governed image: $f"
            echo "               Assets must be self-contained plain git blobs, never filesystem links."
            FAIL=1
        elif is_lfs_pointer "$f"; then
            echo "FAIL [INV-ASSET-TYPE]: Git LFS pointer used for governed image: $f"
            echo "               Assets must be self-contained plain git blobs, never Git LFS pointers."
            FAIL=1
        fi
        case "$f" in
            wiki/assets/*|sources/media/*) : ;;
            *)
                echo "FAIL [INV-ASSET-LOC]: image outside an asset dir: $f"
                echo "               Images live ONLY in wiki/assets/ (curated) or sources/media/ (provenance)."
                FAIL=1 ;;
        esac
        if [ "$ext" != "svg" ]; then
            sz="$(file_size "$f")"
            if [ "${sz:-0}" -gt "$IMG_MAX_BYTES" ]; then
                echo "FAIL [INV-ASSET-SIZE]: image $f is ${sz} bytes (> ${IMG_MAX_BYTES})."
                echo "               Optimize it (bin/optimize-image.sh) or keep the original external."
                FAIL=1
            fi
        fi
    elif in_set "$ext" "$DOC_EXTS"; then
        mode="$(file_mode "$f")"
        if [ "$mode" = "120000" ]; then
            echo "FAIL [INV-ASSET-TYPE]: symlink used for governed source document: $f"
            echo "               Source originals must be self-contained plain git blobs, never filesystem links."
            FAIL=1
        elif is_lfs_pointer "$f"; then
            echo "FAIL [INV-ASSET-TYPE]: Git LFS pointer used for governed source document: $f"
            echo "               Source originals must be self-contained plain git blobs, never Git LFS pointers."
            FAIL=1
        fi
        case "$f" in
            sources/*) : ;;
            *)
                echo "FAIL [INV-ASSET-LOC]: source document outside sources/: $f"
                echo "               Original documents are retained as provenance ONLY under sources/."
                FAIL=1 ;;
        esac
        sz="$(file_size "$f")"
        if [ "${sz:-0}" -gt "$DOC_MAX_BYTES" ]; then
            echo "FAIL [INV-ASSET-SIZE]: document $f is ${sz} bytes (> ${DOC_MAX_BYTES})."
            echo "               Keep the original external and reference it by link; commit the extracted .md only."
            FAIL=1
        fi
    elif in_set "$ext" "$BLOCK_EXTS"; then
        echo "FAIL [INV-ASSET-TYPE]: never-stored binary type .$ext: $f"
        echo "               Extract A/V to a transcript; convert heic/tiff/bmp to png/jpg; never commit archives/executables."
        FAIL=1
    elif [ "$ext" = "md" ]; then
        if file_content "$f" | has_large_base64_payload; then
            case "$f" in
                wiki/*)
                    echo "FAIL [INV-ASSET-B64]: base64 data-URI payload embedded in markdown: $f"
                    echo "               An embedded base64 image is an asset in disguise and bypasses the size ceilings."
                    echo "               Extract it to wiki/assets/ or sources/media/ (bin/optimize-image.sh) or strip it; prose stays in .md."
                    FAIL=1
                    ;;
                *)
                    if [ "$MODE" = "--staged" ] || [ "$MODE" = "staged" ]; then
                        echo "FAIL [INV-ASSET-B64]: base64 data-URI payload staged in markdown: $f"
                        echo "               Do not commit new embedded base64. Extract to an asset dir or strip it."
                        FAIL=1
                    else
                        echo "  [report] INV-ASSET-B64 $f: base64 data-URI in existing provenance (staged commits still block)"
                    fi
                    ;;
            esac
        fi
    fi
    # else: text/other (html, txt, json, sh, yml, ...) -> allowed, no checks.
}

LIST_TMP="$(mktemp)"
trap 'rm -f "$LIST_TMP"' EXIT

case "$MODE" in
    --staged|staged)
        echo "Checking asset invariants (staged commit)..."
        if ! git diff --cached --name-only -z --diff-filter=ACMR >"$LIST_TMP"; then
            echo "FAIL [INV-ASSET]: unable to list staged files (git diff failed)." >&2
            exit 1
        fi
        ;;
    --repo|repo)
        echo "Checking asset invariants (repo state)..."
        if ! git ls-files -z >"$LIST_TMP"; then
            echo "FAIL [INV-ASSET]: unable to list tracked files (git ls-files failed)." >&2
            exit 1
        fi
        ;;
    *) echo "Usage: $0 [--repo|--staged]" >&2; exit 2 ;;
esac

while IFS= read -r -d '' f; do
    [ -z "$f" ] && continue
    check_file "$f"
done < "$LIST_TMP"

if [ "$FAIL" -eq 0 ]; then
    echo "PASS: asset invariants clean (images/docs in allowed locations, within size ceilings, no banned binaries)."
fi

exit $FAIL
