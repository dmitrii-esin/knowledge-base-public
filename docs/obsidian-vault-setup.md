# Obsidian Vault Setup for the Knowledge Base

How to use Obsidian as a viewer/editor for this git-backed, AI-maintained knowledge base, from scratch, and how changes flow. The vault has no cloud integration: git is the only source of truth, and the phone keeps a read-only git clone that it resets to origin on every sync.

## Philosophy Recap

- The **real vault** is the git repo + plain `.md` + `[[wikilinks]]`.
- Obsidian (and any other editor) is just a great UI on top. No proprietary formats required.
- Git + the pre-commit hook = durability and undo; you review in git history.
- Text-first: knowledge is always extracted to markdown. Image assets (wiki/assets, sources/media) and source originals (documents under sources/) are retained under size caps; heavy or non-durable binaries are never stored and the capture records where the original lives.
- Phone reading path is Obsidian over a **git-synced clone** (Termux / Working Copy). Never sync `.git/` through a cloud folder.
- Primary editing happens on the desktop git checkout (via AI loops or careful manual edits).

## From-Scratch Quick Checklist

1. Clone the repo outside any cloud-synced folder. Run `./bin/install-hooks.sh` once.
2. Open the repo root as a vault in Obsidian (never `wiki/` on its own; see step 3 below).
3. Verify `.gitignore` excludes workspace files and never-stored binaries (video/audio/archives), while allowing image assets in `wiki/assets/`/`sources/media/` and source originals under `sources/`.
4. For phone: follow [Phone / Mobile Access](#2-phone--mobile-access): read-only token, Termux clone, and the one-tap sync script. Never sync `.git/` through a cloud folder.
5. Test on the PC: open `wiki/index.md` in Obsidian, click a few `[[wikilinks]]`, open the graph view (only `wiki/` notes should show), then make a small edit, commit it (`./bin/wiki-commit-edit.sh -m "test" --yes --push` or plain git) and confirm it appears on GitHub.
6. When an original file changes later: re-ingest it (`/wiki-ingest`), then consolidate. There is no sync protocol.

## Step-by-Step: Fresh Obsidian Setup

### 1. Desktop (Primary Location)

1. GitHub access on the PC (once). The PC reads and writes, so it needs push rights: install the GitHub CLI and run `gh auth login` (GitHub.com, HTTPS, log in with a browser), then `gh auth setup-git` so plain `git` uses that login. On Windows, Git for Windows' Credential Manager does the same on the first `git clone`. Do not reuse the phone's read-only token here.

   Clone (or already have) the repo:
   ```bash
   git clone https://github.com/<owner>/knowledge-base.git ~/Projects/knowledge-base
   cd ~/Projects/knowledge-base
   ./bin/install-hooks.sh
   ```

2. **Location rule**: keep the checkout **outside** any cloud-synced folder. Syncing `.git/` byte-for-byte across devices corrupts the repo (see the warning in `.gitignore`).

3. Open in Obsidian:
   - "Open folder as vault" and select the **repo root** (`knowledge-base`). This is the only supported vault.
   - The tracked `.obsidian/app.json` `userIgnoreFilters` (Settings > Files and links > Excluded files) hide `sources/`, `docs/`, `bin/`, `playbooks/`, `inbox/` and the root contract files from search, the graph, the quick switcher and link suggestions. Obsidian's file explorer ignores that list, so the tracked CSS snippet `.obsidian/snippets/kb-hide-tooling.css` hides the same folders and files there; `.obsidian/appearance.json` enables it. If the sidebar still shows them, check Settings > Appearance > CSS snippets and switch `kb-hide-tooling` on. When you change one list, change the other.
   - Do **not** open `wiki/` as a separate vault. Obsidian would create `wiki/.obsidian/`, which the root-anchored `.obsidian/workspace*` ignore rule doesn't cover, and consolidate's `git add wiki/` would commit it. If it ever appears, remove the `wiki` vault from Obsidian's vault list and delete `wiki/.obsidian/`.

4. Initial Obsidian configuration (shared):
   - Core plugins commonly enabled: Graph, Backlinks, Outgoing Links, Properties, File Explorer, Global Search.
   - Wikilinks are the default and required for the graph to work everywhere (GitHub, Logseq, VS Code Foam, etc.).
   - Settings > Files & Links: prefer `[[Wikilinks]]`, turn on "Detect all file extensions" if you want to browse sources easily.
   - Graph view: "Existing files only", local graph depth 1 to 2 for daily use.
   - Optional: **Bases** for table views over maps. Never a core dependency; the Bases helper skill is not kept in this repo.

5. `.obsidian/` folder & git:
   - Commit **shared** config: `app.json`, `core-plugins.json`, `graph.json`, `appearance.json`, and `snippets/`.
   - Obsidian rewrites `.obsidian/graph.json` (zoom, panel state) just by opening the graph. `./bin/install-hooks.sh`, which every PC clone runs once anyway, marks that file skip-worktree, so git status stays clean with no extra command. If a later `git pull` refuses because the shared `graph.json` changed, run `git update-index --no-skip-worktree .obsidian/graph.json && git restore .obsidian/graph.json && git pull`, then `./bin/install-hooks.sh` again. The phone needs nothing: the sync widget resets every file, this one included.
   - Ignore per-device / transient files: `workspace.json`, `workspace-mobile.json`, sync metadata. The current `.gitignore` already handles these.
   - Community plugins: decide per-plugin whether to commit settings under `.obsidian/plugins/`.

### 2. Phone / Mobile Access

| Method | Pros | Cons / Notes | Recommended? |
|---|---|---|---|
| **Git-synced clone** (Termux on Android; Working Copy or GitSync.md on iOS) + Obsidian | Clickable `[[wikilinks]]`, one tap to refresh, aligns with README primary path | More setup; the phone is read-only and every sync discards local changes | **Primary for reading** |
| **Obsidian official Sync** | Low friction if already subscribed | Paid; two-way sync produces conflict copies and breaks the desktop write gate (C4) | **Not recommended** |

The one-way `bin/push-mirror.sh` mirror was retired on 2026-10-06 (#33): the git-synced clone replaced it.

**Why the sync resets instead of pulling.** Opening the vault makes Obsidian mobile rewrite files under `.obsidian/` (for example `app.json` or `graph.json`), and a stray tap can edit or create a note. A plain `git pull` then refuses to run or merges that drift. The phone is read-only (`AGENTS.md`: "Mobile is read/query"), so the sync script throws away every local change and makes the clone match `origin/master` exactly. Anything typed on the phone is lost on the next sync, by design.

#### 2a. Read-only GitHub token (once)

1. GitHub > Settings > Developer settings > Personal access tokens > Fine-grained tokens > Generate new token.
2. Resource owner: your account. Repository access: **Only select repositories**, this repo only.
3. Repository permissions: **Contents: Read-only** (Metadata: Read-only is added automatically). Nothing else.
4. Pick an expiry (for example 1 year) and put a calendar reminder to rotate it. A read-only token on the phone cannot push, so an accidental commit there can never reach `origin`.

#### 2b. Android: Termux clone (once)

Install **Termux** and **Termux:Widget** from the same source (F-Droid or their GitHub releases; the Play Store builds are outdated and do not pair with the widget).

```bash
pkg update && pkg install git
termux-setup-storage                         # grant storage so Obsidian can see the clone
mkdir -p ~/storage/shared/obsidian
git config --global credential.helper store  # keeps the read-only token in ~/.git-credentials
git clone https://github.com/<owner>/knowledge-base.git ~/storage/shared/obsidian/knowledge-base
# username: your GitHub login; password: the read-only token from 2a
git config --global --add safe.directory /storage/emulated/0/obsidian/knowledge-base
```

The `safe.directory` line is needed because shared storage is owned by another Android user and git otherwise refuses the repo ("dubious ownership"). Then in Obsidian mobile: **Open folder as vault** and pick `obsidian/knowledge-base` (the repo root, never `wiki/`).

**Redo the setup or rotate the token.** To start over (new phone, expired or revoked token), delete the old clone and the stored token first, then run the block above again and paste the new token at the password prompt:

```bash
rm -rf ~/storage/shared/obsidian/knowledge-base ~/.git-credentials
```

Revoke the old token on GitHub (Settings > Developer settings > Fine-grained tokens) once the new one works.

#### 2c. One-tap sync script (once)

```bash
mkdir -p ~/.shortcuts && chmod 700 ~/.shortcuts
cat > ~/.shortcuts/kb-sync.sh <<'SH'
#!/data/data/com.termux/files/usr/bin/bash
# Read-only phone sync: discard every local change, then match origin exactly.
set -euo pipefail
cd ~/storage/shared/obsidian/knowledge-base
git fetch --prune origin
git reset --hard origin/master   # undo edits to tracked notes and tracked .obsidian config
git clean -fd                    # delete untracked files and folders (stray notes, wiki/.obsidian/)
git log -1 --format='Synced to %h (%cr): %s'
SH
chmod +x ~/.shortcuts/kb-sync.sh
```

Add the Termux:Widget to the home screen and tap `kb-sync.sh`. What it keeps: files ignored by `.gitignore`, such as `.obsidian/workspace*.json` (your open tabs and pane layout). `git clean -fd` without `-x` never touches ignored files. Close Obsidian or switch away from it before syncing, so it does not rewrite config mid-sync; if the vault looks stale afterwards, reopen it.

**iOS:** Working Copy (or GitSync.md) with the same read-only token. Clone, link the folder to Obsidian, and use Working Copy's discard-all-changes before pulling; there is no Termux equivalent of the script.

#### 2d. Verify the phone setup

Run these once after setup, and again after changing the script.

1. **Clean sync.** Tap the widget. Expect `Synced to <hash> (<time>): <subject>` matching the latest commit on GitHub. In Termux, `git -C ~/storage/shared/obsidian/knowledge-base status --short` prints nothing.
2. **Obsidian config drift is reset.** Open the vault in Obsidian, change any setting (for example toggle a graph option), leave Obsidian. `git status --short` shows ` M .obsidian/...`. Tap the widget; `git status --short` is empty again.
3. **Accidental note edit is reset.** Type a few characters into any note in `wiki/nodes/`, leave Obsidian, tap the widget. The note is back to the GitHub version.
4. **Accidental new note is removed.** Create a note in Obsidian (for example `Untitled.md`), tap the widget. The file is gone and `git status --short` is empty.
5. **Workspace layout survives.** Open two notes in tabs, leave Obsidian, tap the widget, reopen Obsidian. The tabs are still there (ignored `workspace-mobile.json` is kept).
6. **Fresh desktop changes arrive.** Commit and push any change from the desktop, tap the widget, and confirm the hash in the output matches the new commit and the change shows in Obsidian.
7. **The phone cannot push.** In Termux: `cd ~/storage/shared/obsidian/knowledge-base && git commit --allow-empty -m test && git push`. Expect a 403 / permission denied. Then tap the widget, which drops the test commit.

## How to Handle Changes

### A. Changes inside the Wiki (nodes, maps, index, log)

**Desktop (authoritative)**:
- Write loops (`/wiki-consolidate`, lint, crystallize) commit their own pass; the pre-commit hook gates it, and you review it afterwards in git history (`git show`).
- Manual edits: edit in Obsidian or an editor, then `git status`, add, commit with a clear message.
- Push to origin when ready. After structural changes (renames, big refactors), run the lint loop (`/wiki-lint`, or `./bin/kb lint`).

**Phone**: read-only (human, 2026-09-26; `AGENTS.md`: "Mobile is read/query"). Read on the git-synced clone and refresh with the sync script (section 2c), which discards any local change; write on the desktop. A thought of your own goes in as a direct edit of a journal node plus `kba` (the journal map's `## How to add a note`).

### B. Changes to Originals (files kept outside the vault)

Originals live wherever you keep them; the vault holds extracted snapshots in `sources/`.

1. You notice an original changed ("I updated the AWS security deck").
2. Re-ingest the file directly: `/wiki-ingest <path>` (or copy it to `~/kb-migrate-staging/` first for a batch). This mints a **new** dated source snapshot; old snapshots are never mutated.
3. Run consolidate (reviewing the new inbox capture first is optional): nodes update, `source:` points at the new snapshot, claim changes get supersedes/tension blocks. One commit, gated by the hook.
4. If an original is deleted where you kept it: the snapshot in `sources/` stays; add a note (`> Original deleted on YYYY-MM-DD. Snapshot preserved.`) if it matters. Supersede only if the knowledge itself is obsolete.

### C. Conflict Copies and Sync Artifacts

Only possible with two-way sync tools (Obsidian Sync, or editing inside a cloud-synced checkout): `filename (conflicted copy).md` or `(1)` duplicates. Inspect, keep the good version, delete the artifact, commit. Prevention: edit in one place at a time; the read-only phone clone cannot produce these in the repo.

## Recommended Obsidian Plugins (Optional)

None are required. The system works with pure markdown + wikilinks.

- **Git**: stage/commit/push from Obsidian (use with care: the pre-commit hook runs only where git runs hooks, and never commit on the phone).
- **Bases** / **Dataview**: table/card views over maps (optional; the core graph is wikilinks only).
- **Advanced URI** or **Commander**: power navigation.

Keep `.obsidian/` minimal and shared where possible. Smoke test 18 checks the attachment folder and the `sources/` exclusion. Current defaults in `.obsidian/app.json` favor wikilinks, relative paths, and clean previews. A pasted image lands in `wiki/assets/` (the curated layer), not the frozen `sources/media/`; `sources/` is excluded from search, the graph, and link suggestions, so a verbatim note shows up once, as its wiki node (report 2c-7, 2026-09-28).

## Quick Commands Reference

```bash
# Normal loops: a slash command in Claude Code, or the launcher in any terminal.
# The bin/run-wiki-*.sh wrappers were retired in schema 3.0.0; bin/kb replaced them.
./bin/kb ingest --distill <source>   # --as-is / --atomize are the other two modes
./bin/kb consolidate
./bin/kb lint
./bin/kb query "<question>"
./bin/kb crystallize

# Any other AI tool: name the playbook instead.
#   Execute playbooks/wiki-lint.md step by step.

# Manual wiki edit, no AI
./bin/wiki-commit-edit.sh -m "<summary>" --yes --push

# Deterministic health, no AI
./bin/kb check --full
./bin/kb-smoke-test.sh

# Setup verification
./bin/kb check --full
```

After any significant wiki change:
```bash
git status
git show --stat HEAD   # review what the loop committed; git revert to undo
```

## Troubleshooting

- **Graph looks empty**: make sure the vault folder contains files with `[[wikilinks]]` (usually `wiki/` or root). Rebuild graph in Obsidian.
- **Broken links after rename**: use Obsidian's "Rename file" command (it updates links in the vault), then run lint.
- **Phone is stale or `git pull` complains about local changes**: tap the `kb-sync.sh` widget (section 2c); it resets the clone to `origin/master`.
- **"dubious ownership" in Termux**: run the `safe.directory` line from section 2b.
- **Authentication failed on the phone**: the read-only token expired; make a new one (2a) and run `git fetch` once to re-enter it.
- **Media not appearing**: images live in `sources/media/` (provenance) or `wiki/assets/` (curated), capped at 2 MiB each; over-cap or A/V media is not stored in the vault. Embeds must use a committed path with alt text.

## Summary Rules for Longevity

- Desktop git checkout = the only source of truth.
- Phone = read-only git clone, reset to origin on every sync.
- Re-ingest + gated consolidate for any material change in originals.
- Git history + explicit source pointers answer "where did this come from and when did it last change?"
- Keep the core in plain `.md` + wikilinks so it survives any single tool.

See also:
- `AGENTS.md` (full contract)
- `AGENTS.md` C4 (why there is no cloud integration)
- Root `README.md`
