#!/usr/bin/env bash
# wiki-commit-edit.sh
# Deterministic shortcut for human direct-edits under wiki/ (no AI required).
#
# Encodes the AGENTS.md direct-edit gate as code:
#   - stage ONLY wiki/ paths (never git add -A; never .obsidian/)
#   - append one wiki/log.md line: ## [YYYY-MM-DD] edit | <summary>
#   - commit (pre-commit hooks still run; never --no-verify)
#   - optionally push the current branch
#
# Usage:
#   ./bin/wiki-commit-edit.sh -m "summary" [--push] [--yes] [--dry-run] [wiki/path ...]
#   git kb-edit -m "summary" --push          # after ./bin/install-hooks.sh
#
# If no paths are given, stages every dirty path under wiki/ (modified + untracked).
# Refuses if the worktree has modified or staged non-wiki paths (restore or commit them
# separately). Untracked non-wiki paths are left alone: only named wiki/ paths are staged,
# so they cannot enter the commit (D61: an untracked .claude/worktrees/ blocked kb note).
#
# Portable: macOS /bin/bash 3.2 compatible (no mapfile).

set -euo pipefail

# pwd -P: git reports the resolved toplevel, so a checkout reached through a symlink
# (macOS /var -> /private/var) must be compared physically (D81).
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$REPO_ROOT"

SUMMARY=""
DO_PUSH=0
ASSUME_YES=0
DRY_RUN=0
PATHS=()

usage() {
  cat <<'EOF'
Usage: bin/wiki-commit-edit.sh -m "summary" [options] [wiki/path ...]

Commit a manual wiki/ direct-edit without AI.

Required:
  -m, --message SUMMARY   Log + commit summary (also written to wiki/log.md)

Options:
  --push                  git push after a successful commit
  --yes                   accepted for old scripts; no effect (the review prompt was retired, #33)
  --dry-run               print actions; do not append log, stage, commit, or push
  -h, --help              show this help

Paths:
  Optional wiki/… paths to stage. If omitted, every dirty wiki/ path is staged.
  Dirty files outside wiki/ cause a hard refuse (keeps .obsidian noise out).

Examples:
  ./bin/wiki-commit-edit.sh -m "append english vocab" --push
  ./bin/wiki-commit-edit.sh -m "tweak journal notes" --yes --push \
      wiki/nodes/2026-1215-example-journal.md
  git kb-edit -m "append english vocab" --push
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -m|--message)
      if [ $# -lt 2 ]; then
        echo "ERROR: $1 needs an argument" >&2
        exit 2
      fi
      SUMMARY="$2"
      shift 2
      ;;
    --push) DO_PUSH=1; shift ;;
    --yes|-y) ASSUME_YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    --)
      shift
      while [ $# -gt 0 ]; do
        PATHS+=("$1")
        shift
      done
      ;;
    -*)
      echo "ERROR: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      PATHS+=("$1")
      shift
      ;;
  esac
done

if [ -z "$SUMMARY" ]; then
  echo "ERROR: -m/--message is required (becomes the wiki/log.md edit line)." >&2
  usage >&2
  exit 2
fi

# Single-line summary only (log format is one markdown heading line).
case "$SUMMARY" in
  *$'\n'*)
    echo "ERROR: summary must be a single line." >&2
    exit 2
    ;;
esac

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "ERROR: not inside a git work tree." >&2
  exit 1
fi

if [ "$(git rev-parse --show-toplevel)" != "$REPO_ROOT" ]; then
  echo "ERROR: run this from the knowledge-base checkout (found different toplevel)." >&2
  exit 1
fi

# Normalize and validate an explicit path: must stay under wiki/.
normalize_wiki_path() {
  local raw="$1"
  local rel
  case "$raw" in
    wiki/*) rel="$raw" ;;
    ./wiki/*) rel="${raw#./}" ;;
    *)
      echo "ERROR: path is outside wiki/: $raw" >&2
      return 1
      ;;
  esac
  case "$rel" in
    *..*|wiki)
      echo "ERROR: invalid wiki path: $raw" >&2
      return 1
      ;;
  esac
  if [ ! -e "$rel" ]; then
    echo "ERROR: path does not exist: $rel" >&2
    return 1
  fi
  printf '%s\n' "$rel"
}

DIRTY_WIKI=()
DIRTY_OTHER=()
OTHER_COUNT=0
WIKI_COUNT=0

while IFS= read -r line || [ -n "$line" ]; do
  [ -z "$line" ] && continue
  path="${line:3}"
  case "$path" in
    *" -> "*) path="${path##* -> }" ;;
  esac
  path="${path#\"}"
  path="${path%\"}"
  case "$path" in
    wiki/*)
      DIRTY_WIKI+=("$path")
      WIKI_COUNT=$((WIKI_COUNT + 1))
      ;;
    *)
      if [ "${line:0:2}" = "??" ]; then
        continue
      fi
      DIRTY_OTHER+=("$path")
      OTHER_COUNT=$((OTHER_COUNT + 1))
      ;;
  esac
done < <(git status --porcelain --untracked-files=all)

if [ "$WIKI_COUNT" -eq 0 ] && [ "$OTHER_COUNT" -eq 0 ] && [ "${#PATHS[@]}" -eq 0 ]; then
  echo "Nothing to commit (clean worktree)."
  exit 0
fi

if [ "$OTHER_COUNT" -gt 0 ]; then
  echo "ERROR: modified paths outside wiki/ (refusing so .obsidian / tooling noise cannot sneak in):" >&2
  for p in "${DIRTY_OTHER[@]}"; do
    echo "  - $p" >&2
  done
  echo "Restore them (e.g. git restore -- .obsidian) or commit them in a separate pass." >&2
  exit 1
fi

STAGE=()
STAGE_COUNT=0
if [ "${#PATHS[@]}" -gt 0 ]; then
  for raw in "${PATHS[@]}"; do
    STAGE+=("$(normalize_wiki_path "$raw")")
    STAGE_COUNT=$((STAGE_COUNT + 1))
  done
else
  # Unique dirty wiki paths (awk for bash 3.2).
  while IFS= read -r p || [ -n "$p" ]; do
    [ -z "$p" ] && continue
    STAGE+=("$p")
    STAGE_COUNT=$((STAGE_COUNT + 1))
  done < <(printf '%s\n' "${DIRTY_WIKI[@]}" | awk 'NF && !seen[$0]++')
fi

if [ "$STAGE_COUNT" -eq 0 ]; then
  echo "ERROR: no wiki/ paths to stage." >&2
  exit 1
fi

TODAY="$(date +%Y-%m-%d)"
LOG_LINE="## [${TODAY}] edit | ${SUMMARY}"
LOG_FILE="wiki/log.md"

echo "=== wiki-commit-edit ==="
echo "Summary : $SUMMARY"
echo "Paths   :"
for p in "${STAGE[@]}"; do
  echo "  - $p"
done
echo "Log     : $LOG_LINE"
if [ "$DO_PUSH" -eq 1 ]; then
  echo "Push    : yes"
else
  echo "Push    : no"
fi

if [ "$DRY_RUN" -eq 1 ]; then
  echo "(dry-run: stopping before log/stage/commit/push)"
  exit 0
fi

# Refresh wiki/index.md recent list so direct-edit notes appear and kb check stays green.
if [ -f "wiki/index.md" ] && python3 "$REPO_ROOT/bin/kb-wiki.py" recent --write >/dev/null 2>&1; then
  if ! git diff --quiet -- wiki/index.md; then
    has_index=0
    for p in "${STAGE[@]}"; do
      if [ "$p" = "wiki/index.md" ]; then
        has_index=1
        break
      fi
    done
    if [ "$has_index" -eq 0 ]; then
      STAGE+=("wiki/index.md")
      STAGE_COUNT=$((STAGE_COUNT + 1))
    fi
  fi
fi

# Append log line if this exact line is not already present.
if ! grep -qxF "$LOG_LINE" "$LOG_FILE"; then
  printf '\n%s\n' "$LOG_LINE" >> "$LOG_FILE"
fi

git add -- "${STAGE[@]}" "$LOG_FILE"

if git diff --cached --quiet; then
  echo "ERROR: nothing staged after git add (paths unchanged?)." >&2
  exit 1
fi

echo ""
echo "=== staged (hooks will run on commit) ==="
git --no-pager diff --cached --stat

# Guard: staged set must be wiki/-only.
while IFS= read -r f || [ -n "$f" ]; do
  [ -z "$f" ] && continue
  case "$f" in
    wiki/*) ;;
    *)
      echo "ERROR: non-wiki path staged: $f (bug — aborting before commit)." >&2
      git reset HEAD -- >/dev/null 2>&1 || true
      exit 1
      ;;
  esac
done < <(git diff --cached --name-only)

git commit -m "edit: ${SUMMARY}"

echo "✅ committed."

if [ "$DO_PUSH" -eq 1 ]; then
  branch="$(git rev-parse --abbrev-ref HEAD)"
  echo "Pushing ${branch}…"
  git push -u origin "$branch"
  echo "✅ pushed to origin/${branch}."
  if [ "$branch" = "master" ] || [ "$branch" = "main" ]; then
    echo "On ${branch}: push is the merge (no PR step)."
  fi
else
  echo "Skipped push (pass --push to publish)."
fi
