#!/usr/bin/env bash
# optimize-image.sh: shrink a raster image IN PLACE so it fits the vault asset ceiling (<= 2 MiB),
# using only macOS built-ins (sips) so there is no dependency to rot. Optional stronger compressors
# (oxipng, jpegoptim) are used ONLY if already installed; this script never installs anything.
# Antifragile by design: degrades to sips-only, and is a convenience, never required to commit.
#
# Run it on the vault COPY of an image (wiki/assets/ or sources/media/), never on your sole original.
# SVG is passed through untouched (it is text). Usage: bin/optimize-image.sh <image> [max-dimension-px]
# heic/tiff/bmp are not vault formats: convert first, e.g. sips -s format png in.heic --out out.png
# (or -s format jpeg for photos), then run this on the result.

set -euo pipefail

IMG="${1:?usage: optimize-image.sh <image> [max-dimension-px]  (edits in place; run on a copy)}"
MAXDIM="${2:-1600}"
[ -f "$IMG" ] || { echo "not a file: $IMG" >&2; exit 1; }

ext="$(printf '%s' "${IMG##*.}" | tr '[:upper:]' '[:lower:]')"
[ "$ext" = "svg" ] && { echo "svg is text; nothing to optimize: $IMG"; exit 0; }

before="$(wc -c < "$IMG" | tr -d ' ')"
# D99: sips re-encodes, and an already small or well-compressed PNG can come out LARGER. Keep a
# copy and put it back if the result grew.
ORIG="$(mktemp "${TMPDIR:-/tmp}/optimize-image.XXXXXX")"
trap 'rm -f "$ORIG"' EXIT
cp -p "$IMG" "$ORIG"

# Downscale so the larger dimension is <= MAXDIM (sips never upscales). macOS built-in, zero deps.
if command -v sips >/dev/null 2>&1; then
  if ! sips --resampleHeightWidthMax "$MAXDIM" "$IMG" >/dev/null 2>&1; then
    echo "ERROR: sips failed to resample $IMG" >&2
    exit 1
  fi
else
  echo "WARN: sips not found; skipping resize (macOS built-in normally)." >&2
fi

# Optional lossless/near-lossless squeeze, only if the tool is already present.
case "$ext" in
    png)
      if command -v oxipng >/dev/null 2>&1; then
        oxipng -o2 --strip safe "$IMG" >/dev/null 2>&1 || echo "WARN: oxipng failed; keeping sips output" >&2
      fi
      ;;
    jpg|jpeg)
      if command -v jpegoptim >/dev/null 2>&1; then
        jpegoptim --strip-all --max=85 "$IMG" >/dev/null 2>&1 || echo "WARN: jpegoptim failed; keeping sips output" >&2
      fi
      ;;
esac

after="$(wc -c < "$IMG" | tr -d ' ')"
if [ "${after:-0}" -gt "$before" ]; then
  cp -p "$ORIG" "$IMG"
  echo "kept original $IMG: the optimized copy was larger (${after} > ${before} bytes)"
  after="$before"
else
  echo "optimized $IMG: ${before} -> ${after} bytes (ceiling 2097152)"
fi
if [ "${after:-0}" -gt 2097152 ]; then
  echo "ERROR: $IMG is still ${after} bytes (> 2 MiB). Re-export smaller, raise max-dimension down, or keep external." >&2
  exit 1
fi
