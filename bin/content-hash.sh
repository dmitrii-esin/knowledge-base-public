#!/usr/bin/env bash
# content-hash.sh — deterministic SHA256 of a file; lookup prior content_hash: records.
# Bash 3.2 safe. Zero heavy deps (shasum / openssl / sha256sum). No GPL code.
#
# Usage:
#   bin/content-hash.sh <file>              print hex digest (stdout only)
#   bin/content-hash.sh --guide <file>      digest on stdout; lookup hint on stderr
#   bin/content-hash.sh --lookup <hash>     grep content_hash: in inbox/, inbox/processed/,
#                                           and sources/; print matching paths; exit 0 if
#                                           any match, 1 if none
#   bin/content-hash.sh -h|--help           usage
#
# Optional helper for playbooks/wiki-ingest.md (content-hash skip). When used, store the
# digest in capture frontmatter as content_hash: <sha256>. Fingerprinting is optional —
# ingest may skip this step entirely.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

usage() {
  cat <<'EOF'
usage:
  bin/content-hash.sh <file>
  bin/content-hash.sh --guide <file>
  bin/content-hash.sh --lookup <hash>
EOF
}

# Normalize to lowercase hex; strip optional 0x / whitespace / quotes.
normalize_hash() {
  printf '%s' "$1" | sed -e 's/["'\'']//g' -e 's/[[:space:]]//g' -e 's/^0[xX]//' | tr 'A-F' 'a-f'
}

# Print SHA256 hex of a file to stdout. Prefer shasum (macOS), then openssl, then sha256sum.
file_sha256() {
  local f="$1" out
  if command -v shasum >/dev/null 2>&1; then
    out="$(shasum -a 256 "$f" | awk '{print $1}')"
  elif command -v openssl >/dev/null 2>&1; then
    out="$(openssl dgst -sha256 "$f" | awk '{print $NF}')"
  elif command -v sha256sum >/dev/null 2>&1; then
    out="$(sha256sum "$f" | awk '{print $1}')"
  else
    echo "ERROR: need shasum, openssl, or sha256sum" >&2
    return 1
  fi
  normalize_hash "$out"
}

lookup_hash() {
  local hash="$1" pat found=0
  hash="$(normalize_hash "$hash")"
  if ! printf '%s' "$hash" | grep -Eq '^[0-9a-f]{64}$'; then
    echo "ERROR: --lookup expects a 64-char hex SHA256 (got: $hash)" >&2
    return 1
  fi
  # Match content_hash: <digest> with optional quotes / spacing (YAML frontmatter).
  pat="content_hash:[[:space:]]*[\"']?${hash}[\"']?"

  # Collect existing search roots (tolerate a missing dir on a sparse checkout).
  roots=""
  for d in inbox inbox/processed sources; do
    [ -d "$d" ] || continue
    roots="$roots $d"
  done
  if [ -z "$roots" ]; then
    return 1
  fi

  # Prefer ripgrep; fall back to grep -R. Only markdown (captures + converted sources).
  # shellcheck disable=SC2086
  if command -v rg >/dev/null 2>&1; then
    if rg -l --glob '*.md' -e "$pat" $roots 2>/dev/null; then
      found=1
    fi
  else
    for d in $roots; do
      if grep -RIl --include='*.md' -E "$pat" "$d" 2>/dev/null; then
        found=1
      fi
    done
  fi

  if [ "$found" -eq 1 ]; then
    return 0
  fi
  return 1
}

MODE=""
FILE=""
HASH=""

case "${1:-}" in
  -h|--help)
    usage
    exit 0
    ;;
  --lookup)
    MODE="lookup"
    HASH="${2:-}"
    if [ -z "$HASH" ]; then
      usage >&2
      exit 2
    fi
    ;;
  --guide)
    MODE="guide"
    FILE="${2:-}"
    if [ -z "$FILE" ]; then
      usage >&2
      exit 2
    fi
    ;;
  "")
    usage >&2
    exit 2
    ;;
  -*)
    echo "ERROR: unknown option: $1" >&2
    usage >&2
    exit 2
    ;;
  *)
    MODE="hash"
    FILE="$1"
    ;;
esac

case "$MODE" in
  lookup)
    if lookup_hash "$HASH"; then
      exit 0
    fi
    exit 1
    ;;
  hash|guide)
    if [ ! -f "$FILE" ]; then
      echo "ERROR: not a file: $FILE" >&2
      exit 1
    fi
    DIGEST="$(file_sha256 "$FILE")"
    printf '%s\n' "$DIGEST"
    if [ "$MODE" = "guide" ]; then
      echo "lookup prior captures: bin/content-hash.sh --lookup $DIGEST" >&2
      echo "(searches content_hash: in inbox/, inbox/processed/, sources/)" >&2
    fi
    exit 0
    ;;
  *)
    echo "ERROR: internal mode bug: $MODE" >&2
    exit 2
    ;;
esac
