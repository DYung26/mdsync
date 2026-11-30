#!/usr/bin/env bash
set -euo pipefail

# Safe workspace migration helper for multi-repo projects on Arch Linux.
# Dry-run by default: pass --apply to perform mutations.

PROJECTS_ROOT="${PROJECTS_ROOT:-$HOME/Projects}"
PROJECT=""
REPOS=()
APPLY=0
ALLOW_DIRTY=0
FIX_CHATTATUTOR=0

usage() {
  cat <<'EOF'
Usage:
  migrate-workspace.sh --project <name> --repos <repo1,repo2,...> [options]
  migrate-workspace.sh --project <name> --repo <repo1> [--repo <repo2> ...] [options]
  migrate-workspace.sh --fix-chattatutor [options]

Options:
  --project <name>        Target workspace project directory under <projects-root>/<name>
  --repo <exact-name>     Exact git repo directory name to migrate (repeatable)
  --repos <a,b,c>         Comma-separated exact git repo directory names to migrate
  --fix-chattatutor       Rename chattatutor/repos/{admin,backend,frontend} back to
                          chattatutor_{admin,backend,frontend} and refresh symlinks
  --projects-root <dir>   Override projects root (default: $PROJECTS_ROOT or ~/Projects)
  --apply                 Execute changes (default is dry-run with zero mutations)
  --allow-dirty           Allow moving git repos that have uncommitted changes
  -h, --help              Show this help message

Safety guarantees:
  - Dry-run by default; no files, directories, symlinks, or git pointers are modified
    unless --apply is passed.
  - Exact git repository directory names are ALWAYS preserved.
  - Dirty git repositories are refused unless --allow-dirty is explicitly provided.
  - Adjacent <repo>.wt/ worktree directories are moved and repaired via git worktree repair.
  - docs/_local files are promoted into <project>/docs/ without overwriting existing files.
EOF
}

log_info() {
  if [[ "$APPLY" -eq 1 ]]; then
    printf '[APPLY] %s\n' "$*"
  else
    printf '[DRY-RUN] %s\n' "$*"
  fi
}

log_warn() {
  printf '[WARN] %s\n' "$*" >&2
}

log_err() {
  printf '[ERROR] %s\n' "$*" >&2
}

check_git_clean() {
  local repo_dir="$1"
  local label="${2:-$repo_dir}"

  if ! git -C "$repo_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    return 0
  fi

  local status
  status="$(git -C "$repo_dir" status --porcelain 2>/dev/null || true)"
  if [[ -n "$status" ]]; then
    if [[ "$ALLOW_DIRTY" -eq 1 ]]; then
      log_warn "Repo '$label' has uncommitted changes, continuing due to --allow-dirty"
      return 0
    else
      log_err "Refusing to move dirty repo '$label' (uncommitted changes present). Commit/stash or pass --allow-dirty."
      return 1
    fi
  fi
  return 0
}

check_wt_clean() {
  local wt_root="$1"
  if [[ ! -d "$wt_root" || -L "$wt_root" ]]; then
    return 0
  fi

  if [[ -e "$wt_root/.git" ]]; then
    check_git_clean "$wt_root" "$wt_root" || return 1
    return 0
  fi

  local sub
  for sub in "$wt_root"/*; do
    [[ -d "$sub" ]] || continue
    if [[ -e "$sub/.git" ]]; then
      check_git_clean "$sub" "$sub" || return 1
    fi
  done
  return 0
}

repair_worktrees() {
  local repo_dir="$1"
  local wt_root="$2"

  if ! git -C "$repo_dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    return 0
  fi

  local wt_paths=()
  if [[ -d "$wt_root" ]]; then
    if [[ -e "$wt_root/.git" ]]; then
      wt_paths+=("$wt_root")
    else
      local sub base
      for sub in "$wt_root"/*; do
        [[ -d "$sub" && -e "$sub/.git" ]] || continue
        base="$(basename "$sub")"
        case "$base" in
          *.grove-bak|.stfolder) continue ;;
        esac
        wt_paths+=("$sub")
      done
    fi
  fi

  if [[ "${#wt_paths[@]}" -gt 0 ]]; then
    log_info "git -C \"$repo_dir\" worktree repair ${wt_paths[*]}"
    if [[ "$APPLY" -eq 1 ]]; then
      git -C "$repo_dir" worktree repair "${wt_paths[@]}" || log_warn "Some worktree pointers in $wt_root could not be repaired (orphaned/stale)"
    fi
  else
    log_info "git -C \"$repo_dir\" worktree repair"
    if [[ "$APPLY" -eq 1 ]]; then
      git -C "$repo_dir" worktree repair || true
    fi
  fi
}

promote_docs_local() {
  local src_local="$1"
  local target_docs="$2"

  if [[ ! -d "$src_local" ]]; then
    return 0
  fi

  local found_any=0
  while IFS= read -r -d '' file; do
    found_any=1
    local rel="${file#"$src_local"/}"
    local dst="$target_docs/$rel"
    if [[ -e "$dst" ]]; then
      log_warn "Skipping docs/_local file (already exists at destination, will not overwrite): $dst"
      continue
    fi
    log_info "Promote docs/_local: $file -> $dst"
    if [[ "$APPLY" -eq 1 ]]; then
      mkdir -p "$(dirname "$dst")"
      mv "$file" "$dst"
    fi
  done < <(find "$src_local" -type f -print0)

  if [[ "$found_any" -eq 1 && "$APPLY" -eq 1 ]]; then
    find "$src_local" -type d -empty -delete 2>/dev/null || true
  fi
}

ensure_compat_symlink() {
  local link_path="$1"
  local link_target="$2"

  if [[ -L "$link_path" ]]; then
    local current
    current="$(readlink "$link_path")"
    if [[ "$current" == "$link_target" ]]; then
      log_info "Symlink already up to date: $link_path -> $link_target"
      return 0
    fi
    log_info "Update symlink: $link_path -> $link_target (was: $current)"
    if [[ "$APPLY" -eq 1 ]]; then
      ln -sfn "$link_target" "$link_path"
    fi
    return 0
  fi

  if [[ -e "$link_path" ]]; then
    log_err "Cannot create symlink '$link_path' -> '$link_target': path already exists and is not a symlink."
    return 1
  fi

  log_info "Create compatibility symlink: $link_path -> $link_target"
  if [[ "$APPLY" -eq 1 ]]; then
    ln -s "$link_target" "$link_path"
  fi
}

run_fix_chattatutor() {
  local proj_dir="$PROJECTS_ROOT/chattatutor"
  local repos_dir="$proj_dir/repos"
  local docs_dir="$proj_dir/docs"

  if [[ ! -d "$repos_dir" ]]; then
    log_err "Expected directory not found: $repos_dir"
    return 1
  fi

  local pairs=(
    "admin:chattatutor_admin"
    "backend:chattatutor_backend"
    "frontend:chattatutor_frontend"
  )

  # Pass 1: validate all repos before mutating anything
  local pair short exact src dst wt_src
  for pair in "${pairs[@]}"; do
    short="${pair%%:*}"
    exact="${pair##*:}"
    src="$repos_dir/$short"
    dst="$repos_dir/$exact"

    if [[ -d "$src" && ! -L "$src" ]]; then
      if [[ -e "$dst" ]]; then
        log_err "Both '$src' and '$dst' exist. Resolve manually before running --fix-chattatutor."
        return 1
      fi
      check_git_clean "$src" "$src" || return 1
      wt_src="$repos_dir/${short}.wt"
      check_wt_clean "$wt_src" || return 1
    elif [[ ! -d "$dst" ]]; then
      log_warn "Neither '$src' nor '$dst' exists; skipping $exact."
    fi
  done

  # Pass 2: rename repos, repair worktrees, refresh symlinks
  for pair in "${pairs[@]}"; do
    short="${pair%%:*}"
    exact="${pair##*:}"
    src="$repos_dir/$short"
    dst="$repos_dir/$exact"
    wt_src="$repos_dir/${short}.wt"
    local wt_dst="$repos_dir/${exact}.wt"

    if [[ -d "$src" && ! -L "$src" ]]; then
      log_info "Rename repo: $src -> $dst"
      if [[ "$APPLY" -eq 1 ]]; then
        mv "$src" "$dst"
      fi

      if [[ -d "$wt_src" && ! -L "$wt_src" ]]; then
        if [[ -e "$wt_dst" ]]; then
          log_err "Cannot move worktree dir '$wt_src' -> '$wt_dst': destination already exists."
          return 1
        fi
        log_info "Rename worktree dir: $wt_src -> $wt_dst"
        if [[ "$APPLY" -eq 1 ]]; then
          mv "$wt_src" "$wt_dst"
        fi
        repair_worktrees "$dst" "$wt_dst"
      else
        repair_worktrees "$dst" "$wt_dst"
      fi
    elif [[ -d "$dst" ]]; then
      log_info "Repo already named correctly: $dst"
    else
      continue
    fi

    # Refresh legacy compatibility symlink at $PROJECTS_ROOT/<exact> -> chattatutor/repos/<exact>
    ensure_compat_symlink "$PROJECTS_ROOT/$exact" "chattatutor/repos/$exact"

    # Remove stale short symlink at $PROJECTS_ROOT/$short if it pointed to chattatutor/repos/$short
    if [[ -L "$PROJECTS_ROOT/$short" ]]; then
      local old_target
      old_target="$(readlink "$PROJECTS_ROOT/$short")"
      if [[ "$old_target" == "chattatutor/repos/$short" || "$old_target" == "$repos_dir/$short" ]]; then
        log_info "Remove stale short symlink: $PROJECTS_ROOT/$short -> $old_target"
        if [[ "$APPLY" -eq 1 ]]; then
          rm "$PROJECTS_ROOT/$short"
        fi
      fi
    fi

    # Promote docs/_local if present inside the repo
    if [[ "$APPLY" -eq 1 ]]; then
      promote_docs_local "$dst/docs/_local" "$docs_dir"
    elif [[ -d "$src/docs/_local" ]]; then
      promote_docs_local "$src/docs/_local" "$docs_dir"
    elif [[ -d "$dst/docs/_local" ]]; then
      promote_docs_local "$dst/docs/_local" "$docs_dir"
    fi
  done

  promote_docs_local "$docs_dir/_local" "$docs_dir"
}

run_migrate_project() {
  if [[ -z "$PROJECT" ]]; then
    log_err "Missing required option: --project <name>"
    return 1
  fi
  if [[ "${#REPOS[@]}" -eq 0 ]]; then
    log_err "Missing required option: --repo <name> or --repos <a,b,c>"
    return 1
  fi

  local proj_dir="$PROJECTS_ROOT/$PROJECT"
  local repos_dir="$proj_dir/repos"
  local docs_dir="$proj_dir/docs"

  # Pass 1: fail-fast validation across all requested repos
  local repo src dst wt_src wt_dst
  for repo in "${REPOS[@]}"; do
    if [[ "$repo" == */* || -z "$repo" ]]; then
      log_err "Invalid repo name '$repo': provide the exact directory name under $PROJECTS_ROOT (no slashes)."
      return 1
    fi

    src="$PROJECTS_ROOT/$repo"
    dst="$repos_dir/$repo"
    wt_src="$PROJECTS_ROOT/${repo}.wt"
    wt_dst="$repos_dir/${repo}.wt"

    if [[ -L "$src" ]]; then
      local target
      target="$(readlink "$src")"
      if [[ "$target" == "$PROJECT/repos/$repo" && -d "$dst" ]]; then
        log_info "Repo '$repo' already migrated at $dst (symlink intact)."
        continue
      fi
      log_err "Source '$src' is a symlink pointing to '$target', not a regular repo directory."
      return 1
    fi

    if [[ ! -d "$src" ]]; then
      log_err "Source repo directory not found: $src"
      return 1
    fi

    if [[ -e "$dst" ]]; then
      log_err "Destination already exists: $dst"
      return 1
    fi

    if [[ -d "$wt_src" && ! -L "$wt_src" && -e "$wt_dst" ]]; then
      log_err "Worktree destination already exists: $wt_dst"
      return 1
    fi

    check_git_clean "$src" "$repo" || return 1
    check_wt_clean "$wt_src" || return 1
  done

  # Pass 2: execute migration (or print dry-run plan)
  log_info "Ensure project directories: $repos_dir and $docs_dir"
  if [[ "$APPLY" -eq 1 ]]; then
    mkdir -p "$repos_dir" "$docs_dir"
  fi

  for repo in "${REPOS[@]}"; do
    src="$PROJECTS_ROOT/$repo"
    dst="$repos_dir/$repo"
    wt_src="$PROJECTS_ROOT/${repo}.wt"
    wt_dst="$repos_dir/${repo}.wt"

    if [[ -L "$src" && -d "$dst" ]]; then
      promote_docs_local "$dst/docs/_local" "$docs_dir"
      continue
    fi

    log_info "Move repo (preserving exact name): $src -> $dst"
    if [[ "$APPLY" -eq 1 ]]; then
      mv "$src" "$dst"
    fi

    if [[ -d "$wt_src" && ! -L "$wt_src" ]]; then
      log_info "Move worktree dir: $wt_src -> $wt_dst"
      if [[ "$APPLY" -eq 1 ]]; then
        mv "$wt_src" "$wt_dst"
      fi
      repair_worktrees "$dst" "$wt_dst"
    else
      repair_worktrees "$dst" "$wt_dst"
    fi

    if [[ "$APPLY" -eq 1 ]]; then
      ensure_compat_symlink "$src" "$PROJECT/repos/$repo"
    else
      log_info "Create compatibility symlink: $src -> $PROJECT/repos/$repo"
    fi

    if [[ "$APPLY" -eq 1 ]]; then
      promote_docs_local "$dst/docs/_local" "$docs_dir"
    else
      promote_docs_local "$src/docs/_local" "$docs_dir"
    fi
  done

  promote_docs_local "$docs_dir/_local" "$docs_dir"
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --project)
        [[ $# -ge 2 ]] || { log_err "--project requires a value"; exit 1; }
        PROJECT="$2"
        shift 2
        ;;
      --repo)
        [[ $# -ge 2 ]] || { log_err "--repo requires a value"; exit 1; }
        REPOS+=("$2")
        shift 2
        ;;
      --repos)
        [[ $# -ge 2 ]] || { log_err "--repos requires a value"; exit 1; }
        IFS=',' read -r -a split_repos <<< "$2"
        local item
        for item in "${split_repos[@]}"; do
          [[ -n "$item" ]] && REPOS+=("$item")
        done
        shift 2
        ;;
      --projects-root)
        [[ $# -ge 2 ]] || { log_err "--projects-root requires a value"; exit 1; }
        PROJECTS_ROOT="$2"
        shift 2
        ;;
      --fix-chattatutor)
        FIX_CHATTATUTOR=1
        shift
        ;;
      --apply)
        APPLY=1
        shift
        ;;
      --allow-dirty)
        ALLOW_DIRTY=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        log_err "Unknown argument: $1"
        usage >&2
        exit 1
        ;;
    esac
  done
}

main() {
  parse_args "$@"

  if [[ "$APPLY" -eq 0 ]]; then
    printf '=== DRY-RUN MODE (no changes will be made; pass --apply to execute) ===\n'
  else
    printf '=== APPLY MODE ===\n'
  fi

  if [[ "$FIX_CHATTATUTOR" -eq 1 ]]; then
    run_fix_chattatutor
  else
    run_migrate_project
  fi

  if [[ "$APPLY" -eq 0 ]]; then
    printf '=== DRY-RUN COMPLETE (zero mutations performed) ===\n'
  else
    printf '=== MIGRATION COMPLETE ===\n'
  fi
}

main "$@"
