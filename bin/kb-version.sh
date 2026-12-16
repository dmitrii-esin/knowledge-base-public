#!/usr/bin/env bash
# kb-version.sh
# Print and maintain the vault schema/tooling version (SemVer in root VERSION).
#
# Usage (from repo root):
#   ./bin/kb-version.sh              # print version
#   ./bin/kb-version.sh show         # same
#   ./bin/kb-version.sh check        # VERSION must match nearest git tag v*
#   ./bin/kb-version.sh bump major|minor|patch
#       Writes VERSION + prepends a CHANGELOG stub; does NOT commit or tag.
#       Human then fills CHANGELOG, commits, and: git tag -a "v$(cat VERSION)" -m "..."
#
# Wiki content is not versioned by this number; only schema/tooling is.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

VERSION_FILE="VERSION"
CHANGELOG_FILE="CHANGELOG.md"

read_version() {
  if [[ ! -f "$VERSION_FILE" ]]; then
    echo "ERROR: $VERSION_FILE missing" >&2
    exit 1
  fi
  tr -d '[:space:]' <"$VERSION_FILE"
}

validate_semver() {
  local v="$1"
  if [[ ! "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "ERROR: '$v' is not SemVer MAJOR.MINOR.PATCH" >&2
    exit 1
  fi
}

cmd_show() {
  local v
  v=$(read_version)
  validate_semver "$v"
  echo "$v"
}

cmd_check() {
  local v tag nearest fail=0
  v=$(read_version)
  validate_semver "$v"
  tag="v$v"
  echo "VERSION file: $v"
  echo "Expected tag: $tag"

  if git rev-parse -q --verify "refs/tags/$tag" >/dev/null 2>&1; then
    echo "PASS: git tag $tag exists"
  else
    echo "FAIL: git tag $tag does not exist yet (create after commit: git tag -a $tag -m \"Release $tag\")"
    fail=1
  fi

  nearest=$(git describe --tags --abbrev=0 2>/dev/null || true)
  if [[ -n "$nearest" ]]; then
    echo "Nearest tag: $nearest"
    if [[ "$nearest" != "$tag" ]]; then
      echo "FAIL: nearest tag ($nearest) != VERSION tag ($tag)"
      fail=1
    fi
  else
    echo "Nearest tag: (none)"
    fail=1
  fi

  if [[ -f "$CHANGELOG_FILE" ]] && grep -qE "^## \[${v//./\\.}\]" "$CHANGELOG_FILE"; then
    echo "PASS: CHANGELOG has section for $v"
  else
    echo "FAIL: CHANGELOG.md missing ## [$v] section"
    fail=1
  fi

  if [[ -f README.md ]] && grep -qF "Schema version:** \`$v\`" README.md; then
    echo "PASS: README.md Schema version matches $v"
  elif [[ -f README.md ]] && grep -qi 'Schema version' README.md; then
    echo "FAIL: README.md Schema version does not match VERSION ($v)"
    fail=1
  else
    echo "FAIL: README.md missing Schema version line"
    fail=1
  fi

  return "$fail"
}

cmd_bump() {
  local part="${1:-}"
  local v major minor patch next today
  if [[ -z "$part" ]]; then
    echo "Usage: $0 bump major|minor|patch" >&2
    exit 2
  fi
  v=$(read_version)
  validate_semver "$v"
  IFS=. read -r major minor patch <<<"$v"
  case "$part" in
    major) major=$((major + 1)); minor=0; patch=0 ;;
    minor) minor=$((minor + 1)); patch=0 ;;
    patch) patch=$((patch + 1)) ;;
    *)
      echo "Usage: $0 bump major|minor|patch" >&2
      exit 2
      ;;
  esac
  next="${major}.${minor}.${patch}"
  today=$(date +%Y-%m-%d)

  printf '%s\n' "$next" >"$VERSION_FILE"
  echo "Wrote $VERSION_FILE -> $next"

  if [[ -f "$CHANGELOG_FILE" ]]; then
    local tmp
    tmp=$(mktemp)
    {
      # D71: the release takes what [Unreleased] holds. The old stub went ABOVE [Unreleased],
      # so v4.7.1 shipped with its real entries still listed as unreleased. Now an existing
      # [Unreleased] heading becomes the version heading and a fresh empty one goes above it;
      # without one, a stub goes before the first version heading as before.
      awk -v ver="$next" -v day="$today" '
        BEGIN { done=0 }
        /^## \[Unreleased\]/ && !done {
          print "## [Unreleased]"
          print ""
          print "## [" ver "] - " day
          done=1
          next
        }
        /^## \[/ && !done {
          print "## [" ver "] - " day
          print ""
          print "### Changed"
          print ""
          print "- (describe schema/tooling changes)"
          print ""
          done=1
        }
        { print }
      ' "$CHANGELOG_FILE" >"$tmp"
      mv "$tmp" "$CHANGELOG_FILE"
    }
    echo "CHANGELOG: [Unreleased] entries are now under $next; review them, then commit + tag v$next"
  else
    echo "WARN: $CHANGELOG_FILE missing; only VERSION updated"
  fi

  echo ""
  echo "Next steps:"
  echo "  1. Edit CHANGELOG.md for $next"
  echo "  2. git add VERSION CHANGELOG.md && git commit -m \"chore: release v$next\""
  echo "  3. git tag -a v$next -m \"Release v$next\""
  echo "  4. git push origin HEAD && git push origin v$next"
}

CMD="${1:-show}"
case "$CMD" in
  show|version|-v|--version)
    cmd_show
    ;;
  check)
    cmd_check
    ;;
  bump)
    cmd_bump "${2:-}"
    ;;
  -h|--help|help)
    sed -n '2,13p' "$0"
    ;;
  *)
    echo "Unknown command: $CMD" >&2
    echo "Usage: $0 {show|check|bump major|minor|patch}" >&2
    exit 2
    ;;
esac
