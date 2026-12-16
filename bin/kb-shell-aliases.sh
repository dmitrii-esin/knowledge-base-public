# kb-shell-aliases.sh
# Optional shell helpers for this vault. Load manually when you want them:
#   source "/ABS/PATH/TO/knowledge-base/bin/kb-shell-aliases.sh"
#
# Never auto-installed. install-hooks.sh does not touch ~/.zshrc.
# Portable: bash and zsh (no bash-only arrays required at source time).

# Resolve this vault root from the location of THIS file (works when sourced).
if [ -n "${BASH_SOURCE[0]:-}" ]; then
  _KB_ALIAS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
elif [ -n "${ZSH_VERSION:-}" ]; then
  # zsh: %x is this file when sourced
  _KB_ALIAS_DIR="$(cd "$(dirname "${(%):-%x}")" && pwd)"
else
  _KB_ALIAS_DIR="$(cd "$(dirname "$0")" && pwd)"
fi
_KB_ROOT="$(cd "${_KB_ALIAS_DIR}/.." && pwd)"
unset _KB_ALIAS_DIR

# kba — one-shot: stage wiki/ only → append wiki/log.md → commit (hooks) → push master
#
# Full expansion (what this runs):
#   "$_KB_ROOT/bin/wiki-commit-edit.sh" -m "<summary>" --yes --push
#
# Default summary when called with no args: "manual wiki edit"
# Optional: kba "append english vocab"
kba() {
  local root msg script
  msg="${1:-manual wiki edit}"
  root="$_KB_ROOT"
  if [ ! -x "$root/bin/wiki-commit-edit.sh" ]; then
    # Fallback: prefer current git toplevel if this checkout moved
    if root="$(git rev-parse --show-toplevel 2>/dev/null)" \
      && [ -x "$root/bin/wiki-commit-edit.sh" ]; then
      :
    else
      echo "kba: cannot find bin/wiki-commit-edit.sh (re-run ./bin/install-hooks.sh from the vault)." >&2
      return 1
    fi
  fi
  script="$root/bin/wiki-commit-edit.sh"
  shift $(( $# > 0 ? 1 : 0 )) 2>/dev/null || true
  # Extra args (if any) are passed through as wiki paths / flags after the fixed ones.
  "$script" -m "$msg" --yes --push "$@"
}
