#!/usr/bin/env bash
# Compare the intake tools in bin/intake-tools.txt with what is installed (D94).
#   ./bin/intake-tools.sh check    # one line per tool; exit 1 only when a required tool is missing
#   ./bin/intake-tools.sh record   # write the installed versions into the file (after an upgrade)
# A version that differs from the tested one is a WARN, never a failure: the file records what was
# tested, it does not lock anything. markitdown is reported at the version bin/markitdown runs.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PINS="${KB_INTAKE_TOOLS_FILE:-$REPO_ROOT/bin/intake-tools.txt}"
CMD="${1:-check}"

# First version-looking token of a command's first output line.
first_version() {
    head -1 | grep -Eo '[0-9]+(\.[0-9]+)+' | head -1
}

installed_version() {
    case "$1" in
        defuddle)   command -v defuddle >/dev/null 2>&1 && defuddle --version 2>/dev/null | first_version ;;
        markitdown) awk '$1 == "markitdown" { print $2 }' "$PINS" ;;
        uv)         command -v uv >/dev/null 2>&1 && uv --version 2>/dev/null | first_version ;;
        yt-dlp)     command -v yt-dlp >/dev/null 2>&1 && yt-dlp --version 2>/dev/null | first_version ;;
        node)       command -v node >/dev/null 2>&1 && node --version 2>/dev/null | first_version ;;
        pandoc)     command -v pandoc >/dev/null 2>&1 && pandoc --version 2>/dev/null | first_version ;;
        tesseract)  command -v tesseract >/dev/null 2>&1 && tesseract --version 2>&1 | first_version ;;
        poppler)    command -v pdftotext >/dev/null 2>&1 && pdftotext -v 2>&1 | first_version ;;
        ffmpeg)     command -v ffmpeg >/dev/null 2>&1 && ffmpeg -version 2>/dev/null | first_version ;;
        *)          return 0 ;;
    esac
}

# markitdown is "installed" when uv can run it; the version is the pin bin/markitdown passes.
present() {
    case "$1" in
        markitdown) command -v uvx >/dev/null 2>&1 ;;
        *) [ -n "$(installed_version "$1" || true)" ] ;;
    esac
}

case "$CMD" in
    check)
        echo "Intake tools ($PINS):"
        missing=0
        while read -r tool tested required install; do
            case "$tool" in ''|\#*) continue ;; esac
            if ! present "$tool"; then
                if [ "$required" = yes ]; then
                    echo "  FAIL $tool missing (required). Install: $install"
                    missing=1
                else
                    echo "  WARN $tool missing (optional). Install: $install"
                fi
                continue
            fi
            have="$(installed_version "$tool" || true)"
            if [ "$have" = "$tested" ]; then
                echo "  OK   $tool $have"
            else
                echo "  WARN $tool $have installed, $tested tested. Convert a sample, then ./bin/intake-tools.sh record"
            fi
        done < "$PINS"
        exit "$missing"
        ;;
    record)
        tmp="$(mktemp)"
        while IFS= read -r line; do
            read -r tool tested required install <<< "$line" || true
            case "$tool" in ''|\#*|markitdown) printf '%s\n' "$line" >> "$tmp"; continue ;; esac
            have="$(installed_version "$tool" || true)"
            if [ -n "$have" ] && [ "$have" != "$tested" ]; then
                printf '%-11s %-12s %-4s %s\n' "$tool" "$have" "$required" "$install" >> "$tmp"
                echo "  $tool: $tested -> $have"
            else
                printf '%s\n' "$line" >> "$tmp"
            fi
        done < "$PINS"
        mv "$tmp" "$PINS"
        echo "Recorded. markitdown changes by hand: edit its version in $PINS."
        ;;
    *)
        echo "usage: $0 check|record" >&2
        exit 2
        ;;
esac
