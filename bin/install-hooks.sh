#!/usr/bin/env bash
# install-hooks.sh
# Activate the tracked git hooks in .githooks/ . Run ONCE per clone, on any machine and for
# any tool workflow (Claude, Grok, Antigravity, Gemini, Cursor, Codex). Idempotent.
#
# Hooks live in a TRACKED dir (.githooks/) rather than .git/hooks/ so the same enforcement
# ships with the repo instead of living only on one machine.
#
# BOUNDARY: this script only mutates THIS clone (.githooks, local git config). It never
# writes ~/.zshrc, ~/.bashrc, or other paths outside the repository.

# -h/--help prints this header and exits before any action (2026-09-21 audit: --help used to run the real action).
case "${1:-}" in -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; exit 0 ;; esac

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [ ! -f .githooks/pre-commit ]; then
  echo "ERROR: .githooks/pre-commit missing; refuse to activate an empty hooksPath." >&2
  exit 1
fi

git config core.hooksPath .githooks
chmod +x .githooks/pre-commit
chmod +x .githooks/* 2>/dev/null || true

if [ ! -x .githooks/pre-commit ]; then
  echo "ERROR: .githooks/pre-commit is not executable after chmod." >&2
  exit 1
fi

if [ "$(git config core.hooksPath)" != ".githooks" ]; then
  echo "ERROR: core.hooksPath did not stick as .githooks." >&2
  exit 1
fi

echo "✅ git hooks activated: core.hooksPath -> .githooks"
echo "   Active hooks:"
for h in .githooks/*; do
    [ -f "$h" ] || continue
    case "$(basename "$h")" in
        *.sample) continue ;;
    esac
    echo "     - $(basename "$h")"
done

# Local (this clone only) git alias for manual wiki/ direct-edits — no AI required.
# Re-run this script after clone/move so the alias keeps working.
chmod +x "$REPO_ROOT/bin/wiki-commit-edit.sh"
git config alias.kb-edit '!f() { root="$(git rev-parse --show-toplevel)"; "$root/bin/wiki-commit-edit.sh" "$@"; }; f'
echo "✅ git alias configured: git kb-edit  →  bin/wiki-commit-edit.sh"

# Obsidian rewrites .obsidian/graph.json (zoom, panel state) just by opening the graph.
# Hide that local churn from git status in this clone. Shared defaults still arrive on pull;
# if a pull ever refuses because of this file, run: git update-index --no-skip-worktree
# .obsidian/graph.json && git restore .obsidian/graph.json && git pull, then re-run this script.
if git ls-files --error-unmatch .obsidian/graph.json >/dev/null 2>&1; then
  git update-index --skip-worktree .obsidian/graph.json
  echo "✅ .obsidian/graph.json: local Obsidian view changes are ignored (skip-worktree)"
fi

echo ""
echo "The pre-commit hook now blocks non-atomic / move-skipping consolidation commits"
echo "in EVERY tool. Verify anytime with: git config core.hooksPath"
echo "Manual wiki edit shortcuts (repo-local only; no ~/.zshrc changes):"
echo "  git kb-edit -m \"summary\" --yes --push"
echo "  ./bin/wiki-commit-edit.sh -m \"summary\" --yes --push"
echo ""
echo "Optional shell function kba (manual, your choice — never auto-installed):"
echo "  source \"$REPO_ROOT/bin/kb-shell-aliases.sh\""
