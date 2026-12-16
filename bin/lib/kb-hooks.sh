#!/usr/bin/env bash
# bin/lib/kb-hooks.sh: the one hooks-active check, sourced by bin/kb.
#
# D62: git reads a relative core.hooksPath from the working-tree root; an absolute one (a
# worktree tool wrote one on 2026-09-26) counts too when it resolves to this checkout's or the
# main checkout's .githooks and the pre-commit there is executable. Returns 0 when active.
kb_hooks_active() {
  local root="${1:-$REPO_ROOT}" p dir common want
  p="$(git -C "$root" config core.hooksPath 2>/dev/null || true)"
  [ -n "$p" ] || return 1
  case "$p" in
    /*) dir="$p" ;;
    "~/"*) dir="$HOME/${p#"~/"}" ;;
    *) dir="$root/$p" ;;
  esac
  dir="$(cd "$dir" 2>/dev/null && pwd -P)" || return 1
  [ -x "$dir/pre-commit" ] || return 1
  want="$(cd "$root/.githooks" 2>/dev/null && pwd -P || true)"
  [ -n "$want" ] && [ "$dir" = "$want" ] && return 0
  common="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  [ -n "$common" ] || return 1
  want="$(cd "$(dirname "$common")/.githooks" 2>/dev/null && pwd -P || true)"
  [ -n "$want" ] && [ "$dir" = "$want" ]
}
