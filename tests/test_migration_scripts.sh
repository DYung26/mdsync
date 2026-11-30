#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
MIGRATE_SCRIPT="$REPO_ROOT/scripts/migration/migrate-workspace.sh"
PILOT_SCRIPT="$REPO_ROOT/scripts/migration/verify-mdsync-pilot.sh"

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

PASS_COUNT=0
FAIL_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf '  [PASS] %s\n' "$*"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf '  [FAIL] %s\n' "$*" >&2
  exit 1
}

assert_eq() {
  local actual="$1"
  local expected="$2"
  local msg="$3"
  if [[ "$actual" == "$expected" ]]; then
    pass "$msg"
  else
    fail "$msg (expected '$expected', got '$actual')"
  fi
}

assert_exists() {
  local p="$1"
  local msg="$2"
  [[ -e "$p" ]] && pass "$msg" || fail "$msg (missing: $p)"
}

assert_not_exists() {
  local p="$1"
  local msg="$2"
  [[ ! -e "$p" && ! -L "$p" ]] && pass "$msg" || fail "$msg (unexpectedly exists: $p)"
}

assert_symlink_target() {
  local link="$1"
  local expected="$2"
  local msg="$3"
  if [[ ! -L "$link" ]]; then
    fail "$msg ($link is not a symlink)"
  fi
  local actual
  actual="$(readlink "$link")"
  assert_eq "$actual" "$expected" "$msg"
}

init_dummy_repo() {
  local repo_dir="$1"
  mkdir -p "$repo_dir"
  git -C "$repo_dir" init -q -b main
  git -C "$repo_dir" config user.email "test@example.com"
  git -C "$repo_dir" config user.name "Test User"
  echo "# $(basename "$repo_dir")" > "$repo_dir/README.md"
  echo "docs/_local/" > "$repo_dir/.gitignore"
  git -C "$repo_dir" add README.md .gitignore
  git -C "$repo_dir" commit -q -m "Initial commit"
}

echo "=== 1. Syntax checks (bash -n) ==="
bash -n "$MIGRATE_SCRIPT" && pass "bash -n migrate-workspace.sh"
bash -n "$PILOT_SCRIPT" && pass "bash -n verify-mdsync-pilot.sh"
bash -n "$SCRIPT_DIR/test_migration_scripts.sh" && pass "bash -n test_migration_scripts.sh"

echo ""
echo "=== 2. Test dry-run makes zero mutations ==="
ROOT1="$TMP_DIR/root1"
mkdir -p "$ROOT1"
init_dummy_repo "$ROOT1/acme_api"
mkdir -p "$ROOT1/acme_api.wt"
git -C "$ROOT1/acme_api" worktree add -q -b feat/wt-test "$ROOT1/acme_api.wt/feat-wt-test"
mkdir -p "$ROOT1/acme_api/docs/_local"
echo "Local note" > "$ROOT1/acme_api/docs/_local/note.md"

"$MIGRATE_SCRIPT" --projects-root "$ROOT1" --project acme --repos acme_api >/dev/null
[[ -d "$ROOT1/acme_api" && ! -L "$ROOT1/acme_api" ]] && pass "dry-run kept source repo as real directory" || fail "dry-run mutated source repo"
assert_not_exists "$ROOT1/acme/repos/acme_api" "dry-run did not create destination repo"
assert_not_exists "$ROOT1/acme/docs/note.md" "dry-run did not promote docs/_local"
assert_exists "$ROOT1/acme_api.wt/feat-wt-test" "dry-run kept worktree in place"

echo ""
echo "=== 3. Test dirty repo is refused without --allow-dirty ==="
echo "uncommitted change" >> "$ROOT1/acme_api/README.md"
if "$MIGRATE_SCRIPT" --projects-root "$ROOT1" --project acme --repos acme_api --apply >/dev/null 2>&1; then
  fail "expected dirty repo migration to fail without --allow-dirty"
else
  pass "dirty repo refused without --allow-dirty"
fi
assert_not_exists "$ROOT1/acme/repos/acme_api" "dirty refusal made zero mutations"

# Restore clean state for standard --apply test
git -C "$ROOT1/acme_api" checkout -- README.md

echo ""
echo "=== 4. Test --apply moves repo with exact name, repairs worktree, symlinks, promotes docs/_local safely ==="
mkdir -p "$ROOT1/acme/docs"
echo "KEEP_EXISTING" > "$ROOT1/acme/docs/existing.md"
echo "SHOULD_NOT_OVERWRITE" > "$ROOT1/acme_api/docs/_local/existing.md"
mkdir -p "$ROOT1/acme_api/docs/_local/sub"
echo "PROMOTED_SUB" > "$ROOT1/acme_api/docs/_local/sub/guide.md"

"$MIGRATE_SCRIPT" --projects-root "$ROOT1" --project acme --repos acme_api --apply >/dev/null

assert_exists "$ROOT1/acme/repos/acme_api/.git" "repo moved preserving exact name acme_api"
assert_symlink_target "$ROOT1/acme_api" "acme/repos/acme_api" "legacy compatibility symlink created"
assert_exists "$ROOT1/acme/repos/acme_api.wt/feat-wt-test/.git" "worktree dir moved adjacent to repo"

git -C "$ROOT1/acme/repos/acme_api" status --porcelain >/dev/null && pass "moved repo git status works"
git -C "$ROOT1/acme/repos/acme_api.wt/feat-wt-test" status --porcelain >/dev/null && pass "repaired worktree git status works"
wt_list="$(git -C "$ROOT1/acme/repos/acme_api" worktree list --porcelain)"
if grep -q "$ROOT1/acme/repos/acme_api.wt/feat-wt-test" <<< "$wt_list"; then
  pass "git worktree list points to repaired worktree path"
else
  fail "git worktree list did not contain repaired path: $wt_list"
fi

assert_eq "$(cat "$ROOT1/acme/docs/note.md")" "Local note" "docs/_local/note.md promoted"
assert_eq "$(cat "$ROOT1/acme/docs/sub/guide.md")" "PROMOTED_SUB" "nested docs/_local/sub/guide.md promoted"
assert_eq "$(cat "$ROOT1/acme/docs/existing.md")" "KEEP_EXISTING" "existing file in project docs was NOT overwritten"

echo ""
echo "=== 5. Test --allow-dirty allows moving a dirty repo ==="
ROOT2="$TMP_DIR/root2"
mkdir -p "$ROOT2"
init_dummy_repo "$ROOT2/dirty_service"
echo "wip" >> "$ROOT2/dirty_service/README.md"
"$MIGRATE_SCRIPT" --projects-root "$ROOT2" --project demo --repo dirty_service --allow-dirty --apply >/dev/null
assert_exists "$ROOT2/demo/repos/dirty_service/.git" "--allow-dirty moved dirty repo"
assert_symlink_target "$ROOT2/dirty_service" "demo/repos/dirty_service" "--allow-dirty created symlink"

echo ""
echo "=== 6. Test --fix-chattatutor restores exact repo names, repairs worktree, updates symlinks ==="
ROOT3="$TMP_DIR/root3"
mkdir -p "$ROOT3/chattatutor/repos"
init_dummy_repo "$ROOT3/chattatutor/repos/admin"
init_dummy_repo "$ROOT3/chattatutor/repos/backend"
init_dummy_repo "$ROOT3/chattatutor/repos/frontend"
mkdir -p "$ROOT3/chattatutor/repos/backend.wt"
git -C "$ROOT3/chattatutor/repos/backend" worktree add -q -b fix/wt "$ROOT3/chattatutor/repos/backend.wt/fix-wt"
ln -s "chattatutor/repos/backend" "$ROOT3/chattatutor_backend"
ln -s "chattatutor/repos/backend" "$ROOT3/backend"

# Dry-run first
"$MIGRATE_SCRIPT" --projects-root "$ROOT3" --fix-chattatutor >/dev/null
assert_exists "$ROOT3/chattatutor/repos/backend" "--fix-chattatutor dry-run did not rename backend"

# Apply
"$MIGRATE_SCRIPT" --projects-root "$ROOT3" --fix-chattatutor --apply >/dev/null
assert_exists "$ROOT3/chattatutor/repos/chattatutor_admin/.git" "admin renamed to chattatutor_admin"
assert_exists "$ROOT3/chattatutor/repos/chattatutor_backend/.git" "backend renamed to chattatutor_backend"
assert_exists "$ROOT3/chattatutor/repos/chattatutor_frontend/.git" "frontend renamed to chattatutor_frontend"
assert_exists "$ROOT3/chattatutor/repos/chattatutor_backend.wt/fix-wt/.git" "backend.wt renamed to chattatutor_backend.wt"
git -C "$ROOT3/chattatutor/repos/chattatutor_backend.wt/fix-wt" status --porcelain >/dev/null && pass "repaired chattatutor_backend worktree is valid"
assert_symlink_target "$ROOT3/chattatutor_admin" "chattatutor/repos/chattatutor_admin" "chattatutor_admin symlink updated"
assert_symlink_target "$ROOT3/chattatutor_backend" "chattatutor/repos/chattatutor_backend" "chattatutor_backend symlink updated"
assert_symlink_target "$ROOT3/chattatutor_frontend" "chattatutor/repos/chattatutor_frontend" "chattatutor_frontend symlink updated"
assert_not_exists "$ROOT3/backend" "stale short symlink 'backend' removed"

echo ""
echo "=== 7. Test verify-mdsync-pilot.sh with mock mdsync binary ==="
MOCK_BIN="$TMP_DIR/mock-mdsync"
cat > "$MOCK_BIN" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# Mock: mdsync pull <doc_url> <out_dir> --project-tab <tab>
out_dir="$3"
tab="$5"
mkdir -p "$out_dir"
cat > "$out_dir/.mdsync.yaml" <<YAML
doc_id: mock-doc-123
project_tab: "$tab"
root_tab_id: t.0
YAML
cat > "$out_dir/overview.md" <<MD
# $tab Overview

Synced from mock Google Doc.
MD
EOF
chmod +x "$MOCK_BIN"

PILOT_OUT="/tmp/mdsync-pilot-test-$$"
trap 'rm -rf "$TMP_DIR" "$PILOT_OUT"' EXIT
pilot_output="$("$PILOT_SCRIPT" "https://docs.google.com/document/d/mock-doc-123/edit" "Chattatutor" --out-dir "$PILOT_OUT" --mdsync-bin "$MOCK_BIN")"
grep -q "root_tab_id: t.0" <<< "$pilot_output" && pass "verify-mdsync-pilot.sh inspected .mdsync.yaml" || fail "pilot output missing .mdsync.yaml content"
grep -q "overview.md" <<< "$pilot_output" && pass "verify-mdsync-pilot.sh listed pulled markdown" || fail "pilot output missing overview.md"

echo ""
printf 'ALL TESTS PASSED (%d assertions, %d failures)\n' "$PASS_COUNT" "$FAIL_COUNT"
