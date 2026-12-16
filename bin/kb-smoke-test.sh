#!/usr/bin/env bash
# kb-smoke-test.sh
# Prove the commit-time enforcement on a scratch clone. Never touches the real repo:
# every test runs inside a fresh temporary clone of HEAD, removed on exit.
#
# Why this matters: the pre-commit hook is the ONE gate that binds every tool
# (Claude, Grok, Antigravity, Gemini, Cursor, Codex), including auto-run modes,
# because git runs it, not the agent. This script is the tool-independent evidence.
#
# Tests:
#   0. HOOKS        : install-hooks.sh activates .githooks; an absolute path to it reads active (D62).
#   1. INV-MOVE     : top-level inbox capture is BLOCKED.
#   2. INV-ATOMIC   : stray path in a consolidation is BLOCKED.
#   2b. INV-LOG     : consolidation without a log entry is BLOCKED.
#   2c. INV-RECENT  : a raw commit that adds or deletes a node still updates Recently Added.
#   3. Clean pass   : finalize + commit SUCCEEDS.
#   3b. D60         : finalize REFUSES a capture the pass's log line does not name; nothing moves.
#   4. Unrelated commit passes with consolidation invariants N/A.
#   4a. INV-ASSET-B64: oversized base64 data URI in wiki markdown is BLOCKED.
#   4b. SELF-HOTLINK : externally hosted image in a wiki node is BLOCKED.
#   4c. SELF-DEADREF : missing local image in a wiki node is BLOCKED.
#   4c2. INLINE-CODE: an embed shown inside backticks commits; the same embed outside them is BLOCKED (D82).
#   4d. CONV-ATTR    : pandoc image attributes in a wiki node are BLOCKED.
#   4e2. AGENTS CAP : the adapter check fails an AGENTS.md over 10,000 characters (D106).
#   5. Launcher contract: no commit or auto-approve flags, dry runs, ingest mode required.
#   6. Outline proposer: flat=one-node; H1s=split; numbered H2s ignored; DOCX Title/H1.
#   7. SELF-DEADLINK: broken wikilink is BLOCKED by pre-commit.
#   7b. ANCHOR      : a heading anchor resolves under Obsidian's rule; a missing one is BLOCKED (D66).
#   7c. INDEX       : link and verbatim checks judge the staged content, not the disk (D70).
#   8. Density floor: preserve-structure thin node is SKIPPED; authored thin node is HOLLOW.
#   9. JOURNAL      : journal discovery, grep/rg parity, stripped flags FAIL and are BLOCKED.
#  10. VERBATIM     : reword BLOCKED; heading+link allowed; consolidate may append, not reword (D75);
#                     silent delete BLOCKED (D75); a Distilled line is correctable (D79); NEW node allowed (D48);
#                     journal-map body edit allowed (D59); a `third-party` tag re-locks it (D65);
#                     a dead picture may become its own caption, a live one may not (D80).
#  11. NO-TOKEN     : staged wiki/ commits with NO token (D42 gate removed 2026-09-20); no token is minted;
#                    a commit that skipped pre-commit is reported by post-commit; shape checks still block.
#  19. GEMINI     : generate writes no Gemini adapter, check fails if one returns, and the launcher
#                   refuses the gemini provider even when the binary is on PATH (D78).
#  18. OBSIDIAN   : .obsidian/app.json pastes into wiki/assets and excludes sources/ (report 2c-7).
#  17. LOCK       : bin/kb-lock.sh refuses a second writer and takes over stale locks.
#  16. BUMP       : kb-version.sh bump files the [Unreleased] entries under the new version (D71).
#  24. KB-WIKI    : bin/kb-wiki.py search, stale paths (renamed, deleted, untracked, pinned),
#                   supersede cycle, prose age, conflict candidate, map suggestion (#42).
#  24b. RECENT     : git blame dates each paragraph in a journal note, including a paragraph
#                   outside ## Entries; last line in the file is above an older one from the
#                   same commit; a short prefix fails --check; --stage repairs a stale block.
#  13. NO-VERIFY    : deny-skip-hooks.py blocks --no-verify / git commit -n; allows a normal commit
#                    and git push -n (dry-run); denies core.hooksPath overrides and commit-tree and
#                    allows `git log -n 5 && git commit` (D63).
#
# Exit 0 = enforcement works as specified. Non-zero = enforcement is broken; do not trust commits.

# -h/--help prints this header and exits before any action (2026-09-21 audit: --help used to run the real action).
case "${1:-}" in -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; exit 0 ;; esac

set -euo pipefail

# F8: three call sites below use ripgrep with no fallback, so a clone without rg failed
# the whole suite for the wrong reason. Fail fast with a clear message instead.
command -v rg >/dev/null 2>&1 || {
    echo "kb-smoke-test: ripgrep (rg) is required for this suite; install it and re-run." >&2
    exit 2
}

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/kb-smoke.XXXXXX")"
CLONE="$WORK/clone"
PASS=0
FAIL=0

cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

ok()  { PASS=$((PASS+1)); printf '  PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL: %s\n' "$1"; }

assert_in_clone() {
    local top want
    top="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    want="$CLONE"
    # macOS: TMPDIR may be /var/... while git reports /private/var/...
    if command -v realpath >/dev/null 2>&1; then
        top="$(realpath "$top" 2>/dev/null || printf '%s' "$top")"
        want="$(realpath "$CLONE" 2>/dev/null || printf '%s' "$CLONE")"
    fi
    if [ "$top" != "$want" ]; then
        echo "FATAL: expected to be inside scratch clone ($want), got: ${top:-none}" >&2
        echo "Refusing to run destructive git commands outside the scratch clone." >&2
        exit 1
    fi
}

overlay_tooling() {
    # Copy worktree tooling under review into the clone (tracked paths become dirty until reset).
    cp -R "$REPO_ROOT/bin/." "$CLONE/bin/"
    cp -R "$REPO_ROOT/.agents/tools/." "$CLONE/.agents/tools/"
    mkdir -p "$CLONE/.githooks" "$CLONE/.cursor/rules"
    cp "$REPO_ROOT/.githooks/pre-commit" "$CLONE/.githooks/pre-commit"
    # post-commit consumes the approval token (#19 P1); without it the clone tests
    # the gate but never the single-use property.
    if [ -f "$REPO_ROOT/.githooks/post-commit" ]; then
        cp "$REPO_ROOT/.githooks/post-commit" "$CLONE/.githooks/post-commit"
    fi
    # Keep every generated adapter in sync with the overlaid sync-ai-adapters.sh templates.
    # Test 4e byte-matches the two against each other, so overlaying the script but not its
    # output compares worktree templates to HEAD adapters and reports drift that does not
    # exist. Only .cursor/rules was copied before, which made 4e pass or fail depending on
    # which adapter a change happened to touch.
    for a in CLAUDE.md .cursor/rules/knowledge-base.mdc \
             .agents/rules/kb.md .github/copilot-instructions.md; do
        if [ -f "$REPO_ROOT/$a" ]; then
            mkdir -p "$CLONE/$(dirname "$a")"
            cp "$REPO_ROOT/$a" "$CLONE/$a"
        fi
    done
    # Same reason for the generated slash commands: 4e dry-runs the generator from
    # .claude/commands/ since 2026-09-21, so source and output travel together.
    for d in .claude/commands .cursor/commands; do
        if [ -d "$REPO_ROOT/$d" ]; then
            mkdir -p "$CLONE/$d"
            cp -R "$REPO_ROOT/$d/." "$CLONE/$d/"
        fi
    done
    # D56: loops read the contract, not only hooks and bin/. Without these copies a
    # prose change is both wrong and green, because the clone still holds HEAD.
    cp "$REPO_ROOT/AGENTS.md" "$CLONE/AGENTS.md"
    cp "$REPO_ROOT/wiki/index.md" "$CLONE/wiki/index.md"
    mkdir -p "$CLONE/.agents"
    cp "$REPO_ROOT/.agents/SOUL.md" "$CLONE/.agents/SOUL.md"
    cp "$REPO_ROOT/.agents/ARCHITECTURE.md" "$CLONE/.agents/ARCHITECTURE.md"
    # The other top-level governance files too (SUBAGENT-POLICY.md and the rest), so a
    # wording test reads the worktree under review (D64).
    for gf in "$REPO_ROOT"/.agents/*.md; do
        cp "$gf" "$CLONE/.agents/"
    done
    if [ -d "$REPO_ROOT/.agents/templates" ]; then
        mkdir -p "$CLONE/.agents/templates"
        cp -R "$REPO_ROOT/.agents/templates/." "$CLONE/.agents/templates/"
    fi
    # The eval golden set is checked against the clone's wiki (D68).
    if [ -d "$REPO_ROOT/.agents/eval" ]; then
        mkdir -p "$CLONE/.agents/eval"
        cp -R "$REPO_ROOT/.agents/eval/." "$CLONE/.agents/eval/"
    fi
    mkdir -p "$CLONE/playbooks"
    cp -R "$REPO_ROOT/playbooks/." "$CLONE/playbooks/"
    if [ -d "$CLONE/playbooks" ]; then
        while IFS= read -r cf; do
            rel="${cf#"$CLONE/"}"
            if [ ! -e "$REPO_ROOT/$rel" ]; then
                rm -f "$cf"
            fi
        done < <(find "$CLONE/playbooks" -type f)
    fi
    chmod +x "$CLONE/bin/"* "$CLONE/bin/lib/"* "$CLONE/.agents/tools/"* "$CLONE/.githooks/"* 2>/dev/null || true
    # Overlay is additive: drop retired wrappers that exist on HEAD but not in the worktree.
    for w in run-wiki-ingest-as-is.sh run-wiki-consolidate.sh run-wiki-crystallize.sh \
             run-wiki-diff.sh run-wiki-eval.sh run-wiki-ingest.sh run-wiki-lint.sh \
             run-wiki-query.sh run-wiki-refresh.sh run-wiki-research.sh run-sync-ai-adapters.sh; do
        if [ ! -f "$REPO_ROOT/bin/$w" ]; then
            rm -f "$CLONE/bin/$w"
        fi
    done
    # Same for retired adapters (D78): the adapter check fails on a GEMINI.md or .gemini/ that HEAD
    # still holds and the worktree has deleted.
    for a in GEMINI.md .gemini; do
        [ -e "$REPO_ROOT/$a" ] || rm -rf "${CLONE:?}/$a"
    done
}

reset_clone() {
    assert_in_clone
    git reset -q --hard HEAD >/dev/null
    git clean -qfd >/dev/null
    overlay_tooling
}


make_fixture() {
    # $1 = capture path relative to clone root
    mkdir -p "$(dirname "$1")" sources wiki/nodes
    cat > "$1" <<'MD'
---
id: 2099-0101-smoke-capture
title: Smoke Capture
type: source
status: speculative
created: 2099-01-01
tags: [smoke-test]
---

Fixture capture used only by bin/kb-smoke-test.sh inside a scratch clone.
MD
    # Provenance stub so the node source wikilink resolves under check-links.py.
    cat > sources/2099-0101-smoke-capture.md <<'MD'
Fixture source used only by bin/kb-smoke-test.sh inside a scratch clone.
MD
    cat > wiki/nodes/2099-0101-smoke-node.md <<'MD'
---
id: 2099-0101-smoke-node
title: Smoke Node
type: concept
author: me
status: speculative
created: 2099-01-01
source: "[[sources/2099-0101-smoke-capture]]"
tags: [smoke-test]
---

Fixture node used only by bin/kb-smoke-test.sh inside a scratch clone.

## See also

[[maps/example-topics-map]], [[index]].
MD
    printf '\n## [%s] consolidate | smoke-test fixture pass (2099-0101-smoke-capture)\n' "$(date +%Y-%m-%d)" >> wiki/log.md
}

echo "=== kb-smoke-test: scratch clone in $WORK ==="
git clone --quiet "$REPO_ROOT" "$CLONE"
cd "$CLONE"
assert_in_clone
git config user.email "smoke@test.local"
git config user.name  "KB Smoke Test"

# Overlay uncommitted tooling from the worktree so this run verifies the code under review,
# not only the last committed HEAD. Never copies wiki/sources/inbox from the worktree.
overlay_tooling

./bin/install-hooks.sh >/dev/null 2>&1
if [ "$(git config core.hooksPath)" = ".githooks" ] && [ -x .githooks/pre-commit ]; then
    ok "install-hooks.sh activated .githooks in the clone"
else
    bad "core.hooksPath is not .githooks after install-hooks.sh"
fi

# D62: an absolute core.hooksPath to this clone's .githooks is active; a path with no
# pre-commit is not. Every status surface shares kb_hooks_active, so one probe covers them.
git config core.hooksPath "$CLONE/.githooks"
ABS_OUT="$(./bin/kb hooks 2>&1 || true)"
git config core.hooksPath "$WORK/no-hooks-here"
BAD_OUT="$(./bin/kb hooks 2>&1 || true)"
./bin/install-hooks.sh >/dev/null 2>&1
if printf '%s' "$ABS_OUT" | grep -q 'Hooks are active' \
   && printf '%s' "$BAD_OUT" | grep -q 'Hooks are NOT active' \
   && [ "$(git config core.hooksPath)" = ".githooks" ]; then
    ok "hook status reads an absolute core.hooksPath as active and a hookless path as not (D62)"
else
    bad "hook status misreads core.hooksPath (D62)"
    printf 'absolute: %s\nmissing: %s\n' "$ABS_OUT" "$BAD_OUT"
fi

echo ""
echo "--- Test 1: INV-MOVE (capture left at inbox top level must be blocked) ---"
make_fixture "inbox/2099-0101-smoke-capture.md"
git add wiki/ inbox/
set +e
OUT="$(git commit -m 'consolidate: smoke INV-MOVE, expected to be blocked' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    bad "INV-MOVE violation was ALLOWED to commit; hook is not protecting the vault"
    printf '%s\n' "$OUT"
    git reset -q --hard HEAD~1
else
    ok "INV-MOVE violation blocked by pre-commit"
fi
reset_clone

echo ""
echo "--- Test 2: INV-ATOMIC (stray path bundled into a consolidation must be blocked) ---"
make_fixture "inbox/processed/2099-0101-smoke-capture.md"
echo "stray file that does not belong in a consolidation commit" > smoke-stray.txt
git add wiki/ inbox/ smoke-stray.txt
set +e
OUT="$(git commit -m 'consolidate: smoke INV-ATOMIC, expected to be blocked' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    bad "INV-ATOMIC violation was ALLOWED to commit; hook is not protecting atomicity"
    printf '%s\n' "$OUT"
    git reset -q --hard HEAD~1
else
    ok "INV-ATOMIC violation blocked by pre-commit"
fi
reset_clone

echo ""
echo "--- Test 2b: INV-LOG (wiki+inbox without consolidate log line must be blocked) ---"
mkdir -p inbox/processed wiki/nodes
cat > inbox/processed/2099-0101-smoke-capture.md <<'MD'
---
id: 2099-0101-smoke-capture
title: Smoke Capture
type: source
status: speculative
created: 2099-01-01
---
fixture
MD
cat > wiki/nodes/2099-0101-smoke-node.md <<'MD'
---
id: 2099-0101-smoke-node
title: Smoke Node
type: concept
author: me
status: speculative
created: 2099-01-01
---
fixture with links [[maps/example-topics-map]]
MD
git add wiki/nodes/2099-0101-smoke-node.md inbox/processed/2099-0101-smoke-capture.md
set +e
OUT="$(git commit -m 'consolidate: smoke INV-LOG, expected to be blocked' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    bad "INV-LOG omission was ALLOWED; consolidation invariants can be skipped by omitting the log line"
    printf '%s\n' "$OUT"
    git reset -q --hard HEAD~1
else
    ok "INV-LOG omission blocked by pre-commit"
fi
reset_clone

echo ""
echo "--- Test 2c: INV-RECENT (add and delete refresh Recently Added inside the commit) ---"
# These two commits must not stay on the clone: test 3 reuses the same capture name.
RECENT_BASE="$(git rev-parse HEAD)"
make_fixture "inbox/2099-0101-smoke-capture.md"
mv inbox/2099-0101-smoke-capture.md inbox/processed/
git add inbox/processed/ sources/ wiki/nodes/ wiki/log.md
set +e
OUT="$(git commit -m 'consolidate: smoke INV-RECENT add, hook must record the node' 2>&1)"
RC=$?
set -e
git show HEAD:wiki/index.md > "$WORK/recent-add.md" 2>/dev/null || true
if [ "$RC" -eq 0 ] && grep -F -q 'Smoke Node' "$WORK/recent-add.md"; then
    ok "INV-RECENT: a commit that forgot the stack still records the new node"
else
    bad "INV-RECENT did not record the new node (rc=$RC)"
    printf '%s\n' "$OUT" | tail -20
fi
git rm -q wiki/nodes/2099-0101-smoke-node.md
set +e
DEL_OUT="$(git commit -m 'edit: smoke INV-RECENT delete, hook must drop the node' 2>&1)"
DEL_RC=$?
set -e
git show HEAD:wiki/index.md > "$WORK/recent-del.md" 2>/dev/null || true
if [ "$DEL_RC" -eq 0 ] && ! grep -F -q 'Smoke Node' "$WORK/recent-del.md"; then
    ok "INV-RECENT: deleting a node drops its line in the same commit"
else
    bad "INV-RECENT left a deleted node on the stack (rc=$DEL_RC)"
    printf '%s\n' "$DEL_OUT" | tail -20
fi
git reset -q --hard "$RECENT_BASE"
reset_clone

echo ""
echo "--- Test 3: clean consolidation via finalize script must succeed ---"
make_fixture "inbox/2099-0101-smoke-capture.md"
git add inbox/ wiki/
set +e
OUT="$(./bin/wiki-finalize-consolidation.sh 2>&1)"
RC=$?
set -e
if [ "$RC" -ne 0 ]; then
    bad "finalize script failed on a clean pass"
    printf '%s\n' "$OUT"
else
    set +e
    OUT="$(git commit -m 'consolidate: smoke clean pass, expected to succeed' 2>&1)"
    RC=$?
    set -e
    if [ "$RC" -eq 0 ]; then
        ok "clean consolidation pass committed (finalize + hook agree)"
    else
        bad "clean consolidation pass was blocked; hook or finalize is broken"
        printf '%s\n' "$OUT"
    fi
fi
reset_clone

echo ""
echo "--- Test 3b: finalize refuses a capture the log line does not name (D60) ---"
make_fixture "inbox/2099-0101-smoke-capture.md"
cat > inbox/2099-0101-smoke-late-arrival.md <<'MD'
---
id: 2099-0101-smoke-late-arrival
title: Smoke Late Arrival
type: source
created: 2099-01-01
---

A capture that landed mid-pass and was never read.
MD
set +e
OUT="$(./bin/wiki-finalize-consolidation.sh 2>&1)"
RC=$?
set -e
if [ "$RC" -ne 0 ] && printf '%s' "$OUT" | grep -q 'smoke-late-arrival' \
   && [ -f inbox/2099-0101-smoke-late-arrival.md ] && [ -f inbox/2099-0101-smoke-capture.md ]; then
    ok "finalize refused an unnamed capture and moved nothing"
else
    bad "finalize marked an unread capture processed (rc=$RC)"
    printf '%s\n' "$OUT"
fi
reset_clone

echo ""
echo "--- Test 4: unrelated docs commit must pass with invariants N/A ---"
echo "smoke note" > docs/smoke-note.md
git add docs/smoke-note.md
set +e
OUT="$(git commit -m 'docs: smoke non-consolidation commit, expected to succeed' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    ok "non-consolidation commit passed (hook stays out of the way)"
else
    bad "non-consolidation commit was blocked; hook is over-matching"
    printf '%s\n' "$OUT"
fi
reset_clone

echo ""
echo "--- Test 4a: INV-ASSET-B64 (large data URI must be blocked) ---"
mkdir -p wiki/nodes
{
    cat <<'MD'
---
id: 2099-0101-smoke-b64
title: Smoke Base64 Asset
type: concept
author: me
status: speculative
created: 2099-01-01
---

This fixture proves that embedded binary payloads cannot bypass the asset ceilings. See [[maps/knowledge-systems-map]].

![embedded](data:image/png;base64,
MD
    awk 'BEGIN { for (i = 0; i < 2100; i++) printf "A" }'
    printf ')\n'
} > wiki/nodes/2099-0101-smoke-b64.md
git add wiki/nodes/2099-0101-smoke-b64.md
set +e
OUT="$(git commit -m 'test: smoke INV-ASSET-B64, expected to be blocked' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    bad "INV-ASSET-B64 violation was ALLOWED to commit"
    printf '%s\n' "$OUT"
    git reset -q --hard HEAD~1
elif [[ "$OUT" == *"[INV-ASSET-B64]"* ]]; then
    ok "INV-ASSET-B64 violation blocked by asset invariants"
else
    bad "base64 commit was blocked, but not by INV-ASSET-B64"
    printf '%s\n' "$OUT"
fi
reset_clone

echo ""
echo "--- Test 4b: SELF-HOTLINK (external image must be blocked) ---"
cat > wiki/nodes/2099-0101-smoke-hotlink.md <<'MD'
---
id: 2099-0101-smoke-hotlink
title: Smoke Hotlinked Image
type: concept
author: me
status: speculative
created: 2099-01-01
---

This deliberately detailed fixture explains that durable wiki knowledge must remain available without a network connection. The prose is intentionally substantial so the test isolates the embedded external image rather than triggering a density-related finding. It connects to [[maps/knowledge-systems-map]] and states the expected local-first behavior directly: images may supplement the text, but the text must preserve the meaning and every retained image must live inside the repository under the governed asset paths.

![x](https://example.com/x.png)
MD
git add wiki/nodes/2099-0101-smoke-hotlink.md
set +e
OUT="$(git commit -m 'test: smoke SELF-HOTLINK, expected to be blocked' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    bad "SELF-HOTLINK violation was ALLOWED to commit"
    printf '%s\n' "$OUT"
    git reset -q --hard HEAD~1
elif [[ "$OUT" == *"SELF-HOTLINK"* ]]; then
    ok "SELF-HOTLINK violation blocked by self-containment"
else
    bad "hotlink commit was blocked, but not by SELF-HOTLINK"
    printf '%s\n' "$OUT"
fi
reset_clone

echo ""
echo "--- Test 4c: SELF-DEADREF (missing local image must be blocked) ---"
cat > wiki/nodes/2099-0101-smoke-deadref.md <<'MD'
---
id: 2099-0101-smoke-deadref
title: Smoke Missing Image
type: concept
author: me
status: speculative
created: 2099-01-01
---

This fixture contains readable local-first guidance and a connection to [[maps/knowledge-systems-map]], but deliberately embeds an image that is absent from the repository.

![x](assets/missing-smoke.png)
MD
git add wiki/nodes/2099-0101-smoke-deadref.md
set +e
OUT="$(git commit -m 'test: smoke SELF-DEADREF, expected to be blocked' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    bad "SELF-DEADREF violation was ALLOWED to commit"
    printf '%s\n' "$OUT"
    git reset -q --hard HEAD~1
elif [[ "$OUT" == *"SELF-DEADREF"* ]]; then
    ok "SELF-DEADREF violation blocked by self-containment"
else
    bad "dead image reference commit was blocked, but not by SELF-DEADREF"
    printf '%s\n' "$OUT"
fi
reset_clone

echo ""
echo "--- Test 4c2: inline code shows an embed, it does not make one (D82) ---"
IC_BASE="$(git rev-parse HEAD)"
cat > wiki/nodes/2099-0101-smoke-inline-code.md <<'MD'
---
id: 2099-0101-smoke-inline-code
title: Smoke Inline Code Image
type: concept
author: me
status: speculative
created: 2099-01-01
---

This fixture teaches markdown syntax and links [[index]]: a picture is written `![x](assets/missing-smoke.png)`, or with double backticks ``![x](assets/missing-smoke.png)``.
MD
git add wiki/nodes/2099-0101-smoke-inline-code.md
set +e
IC_OUT="$(git commit -m 'test: smoke image syntax inside inline code' 2>&1)"; IC_RC=$?
printf '\n![x](assets/missing-smoke.png)\n' >> wiki/nodes/2099-0101-smoke-inline-code.md
git add wiki/nodes/2099-0101-smoke-inline-code.md
IC2_OUT="$(git commit -m 'test: smoke real dead embed, expected to be blocked' 2>&1)"; IC2_RC=$?
set -e
if [ "$IC_RC" -eq 0 ] && [ "$IC2_RC" -ne 0 ] && [[ "$IC2_OUT" == *"SELF-DEADREF"* ]]; then
    ok "an embed inside inline code commits; the same embed outside it is blocked (D82)"
else
    bad "inline-code embed handling wrong (inline rc=$IC_RC, real rc=$IC2_RC)"
    printf '%s\n' "$IC_OUT"
fi
git reset -q --hard "$IC_BASE"
reset_clone

echo ""
echo "--- Test 4d: CONV-ATTR (pandoc image attribute must be blocked) ---"
cat > wiki/nodes/2099-0101-smoke-conv.md <<'MD'
---
id: 2099-0101-smoke-conv
title: Smoke Conversion Attribute
type: concept
author: me
status: speculative
created: 2099-01-01
---

This fixture isolates a document-conversion artifact in otherwise ordinary wiki prose linked to [[maps/knowledge-systems-map]].

![](foo.png){width="50%"}
MD
git add wiki/nodes/2099-0101-smoke-conv.md
set +e
OUT="$(git commit -m 'test: smoke CONV-ATTR, expected to be blocked' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    bad "CONV-ATTR violation was ALLOWED to commit"
    printf '%s\n' "$OUT"
    git reset -q --hard HEAD~1
elif [[ "$OUT" == *"[CONV-ATTR]"* ]]; then
    ok "CONV-ATTR violation blocked by conversion-artifact checker"
else
    bad "conversion artifact commit was blocked, but not by CONV-ATTR"
    printf '%s\n' "$OUT"
fi
reset_clone

echo ""
echo "--- Test 4d2: CONV-FF (a form feed before a fence must be blocked, D96) ---"
# pdfminer, behind markitdown's PDF path, writes a form feed after every page. Before a ``` line it
# hides the fence from markdown, and the rest of the file renders as code (the -nopgbrk lesson).
printf -- '---\nid: 2099-0101-smoke-ff\ntitle: Smoke Form Feed\ntype: concept\nauthor: me\nstatus: speculative\ncreated: 2099-01-01\n---\n\nThis fixture isolates a PDF page break before a code fence, linked to [[maps/knowledge-systems-map]].\n\n\014```\ncode\n```\n' \
    > wiki/nodes/2099-0101-smoke-ff.md
git add wiki/nodes/2099-0101-smoke-ff.md
set +e
OUT="$(git commit -m 'test: smoke CONV-FF, expected to be blocked' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    bad "CONV-FF violation was ALLOWED to commit"
    git reset -q --hard HEAD~1
elif [[ "$OUT" == *"[CONV-FF]"* ]]; then
    ok "CONV-FF: a form feed before a fence is blocked by the conversion checker"
else
    bad "form-feed commit was blocked, but not by CONV-FF"
    printf '%s\n' "$OUT"
fi
reset_clone

echo ""
echo "--- Test 4e2: the adapter check fails an AGENTS.md over Grok's cap (D106) ---"
# The live adapter check runs in kb check and CI (#33 step 2); here only its behaviour.
# 4e2 (D106): Grok truncates AGENTS.md at 10,000 characters; the adapter check fails a longer
# contract. A padded copy, never the real file. Multi-byte padding proves characters are counted.
python3 - "$WORK/agents-long.md" "$WORK/agents-exact.md" <<'PY'
import sys
base = open("AGENTS.md", encoding="utf-8").read()
open(sys.argv[1], "w", encoding="utf-8").write(base + "x" * (10001 - len(base)))
open(sys.argv[2], "w", encoding="utf-8").write(base + "\u2014" * (10000 - len(base)))
PY
set +e
CAP_OUT="$(KB_AGENTS_FILE="$WORK/agents-long.md" ./bin/sync-ai-adapters.sh check 2>&1)"; CAP_RC=$?
KB_AGENTS_FILE="$WORK/agents-exact.md" ./bin/sync-ai-adapters.sh check >/dev/null 2>&1; EXACT_RC=$?
set -e
if [ "$CAP_RC" -ne 0 ] && printf '%s' "$CAP_OUT" | grep -q 'Grok CLI truncates AGENTS.md at 10,000 characters' \
   && [ "$EXACT_RC" -eq 0 ]; then
    ok "adapter check fails AGENTS.md over 10,000 characters and counts characters, not bytes (D106)"
else
    bad "AGENTS.md character cap wrong (over rc=$CAP_RC, exactly 10,000 multi-byte rc=$EXACT_RC)"
fi

# --- Launcher acceptance against the overlayed clone (never writes the real worktree). ---
KB_BIN="$CLONE/bin/kb"

if [ -x "$KB_BIN" ]; then
    echo ""
    echo "--- Test 5: launcher contract (A1-A6; the dispatcher keeps no gates beyond the ingest mode, #35) ---"
    if ! rg -n 'git commit|--no-verify|dangerously-skip|--yolo|always-approve' \
        "$KB_BIN" "$CLONE/bin/lib/" >/dev/null 2>&1; then
        ok "A2: launcher source has no commit/auto-approve flags"
    else
        bad "A2: launcher source mentions a forbidden flag"
    fi

    HIT="$(rg -l 'bin/kb(?!-)' "$CLONE/playbooks/" "$CLONE/.claude/" "$CLONE/.agents/" "$CLONE/.githooks/" 2>/dev/null \
        | grep -vE 'playbooks/kb-launcher\.md|\.claude/commands/kb\.md|\.agents/memory/|\.agents/MEMORY\.md' || true)"
    if [ -z "$HIT" ]; then
        ok "A3: no loop depends on bin/kb outside kb-launcher adapters"
    else
        bad "A3: unexpected bin/kb references: $HIT"
    fi

    BEFORE="$(git -C "$CLONE" status --porcelain)"
    DRY_OK=1
    # The dry runs name --provider claude, and the launcher checks it with `command -v`. A CI
    # runner has no claude binary, so A4 failed there (first Linux run, 2026-10-04, PR #5). A
    # stub on PATH answers the check; a dry run never executes it. Test 19 stubs the same way.
    mkdir -p "$WORK/fakebin-a4"
    printf '#!/bin/sh\nexit 0\n' > "$WORK/fakebin-a4/claude"
    chmod +x "$WORK/fakebin-a4/claude"
    A4_PATH="$WORK/fakebin-a4:$PATH"
    for v in ingest consolidate query lint crystallize research refresh session eval emerge adapters; do
        case "$v" in
            ingest) arg="https://example.com"; extra="--as-is" ;;
            research) arg="smoke topic"; extra="" ;;
            refresh) arg="wiki/nodes/smoke.md"; extra="" ;;
            query) arg="smoke question"; extra="" ;;
            session) arg="fitness"; extra="" ;;
            *) arg=""; extra="" ;;
        esac
        set +e
        if [ -n "$arg" ]; then
            # shellcheck disable=SC2086
            PATH="$A4_PATH" "$KB_BIN" "$v" "$arg" --dry-run --provider claude $extra >/dev/null 2>&1
        else
            # shellcheck disable=SC2086
            PATH="$A4_PATH" "$KB_BIN" "$v" --dry-run --provider claude $extra >/dev/null 2>&1
        fi
        [ $? -eq 0 ] || DRY_OK=0
        set -e
    done
    set +e
    PATH="$A4_PATH" "$KB_BIN" ingest https://example.com --atomize --dry-run --provider claude >/dev/null 2>&1
    [ $? -eq 0 ] || DRY_OK=0
    PATH="$A4_PATH" "$KB_BIN" ingest https://example.com --distill --dry-run --provider claude >/dev/null 2>&1
    [ $? -eq 0 ] || DRY_OK=0
    set -e
    AFTER="$(git -C "$CLONE" status --porcelain)"
    if [ "$DRY_OK" -eq 1 ] && [ "$BEFORE" = "$AFTER" ]; then
        ok "A4: dry-run verbs exit 0 and leave git status unchanged"
    else
        bad "A4: dry-run failed or dirtied the tree"
    fi

    set +e
    "$KB_BIN" ingest https://example.com --dry-run --provider claude >/dev/null 2>&1
    RC_NOMODE=$?
    set -e
    if [ "$RC_NOMODE" -ne 0 ]; then
        ok "A4b: ingest without --as-is/--distill/--atomize is refused"
    else
        bad "A4b: ingest without mode should hard-refuse (rc=$RC_NOMODE)"
    fi

    set +e
    "$KB_BIN" </dev/null >/dev/null 2>&1
    RC=$?
    set -e
    if [ "$RC" -eq 2 ]; then
        ok "A5: no verb prints usage and exits 2 (does not hang)"
    else
        bad "A5: no verb exited $RC (want 2)"
    fi

    set +e
    OUT="$("$KB_BIN" ingest --as-is --provider codex x --dry-run 2>&1)"
    RC=$?
    set -e
    if [ "$RC" -ne 0 ] && printf '%s' "$OUT" | grep -q 'playbooks/wiki-ingest.md'; then
        ok "A6: missing provider prints manual playbook fallback"
    else
        bad "A6: missing provider handling broken (rc=$RC)"
        printf '%s\n' "$OUT" | head -10
    fi

    # A8-A11 went with the launcher gates (#35, 2026-10-06): the ingest and consolidate playbooks
    # refuse inbox/ and raw/ sources, cap waves at 15, and wait for a committed consolidate; the
    # pre-commit hook gates every commit whether or not bin/kb started the loop.

    WRAP_OK=1
    for w in run-wiki-ingest-as-is.sh run-wiki-consolidate.sh run-wiki-crystallize.sh \
             run-wiki-diff.sh run-wiki-eval.sh run-wiki-ingest.sh run-wiki-lint.sh \
             run-wiki-query.sh run-wiki-refresh.sh run-wiki-research.sh run-sync-ai-adapters.sh; do
        if [ -f "$CLONE/bin/$w" ]; then
            bad "A1: retired wrapper bin/$w still present"
            WRAP_OK=0
        fi
    done
    [ "$WRAP_OK" -eq 1 ] && ok "A1: retired loop wrappers are absent"


else
    echo ""
    echo "--- Test 5: launcher skipped (bin/kb absent) ---"
    bad "A1: bin/kb missing; cannot verify launcher contract"
fi

echo ""
echo "--- Test 6: artifact outline proposer ---"
OUTLINE="$CLONE/bin/propose-artifact-outline.py"
if [ ! -f "$OUTLINE" ]; then
    bad "O0: bin/propose-artifact-outline.py missing from overlay"
else
    EMPTY_MAPS="$WORK/empty-maps"
    mkdir -p "$EMPTY_MAPS"

    FLAT="$WORK/flat.md"
    printf '%s\n' '---' 'title: Flat note' '---' '' 'Just a paragraph. No headings.' > "$FLAT"
    FLAT_JSON="$("$OUTLINE" --json --maps-dir "$EMPTY_MAPS" "$FLAT")"
    if printf '%s' "$FLAT_JSON" | grep -q '"action": "one-node"'; then
        ok "O1: flat markdown proposes one-node"
    else
        bad "O1: flat markdown should be one-node ($FLAT_JSON)"
    fi

    H1S="$WORK/h1s.md"
    printf '%s\n' '---' 'title: Book' '---' '' '# Alpha' 'text' '' '# Beta' 'text' '' '# Gamma' 'text' > "$H1S"
    H1_JSON="$("$OUTLINE" --json --maps-dir "$EMPTY_MAPS" "$H1S")"
    if printf '%s' "$H1_JSON" | grep -q '"action": "split"' \
        && printf '%s' "$H1_JSON" | grep -q '"propose_map": true' \
        && printf '%s' "$H1_JSON" | grep -q 'Alpha'; then
        ok "O2: three H1s propose split + map"
    else
        bad "O2: three H1s should split ($H1_JSON)"
    fi

    NEST="$WORK/nested.md"
    printf '%s\n' '# Guide' '' '## 1. Stop Arguing' 'x' '' '## 2. Stop Chasing' 'x' '' '## Quick Daily Practices' 'x' > "$NEST"
    NEST_JSON="$("$OUTLINE" --json --maps-dir "$EMPTY_MAPS" "$NEST")"
    if printf '%s' "$NEST_JSON" | grep -q '"action": "one-node"'; then
        ok "O3: numbered H2s under one H1 stay one-node"
    else
        bad "O3: nested practice H2s should not split ($NEST_JSON)"
    fi

    DOCX="$WORK/sections.docx"
    python3 - "$DOCX" <<'PY'
import sys, zipfile
from xml.etree.ElementTree import Element, SubElement, tostring

W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
document = Element(f"{{{W}}}document")
body = SubElement(document, f"{{{W}}}body")

def add(style, text):
    p = SubElement(body, f"{{{W}}}p")
    ppr = SubElement(p, f"{{{W}}}pPr")
    ps = SubElement(ppr, f"{{{W}}}pStyle")
    ps.set(f"{{{W}}}val", style)
    r = SubElement(p, f"{{{W}}}r")
    t = SubElement(r, f"{{{W}}}t")
    t.text = text

add("Title", "Thoughts")
add("Heading1", "Thoughts")
add("Title", "Fitness notes")
add("Heading2", "ignored child")
xml = tostring(document, encoding="utf-8", xml_declaration=True)
with zipfile.ZipFile(sys.argv[1], "w") as zf:
    zf.writestr("word/document.xml", xml)
PY
    DOCX_JSON="$("$OUTLINE" --json --maps-dir "$EMPTY_MAPS" "$DOCX")"
    if printf '%s' "$DOCX_JSON" | grep -q '"action": "split"' \
        && printf '%s' "$DOCX_JSON" | grep -q 'Fitness notes' \
        && ! printf '%s' "$DOCX_JSON" | grep -q 'ignored child'; then
        ok "O4: DOCX Title/Heading1 split collapses duplicate Thoughts"
    else
        bad "O4: DOCX outline failed ($DOCX_JSON)"
    fi

    FILLED_MAPS="$WORK/filled-maps"
    mkdir -p "$FILLED_MAPS"
    printf '%s\n' '---' 'id: other-map' 'title: Other' 'type: map' '---' > "$FILLED_MAPS/other-map.md"
    FILLED_JSON="$("$OUTLINE" --json --maps-dir "$FILLED_MAPS" "$H1S")"
    if printf '%s' "$FILLED_JSON" | grep -q '"propose_map": false'; then
        ok "O5: existing maps do not propose a new map"
    else
        bad "O5: should not propose_map when maps exist ($FILLED_JSON)"
    fi
fi

echo ""
echo "--- Test 6b: admission/retain proposer ---"
ADMIT="$CLONE/bin/propose-admission.py"
if [ ! -f "$ADMIT" ]; then
    bad "P0: bin/propose-admission.py missing from overlay"
else
    WEB_JSON="$("$ADMIT" --json https://example.com/post)"
    if printf '%s' "$WEB_JSON" | grep -q '"kind": "web"' \
        && printf '%s' "$WEB_JSON" | grep -q '"suggested_retain": "md-only"' \
        && printf '%s' "$WEB_JSON" | grep -q '"suggested_shape": "distill"' \
        && printf '%s' "$WEB_JSON" | grep -q '"ice": "agent"'; then
        ok "P1: web URL defaults md-only distill; the agent prints ICE (D64)"
    else
        bad "P1: web URL proposal ($WEB_JSON)"
    fi

    YT_JSON="$("$ADMIT" --json 'https://www.youtube.com/watch?v=abcdefghijk')"
    if printf '%s' "$YT_JSON" | grep -q '"kind": "youtube"' \
        && printf '%s' "$YT_JSON" | grep -q '"suggested_retain": "md-only"'; then
        ok "P2: YouTube defaults md-only (no video blob)"
    else
        bad "P2: YouTube proposal ($YT_JSON)"
    fi

    PDF="$WORK/lossy.pdf"
    printf 'x' > "$PDF"
    PDF_JSON="$("$ADMIT" --json "$PDF")"
    if printf '%s' "$PDF_JSON" | grep -q '"kind": "document"' \
        && printf '%s' "$PDF_JSON" | grep -q '"suggested_retain": "retain"'; then
        ok "P3: small PDF suggests retain (lossy office)"
    else
        bad "P3: PDF proposal ($PDF_JSON)"
    fi

    VID="$WORK/clip.mp4"
    printf 'x' > "$VID"
    VID_JSON="$("$ADMIT" --json "$VID")"
    if printf '%s' "$VID_JSON" | grep -q '"suggested_retain": "external"'; then
        ok "P4: video suggests external"
    else
        bad "P4: video proposal ($VID_JSON)"
    fi
fi

echo ""
echo "--- Test 6c: no pre-autonomy gate wording (D64) ---"
# The 2026-09-20 shift removed the human stops; these phrases told agents they still exist.
STALE="$(cd "$CLONE" && rg -n -F -i \
    -e 'Keep auto-run and agent-driven modes OFF' -e 'approve the staged git diff' \
    -e 'approve git diff' -e 'approve the git diff' -e 'human confirms admit or refuse' \
    -e 'that review is the yes' -e 'must review the new inbox' -e 'shows it to the human' \
    -e 'cards, STOPS' -e '"ice": "ask"' \
    bin/ playbooks/ README.md .claude/commands/ .agents/ \
    -g '!kb-smoke-test.sh' -g '!.agents/memory/**' -g '!.agents/MEMORY.md' 2>/dev/null || true)"
if [ -z "$STALE" ]; then
    ok "no launcher, helper, or playbook text describes the removed human gates"
else
    bad "pre-autonomy gate wording is back (D64)"
    printf '%s\n' "$STALE"
fi

echo ""
echo "--- Test 6d: a stale eval golden case fails (D68) ---"
# The live golden set runs in kb check (#33 step 2); here only a stale case must fail.
set +e
EV_TMP="$WORK/stale-cases.json"
printf '%s\n' '{"version": 1, "cases": [{"id": "q-x", "question": "x", "expected_paths": ["wiki/index.md"], "required_claims": ["a claim no page in this wiki makes"]}]}' > "$EV_TMP"
EV_BAD="$(python3 .agents/tools/check-eval-faithfulness.py --check-cases --cases "$EV_TMP" 2>&1)"; EV_BAD_RC=$?
set -e
if [ "$EV_BAD_RC" -ne 0 ] && printf '%s' "$EV_BAD" | grep -q 'EVAL-STALE-CASE'; then
    ok "a golden claim no page makes fails the case check"
else
    bad "golden set drift check wrong (stale rc=$EV_BAD_RC)"
    printf '%s\n' "$EV_BAD"
fi

echo ""
echo "--- Test 7: SELF-DEADLINK (broken wikilink must be blocked) ---"
cat > wiki/nodes/2099-0101-smoke-deadlink.md <<'MD'
---
id: 2099-0101-smoke-deadlink
title: Smoke Broken Link
type: concept
author: me
status: speculative
created: 2099-01-01
---

This node points to a nonexistent node [[missing-node]] to test link linting.
MD
git add wiki/nodes/2099-0101-smoke-deadlink.md
set +e
OUT="$(git commit -m 'test: smoke DEADLINK, expected to be blocked' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    bad "Broken wikilink was ALLOWED to commit"
    printf '%s\n' "$OUT"
    git reset -q --hard HEAD~1
else
    ok "Broken wikilink blocked by pre-commit (check-links.py)"
fi
reset_clone

echo ""
echo "--- Test 7b: heading anchors use Obsidian's matching (D66) ---"
cat > wiki/nodes/2099-0101-smoke-anchor.md <<'MD'
---
id: 2099-0101-smoke-anchor
title: Smoke Anchor
type: concept
author: me
created: 2099-01-01
---

This fixture holds a heading written with an escaped period, the way a document converter leaves it, so the link checker can prove it matches anchors the way Obsidian does. It links to [[maps/example-topics-map]] and to its own heading [[2099-0101-smoke-anchor#29. Eval Stack]].

### 29\. Eval Stack

Body text under the heading.
MD
git add wiki/nodes/2099-0101-smoke-anchor.md
set +e
A_OK="$(git commit -m 'test: smoke anchor that Obsidian resolves' 2>&1)"; A_OK_RC=$?
set -e
printf '\nSee [[2099-0101-smoke-anchor#No Such Heading]].\n' >> wiki/nodes/2099-0101-smoke-anchor.md
git add wiki/nodes/2099-0101-smoke-anchor.md
set +e
A_BAD="$(git commit -m 'test: smoke dead anchor, expected to be blocked' 2>&1)"; A_BAD_RC=$?
set -e
if [ "$A_OK_RC" -eq 0 ] && [ "$A_BAD_RC" -ne 0 ] && printf '%s' "$A_BAD" | grep -q 'no such heading'; then
    ok "heading anchors: escaped-period heading resolves, a missing heading is blocked (D66)"
else
    bad "heading anchor check wrong (resolvable rc=$A_OK_RC, dead rc=$A_BAD_RC)"
    printf '%s\n%s\n' "$A_OK" "$A_BAD"
fi
reset_clone

echo ""
echo "--- Test 7c: hook checks read the index, not the working tree (D70) ---"
PART=wiki/nodes/2099-0101-smoke-partial.md
cat > "$PART" <<'MD'
---
id: 2099-0101-smoke-partial
title: Smoke Partial Staging
type: concept
author: me
created: 2099-01-01
---

This fixture is staged in one state and left in another on disk, so the hook must judge what the commit holds. It links to [[maps/example-topics-map]] and to [[a-partial-target-that-does-not-exist]].
MD
git add "$PART"
sed -i.bak 's/ and to \[\[a-partial-target-that-does-not-exist\]\]//' "$PART" && rm -f "$PART.bak"
set +e
P1="$(git commit -m 'test: dead link staged, fixed only on disk' 2>&1)"; P1_RC=$?
set -e
git add "$PART"
printf '\nOn disk only: [[another-missing-partial-target]].\n' >> "$PART"
set +e
P2="$(git commit -m 'test: clean link staged, broken only on disk' 2>&1)"; P2_RC=$?
set -e
git checkout -q -- "$PART"
cat > wiki/nodes/2099-0101-smoke-partial-verbatim.md <<'MD'
---
id: 2099-0101-smoke-partial-verbatim
title: Smoke Partial Verbatim
type: concept
author: other
created: 2099-01-01
tags: [as-is, preserve-structure]
preserve_structure: true
---

The staged copy of this sentence gets reworded while the disk copy stays original.
MD
git add wiki/nodes/2099-0101-smoke-partial-verbatim.md
git commit -q -m 'test: partial verbatim fixture' >/dev/null 2>&1 || true
sed -i.bak 's/gets reworded/was quietly reworded/' wiki/nodes/2099-0101-smoke-partial-verbatim.md
rm -f wiki/nodes/*.bak
git add wiki/nodes/2099-0101-smoke-partial-verbatim.md
git show HEAD:wiki/nodes/2099-0101-smoke-partial-verbatim.md > wiki/nodes/2099-0101-smoke-partial-verbatim.md
set +e
P3="$(git commit -m 'test: verbatim reword staged, original on disk' 2>&1)"; P3_RC=$?
set -e
if [ "$P1_RC" -ne 0 ] && [ "$P2_RC" -eq 0 ] && [ "$P3_RC" -ne 0 ]; then
    ok "hook judges the staged content: staged dead link and staged reword blocked, disk-only break ignored (D70)"
else
    bad "hook read the working tree (staged dead link rc=$P1_RC, disk-only break rc=$P2_RC, staged reword rc=$P3_RC)"
    printf '%s\n---\n%s\n---\n%s\n' "$P1" "$P2" "$P3"
fi
reset_clone

echo ""
echo "--- Test 8: density floor preserve-structure exemption ---"
HOLLOW_DIR="$WORK/hollow-fixtures"
mkdir -p "$HOLLOW_DIR"
cat > "$HOLLOW_DIR/authored-thin.md" <<'MD'
---
id: 2099-0101-authored-thin
title: Authored Thin
type: concept
status: speculative
created: 2099-01-01
---

Short agent-authored body that must fail the floor.
MD
cat > "$HOLLOW_DIR/asis-thin.md" <<'MD'
---
id: 2099-0101-asis-thin
title: As-Is Thin
type: concept
status: claimed
created: 2099-01-01
tags: [as-is, preserve-structure]
preserve_structure: true
---

Short verbatim source body that must be skipped.
MD
HOLLOW_CHECK="$CLONE/.agents/tools/hollow-node-check.sh"
set +e
AUTHORED_OUT="$("$HOLLOW_CHECK" "$HOLLOW_DIR/authored-thin.md" 2>&1)"
AUTHORED_RC=$?
ASIS_OUT="$("$HOLLOW_CHECK" "$HOLLOW_DIR/asis-thin.md" 2>&1)"
ASIS_RC=$?
set -e
if [ "$AUTHORED_RC" -ne 0 ] && printf '%s' "$AUTHORED_OUT" | grep -q '^HOLLOW:'; then
    ok "Authored thin node fails density floor"
else
    bad "Authored thin node should be HOLLOW (rc=$AUTHORED_RC)"
    printf '%s\n' "$AUTHORED_OUT"
fi
if [ "$ASIS_RC" -eq 0 ] && printf '%s' "$ASIS_OUT" | grep -q '1 preserve-structure' \
    && ! printf '%s' "$ASIS_OUT" | grep -q '^HOLLOW:'; then
    ok "Preserve-structure thin node is exempt from density floor"
else
    bad "Preserve-structure thin node should be skipped (rc=$ASIS_RC)"
    printf '%s\n' "$ASIS_OUT"
fi

echo ""
echo "--- Test 8b: journal nodes skip the density floor and anti-slop (D109) ---"
# The human's own words are never padded or slop-checked (human, 2026-10-04). A journal node
# is tagged `journal`, or is in wiki/nodes/ and linked from a `journal: true` map; a
# `third-party` tag overrides both (D65).
set +e
cat > "$HOLLOW_DIR/journal-tagged-thin.md" <<'MD'
---
id: 2099-0101-smoke-journal-tagged
title: Smoke Journal Tagged
type: concept
created: 2099-01-01
source: none
tags: [smoke, journal]
---

A short note in my own words.
MD
JT_OUT="$("$HOLLOW_CHECK" "$HOLLOW_DIR/journal-tagged-thin.md" 2>&1)"; JT_RC=$?
J_MAP="$(rg -l '^journal: true$' wiki/maps/*.md | head -1)"
cat > wiki/nodes/2099-0101-smoke-journal-thin.md <<'MD'
---
id: 2099-0101-smoke-journal-thin
title: Smoke Journal Thin
type: concept
author: me
created: 2099-01-01
source: none
tags: [smoke]
---

A crucial short thought in my own words.
MD
printf '\n- [[2099-0101-smoke-journal-thin]]\n' >> "$J_MAP"
JM_OUT="$("$HOLLOW_CHECK" wiki/nodes/2099-0101-smoke-journal-thin.md 2>&1)"; JM_RC=$?
JS_OUT="$(.agents/tools/anti-slop-check.sh wiki/nodes/2099-0101-smoke-journal-thin.md 2>&1)"; JS_RC=$?
cat > "$HOLLOW_DIR/index-recent.md" <<'MD'
# Index

<!-- kb-recent:begin (generated by ./bin/kb-wiki.py recent --write; do not edit) -->
- **2099-01-01**: [[2099-0101-smoke-journal-thin|Smoke Journal Thin: Let's leverage a crucial short thought]]
<!-- kb-recent:end -->

Clean hub prose outside the generated block.
MD
JR_OK_OUT="$(.agents/tools/anti-slop-check.sh "$HOLLOW_DIR/index-recent.md" 2>&1)"; JR_OK_RC=$?
printf '\nLet us delve into hub prose outside the block.\n' >> "$HOLLOW_DIR/index-recent.md"
JR_BAD_OUT="$(.agents/tools/anti-slop-check.sh "$HOLLOW_DIR/index-recent.md" 2>&1)"; JR_BAD_RC=$?
sed -i.bak 's/^tags: \[smoke\]$/tags: [smoke, third-party]/' wiki/nodes/2099-0101-smoke-journal-thin.md && rm -f wiki/nodes/2099-0101-smoke-journal-thin.md.bak
TP_OUT="$("$HOLLOW_CHECK" wiki/nodes/2099-0101-smoke-journal-thin.md 2>&1)"; TP_RC=$?
set -e
reset_clone
if [ "$JT_RC" -eq 0 ] && printf '%s' "$JT_OUT" | grep -q '1 journal' \
   && [ "$JM_RC" -eq 0 ] && ! printf '%s' "$JM_OUT" | grep -q '^HOLLOW:' \
   && [ "$JS_RC" -eq 0 ] && printf '%s' "$JS_OUT" | grep -q 'SKIP: journal' \
   && [ "$JR_OK_RC" -eq 0 ] && [ "$JR_BAD_RC" -ne 0 ] \
   && [ "$TP_RC" -ne 0 ] && printf '%s' "$TP_OUT" | grep -q '^HOLLOW:'; then
    ok "journal nodes (tag, journal map, or kb-recent index block) skip anti-slop; a third-party tag is checked again"
else
    bad "journal exemption wrong (tag rc=$JT_RC map rc=$JM_RC slop rc=$JS_RC recent-ok rc=$JR_OK_RC recent-bad rc=$JR_BAD_RC third-party rc=$TP_RC)"
    printf '%s\n%s\n%s\n%s\n%s\n' "$JT_OUT" "$JM_OUT" "$JS_OUT" "$JR_OK_OUT" "$JR_BAD_OUT" | tail -8 | sed 's/^/    /'
fi

echo ""
echo "--- Test 10: VERBATIM fidelity on direct edits (D40) ---"
cat > wiki/nodes/2099-0101-smoke-verbatim.md <<'MD'
---
id: 2099-0101-smoke-verbatim
title: Smoke Verbatim Source
type: concept
author: other
status: claimed
created: 2099-01-01
tags: [as-is, preserve-structure]
preserve_structure: true
---

The original sentence must survive every edit exactly as written here.
A second original sentence carries the rest of the verbatim payload for this fixture.
MD
git add wiki/nodes/2099-0101-smoke-verbatim.md >/dev/null 2>&1
# 10d (D48): creating a verbatim node is a legitimate commit. This used to run unguarded,
# so when the gate started blocking it the whole suite died here under `set -e` with no
# summary and Test 9 never ran. Report it as a FAIL and keep going.
set +e
V_NEW="$(git commit -m "test: smoke verbatim fixture" 2>&1)"; V_NEW_RC=$?
set -e
if [ "$V_NEW_RC" -eq 0 ]; then
    ok "A NEW preserve-structure node can be committed (new files are out of scope)"
else
    bad "Creating a verbatim node was BLOCKED (rc=$V_NEW_RC)"; printf '%s\n' "$V_NEW"
fi

# 10a: reword the body on a direct edit -> must be blocked.
sed -i.bak 's/The original sentence must survive/The original sentence was quietly reworded and must survive/' \
    wiki/nodes/2099-0101-smoke-verbatim.md && rm -f wiki/nodes/*.bak
git add wiki/nodes/2099-0101-smoke-verbatim.md
set +e
V_BAD="$(git commit -m 'test: verbatim reword, expected to be blocked' 2>&1)"; V_BAD_RC=$?
set -e
if [ "$V_BAD_RC" -ne 0 ] && printf '%s' "$V_BAD" | grep -q 'verbatim body changed'; then
    ok "Reworded verbatim body blocked by pre-commit"
else
    bad "Reworded verbatim body was ALLOWED (rc=$V_BAD_RC)"; printf '%s\n' "$V_BAD"
fi
# reset the index FIRST: `git checkout -- <f>` restores from the index, which still holds
# the reword, so the next case would start from the mutated body.
git reset -q 2>/dev/null || true
git checkout -q HEAD -- wiki/nodes/2099-0101-smoke-verbatim.md 2>/dev/null || true

# 10b: adding a heading and a See also wikilink is explicitly allowed -> must pass.
printf '\n## Added Heading\n\nSee also [[index]]\n' >> wiki/nodes/2099-0101-smoke-verbatim.md
git add wiki/nodes/2099-0101-smoke-verbatim.md
set +e
V_OK="$(git commit -m 'test: verbatim structure-only addition' 2>&1)"; V_OK_RC=$?
set -e
if [ "$V_OK_RC" -eq 0 ]; then
    ok "Added heading and See also link allowed on a verbatim node"
else
    bad "Structure-only addition should be allowed (rc=$V_OK_RC)"; printf '%s\n' "$V_OK"
fi

# 10b2 (D79): a committed Distilled block can be corrected by a direct edit, and a hyphenated
# compound such as "non-essential" is not the banned token "essential".
printf '\n> Distilled: a smoke summary of the fixture, non-essential detail left out; see [[index]].\n> Limit: the fixture holds two sentences only, per [[index]].\n' \
    >> wiki/nodes/2099-0101-smoke-verbatim.md
git add wiki/nodes/2099-0101-smoke-verbatim.md
git commit -q -m 'test: add a Distilled block' >/dev/null 2>&1 || true
sed -i.bak 's/a smoke summary of the fixture/a corrected smoke summary of the fixture/' \
    wiki/nodes/2099-0101-smoke-verbatim.md && rm -f wiki/nodes/*.bak
git add wiki/nodes/2099-0101-smoke-verbatim.md
set +e
V_DIS="$(git commit -m 'test: correct a Distilled line' 2>&1)"; V_DIS_RC=$?
printf '%s\n' '---' 'id: x' '---' '' 'A non-essential detail.' > "$WORK/hyphen.md"
./.agents/tools/anti-slop-check.sh "$WORK/hyphen.md" >/dev/null 2>&1; HY_RC=$?
set -e
if [ "$V_DIS_RC" -eq 0 ] && [ "$HY_RC" -eq 0 ]; then
    ok "A Distilled line can be corrected on a verbatim node; non-essential passes anti-slop (D79)"
else
    bad "D79 broken (distilled edit rc=$V_DIS_RC, hyphenated anti-slop rc=$HY_RC)"; printf '%s\n' "$V_DIS"
fi

# 10b3 (D80): a dead picture may become its own caption; a live one may not, and the caption
# must keep its words. The alt text holds "[4]", which the self-containment pattern once missed.
V_IMG=wiki/nodes/2099-0101-smoke-verbatim-image.md
V_CAP='Page 93 - smoke caption on three stores: Dynamo [4],'
set +e
# A 1x1 PNG made here, so the test does not depend on the vault having any asset.
printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=' | base64 -d > wiki/assets/2099-0101-smoke-d80.png
printf -- '---\nid: 2099-0101-smoke-verbatim-image\ntitle: Smoke Verbatim Image\ntype: concept\nauthor: other\nstatus: claimed\ncreated: 2099-01-01\ntags: [as-is, preserve-structure]\npreserve_structure: true\n---\n\nAn original sentence that keeps the figure in context for this fixture.\n\n![%s](assets/2099-0101-smoke-d80.png)\n\n_Size: 10x10_\n' \
    "$V_CAP" > "$V_IMG"
git add "$V_IMG" wiki/assets/2099-0101-smoke-d80.png
git commit -q -m 'test: verbatim node with a live picture' >/dev/null 2>&1; I_NEW=$?
swap_caption() {  # $1 = replacement line ("" drops it). Prints 0 if the commit passed, 1 if the
    # verbatim gate blocked it, 2 if something else did; always leaves the node at HEAD.
    local out rc
    python3 - "$V_IMG" "$1" <<'PY'
import sys
path, new = sys.argv[1], sys.argv[2]
lines = open(path).read().split("\n")
lines = [(new if l.startswith("![") else l) for l in lines if new or not l.startswith("![")]
open(path, "w").write("\n".join(lines))
PY
    git add "$V_IMG"
    out="$(git commit -m 'test: D80 caption swap' 2>&1)"; rc=$?
    git reset -q; git checkout -q HEAD -- "$V_IMG"
    if [ "$rc" -eq 0 ]; then echo 0
    elif printf '%s' "$out" | grep -q 'verbatim body changed'; then echo 1
    else echo 2; printf '%s\n' "$out" >&2; fi
}
I_LIVE="$(swap_caption "$V_CAP")"
git rm -q wiki/assets/2099-0101-smoke-d80.png
git commit -q -m 'test: the picture is gone, the embed is dead' >/dev/null 2>&1; I_GONE=$?
I_SELF="$(./.agents/tools/check-self-containment.sh --repo 2>&1 | grep -c 'SELF-DEADREF.*2099-0101-smoke-d80.png')"
I_REWORD="$(swap_caption 'Page 93 - a reworded smoke caption: Dynamo [4],')"
I_DROP="$(swap_caption "")"
I_DEAD="$(swap_caption "$V_CAP")"
set -e
if [ "$I_NEW" -eq 0 ] && [ "$I_LIVE" = 1 ] && [ "$I_GONE" -eq 0 ] && [ "$I_SELF" -ge 1 ] \
   && [ "$I_REWORD" = 1 ] && [ "$I_DROP" = 1 ] && [ "$I_DEAD" = 0 ]; then
    ok "A dead picture becomes its caption; a live one, a reworded caption, or a dropped line is blocked (D80)"
else
    bad "D80 caption swap wrong (new=$I_NEW live=$I_LIVE gone=$I_GONE deadref-seen=$I_SELF reword=$I_REWORD drop=$I_DROP dead=$I_DEAD)"
fi

# 10c (D75): a consolidation may APPEND body text, but no longer skips the gate. Each case
# stages the consolidation shape: the node, a log line, and a capture under inbox/processed/.
cons_shape() {
    # $1 = capture stem. Writes the capture, the log line, updates recent index, and stages them.
    mkdir -p inbox/processed
    printf -- '---\nid: %s\ntitle: Smoke Capture\ntype: source\ncreated: 2099-01-01\n---\n\nCapture body.\n' "$1" \
        > "inbox/processed/$1.md"
    printf '\n## [2099-01-01] consolidate | smoke verbatim case (%s)\n' "$1" >> wiki/log.md
    python3 ./bin/kb-wiki.py recent --write >/dev/null
    git add wiki/log.md wiki/index.md "inbox/processed/$1.md"
}
cons_undo() {
    git reset -q
    git checkout -q HEAD -- wiki/nodes/2099-0101-smoke-verbatim.md wiki/log.md wiki/index.md
    git clean -qfd inbox/ sources/ >/dev/null 2>&1 || true
}
V_CASES_OK=1
# 10c-1: a reword inside a consolidation is blocked.
sed -i.bak 's/A second original sentence/A second sentence reworded during consolidate/' \
    wiki/nodes/2099-0101-smoke-verbatim.md && rm -f wiki/nodes/*.bak
cons_shape 2099-0101-smoke-cons-reword
git add wiki/nodes/2099-0101-smoke-verbatim.md
set +e
V_C1="$(git commit -m 'test: consolidate reword, expected to be blocked' 2>&1)"; V_C1_RC=$?
set -e
if [ "$V_C1_RC" -eq 0 ] || ! printf '%s' "$V_C1" | grep -q 'changed or deleted line in a consolidate'; then
    V_CASES_OK=0; printf '  reword inside a consolidation was not blocked (rc=%s)\n%s\n' "$V_C1_RC" "$V_C1"
fi
cons_undo
# 10c-2: appended body text inside a consolidation passes.
printf '\nA new paragraph appended by consolidate from the capture.\n' >> wiki/nodes/2099-0101-smoke-verbatim.md
cons_shape 2099-0101-smoke-cons-append
git add wiki/nodes/2099-0101-smoke-verbatim.md
set +e
V_C2="$(git commit -m 'test: consolidate append' 2>&1)"; V_C2_RC=$?
set -e
if [ "$V_C2_RC" -ne 0 ]; then
    V_CASES_OK=0; printf '  append inside a consolidation was blocked (rc=%s)\n%s\n' "$V_C2_RC" "$V_C2"
fi
# 10c-3: a reword with a new sources/ snapshot that the node cites passes (the D67 route).
sed -i.bak 's/A second original sentence/A second sentence corrected from the new snapshot/' \
    wiki/nodes/2099-0101-smoke-verbatim.md && rm -f wiki/nodes/*.bak
printf '\nRe-ingest: corrected from [[sources/2099-0101-smoke-snapshot]].\n' >> wiki/nodes/2099-0101-smoke-verbatim.md
mkdir -p sources && echo "Fixture snapshot for smoke 10c-3." > sources/2099-0101-smoke-snapshot.md
cons_shape 2099-0101-smoke-cons-snapshot
git add wiki/nodes/2099-0101-smoke-verbatim.md sources/2099-0101-smoke-snapshot.md
set +e
V_C3="$(git commit -m 'test: consolidate reword with a cited snapshot' 2>&1)"; V_C3_RC=$?
set -e
if [ "$V_C3_RC" -ne 0 ]; then
    V_CASES_OK=0; printf '  reword with a cited new snapshot was blocked (rc=%s)\n%s\n' "$V_C3_RC" "$V_C3"
fi
if [ "$V_CASES_OK" -eq 1 ]; then
    ok "Consolidation: reword blocked; append and cited-snapshot reword pass (D75)"
else
    bad "D75 consolidation cases wrong (see above)"
fi
# 10c-4: deleting a verbatim node silently is blocked; with a log line naming it, it passes.
V_CASES_OK=1
git rm -q wiki/nodes/2099-0101-smoke-verbatim.md
set +e
V_C4="$(git commit -m 'test: silent verbatim delete, expected to be blocked' 2>&1)"; V_C4_RC=$?
set -e
if [ "$V_C4_RC" -eq 0 ] || ! printf '%s' "$V_C4" | grep -q 'deleted or renamed'; then
    V_CASES_OK=0; printf '  silent delete was not blocked (rc=%s)\n%s\n' "$V_C4_RC" "$V_C4"
fi
printf '\n## [2099-01-01] edit | delete 2099-0101-smoke-verbatim (smoke fixture)\n' >> wiki/log.md
python3 ./bin/kb-wiki.py recent --write >/dev/null
git add wiki/log.md wiki/index.md
set +e
V_C5="$(git commit -m 'test: logged verbatim delete' 2>&1)"; V_C5_RC=$?
set -e
if [ "$V_C5_RC" -ne 0 ]; then
    V_CASES_OK=0; printf '  logged delete was blocked (rc=%s)\n%s\n' "$V_C5_RC" "$V_C5"
fi
if [ "$V_CASES_OK" -eq 1 ]; then
    ok "Silent verbatim delete blocked; a delete named in the log line passes (D75)"
else
    bad "D75 delete cases wrong (see above)"
fi

# 10e (D59): a preserve_structure node linked from a journal map is a living note.
# Body text may be added on a direct edit. Discover the map; do not hard-code a path.
JOURNAL_MAP="$(rg -l '^journal: true$' wiki/maps/*.md | head -1 || true)"
if [ -z "$JOURNAL_MAP" ]; then
    bad "No journal map in the clone; cannot test living-note exemption (D59)"
else
    cat > wiki/nodes/2099-0101-smoke-journal-note.md <<'MD'
---
id: 2099-0101-smoke-journal-note
title: Smoke Journal Living Note
type: concept
author: me
status: claimed
created: 2099-01-01
tags: [notes, personal, as-is, preserve-structure]
preserve_structure: true
---

Original journal sentence that the human will keep writing after.
MD
    printf '\n- [[2099-0101-smoke-journal-note]]\n' >> "$JOURNAL_MAP"
    git add wiki/nodes/2099-0101-smoke-journal-note.md "$JOURNAL_MAP"
    set +e
    V_JNEW="$(git commit -m 'test: smoke journal living-note fixture' 2>&1)"; V_JNEW_RC=$?
    set -e
    if [ "$V_JNEW_RC" -eq 0 ]; then
        ok "Journal living-note fixture committed"
    else
        bad "Journal living-note fixture was BLOCKED (rc=$V_JNEW_RC)"; printf '%s\n' "$V_JNEW"
    fi
    printf '\nAppended living journal sentence the human wrote later.\n' >> wiki/nodes/2099-0101-smoke-journal-note.md
    git add wiki/nodes/2099-0101-smoke-journal-note.md
    set +e
    V_JOK="$(git commit -m 'test: journal living-note body edit' 2>&1)"; V_JOK_RC=$?
    set -e
    if [ "$V_JOK_RC" -eq 0 ]; then
        ok "Body text added on a journal preserve-structure node"
    else
        bad "Journal-map body edit should be allowed (rc=$V_JOK_RC)"; printf '%s\n' "$V_JOK"
    fi

    # 10f (D65): tagging a journal node `third-party` is allowed; after that its body is locked.
    sed -i.bak 's/^tags: \[notes, personal, as-is/tags: [notes, personal, third-party, as-is/' \
        wiki/nodes/2099-0101-smoke-journal-note.md && rm -f wiki/nodes/*.bak
    git add wiki/nodes/2099-0101-smoke-journal-note.md
    set +e
    V_TAG="$(git commit -m 'test: tag a journal node third-party' 2>&1)"; V_TAG_RC=$?
    set -e
    printf '\nA sentence added to a third-party article.\n' >> wiki/nodes/2099-0101-smoke-journal-note.md
    git add wiki/nodes/2099-0101-smoke-journal-note.md
    set +e
    V_TP="$(git commit -m 'test: third-party journal body edit, expected to be blocked' 2>&1)"; V_TP_RC=$?
    set -e
    if [ "$V_TAG_RC" -eq 0 ] && [ "$V_TP_RC" -ne 0 ] && printf '%s' "$V_TP" | grep -q 'VERBATIM\|verbatim'; then
        ok "A third-party tag re-locks a journal node's body (D65)"
    else
        bad "Third-party journal lock broken (tag rc=$V_TAG_RC, edit rc=$V_TP_RC)"
        printf '%s\n%s\n' "$V_TAG" "$V_TP"
    fi
fi
reset_clone

echo ""
echo "--- Test 9: JOURNAL discovery (TODO #18 regression guard) ---"
JOURNAL_CHECK="$CLONE/.agents/tools/check-journal-maps.sh"
set +e
# 9a: the clone as-is must find a journal set.
J_OK="$(cd "$CLONE" && "$JOURNAL_CHECK" 2>&1)"; J_OK_RC=$?
# 9b: grep fallback must agree with ripgrep, so a box without rg is not silently wrong.
J_GREP="$(cd "$CLONE" && KB_NO_RG=1 "$JOURNAL_CHECK" 2>&1)"; J_GREP_RC=$?
# 9c: strip every flag; the checker must FAIL, not pass quietly. This is the exact bug
# class TODO #18 described: a content move blinding a loop with nothing going red.
(cd "$CLONE" && sed -i.bak '/^journal: true$/d' wiki/maps/*.md && rm -f wiki/maps/*.bak)
J_BAD="$(cd "$CLONE" && "$JOURNAL_CHECK" 2>&1)"; J_BAD_RC=$?
# 9d: and the hook must block a commit that touches wiki/maps/ in that state.
(cd "$CLONE" && git add wiki/maps/ >/dev/null 2>&1)
J_HOOK="$(cd "$CLONE" && git commit -m "smoke: journal flags stripped" 2>&1)"; J_HOOK_RC=$?
(cd "$CLONE" && git reset --hard HEAD >/dev/null 2>&1)
set -e

if [ "$J_OK_RC" -eq 0 ] && printf '%s' "$J_OK" | grep -q '^PASS \[JOURNAL\]'; then
    ok "Journal set discovered from frontmatter"
else
    bad "Journal discovery should pass on a clean clone (rc=$J_OK_RC)"; printf '%s\n' "$J_OK"
fi
J_OK_N="$(printf '%s' "$J_OK" | sed -n 's/.*reach \([0-9]*\) node.*/\1/p')"
J_GREP_N="$(printf '%s' "$J_GREP" | sed -n 's/.*reach \([0-9]*\) node.*/\1/p')"
if [ "$J_GREP_RC" -eq 0 ] && [ -n "$J_OK_N" ] && [ "$J_OK_N" = "$J_GREP_N" ]; then
    ok "grep fallback agrees with ripgrep ($J_OK_N nodes)"
else
    bad "grep fallback disagrees (rg=$J_OK_N grep=$J_GREP_N rc=$J_GREP_RC)"; printf '%s\n' "$J_GREP"
fi
if [ "$J_BAD_RC" -ne 0 ] && printf '%s' "$J_BAD" | grep -q 'JOURNAL-EMPTY'; then
    ok "Stripped journal flags fail the checker"
else
    bad "Stripped journal flags should fail with JOURNAL-EMPTY (rc=$J_BAD_RC)"; printf '%s\n' "$J_BAD"
fi
if [ "$J_HOOK_RC" -ne 0 ] && printf '%s' "$J_HOOK" | grep -q 'JOURNAL-EMPTY'; then
    ok "Empty journal set blocked by pre-commit"
else
    bad "pre-commit should block an empty journal set (rc=$J_HOOK_RC)"; printf '%s\n' "$J_HOOK"
fi

echo ""
echo "--- Test 11: NO-TOKEN commits + bypass witness (D42 gate removed 2026-09-20) ---"
# The APPROVAL gate is gone, so the thing worth pinning is the invariant that replaced
# it. Tests 1-10 no longer mint a token (smoke_approve removed 2026-09-21, task #24), so a
# returning gate would fail them too; this test names the invariant and adds the witness:
#   A) a clean staged wiki/ change commits,
#   B) nothing mints a token behind the scenes,
#   C) post-commit reports a commit whose tree pre-commit never cleared (--no-verify),
#   D) the shape checkers still BLOCK a bad wiki/ commit with no token in play.
# Test 9 ends with `git reset --hard` inside the clone, which restores HEAD's hooks and
# does not re-overlay. Without this reset_clone, every assertion below would run against
# the COMMITTED hook instead of the one under review, which is how a removed gate can
# look present (or a present one removed) depending only on what HEAD happens to hold.
reset_clone
rm -rf .kb-state/approvals
printf '\n<!-- smoke: autonomous wiki edit, no approval token -->\n' >> wiki/index.md
git add wiki/index.md
set +e
OUT="$(git commit -m 'edit: smoke no-token wiki commit' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ]; then
    ok "A: staged wiki/ change commits with no approval token"
else
    bad "A: tokenless wiki/ commit was BLOCKED (rc=$RC) — the approval gate is back"
    printf '%s\n' "$OUT"
fi
if [ ! -d .kb-state/approvals ]; then
    ok "B: no approval token was minted by the commit"
else
    bad "B: .kb-state/approvals reappeared; something still mints tokens"
fi

# C) --no-verify skips pre-commit but NOT post-commit, so the witness list is how a
# bypass becomes visible. Reproduced here with a no-op pre-commit, which is the same
# thing from the hook's point of view and does not put --no-verify in this source.
mkdir -p .kb-hooks-bypass
printf '#!/usr/bin/env bash\nexit 0\n' > .kb-hooks-bypass/pre-commit
cp .githooks/post-commit .kb-hooks-bypass/post-commit
chmod +x .kb-hooks-bypass/pre-commit .kb-hooks-bypass/post-commit
printf '\n<!-- smoke: bypass witness -->\n' >> wiki/index.md
git add wiki/index.md
set +e
OUT="$(git -c core.hooksPath=.kb-hooks-bypass commit -m 'edit: smoke bypass witness' 2>&1)"
RC=$?
set -e
if [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -q 'CONTRACT VIOLATION'; then
    ok "C: post-commit reports a commit that skipped the pre-commit checks"
else
    bad "C: a skipped-checks commit was not reported (rc=$RC)"
    printf '%s\n' "$OUT"
fi
if [ -s .kb-state/bypass.log ]; then
    ok "C2: the bypass was written to .kb-state/bypass.log"
else
    bad "C2: .kb-state/bypass.log is missing or empty after a bypass"
fi
reset_clone

# D) No token, still fail-closed on shape.
cat > wiki/nodes/2099-0101-smoke-notoken.md <<'MD'
---
id: 2099-0101-smoke-notoken
title: Smoke No Token
type: concept
author: me
status: speculative
created: 2099-01-01
---

This node points at [[a-node-that-does-not-exist]] to prove shape checks still fire.
MD
rm -rf .kb-state/approvals
git add wiki/nodes/2099-0101-smoke-notoken.md
set +e
OUT="$(git commit -m 'edit: smoke no-token bad wiki commit' 2>&1)"
RC=$?
set -e
if [ "$RC" -ne 0 ]; then
    ok "D: shape checkers still block a bad wiki/ commit with no token in play"
else
    bad "D: a broken wikilink committed once the token was gone — shape checks are off"
    printf '%s\n' "$OUT"
    git reset -q --hard HEAD~1
fi

reset_clone

echo ""
echo "--- Test 13: agent-shell deny of git --no-verify (D55) ---"
DENY_PY="$REPO_ROOT/.agents/tools/deny-skip-hooks.py"
if [ ! -x "$DENY_PY" ]; then
    bad "deny-skip-hooks.py is missing or not executable"
else
    set +e
    BLOCKED="$(printf '%s' '{"command":"git commit --no-verify -m x"}' | "$DENY_PY" --cursor 2>/dev/null)"
    SHORT_N="$(printf '%s' '{"command":"git commit -n -m x"}' | "$DENY_PY" --cursor 2>/dev/null)"
    ALLOWED="$(printf '%s' '{"command":"git commit -m x"}' | "$DENY_PY" --cursor 2>/dev/null)"
    PUSH_DRY="$(printf '%s' '{"command":"git push -n origin master"}' | "$DENY_PY" --cursor 2>/dev/null)"
    PUSH_NV="$(printf '%s' '{"command":"git push --no-verify origin master"}' | "$DENY_PY" --cursor 2>/dev/null)"
    set -e
    if printf '%s' "$BLOCKED" | grep -q '"permission": "deny"' \
       && printf '%s' "$SHORT_N" | grep -q '"permission": "deny"' \
       && printf '%s' "$PUSH_NV" | grep -q '"permission": "deny"'; then
        ok "deny-skip-hooks.py blocks --no-verify and git commit -n"
    else
        bad "deny-skip-hooks.py failed to deny a blocked git flag"
        printf '  commit --no-verify: %s\n  commit -n: %s\n  push --no-verify: %s\n' "$BLOCKED" "$SHORT_N" "$PUSH_NV"
    fi
    if printf '%s' "$ALLOWED" | grep -q '"permission": "allow"' \
       && printf '%s' "$PUSH_DRY" | grep -q '"permission": "allow"'; then
        ok "deny-skip-hooks.py allows a normal commit and git push -n"
    else
        bad "deny-skip-hooks.py blocked a safe git command"
        printf '  commit -m: %s\n  push -n: %s\n' "$ALLOWED" "$PUSH_DRY"
    fi
    # D63: bypasses that skip BOTH hooks are denied; harmless commands the old regex hit pass.
    D63_OK=1
    for c in 'git -c core.hooksPath=/dev/null commit -m x' 'git config core.hooksPath /tmp/x' \
             'git config --unset core.hooksPath' 'git commit-tree HEAD^{tree} -p HEAD -m x' \
             "bash -c 'git commit --no-verify -m x'"; do
        V="$(python3 -c 'import json,sys; print(json.dumps({"command": sys.argv[1]}))' "$c" | "$DENY_PY" --cursor 2>/dev/null)"
        printf '%s' "$V" | grep -q '"permission": "deny"' || { D63_OK=0; printf '  not denied: %s\n' "$c"; }
    done
    for c in 'git log -n 5 && git commit -m x' 'git commit -m "mention --no-verify in text"' \
             'git config core.hooksPath' 'git config core.hooksPath .githooks'; do
        V="$(python3 -c 'import json,sys; print(json.dumps({"command": sys.argv[1]}))' "$c" | "$DENY_PY" --cursor 2>/dev/null)"
        printf '%s' "$V" | grep -q '"permission": "allow"' || { D63_OK=0; printf '  not allowed: %s\n' "$c"; }
    done
    if [ "$D63_OK" -eq 1 ]; then
        ok "deny-skip-hooks.py denies core.hooksPath overrides and commit-tree, allows harmless commands (D63)"
    else
        bad "deny-skip-hooks.py verdicts wrong for the D63 cases"
    fi
    if [ -f "$REPO_ROOT/.cursor/hooks.json" ] \
       && grep -q 'deny-skip-hooks.py' "$REPO_ROOT/.cursor/hooks.json" \
       && grep -q 'git push --no-verify' "$REPO_ROOT/.claude/settings.json" \
       && grep -q 'git commit-tree' "$REPO_ROOT/.claude/settings.json"; then
        ok "Cursor and Claude Code both wire the --no-verify block"
    else
        bad "a tool adapter is missing the --no-verify block"
    fi
fi

echo ""
echo "--- Test 16: version bump takes the [Unreleased] entries (D71) ---"
# Seed a probe entry: right after a release [Unreleased] is empty, and the empty pattern
# matched every line until `head` killed grep with SIGPIPE, ending the suite (D83).
FIRST_ITEM='- smoke D71 probe entry'
awk -v item="$FIRST_ITEM" '{ print } /^## \[Unreleased\]/ && !d { print ""; print item; d = 1 }' \
    CHANGELOG.md > CHANGELOG.md.smoke && mv CHANGELOG.md.smoke CHANGELOG.md
set +e
./bin/kb-version.sh bump minor >/dev/null 2>&1; BUMP_RC=$?
set -e
NEW_VER="$(tr -d '[:space:]' < VERSION)"
HEADS="$(grep -n -m2 '^## \[' CHANGELOG.md | cut -d: -f2- | tr '\n' '|')"
ITEM_LN="$(grep -n -m1 -xF -- "$FIRST_ITEM" CHANGELOG.md | cut -d: -f1)"
VER_LN="$(grep -n -m1 "^## \[$NEW_VER\]" CHANGELOG.md | cut -d: -f1)"
if [ "$BUMP_RC" -eq 0 ] && [ -n "$FIRST_ITEM" ] && [ "${HEADS%%|*}" = "## [Unreleased]" ] \
   && [ -n "$VER_LN" ] && [ -n "$ITEM_LN" ] && [ "$ITEM_LN" -gt "$VER_LN" ]; then
    ok "bump leaves an empty [Unreleased] and files its entries under $NEW_VER"
else
    bad "bump left entries under [Unreleased] (rc=$BUMP_RC heads=$HEADS item=$ITEM_LN ver=$VER_LN)"
fi
git checkout -q -- VERSION CHANGELOG.md

echo ""
echo "--- Test 17: shared writer lock (report 2d-6) ---"
LK="$CLONE/bin/kb-lock.sh"
set +e
"$LK" acquire consolidate --owner smoke-a >/dev/null 2>&1; L1=$?
"$LK" acquire lint --owner smoke-b >/dev/null 2>&1; L2=$?
L_STATUS="$("$LK" status 2>&1)"
"$LK" release lint >/dev/null 2>&1; L3=$?
"$LK" release consolidate >/dev/null 2>&1; L4=$?
# A pid whose process has already exited. Never `sleep & kill` here: a kill that lands before
# the fork execs runs this script's EXIT trap in the child, which deletes the scratch clone.
DEAD_PID="$(sh -c 'echo $$')"
"$LK" acquire note --pid "$DEAD_PID" >/dev/null 2>&1
L5_OUT="$("$LK" acquire lint 2>&1)"; L5=$?
L6_OUT="$(KB_LOCK_TTL=0 "$LK" acquire crystallize 2>&1)"; L6=$?
"$LK" release >/dev/null 2>&1
set -e
if [ "$L1" -eq 0 ] && [ "$L2" -eq 3 ] && printf '%s' "$L_STATUS" | grep -q 'held: consolidate' \
   && [ "$L3" -eq 3 ] && [ "$L4" -eq 0 ] && [ "$L5" -eq 0 ] && [ "$L6" -eq 0 ]; then
    ok "writer lock: second writer refused, wrong-loop release refused, dead-pid and expired locks taken over"
else
    bad "writer lock wrong (acquire=$L1 second=$L2 wrong-release=$L3 release=$L4 dead-pid=$L5 expired=$L6; $L_STATUS)"
    printf '  dead-pid: %s\n  expired: %s\n' "$L5_OUT" "$L6_OUT"
fi

echo ""
echo "--- Test 18: Obsidian writes images to wiki/assets and hides sources/ (report 2c-7) ---"
if python3 -c 'import json,sys; a=json.load(open(sys.argv[1])); sys.exit(0 if a.get("attachmentFolderPath")=="wiki/assets" and "sources/" in a.get("userIgnoreFilters",[]) else 1)' \
    "$REPO_ROOT/.obsidian/app.json" 2>/dev/null; then
    ok "Obsidian pastes images into wiki/assets and excludes sources/ from search"
else
    bad "Obsidian would paste into the frozen sources/ layer or search it twice"
fi

echo ""
echo "--- Test 19: the Gemini adapters stay retired (D78) ---"
# Without .gemini/settings.json, Gemini CLI loads neither AGENTS.md nor the --no-verify block,
# so the launcher must not hand it a loop, and a returning GEMINI.md must fail the adapter check.
assert_in_clone
mkdir -p "$WORK/fakebin"
printf '#!/bin/sh\nexit 0\n' > "$WORK/fakebin/gemini"
printf '#!/bin/sh\nexit 0\n' > "$WORK/fakebin/grok"
chmod +x "$WORK/fakebin/gemini" "$WORK/fakebin/grok"
set +e
./bin/sync-ai-adapters.sh generate >/dev/null 2>&1; G_RC=$?
G_LEFT=no
{ [ -e GEMINI.md ] || [ -e .gemini ]; } && G_LEFT=yes
./bin/sync-ai-adapters.sh check >/dev/null 2>&1; C_CLEAN=$?
printf '# GEMINI.md\n' > GEMINI.md
C_OUT="$(./bin/sync-ai-adapters.sh check 2>&1)"; C_STRAY=$?
rm -f GEMINI.md
K_OUT="$(PATH="$WORK/fakebin:$PATH" ./bin/kb --provider gemini --dry-run query smoke 2>&1 </dev/null)"; K_GEM=$?
PATH="$WORK/fakebin:$PATH" ./bin/kb --provider grok --dry-run query smoke >/dev/null 2>&1 </dev/null; K_GROK=$?
set -e
if [ "$G_RC" -eq 0 ] && [ "$G_LEFT" = no ] && [ "$C_CLEAN" -eq 0 ] \
   && [ "$C_STRAY" -ne 0 ] && printf '%s' "$C_OUT" | grep -q 'GEMINI.md was retired' \
   && [ "$K_GEM" -ne 0 ] && printf '%s' "$K_OUT" | grep -q 'provider "gemini" is not installed' \
   && [ "$K_GROK" -eq 0 ]; then
    ok "no Gemini adapter is generated, a returning GEMINI.md fails check, the launcher refuses gemini"
else
    bad "Gemini retirement leaks (generate=$G_RC left=$G_LEFT clean=$C_CLEAN stray=$C_STRAY kb-gemini=$K_GEM kb-grok=$K_GROK)"
fi

echo ""
echo "--- Test 20b: journal discovery judges the staged commit (D88) ---"
reset_clone
set +e
# Journal discovery: flags stripped on disk only. Working-tree mode fails, staged mode passes.
sed -i.bak '/^journal: true$/d' wiki/maps/*.md && rm -f wiki/maps/*.bak
J_WT_OUT="$(.agents/tools/check-journal-maps.sh 2>&1)"; J_WT_RC=$?
J_ST_OUT="$(.agents/tools/check-journal-maps.sh --staged 2>&1)"; J_ST_RC=$?
set -e
reset_clone
if [ "$J_WT_RC" -ne 0 ] && [ "$J_ST_RC" -eq 0 ]; then
    ok "journal --staged reads the index, not the working tree"
else
    bad "journal staged check wrong (journal-wt=$J_WT_RC journal-staged=$J_ST_RC)"
fi

echo ""
echo "--- Test 20c: frontmatter rules run without PyYAML (D89) ---"
set +e
# A scratch wiki of its own: earlier tests leave committed fixture nodes in the clone.
FM_WIKI="$WORK/fm-wiki"
mkdir -p "$FM_WIKI/nodes" "$FM_WIKI/maps"
cat > "$FM_WIKI/nodes/2099-0101-smoke-fm-ok.md" <<'MD'
---
id: 2099-0101-smoke-fm-ok
title: Smoke Frontmatter OK
type: concept
author: me
created: 2099-01-01
source: "smoke"
tags: [smoke-test]
---

A node with every required field.
MD
FM_OK_OUT="$(.agents/tools/validate-frontmatter.sh "$FM_WIKI" 2>&1)"; FM_OK_RC=$?
cat > "$FM_WIKI/nodes/2099-0101-smoke-fm.md" <<'MD'
---
id: 2099-0101-smoke-fm-wrong
title: Smoke Frontmatter
type: map
author: bogus
created: 2099-01-01
source: "smoke"
tags: [smoke-test]
---

A node that claims a hub type, an invalid author enum, and an id that is not its file name.
MD
FM_BAD_OUT="$(.agents/tools/validate-frontmatter.sh "$FM_WIKI" 2>&1)"; FM_BAD_RC=$?
set -e
reset_clone
if [ "$FM_OK_RC" -eq 0 ] && ! printf '%s' "$FM_OK_OUT" | grep -q 'WARNING' \
   && [ "$FM_BAD_RC" -ne 0 ] && printf '%s' "$FM_BAD_OUT" | grep -q "type 'map' is not a node type" \
   && printf '%s' "$FM_BAD_OUT" | grep -q 'Invalid author enum' \
   && printf '%s' "$FM_BAD_OUT" | grep -q 'does not match the file name'; then
    ok "validate-frontmatter checks node type, id, and author enum with no PyYAML, and says so only when it ran"
else
    bad "validate-frontmatter rules wrong (ok=$FM_OK_RC bad=$FM_BAD_RC)"
    printf '%s\n' "$FM_BAD_OUT" | tail -5 | sed 's/^/    /'
fi

echo ""
echo "--- Test 20d: Claude Code PreToolUse mode of the bypass guard (D90) ---"
set +e
claude_payload() { python3 -c 'import json,sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": sys.argv[1]}}))' "$1"; }
CL_DENY_ERR="$(claude_payload 'git -C . commit --no-verify -m x' | "$DENY_PY" --claude 2>&1 >/dev/null)"; CL_DENY_RC=$?
CL_ALLOW_OUT="$(claude_payload 'git commit -m x' | "$DENY_PY" --claude 2>/dev/null)"; CL_ALLOW_RC=$?
CU_DENY_OUT="$(printf '%s' '{"command":"git commit -n -m x"}' | "$DENY_PY" --cursor 2>/dev/null)"
# D107: Antigravity sends toolCall.args.CommandLine and reads a JSON decision; an allow must print
# {} and never "allow" (that would auto-approve). Grok sends toolInput.command and reads exit 2.
agy_payload() { python3 -c 'import json,sys; print(json.dumps({"toolCall": {"name": "run_command", "args": {"CommandLine": sys.argv[1]}}, "stepIdx": 3}))' "$1"; }
grok_payload() { python3 -c 'import json,sys; print(json.dumps({"hookEventName": "PreToolUse", "toolName": "Bash", "toolInput": {"command": sys.argv[1]}}))' "$1"; }
AG_DENY_OUT="$(agy_payload 'git -c core.hooksPath=/dev/null commit -m x' | "$DENY_PY" --antigravity 2>/dev/null)"; AG_DENY_RC=$?
AG_ALLOW_OUT="$(agy_payload 'git status' | "$DENY_PY" --antigravity 2>/dev/null)"; AG_ALLOW_RC=$?
grok_payload 'git commit-tree HEAD^{tree} -m x' | "$DENY_PY" --claude >/dev/null 2>&1; GK_DENY_RC=$?
GK_ALLOW_OUT="$(grok_payload 'git log -n 5' | "$DENY_PY" --claude 2>&1)"; GK_ALLOW_RC=$?
set -e
if [ "$AG_DENY_RC" -eq 0 ] && printf '%s' "$AG_DENY_OUT" | grep -q '"decision": "deny"' \
   && [ "$AG_ALLOW_RC" -eq 0 ] && [ "$AG_ALLOW_OUT" = "{}" ] \
   && [ "$GK_DENY_RC" -eq 2 ] && [ "$GK_ALLOW_RC" -eq 0 ] && [ -z "$GK_ALLOW_OUT" ] \
   && python3 -c 'import json,sys; h=json.load(open(sys.argv[1]))["deny-skip-hooks"]["PreToolUse"][0]; assert h["matcher"]=="run_command" and "--antigravity" in h["hooks"][0]["command"]' "$REPO_ROOT/.agents/hooks.json"; then
    ok "Antigravity mode denies with a JSON decision and prints {} otherwise; Grok payloads deny by exit 2 (D107)"
else
    bad "Antigravity or Grok guard mode wrong (agy deny rc=$AG_DENY_RC allow='$AG_ALLOW_OUT'; grok deny rc=$GK_DENY_RC allow rc=$GK_ALLOW_RC)"
fi
if [ "$CL_DENY_RC" -eq 2 ] && printf '%s' "$CL_DENY_ERR" | grep -q 'bypass blocked' \
   && [ "$CL_ALLOW_RC" -eq 0 ] && [ -z "$CL_ALLOW_OUT" ] \
   && printf '%s' "$CU_DENY_OUT" | grep -q '"decision": "deny"' \
   && grep -q '"PreToolUse"' "$REPO_ROOT/.claude/settings.json" \
   && grep -q 'deny-skip-hooks.py' "$REPO_ROOT/.claude/settings.json"; then
    ok "Claude mode exits 2 on a git -C bypass and stays silent on a normal commit; Cursor deny carries decision for Grok"
else
    bad "Claude hook mode wrong (deny rc=$CL_DENY_RC allow rc=$CL_ALLOW_RC allow out='$CL_ALLOW_OUT')"
fi

echo ""
echo "--- Test 20e: a playbook rename that orphans its command is blocked (D92, D105) ---"
reset_clone
set +e
git mv playbooks/wiki-eval.md playbooks/wiki-eval-renamed.md
PB_OUT="$(git commit -q -m 'schema: smoke playbook rename' 2>&1)"; PB_RC=$?
[ "$PB_RC" -eq 0 ] && git reset -q --hard HEAD~1
set -e
reset_clone
if [ "$PB_RC" -ne 0 ] && printf '%s' "$PB_OUT" | grep -q 'playbooks/wiki-eval.md is named by a command' \
   && printf '%s' "$PB_OUT" | grep -q 'playbooks/wiki-eval-renamed.md has no slash command'; then
    ok "renaming a playbook without its command and loop index is blocked at commit"
else
    bad "playbook pointer gate missed a rename (rc=$PB_RC)"
    printf '%s\n' "$PB_OUT" | tail -6 | sed 's/^/    /'
fi

echo ""
echo "--- Test 20f: the perl fallback of anti-slop sees em dashes (D111) ---"
# CI's ripgrep has no PCRE2, so anti-slop falls back to perl; perl read bytes and passed every
# em dash the Mac failed. KB_SLOP_FORCE_PERL=1 takes that path here.
printf -- '---\nid: x\n---\n\nA claim \342\200\224 with an em dash.\n' > "$WORK/dash2.md"
printf '%s\n' '---' 'id: x' '---' '' 'A plain claim, with a comma.' > "$WORK/nodash.md"
set +e
KB_SLOP_FORCE_PERL=1 ./.agents/tools/anti-slop-check.sh "$WORK/dash2.md" >/dev/null 2>&1; PD_RC=$?
KB_SLOP_FORCE_PERL=1 ./.agents/tools/anti-slop-check.sh "$WORK/nodash.md" >/dev/null 2>&1; PN_RC=$?
set -e
if [ "$PD_RC" -ne 0 ] && [ "$PN_RC" -eq 0 ]; then
    ok "the perl fallback fails an em dash and passes clean prose"
else
    bad "perl fallback of anti-slop wrong (dash rc=$PD_RC clean rc=$PN_RC)"
fi

echo ""
echo "--- Test 21: intake tool versions warn, a missing required tool fails (D94) ---"
# bin/intake-tools.txt records tested versions, it does not lock them: a different version warns,
# only a missing required tool fails, and record writes the installed version back.
printf '%s\n' '# fixture' 'nosuchtool  1.0  yes  install it' > "$WORK/pins-missing.txt"
printf '%s\n' 'uv          0.0.1  yes  curl' > "$WORK/pins-old.txt"
set +e
KB_INTAKE_TOOLS_FILE="$WORK/pins-missing.txt" "$REPO_ROOT/bin/intake-tools.sh" check >/dev/null 2>&1; IT_MISS_RC=$?
IT_OLD_OUT="$(KB_INTAKE_TOOLS_FILE="$WORK/pins-old.txt" "$REPO_ROOT/bin/intake-tools.sh" check 2>&1)"; IT_OLD_RC=$?
KB_INTAKE_TOOLS_FILE="$WORK/pins-old.txt" "$REPO_ROOT/bin/intake-tools.sh" record >/dev/null 2>&1
set -e
if [ "$IT_MISS_RC" -eq 1 ] && { ! command -v uv >/dev/null 2>&1 || { [ "$IT_OLD_RC" -eq 0 ] \
   && printf '%s' "$IT_OLD_OUT" | grep -q 'WARN uv' && ! grep -q '0.0.1' "$WORK/pins-old.txt"; }; }; then
    ok "a missing required intake tool fails; an untested version only warns and record updates it"
else
    bad "intake-tools.sh wrong (missing rc=$IT_MISS_RC, old-version rc=$IT_OLD_RC)"
fi

echo ""
echo "--- Test 22: optimize-image keeps the original when the output grows (D99) ---"
# sips re-encodes; a 91-byte PNG came back as 33,706 bytes on 2026-10-06. Only where sips exists.
if command -v sips >/dev/null 2>&1; then
    python3 - "$WORK/tiny.png" <<'PY'
import struct, sys, zlib
w = h = 64
raw = b"".join(b"\x00" + b"\x00\x00\x00" * w for _ in range(h))
def chunk(t, d):
    return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
open(sys.argv[1], "wb").write(png)
PY
    OI_BEFORE="$(wc -c < "$WORK/tiny.png" | tr -d ' ')"
    set +e
    "$REPO_ROOT/bin/optimize-image.sh" "$WORK/tiny.png" >/dev/null 2>&1; OI_RC=$?
    set -e
    OI_AFTER="$(wc -c < "$WORK/tiny.png" | tr -d ' ')"
    if [ "$OI_RC" -eq 0 ] && [ "$OI_AFTER" -le "$OI_BEFORE" ]; then
        ok "optimize-image never leaves a file larger than it found it"
    else
        bad "optimize-image grew a file (rc=$OI_RC, $OI_BEFORE -> $OI_AFTER bytes)"
    fi
else
    ok "optimize-image size guard: skipped, no sips on this host"
fi

echo ""
echo "--- Test 23: the verbatim lock reads HEAD, by field or tag (D112) ---"
# A tag-only verbatim node is locked like a field one; a node may gain the field (adopting the
# lock) by a direct edit, whether it was locked by the tag or not locked at all.
reset_clone
TAGN=wiki/nodes/2099-0101-smoke-tagonly.md
OPENN=wiki/nodes/2099-0101-smoke-unlocked.md
printf -- '---\nid: 2099-0101-smoke-tagonly\ntitle: Smoke Tag Only\ntype: concept\nauthor: other\ncreated: 2099-01-01\nsource: smoke\ntags: [smoke, preserve-structure]\n---\n\nA tag-locked verbatim sentence that must not change, see [[index]].\n' > "$TAGN"
printf -- '---\nid: 2099-0101-smoke-unlocked\ntitle: Smoke Unlocked\ntype: concept\nauthor: ai\ncreated: 2099-01-01\nsource: smoke\ntags: [smoke]\n---\n\nAn authored sentence that may still be edited, see [[index]].\n' > "$OPENN"
git add "$TAGN" "$OPENN"
set +e
git commit -q -m 'test: D112 fixtures' >/dev/null 2>&1; FIX_RC=$?
sed -i.bak 's/must not change/was quietly changed/' "$TAGN" && rm -f "$TAGN.bak"
git add "$TAGN"
TAG_OUT="$(git commit -q -m 'test: reword a tag-locked node' 2>&1)"; TAG_RC=$?
git reset -q; git checkout -q HEAD -- "$TAGN"
sed -i.bak 's/^tags: \[smoke, preserve-structure\]$/&\npreserve_structure: true/' "$TAGN" && rm -f "$TAGN.bak"
git add "$TAGN"
git commit -q -m 'test: add the field to a tag-locked node' >/dev/null 2>&1; ADD_RC=$?
sed -i.bak 's/^tags: \[smoke\]$/&\npreserve_structure: true/; s/may still be edited/is edited once more/' "$OPENN" && rm -f "$OPENN.bak"
git add "$OPENN"
git commit -q -m 'test: adopt the lock while editing an unlocked node' >/dev/null 2>&1; OPEN_RC=$?
set -e
reset_clone
if [ "$FIX_RC" -eq 0 ] && [ "$TAG_RC" -ne 0 ] && printf '%s' "$TAG_OUT" | grep -q 'verbatim body changed' \
   && [ "$ADD_RC" -eq 0 ] && [ "$OPEN_RC" -eq 0 ]; then
    ok "a tag-only verbatim node is locked; adding preserve_structure: true is allowed (D112)"
else
    bad "verbatim lock wrong (fixtures=$FIX_RC tag-reword=$TAG_RC add-field=$ADD_RC adopt=$OPEN_RC)"
    printf '%s\n' "$TAG_OUT" | tail -4 | sed 's/^/    /'
fi

echo ""
echo "--- Test 24: bin/kb-wiki.py search, stale, supersedes, age, conflicts, map suggestion (#42) ---"
# A tiny throwaway repo (no hooks: it is not this vault) with a known history, so every verdict
# is checkable: a renamed and a deleted path, a never-tracked path, a pinned one, a supersede
# cycle, a node whose prose is old but whose frontmatter is new, and a planted contradiction.
MINI="$WORK/mini"
mkdir -p "$MINI/bin" "$MINI/wiki/nodes" "$MINI/wiki/maps"
(
  cd "$MINI"
  git init -q . && git config user.email smoke@example.invalid && git config user.name smoke
  echo old > bin/old.sh; echo gone > bin/gone.sh
  git add bin && git commit -qm 'tools'
  git mv bin/old.sh bin/new.sh && git rm -q bin/gone.sh && git commit -qm 'rename and delete'
  PIN="$(git rev-parse --short HEAD)"
  printf -- '---\nid: 2099-0101-a\ntitle: Zebra Caching Notes\ntype: concept\ncreated: 2099-01-01\nsource: smoke\ntags: [smoke]\n---\n\nTTL expires data automatically in the zebra cache layer.\nRun `bin/old.sh` then `bin/gone.sh`; see `bin/thing.py`.\nThe old `bin/gone.sh` (deleted in %s) stays as history.\nSee [[2099-0101-b]] and [[2099-0101-c]].\n' "$PIN" > wiki/nodes/2099-0101-a.md
  printf -- '---\nid: 2099-0101-b\ntitle: B\ntype: concept\ncreated: 2099-01-01\nsource: smoke\ntags: [smoke]\n---\n\n> Supersedes: [[2099-0101-c]]\n\nPlain words about giraffes, linked to [[2099-0101-a]].\n' > wiki/nodes/2099-0101-b.md
  printf -- '---\nid: 2099-0101-c\ntitle: C\ntype: concept\ncreated: 2099-01-01\nsource: smoke\ntags: [smoke]\n---\n\n> Supersedes: [[2099-0101-b]]\n\nPlain words about lions, linked to [[2099-0101-a]].\n' > wiki/nodes/2099-0101-c.md
  printf -- '---\nid: m-map\ntitle: M\ntype: map\ncreated: 2099-01-01\ntags: [map]\n---\n\n- [[2099-0101-a]]\n- [[2099-0101-b]]\n- [[2099-0101-c]]\n' > wiki/maps/m-map.md
  git add wiki && GIT_AUTHOR_DATE='2020-01-01T00:00:00' git commit -qm 'old prose'
  sed -i.bak 's/^tags: \[smoke\]$/tags: [smoke, zoo]/' wiki/nodes/2099-0101-a.md && rm -f wiki/nodes/2099-0101-a.md.bak
  git commit -qam 'frontmatter only'
) >/dev/null 2>&1
printf -- '---\ntitle: cap\n---\n\nTTL never expires data automatically in the zebra cache layer.\nSee [[2099-0101-a]] and [[2099-0101-b]].\n' > "$WORK/cap.md"
KW() { KB_WIKI_ROOT="$MINI" python3 "$REPO_ROOT/bin/kb-wiki.py" "$@" 2>&1; }
set +e
S_OUT="$(KW search zebra caching --files)"
T_OUT="$(KW stale --age -v)"; T_RC=$?
C_OUT="$(KW conflicts "$WORK/cap.md")"
G_OUT="$(KW clusters --suggest "$WORK/cap.md")"
E_OUT="$(KW search the of and)"; E_RC=$?
set -e
check24() { if printf '%s' "$2" | grep -qF -- "$3"; then ok "24 $1"; else bad "24 $1 (wanted: $3)"; printf '%s\n' "$2" | tail -6 | sed 's/^/    /'; fi; }
check24 "search ranks the title hit first" "$(printf '%s' "$S_OUT" | head -1)" "wiki/nodes/2099-0101-a.md"
check24 "a renamed path names its new home" "$T_OUT" "STALE-PATH: wiki/nodes/2099-0101-a.md:11 \`bin/old.sh\` renamed to bin/new.sh"
check24 "a deleted path is gated" "$T_OUT" "STALE-PATH: wiki/nodes/2099-0101-a.md:11 \`bin/gone.sh\` deleted in"
check24 "a never-tracked path is only listed" "$T_OUT" "UNTRACKED-PATH: wiki/nodes/2099-0101-a.md:11 \`bin/thing.py\`"
check24 "a path pinned to a commit is history" "$T_OUT" "PINNED-PATH: wiki/nodes/2099-0101-a.md:12"
check24 "a supersede cycle is gated" "$T_OUT" "SUPERSEDE-CYCLE"
check24 "prose age ignores a frontmatter-only commit" "$T_OUT" "STALE-CONTENT: wiki/nodes/2099-0101-a.md (prose last changed 2020-01-01"
check24 "a planted contradiction is a candidate" "$C_OUT" "polarity differs"
check24 "map suggestion follows the links" "$G_OUT" "wiki/maps/m-map.md"
if [ "$T_RC" -eq 1 ] && [ "$E_RC" -eq 2 ]; then ok "24 stale exits 1 on gated findings; an all-stopword search exits 2"
else bad "24 exit codes (stale=$T_RC, stopword search=$E_RC)"; fi

echo "--- Test 24b: recent stack lists every note, last note in the file on top ---"
(
  cd "$MINI"
  printf -- '---\nid: 2099-0102-notes\ntitle: Smoke Notes\ntype: concept\nauthor: me\ncreated: 2099-01-01\nsource: smoke\ntags: [smoke, journal]\n---\n\nOriginal notebook sentence.\n' > wiki/nodes/2099-0102-notes.md
  git add wiki/nodes/2099-0102-notes.md
  GIT_AUTHOR_DATE='2099-01-01T00:00:00' GIT_COMMITTER_DATE='2099-01-01T00:00:00' git commit -qm 'consolidate: create smoke note'
  printf '\n---\n\nBody note delta\n' >> wiki/nodes/2099-0102-notes.md
  git add wiki/nodes/2099-0102-notes.md
  GIT_AUTHOR_DATE='2099-01-03T00:00:00' GIT_COMMITTER_DATE='2099-01-03T00:00:00' git commit -qm 'edit: append a body note'
  printf '\n## Entries 2099-01-02\n\nFirst note alpha\n\n---\n\nSecond note beta\n' >> wiki/nodes/2099-0102-notes.md
  git add wiki/nodes/2099-0102-notes.md
  GIT_AUTHOR_DATE='2099-01-02T00:00:00' GIT_COMMITTER_DATE='2099-01-02T00:00:00' git commit -qm 'edit: append two dated notes'
  printf '\n---\n\nThird note gamma\n' >> wiki/nodes/2099-0102-notes.md
  git add wiki/nodes/2099-0102-notes.md
  GIT_AUTHOR_DATE='2099-01-04T00:00:00' GIT_COMMITTER_DATE='2099-01-04T00:00:00' git commit -qm 'edit: append third entry'
) >/dev/null
R_OUT="$(KW recent)"
set +e
python3 - "$R_OUT" <<'PY'
import sys
text = sys.argv[1]
def pos(s):
    i = text.find(s)
    if i < 0:
        raise SystemExit(s)
    return i
# git blame order: newest paragraph first. Body note delta is outside ## Entries
# and is still its own line. Same commit: the later line in the file is above.
order = ["Third note gamma", "Body note delta", "Second note beta", "First note alpha", "Original notebook sentence"]
positions = [pos(s) for s in order]
assert positions == sorted(positions), positions
for s in order:
    assert text.count(s) == 1, (s, text.count(s))
PY
R_RC=$?
set -e
if [ "$R_RC" -eq 0 ]; then ok "24b one line per note, last note on top, creation is not split"
else bad "24b recent stack split or order is wrong"; printf '%s\n' "$R_OUT" | head -20 | sed 's/^/    /'; fi
printf -- '%s\n' '# Index' '' '## Recently Added' '' \
  '<!-- kb-recent:begin (generated by ./bin/kb-wiki.py recent --write; do not edit) -->' \
  '- **2099-01-02**: [[2099-0102-notes#Entries 2099-01-02|Smoke Notes: Third note gamma]]' \
  '<!-- kb-recent:end -->' > "$MINI/wiki/index.md"
set +e
C_SHORT="$(KW recent --check)"; C_SHORT_RC=$?
set -e
KW recent --write >/dev/null
set +e
C_FULL="$(KW recent --check)"; C_FULL_RC=$?
set -e
if [ "$C_SHORT_RC" -ne 0 ] && [ "$C_FULL_RC" -eq 0 ]; then
    ok "24b a short recent prefix fails --check; the full stack passes"
else
    bad "24b recent --check (short=$C_SHORT_RC full=$C_FULL_RC)"; printf '%s\n' "$C_SHORT" "$C_FULL"
fi
# --stage repairs the git index from the staged files. The short block above was
# written and then --write replaced the worktree; stage the short block again.
printf -- '%s\n' '# Index' '' '## Recently Added' '' \
  '<!-- kb-recent:begin (generated by ./bin/kb-wiki.py recent --write; do not edit) -->' \
  '- **2099-01-02**: [[2099-0102-notes#Entries 2099-01-02|Smoke Notes: only one]]' \
  '<!-- kb-recent:end -->' > "$MINI/wiki/index.md"
(
  cd "$MINI"
  git add wiki/index.md wiki/nodes/2099-0102-notes.md
  # drop the last note in the staged blob's source of truth by editing after this add? no:
  # stage the three-note file (already on disk) with a stale one-line index.
)
set +e
ST_OUT="$(KW recent --stage)"; ST_RC=$?
set -e
STAGED_IDX="$(git -C "$MINI" show :wiki/index.md)"
if [ "$ST_RC" -eq 0 ] && printf '%s' "$STAGED_IDX" | grep -q 'Third note gamma' \
   && printf '%s' "$STAGED_IDX" | grep -q 'First note alpha' \
   && ! printf '%s' "$STAGED_IDX" | grep -q 'only one'; then
    ok "24b --stage replaces a stale staged block with one line per Entries note"
else
    bad "24b --stage did not repair the index (rc=$ST_RC)"
    printf '%s\n' "$ST_OUT" | head -8 | sed 's/^/    /'
fi
# Deleting a note from the staged file drops that line. Worktree and index both change.
python3 - "$MINI/wiki/nodes/2099-0102-notes.md" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
text = p.read_text()
p.write_text(text.replace("\n---\n\nThird note gamma\n", "\n"))
PY
git -C "$MINI" add wiki/nodes/2099-0102-notes.md
set +e
KW recent --stage >/dev/null; DROP_RC=$?
set -e
DROP_IDX="$(git -C "$MINI" show :wiki/index.md)"
if [ "$DROP_RC" -eq 0 ] && ! printf '%s' "$DROP_IDX" | grep -q 'Third note gamma' \
   && printf '%s' "$DROP_IDX" | grep -q 'Second note beta'; then
    ok "24b --stage drops a deleted Entries note"
else
    bad "24b --stage kept a deleted note (rc=$DROP_RC)"
fi

echo "=== kb-smoke-test summary: PASS=$PASS FAIL=$FAIL ==="
if [ "$FAIL" -ne 0 ]; then
    echo "Enforcement is BROKEN. Fix .githooks/pre-commit or the checker before trusting commits."
    exit 1
fi
echo "Enforcement verified for the covered invariants (INV-MOVE, INV-ATOMIC, INV-LOG, INV-RECENT, launcher contract, outline proposer, link lint, density-floor preserve-structure, journal discovery, verbatim fidelity, tokenless commits plus the bypass witness, agent-shell --no-verify deny)."
exit 0
