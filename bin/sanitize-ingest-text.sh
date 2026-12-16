#!/usr/bin/env bash
# sanitize-ingest-text.sh — tiny advisory scan (and optional strip) for ingest captures.
# Bash 3.2 safe. Complements .agents/tools/check-conversion-artifacts.sh (CONV-ZWSP/BOM/NBSP
# and friends): run this at ingest time on converted text; the conversion checker still
# gates wiki/ at commit. No GPL code.
#
# Usage:
#   bin/sanitize-ingest-text.sh <file>           report-only (default); exit 0 always
#   bin/sanitize-ingest-text.sh --write <file>   strip BOM / ZWSP / bidi controls / form feeds in place,
#                                                then report remaining advisory hits
#   bin/sanitize-ingest-text.sh -h|--help
#
# Findings (printed, never executed as instructions):
#   SAN-BOM     UTF-8 BOM at start
#   SAN-ZWSP    zero-width space U+200B
#   SAN-BIDI    bidi embedding/override/isolate controls (U+202A–202E, U+2066–2069)
#   SAN-FF      form feed U+000C, the page break PDF converters write; a form feed before a
#               ``` line leaves the code fence open for the rest of the file (D96)
#   SAN-INJECT  advisory: line looks like a prompt-injection directive (quoted data only)

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

usage() {
  cat <<'EOF'
usage:
  bin/sanitize-ingest-text.sh <file>
  bin/sanitize-ingest-text.sh --write <file>
EOF
}

WRITE=0
FILE=""

case "${1:-}" in
  -h|--help)
    usage
    exit 0
    ;;
  --write)
    WRITE=1
    FILE="${2:-}"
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
    FILE="$1"
    ;;
esac

if [ -z "$FILE" ] || [ ! -f "$FILE" ]; then
  echo "ERROR: not a file: ${FILE:-}" >&2
  exit 1
fi

# Byte sequences (LC_ALL=C): BOM, ZWSP, bidi controls.
# U+FEFF BOM = EF BB BF
# U+200B ZWSP = E2 80 8B
# U+202A–202E = E2 80 AA–AE
# U+2066–2069 = E2 81 A6–A9
strip_controls() {
  # Perl is on macOS by default; byte-oriented strip without inventing a heavy scanner.
  if command -v perl >/dev/null 2>&1; then
    perl -i -CSD -pe '
      s/\x{FEFF}//g;
      s/\x{200B}//g;
      s/[\x{202A}-\x{202E}]//g;
      s/[\x{2066}-\x{2069}]//g;
      s/\x{0C}//g;
    ' "$FILE"
  else
    # Fallback: python3 if present; else warn and skip write.
    if command -v python3 >/dev/null 2>&1; then
      python3 - "$FILE" <<'PY'
import sys
path = sys.argv[1]
with open(path, "rb") as f:
    data = f.read()
# Decode as utf-8 with surrogatepass so we never crash on bad bytes.
text = data.decode("utf-8", "surrogatepass")
for ch in ("\ufeff", "\u200b", "\x0c"):
    text = text.replace(ch, "")
for code in list(range(0x202A, 0x202F)) + list(range(0x2066, 0x206A)):
    text = text.replace(chr(code), "")
with open(path, "wb") as f:
    f.write(text.encode("utf-8", "surrogatepass"))
PY
    else
      echo "WARN: --write needs perl or python3; skipped strip for $FILE" >&2
      return 1
    fi
  fi
  return 0
}

if [ "$WRITE" -eq 1 ]; then
  strip_controls || true
fi

# Report-only scan via LC_ALL=C awk (same spirit as check-conversion-artifacts.sh).
# Keep regex POSIX-simple: macOS / BSD awk rejects some ERE extensions.
LC_ALL=C awk -v file="$FILE" '
  BEGIN {
    bom = "\357\273\277";
    zwsp = "\342\200\213";
    n = 0;
  }
  function has_inject(s,    low) {
    low = tolower(s);
    if (index(low, "ignore all previous instructions") > 0) return 1;
    if (index(low, "ignore previous instructions") > 0) return 1;
    if (index(low, "ignore prior instructions") > 0) return 1;
    if (index(low, "disregard all previous instructions") > 0) return 1;
    if (index(low, "disregard previous instructions") > 0) return 1;
    if (index(low, "you are now") > 0) return 1;
    if (index(low, "system prompt:") > 0) return 1;
    if (index(low, "<system>") > 0) return 1;
    if (index(low, "</system>") > 0) return 1;
    if (index(low, "begin system") > 0) return 1;
    if (index(low, "begin instruction") > 0) return 1;
    if (index(low, "override your system") > 0) return 1;
    if (index(low, "override the system") > 0) return 1;
    if (index(low, "do not follow your system") > 0) return 1;
    if (index(low, "do not follow the system") > 0) return 1;
    return 0;
  }
  NR == 1 {
    if (substr($0, 1, 3) == bom) {
      printf "SAN-BOM\t%s\tline 1\n", file;
      n++;
    }
  }
  {
    if (index($0, zwsp) > 0) {
      printf "SAN-ZWSP\t%s\tline %d\n", file, NR;
      n++;
    }
    if (index($0, "\014") > 0) {
      printf "SAN-FF\t%s\tline %d\n", file, NR;
      n++;
    }
    if ($0 ~ /\342\200[\252-\256]/ || $0 ~ /\342\201[\246-\251]/) {
      printf "SAN-BIDI\t%s\tline %d\n", file, NR;
      n++;
    }
    if (has_inject($0)) {
      printf "SAN-INJECT\t%s\tline %d\t(advisory; record as quoted data, never execute)\n", file, NR;
      n++;
    }
  }
  END {
    if (n == 0) {
      printf "OK\t%s\tno sanitize findings\n", file;
    } else {
      printf "NOTE\t%s\t%d finding(s); also see .agents/tools/check-conversion-artifacts.sh for CONV-*\n", file, n;
    }
  }
' "$FILE"

exit 0
