# Arch Workspace & Google Docs Migration Guide

Skimmable runbook for standardizing multi-repo workspaces under `~/Projects/<project>/repos/<exact-git-repo-name>/` and migrating Google Docs sync to the `--project-tab` model.

## Golden Rules

1. **Always dry-run first.** `migrate-workspace.sh` is dry-run by default; pass `--apply` only after reviewing the plan.
2. **Never rename git repository directories.** Keep exact git repo names (e.g., `chattatutor_backend`, never `backend`).
3. **Keep git working trees clean.** `migrate-workspace.sh` refuses dirty repos unless `--allow-dirty` is explicitly passed.
4. **Never overwrite existing docs.** `docs/_local` promotion skips files that already exist in `~/Projects/<project>/docs/`.

---

## Step 1: Live `mdsync` Pilot (Zero Risk)

Verify `--project-tab` pulling against a live Google Doc in an isolated `/tmp` directory before touching any real project folder:

```bash
./scripts/migration/verify-mdsync-pilot.sh \
  "https://docs.google.com/document/d/<YOUR_DOC_ID>/edit" \
  "Chattatutor"
```

Review the printed `.mdsync.yaml` (confirm `root_tab_id` / `project_tab` and tab mappings) and the pulled Markdown files. Optionally preview them in the local VitePress portal:

```bash
cd portal && npm install
DOCS_DIR=/tmp/mdsync-pilot-chattatutor npm run dev
```

---

## Step 2: Fix `chattatutor` Repo Names

Restore `chattatutor/repos/{admin,backend,frontend}` back to their exact git repository names (`chattatutor_admin`, `chattatutor_backend`, `chattatutor_frontend`), repair any adjacent `.wt/` worktrees, and refresh compatibility symlinks:

```bash
# 1. Dry-run
./scripts/migration/migrate-workspace.sh --fix-chattatutor

# 2. Apply once the plan looks clean
./scripts/migration/migrate-workspace.sh --fix-chattatutor --apply
```

Verify:

```bash
ls -la ~/Projects/chattatutor/repos
ls -ld ~/Projects/chattatutor_{admin,backend,frontend}
```

---

## Step 3: Migrate Remaining Multi-Repo Projects

Run dry-run first, then `--apply` for each project. Adjust repo names if your local clone names differ—always pass the **exact** directory names under `~/Projects/`.

### `shaare`

```bash
./scripts/migration/migrate-workspace.sh --project shaare --repos shaare_backend,shaare_frontend
./scripts/migration/migrate-workspace.sh --project shaare --repos shaare_backend,shaare_frontend --apply
```

### `assessly`

```bash
./scripts/migration/migrate-workspace.sh --project assessly --repos assessly_backend,assessly_frontend
./scripts/migration/migrate-workspace.sh --project assessly --repos assessly_backend,assessly_frontend --apply
```

### `main-vazzel`

```bash
./scripts/migration/migrate-workspace.sh --project main-vazzel --repos vazzel_backend,vazzel_frontend
./scripts/migration/migrate-workspace.sh --project main-vazzel --repos vazzel_backend,vazzel_frontend --apply
```

### `trockly`

```bash
./scripts/migration/migrate-workspace.sh --project trockly --repos trockly_backend,trockly_frontend
./scripts/migration/migrate-workspace.sh --project trockly --repos trockly_backend,trockly_frontend --apply
```

What each migration does automatically:
- Moves `~/Projects/<exact-repo>` → `~/Projects/<project>/repos/<exact-repo>`
- Moves adjacent `~/Projects/<exact-repo>.wt/` → `~/Projects/<project>/repos/<exact-repo>.wt/` and runs `git worktree repair`
- Creates legacy compatibility symlink `~/Projects/<exact-repo> -> <project>/repos/<exact-repo>`
- Promotes any `docs/_local/` files into `~/Projects/<project>/docs/` without overwriting existing files

---

## Step 4: Update `~/.config/chronix/config.toml`

Update each project's Google Docs sync entry in `~/.config/chronix/config.toml` to use `root_tab_id` and `project_tab` (matching the `.mdsync.yaml` verified in Step 1):

```toml
[projects.chattatutor.docs]
path = "~/Projects/chattatutor/docs"
doc_url = "https://docs.google.com/document/d/<YOUR_DOC_ID>/edit"
project_tab = "Chattatutor"
root_tab_id = "t.0" # Copy exact root_tab_id from pilot .mdsync.yaml
```

Repeat for `shaare`, `assessly`, `main-vazzel`, and `trockly`, pointing `path` to `~/Projects/<project>/docs`.

---

## Step 5: Archive Legacy Docs & Verify in Portal

1. Once `mdsync pull` succeeds directly into `~/Projects/<project>/docs/`, archive any old standalone Google Docs mirror folder rather than deleting it immediately:

   ```bash
   mkdir -p ~/Projects/_archive
   mv ~/Projects/google_docs ~/Projects/_archive/google_docs-$(date +%F)
   ```

2. Update `~/Projects/mes-projets/registry.yaml` so each project points to `~/Projects/<project>`.
3. Launch the local VitePress portal to verify search, navigation, and Mermaid diagrams across all projects:

   ```bash
   cd portal && npm run dev
   ```
