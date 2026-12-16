# Playbook: wiki-lint (tool-agnostic)

Portable version of the lint loop. Matching Claude command: `.claude/commands/wiki-lint.md`. Read `/AGENTS.md` first.

Deterministic slop pre-gate plus structural health audit of `/wiki/`. Idempotent: a clean wiki is a no-op. ONE atomic commit, executed autonomously.

SINGLE ACTIVE WRITER: start with `./bin/kb-lock.sh acquire lint` and stop if it refuses (another tool or agent is mid-pass); end with `./bin/kb-lock.sh release lint`, after a failed pass too.

This loop is **wiki-only**. Schema/tooling surface (parked skills, instruction bloat, adapter/playbook duplication, closed history) is **not** linted here. Those checks live in `./bin/sync-ai-adapters.sh check` (adapter drift, contract size). Do not fold them into this playbook.

1. SLOP PRE-GATE. Run the canonical checker; its verdict wins because it excludes fenced payloads and preserve-structure nodes correctly. Raw `rg` scans are diagnostic only and must not force rewriting those exemptions. Any canonical FAIL is a finding.
```sh
./.agents/tools/anti-slop-check.sh wiki/
```

1b. CONVERSION-ARTIFACT SCAN (corruption gate). Run the committed checker. It gates on `wiki/` (CONV-ATTR pandoc image attrs, CONV-MEDIA dead `media/rId*` refs, CONV-ANCHOR `{#slug}` anchors, CONV-ESCAPE escaped prose, CONV-ZWSP/NBSP/BOM control chars) and is report-only on immutable `sources/`+`inbox/`. The same script runs `--staged` in the pre-commit hook. Fix each wiki hit: repair the node text or re-ingest the source cleanly. (Base64 payloads are covered separately by INV-ASSET-B64 in step 2e.)
```sh
./.agents/tools/check-conversion-artifacts.sh --repo
./.agents/tools/check-self-containment.sh --repo
```

2. STRUCTURAL AUDIT. Run `./bin/check-links.py` for the deterministic broken/renamed-link check. Orphans: nodes with zero outbound `[[wikilinks]]`, or unreachable from any map hub. Supersedes-chain problems: a `> Supersedes:` pointing at a missing node, or a cycle. Frontmatter/status/author enum: run `./.agents/tools/validate-frontmatter.sh wiki/` to verify presence of `id`, `title`, `type`, `author` (`me` | `me-rewrite` | `ai` | `other`), `created`, `source`, `tags` on every node and a valid `status` where one is present (status is optional). Open tensions and undated supersedes (report-only): list every `> Tension:` block for the human to resolve or keep, and every `> Supersedes:` block without a `valid until` date.
```sh
./bin/check-links.py
rg -n '^> ?(Supersedes|Tension):' wiki/
```

2b. INBOX/LOG CONSISTENCY. Run `./.agents/tools/check-consolidation-invariants.sh --repo`. A FAIL means a capture is still at the inbox top level but `wiki/log.md` already records it as consolidated (a botched `git mv`; the fix is `git mv inbox/X.md inbox/processed/X.md`). An INFO line about pending captures is not a finding.

2c. HOLLOW NODES (density floor). Run `./.agents/tools/hollow-node-check.sh wiki/nodes`. Every reported node is a finding: the body is under 400 stripped-prose chars, is not a preserve-structure artifact or a journal node (the human's own words, never padded), and carries no `> Stub:` marker. Proposed fix per node: densify the body from its source. Do not rewrite a `preserve_structure` / `preserve-structure` body to pad the count (the checker skips those). Add `> Stub: <reason>` only for the sanctioned large-dataset shape/purpose carve-out, never for an external-link pointer.

2d. STALENESS SWEEP. Three deterministic checks, one command. Dead repo paths: a path in wiki prose that git history proves was renamed (the new home is printed) or deleted is a finding; fix it to the new path, or pin it as history by naming the commit on the same line (`deleted in \`<hash>\``); a path this repo never tracked is not judged. Supersede faults: a cycle, a self-supersede, or a bad `valid until` date. Content age: nodes, not `status: verified`, whose prose has not changed in 6 months; frontmatter, link, and whitespace edits do not reset the clock, so a sweep cannot hide old facts. Also report-only: links to a wholly superseded node, and a `source:` with a newer snapshot of the same slug in `sources/`. Age candidates are report items for the human (re-verify, supersede, or leave), never violations and never auto-edited.
```sh
python3 bin/kb-wiki.py stale --age          # --months N to change the window; -v lists untracked paths
```

2e. ASSET INVARIANTS & IMAGE HEALTH. Run `./.agents/tools/check-asset-invariants.sh --repo` (INV-ASSET-LOC/TYPE/SIZE/B64: an image outside `wiki/assets/` or `sources/media/`, a source doc outside `sources/`, a never-stored binary, an over-ceiling file, or a base64 data-URI payload embedded inside a markdown file). Then two report-only checks: MISSING ALT (an embed with empty alt `![](path)` or a bare `![[assets/...]]`, since alt text is load-bearing knowledge) and ORPHAN ASSET (a file under `wiki/assets/` or `sources/media/` that no node embeds). Proposed fix: add descriptive alt text; move/optimize/externalize the offending file; or remove an orphan asset.
```sh
./.agents/tools/check-asset-invariants.sh --repo
rg -n '!\[\]\(' wiki -g '*.md'; rg -n '!\[\[[^]]+\]\]' wiki -g '*.md'
for a in $(rg --files wiki/assets sources/media 2>/dev/null | grep -v '/\.gitkeep$'); do
  rg -q -F "$(basename "$a")" wiki inbox -g '*.md' || echo "ORPHAN-ASSET: $a"
done
```

2f. GRAPH INSIGHTS (report-only). Run `./.agents/tools/check-graph-insights.sh`. Findings are maintenance candidates, never commit blockers, and are not hooked into pre-commit. Codes: ISOLATE (node with fewer than 3 outbound links to other nodes; `GRAPH_SIBLING_MIN`), MAP-NO-DIAGRAM (map hub without a Mermaid block), BRIDGE (node whose outbound links touch 2+ map domains), SPARSE-HUB (map with fewer than `GRAPH_SPARSE_MIN` node links; default 5), UNCITED (node never mentioned by any map hub), ARTIFACT-RATIO (verbatim nodes over all nodes) plus DISTILL-CANDIDATE (the ten `preserve_structure` nodes with the most inbound links and no `> Distilled:` line). The human picks artifacts to distil; do not rewrite a verbatim body to move the ratio. Every finding prints a `SUGGEST:` line with a concrete next step: densify links, add the node to its domain hub, pick a primary hub for bridges, or leave intentional after human review. Include those suggestions in the step 3 report.
```sh
./.agents/tools/check-graph-insights.sh
python3 bin/kb-wiki.py clusters             # NO-MAP, MAP-DRIFT, SPLIT-CANDIDATE vs the link communities
```
The clusters report is computed from `[[wikilinks]]` only and agrees with the authored maps for about three nodes in four (NMI 0.68 on 2026-10-12); the authored maps stay the source of truth, so a MAP-DRIFT line is a cross-link suggestion, never a move.

3. REPORT grouped by type: SLOP punctuation, SLOP tokens, orphans, broken/renamed links, supersedes problems, open tensions and undated supersedes, frontmatter/status, hollow nodes, stale claimed nodes, asset invariants, image health (missing alt, orphan assets), graph insights (isolates, maps without a diagram, bridges, sparse hubs, uncited, artifact ratio). For each, list `file:line` and the concrete proposed fix. If a category is clean, say so in one line.

4. AUTONOMOUS EXECUTION. Present proposed edits as a diff, then apply them. Re-run the relevant checks to confirm clean. Append one line to the end of `wiki/log.md` (without reading the full file into context): `## [YYYY-MM-DD] lint | <N> issues found, <M> fixed`. Make ONE atomic commit covering exactly those edits and the log line. If every category is clean, report it, change nothing, do not commit.

next: if the session is wrapping up, run the crystallize playbook. If the ask was schema/tooling simplification, run `./bin/sync-ai-adapters.sh check` and `./bin/kb check --full` instead of stretching this loop past `/wiki/`.
