#!/usr/bin/env bash
# sync-ai-adapters.sh
# Vault-native "rulesync": scan AI instruction surfaces, check thin-adapter
# drift against root AGENTS.md, and regenerate thin pointers for known tools.
#
# Design (C1 antifragile, C5 simple):
#   - Root AGENTS.md is the ONLY full contract. This tool never copies its body
#     into tool-specific files.
#   - Generated files are thin pointers/imports only.
#   - No npm/runtime dependency. Optional external rulesync is documented in
#     playbooks/sync-ai-adapters.md for multi-repo divergent generation.
#
# Usage (from repo root):
#   ./bin/sync-ai-adapters.sh scan
#   ./bin/sync-ai-adapters.sh check
#   ./bin/sync-ai-adapters.sh generate          # writes adapters
#   ./bin/sync-ai-adapters.sh generate --dry-run
#   ./bin/sync-ai-adapters.sh all              # scan + check (default)
#
# Exit codes: 0 ok, 1 drift/error (check/all), 2 usage.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

CMD="${1:-all}"
DRY_RUN=0
if [[ "${2:-}" == "--dry-run" ]] || [[ "${1:-}" == "--dry-run" ]]; then
  DRY_RUN=1
fi
if [[ "${CMD}" == "--dry-run" ]]; then
  CMD="all"
fi

FAIL=0
CHANGE=0

# ---------------------------------------------------------------------------
# Templates (thin only). Keep in sync with AGENTS.md "Execution and portability".
# ---------------------------------------------------------------------------

tmpl_claude() {
  cat <<'EOF'
# CLAUDE.md

This project's operating contract is `AGENTS.md` at the repo root. Read it fully before touching the vault.

@AGENTS.md

Do not put real content here. This file is a thin pointer so Claude Code and other CLAUDE.md-aware tools load the single source of truth in `AGENTS.md`. Editing the contract means editing `AGENTS.md`, not this file.
EOF
}

# No GEMINI.md or .gemini/ since 2026-09-28 (D78): Gemini CLI no longer signs in with a personal
# Google account, and the human dropped its adapters. Antigravity keeps the rule below.
# Antigravity reads workspace rules from `.agents/rules/` at the repo root (backward compatible
# with `.agent/rules`) and also loads AGENTS.md and GEMINI.md from every directory up to the
# repo root. Antigravity CLI 1.2.16's built-in rules guide (agy-customizations/docs/rules.md,
# read 2026-10-04) caps each rule file at 24,000 bytes; the 12,000-character cap below this
# line's 2026-09 version came from https://antigravity.google/docs/rules-workflows/.
# The strictest cap among the tools in use is Grok CLI 1.0.41: 10,000 characters per
# AGENTS.md-style file, truncated with a warning (~/.grok/README.md, "AGENTS.md" section).
# No `@AGENTS.md` import line: Antigravity has no documented @import semantics, and an unresolved
# token in a rules file is noise.
tmpl_agents_rules() {
  cat <<'EOF'
---
trigger: always_on
---
# Knowledge-base operating contract (Antigravity workspace rule)

This project's operating contract is `AGENTS.md` at the repo root. Read it fully before touching the vault.

Do not put real content here. This file is a thin pointer so Antigravity loads the single source of truth in `AGENTS.md`. Editing the contract means editing `AGENTS.md`, not this file.
EOF
}

tmpl_cursor() {
  cat <<'EOF'
---
description: Operating contract for the knowledge base vault
alwaysApply: true
---
# Cursor Operating Contract

This project's operating contract is `AGENTS.md` at the repo root. Read it fully before touching the vault.

@AGENTS.md

Do not put real content here. This file is a thin pointer so Cursor loads the single source of truth in `AGENTS.md`. Editing the contract means editing `AGENTS.md`, not this file.

To run workflows, use `./bin/kb` or execute `/playbooks/*.md` step by step.
EOF
}

tmpl_copilot() {
  cat <<'EOF'
# GitHub Copilot instructions

This repository's operating contract is the root `AGENTS.md`. Treat that file as the single source of truth for structure, loops, gates, and bans.

Do not invent parallel rules here. Prefer running `./bin/kb` or `playbooks/*.md`. Never use vector/RAG infrastructure in this vault.
EOF
}

# path -> template function name
ADAPTERS=(
  "CLAUDE.md|tmpl_claude"
  ".cursor/rules/knowledge-base.mdc|tmpl_cursor"
  ".github/copilot-instructions.md|tmpl_copilot"
  ".agents/rules/kb.md|tmpl_agents_rules"
)

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

is_thin_pointer() {
  local f="$1"
  local tmpl_fn="${2:-}"
  [[ -f "$f" ]] || return 1
  # Must mention AGENTS.md and stay short (adapter, not a second contract).
  local lines
  lines=$(wc -l <"$f" | tr -d ' ')
  if (( lines > 40 )); then
    return 1
  fi
  if ! grep -q 'AGENTS\.md' "$f"; then
    return 1
  fi
  # Absolute machine path in @import is drift (breaks other clones / devices).
  if grep -qE '@/Users/|@/home/|@[A-Za-z]:\\' "$f"; then
    return 1
  fi
  # When a template is provided, require byte-for-byte match (ignoring trailing newline).
  if [[ -n "$tmpl_fn" ]]; then
    local tmp
    tmp=$(mktemp)
    "$tmpl_fn" >"$tmp"
    if [[ -s "$tmp" ]] && [[ $(tail -c1 "$tmp" | wc -l) -eq 0 ]]; then
      printf '\n' >>"$tmp"
    fi
    if ! diff -q "$f" "$tmp" >/dev/null 2>&1; then
      rm -f "$tmp"
      return 1
    fi
    rm -f "$tmp"
  fi
  return 0
}

# Same contract as write_file(), but the content is literal lines rather than a template
# function. Used for the generated per-tool command pointers, which are derived from
# .claude/commands/ rather than from a fixed template.
write_generated() {
  local path="$1"; shift
  local dir tmp
  dir=$(dirname "$path")
  tmp=$(mktemp)
  printf '%s\n' "$@" >"$tmp"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ -f "$path" ]] && diff -q "$path" "$tmp" >/dev/null 2>&1; then
      echo "  dry-run: unchanged $path"
    else
      echo "  dry-run: would write $path"
      CHANGE=1
    fi
    rm -f "$tmp"
    return 0
  fi
  mkdir -p "$dir"
  if [[ -f "$path" ]] && diff -q "$path" "$tmp" >/dev/null 2>&1; then
    echo "  ok (unchanged): $path"
    rm -f "$tmp"
    return 0
  fi
  mv "$tmp" "$path"
  echo "  wrote: $path"
  CHANGE=1
}

# Cursor slash-command pointers, generated from .claude/commands/ so the two surfaces cannot
# drift. Cursor reads .cursor/commands/<name>.md as plain markdown.
gen_tool_commands() {
  [[ -d .claude/commands ]] || return 0
  local src name pb out
  shopt -s nullglob
  for src in .claude/commands/*.md; do
    name="$(basename "$src" .md)"
    pb="$(grep -oE 'playbooks/[a-z0-9-]+\.md' "$src" | head -1)"
    if [[ -z "$pb" ]]; then
      echo "  SKIP (no playbooks/*.md reference): $src"
      continue
    fi
    out=".cursor/commands/$name.md"
    write_generated "$out" "Execute \`$pb\` step by step. The arguments follow this command."
  done
  shopt -u nullglob
}

write_file() {
  local path="$1"
  local tmpl_fn="$2"
  local dir tmp
  dir=$(dirname "$path")
  tmp=$(mktemp)
  "$tmpl_fn" >"$tmp"
  # Ensure trailing newline
  if [[ -s "$tmp" ]] && [[ $(tail -c1 "$tmp" | wc -l) -eq 0 ]]; then
    printf '\n' >>"$tmp"
  fi
  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ -f "$path" ]] && diff -q "$path" "$tmp" >/dev/null 2>&1; then
      echo "  dry-run: unchanged $path"
    else
      echo "  dry-run: would write $path"
      CHANGE=1
    fi
    rm -f "$tmp"
    return 0
  fi
  mkdir -p "$dir"
  if [[ -f "$path" ]] && diff -q "$path" "$tmp" >/dev/null 2>&1; then
    echo "  ok (unchanged): $path"
    rm -f "$tmp"
    return 0
  fi
  mv "$tmp" "$path"
  echo "  wrote: $path"
  CHANGE=1
}

# ---------------------------------------------------------------------------
# scan
# ---------------------------------------------------------------------------

cmd_scan() {
  echo "=== AI adapter / instruction / skill inventory ==="
  echo "Repo: $REPO_ROOT"
  echo ""

  echo "## Canonical contract"
  if [[ -f AGENTS.md ]]; then
    local n
    n=$(wc -l <AGENTS.md | tr -d ' ')
    echo "  AGENTS.md ($n lines)"
    if (( n > 220 )); then
      echo "  note: over ~200 lines; the contract is meant to be thin (the adapter check fails AGENTS.md over 10,000 characters)"
    fi
  else
    echo "  MISSING: AGENTS.md (FATAL for this vault)"
    FAIL=1
  fi
  echo ""

  echo "## Expected thin adapters"
  local entry path
  for entry in "${ADAPTERS[@]}"; do
    path="${entry%%|*}"
    if [[ -f "$path" ]]; then
      if is_thin_pointer "$path"; then
        echo "  OK thin: $path ($(wc -l <"$path" | tr -d ' ') lines)"
      else
        echo "  DRIFT: $path present but not a clean thin pointer"
      fi
    else
      echo "  MISSING: $path"
    fi
  done
  echo ""

  echo "## Other instruction-like files (discovered)"
  # Known names across tools; ignore this vault's sources/inbox/wiki content.
  local found=0
  while IFS= read -r f; do
    found=1
    echo "  $f"
  done < <(
    find . \
      \( -path './.git' -o -path './raw' -o -path './wiki' -o -path './sources' \
         -o -path './inbox' -o -path './docs' -o -path './node_modules' \) -prune -o \
      -type f \( \
        -name 'AGENTS.md' -o -name 'AGENTS.override.md' -o \
        -name 'CLAUDE.md' -o -name 'CLAUDE.local.md' -o \
        -name 'GEMINI.md' -o -name 'CONVENTIONS.md' -o \
        -name '.cursorrules' -o -name '.windsurfrules' -o \
        -name 'copilot-instructions.md' -o \
        -name '*.instructions.md' -o \
        -name '*.mdc' \
      \) -print 2>/dev/null | sed 's|^\./||' | sort -u
  )
  if [[ "$found" -eq 0 ]]; then
    echo "  (none beyond expected set)"
  fi
  echo ""

  echo "## Skills (Agent Skills open format)"
  local skill_count=0
  if [[ -d .agents/skills ]]; then
    while IFS= read -r s; do
      skill_count=$((skill_count + 1))
      echo "  $s"
    done < <(find .agents/skills -mindepth 2 -maxdepth 2 -name 'SKILL.md' | sort)
  fi
  if [[ -d .claude/skills ]]; then
    while IFS= read -r s; do
      skill_count=$((skill_count + 1))
      echo "  $s (claude mirror/compat)"
    done < <(find .claude/skills -mindepth 2 -maxdepth 2 -name 'SKILL.md' 2>/dev/null | sort)
  fi
  echo "  total SKILL.md: $skill_count"
  echo ""

  echo "## Playbooks + Claude slash commands"
  if [[ -d playbooks ]]; then
    find playbooks -maxdepth 1 -name '*.md' | sort | sed 's/^/  /'
  fi
  if [[ -d .claude/commands ]]; then
    find .claude/commands -maxdepth 1 -name '*.md' | sort | sed 's/^/  /'
  fi
  echo ""

  echo "## Schema companions (.agents/)"
  for f in SOUL.md MEMORY.md SUBAGENT-POLICY.md; do
    if [[ -f ".agents/$f" ]]; then
      echo "  .agents/$f"
    fi
  done
  echo ""
  echo "scan complete."
}

# ---------------------------------------------------------------------------
# check
# ---------------------------------------------------------------------------

cmd_check() {
  echo "=== AI adapter drift check ==="
  FAIL=0

  if [[ ! -f AGENTS.md ]]; then
    echo "FAIL: root AGENTS.md missing"
    FAIL=1
  else
    # D106: Grok CLI truncates AGENTS.md at 10,000 characters. Count characters, not bytes
    # (`wc -c` counts bytes). KB_AGENTS_FILE lets the smoke suite point at a padded copy.
    local agents_file="${KB_AGENTS_FILE:-AGENTS.md}" agents_chars
    agents_chars="$(python3 -c 'import sys; print(len(open(sys.argv[1], encoding="utf-8").read()))' "$agents_file")"
    if (( agents_chars > 10000 )); then
      echo "FAIL: AGENTS.md is $agents_chars characters; Grok CLI truncates AGENTS.md at 10,000 characters (D106)"
      FAIL=1
    else
      echo "PASS: AGENTS.md $agents_chars characters (Grok cap 10,000)"
    fi
  fi

  local entry path fn
  for entry in "${ADAPTERS[@]}"; do
    path="${entry%%|*}"
    fn="${entry##*|}"
    if [[ ! -f "$path" ]]; then
      echo "FAIL: missing adapter $path (run: ./bin/sync-ai-adapters.sh generate)"
      FAIL=1
      continue
    fi
    if ! is_thin_pointer "$path" "$fn"; then
      echo "FAIL: $path drifts from thin-pointer template (or is too long / missing AGENTS.md / absolute @path)"
      FAIL=1
    else
      echo "PASS: $path"
    fi
  done

  # Cursor absolute-path special case (historical bug)
  if [[ -f .cursor/rules/knowledge-base.mdc ]] && grep -qE '@/Users/|@/home/' .cursor/rules/knowledge-base.mdc; then
    echo "FAIL: .cursor/rules/knowledge-base.mdc uses an absolute @path (breaks other machines)"
    FAIL=1
  fi

  # Extension assertions: the file a tool actually LOADS, not just the text inside it.
  # Cursor: "Project rules must use the .mdc extension. A plain .md file in .cursor/rules is
  # ignored by the rules system because it has no frontmatter to specify description, globs,
  # and alwaysApply." https://cursor.com/docs/rules
  shopt -s nullglob
  for path in .cursor/rules/*; do
    case "$path" in
      *.mdc) ;;
      *) echo "FAIL: $path must use the .mdc extension; Cursor ignores plain .md in .cursor/rules (https://cursor.com/docs/rules)"; FAIL=1 ;;
    esac
  done
  for path in .cursor/commands/*; do
    case "$path" in
      *.md) ;;
      *) echo "FAIL: $path must use the .md extension"; FAIL=1 ;;
    esac
  done
  shopt -u nullglob

  # Generated slash commands must match what generate would write from .claude/commands/.
  # Until 2026-09-21 check only tested extensions, so a stale generated description passed as
  # PASS for weeks.
  local stale saved_dry=$DRY_RUN saved_change=${CHANGE:-0}
  DRY_RUN=1
  stale="$(gen_tool_commands | sed -n 's/^  dry-run: would write //p')"
  DRY_RUN=$saved_dry; CHANGE=$saved_change
  if [[ -n "$stale" ]]; then
    echo "FAIL: generated slash commands drift from .claude/commands/ (run: ./bin/sync-ai-adapters.sh generate):"
    echo "$stale" | sed 's/^/    /'
    FAIL=1
  else
    echo "PASS: .cursor/commands/ match .claude/commands/"
  fi

  # Finding 11: README must POINT at the contract, never restate an enforced ceiling.
  # The numbers below are enforced by .agents/tools/check-asset-invariants.sh and
  # playbooks/wiki-ingest.md step 2; a second copy in README is how D41 drifted.
  # WARN in 4.7.0 while README still restated the ceilings; FAIL since 2026-09-21 (D51), when
  # those lines began pointing at AGENTS.md instead.
  if [[ -f README.md ]]; then
    if ! grep -q 'AGENTS\.md' README.md; then
      echo "FAIL: README.md does not point at AGENTS.md"
      FAIL=1
    fi
    if grep -nE '\b15 files\b|\b2 MiB\b|\b10 MiB\b' README.md >/dev/null; then
      echo "FAIL: README.md restates an enforced ceiling; point at AGENTS.md instead:"
      grep -nE '\b15 files\b|\b2 MiB\b|\b10 MiB\b' README.md | sed 's/^/    /'
      FAIL=1
    else
      echo "PASS: README.md points at AGENTS.md and restates no enforced ceiling"
    fi
  fi

  # Fat duplicate contract: CLAUDE.md must not restate the full contract
  if [[ -f CLAUDE.md ]]; then
    local lines
    lines=$(wc -l <CLAUDE.md | tr -d ' ')
    if (( lines > 40 )); then
      echo "FAIL: CLAUDE.md looks like a full contract ($lines lines); must be thin pointer"
      FAIL=1
    fi
  fi

  # D105: every playbook a command, the loop index, or README names must exist, and every
  # playbook needs a slash command. a395c1e renamed the memory-import playbook and left the
  # Claude and Cursor commands, the loop index, and README pointing at nothing; hook, CI,
  # and doctor all passed it because nothing resolved these paths.
  local ref pb pointers_ok=1
  while IFS= read -r ref; do
    [[ -n "$ref" ]] || continue
    if [[ ! -f "$ref" ]]; then
      echo "FAIL: $ref is named by a command, .agents/ARCHITECTURE.md, or README.md but does not exist"
      pointers_ok=0
    fi
  done < <(grep -ohE 'playbooks/[A-Za-z0-9_.-]+\.md' .claude/commands/*.md .cursor/commands/*.md \
             .agents/ARCHITECTURE.md README.md 2>/dev/null | sort -u)
  for pb in playbooks/*.md; do
    [[ -f "$pb" ]] || continue
    if ! grep -qF "$pb" .claude/commands/*.md 2>/dev/null; then
      echo "FAIL: $pb has no slash command in .claude/commands/ (every loop needs an entry point)"
      pointers_ok=0
    fi
  done
  if [[ "$pointers_ok" -eq 1 ]]; then
    echo "PASS: every named playbook exists and every playbook has a slash command"
  else
    FAIL=1
  fi

  # Retired adapters (D78, human 2026-09-28): a GEMINI.md or .gemini/ that comes back is
  # unmanaged, so nothing keeps it thin or in step with AGENTS.md.
  for path in GEMINI.md .gemini; do
    if [[ -e "$path" ]]; then
      echo "FAIL: $path was retired on 2026-09-28 (D78); delete it or restore its template first"
      FAIL=1
    fi
  done

  # Skills anti-slop gate: .agents/skills/ must pass anti-slop-check.sh so skill prompts never
  # prime the model with banned em-dashes or slop tokens before drafting wiki nodes.
  if [[ -x .agents/tools/anti-slop-check.sh && -d .agents/skills ]]; then
    if ./.agents/tools/anti-slop-check.sh .agents/skills >/dev/null 2>&1; then
      echo "PASS: .agents/skills/ passes anti-slop-check.sh"
    else
      echo "FAIL: .agents/skills/ failed .agents/tools/anti-slop-check.sh:"
      ./.agents/tools/anti-slop-check.sh .agents/skills | sed 's/^/    /'
      FAIL=1
    fi
  fi

  if [[ "$FAIL" -eq 0 ]]; then
    echo "PASS: all expected adapters are thin and portable"
  else
    echo "DRIFT detected. Fix with: ./bin/sync-ai-adapters.sh generate"
  fi
  return "$FAIL"
}

# ---------------------------------------------------------------------------
# generate
# ---------------------------------------------------------------------------

cmd_generate() {
  echo "=== Generate thin AI adapters (source of truth: AGENTS.md) ==="
  if [[ ! -f AGENTS.md ]]; then
    echo "FATAL: AGENTS.md missing; refuse to generate"
    exit 1
  fi
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "(dry-run: no files written)"
  fi

  local entry path fn content
  for entry in "${ADAPTERS[@]}"; do
    path="${entry%%|*}"
    fn="${entry##*|}"
    write_file "$path" "$fn"
  done
  gen_tool_commands

  if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ "$CHANGE" -eq 1 ]]; then
      echo "dry-run: changes would be written"
      return 0
    fi
    echo "dry-run: already in sync"
    return 0
  fi

  if [[ "$CHANGE" -eq 1 ]]; then
    echo ""
    echo "Adapters updated. Show the diff, then commit adapters only (playbooks/sync-ai-adapters.md step 5)."
    echo "  git diff -- CLAUDE.md .cursor/ .agents/rules/ .github/"
  else
    echo "Already in sync; nothing written."
  fi
}

# ---------------------------------------------------------------------------
# dispatch
# ---------------------------------------------------------------------------

case "$CMD" in
  scan)
    cmd_scan
    ;;
  check)
    cmd_check
    exit $?
    ;;
  generate|apply|sync)
    cmd_generate
    ;;
  all)
    cmd_scan
    echo ""
    cmd_check
    exit $?
    ;;
  -h|--help|help)
    sed -n '2,22p' "$0"
    exit 0
    ;;
  *)
    echo "Unknown command: $CMD" >&2
    echo "Usage: $0 {scan|check|generate|all} [--dry-run]" >&2
    exit 2
    ;;
esac
