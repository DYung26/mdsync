#!/usr/bin/env bash
set -euo pipefail

# Safe live pilot for `mdsync pull --project-tab` into an isolated /tmp directory.
# Inspects .mdsync.yaml and pulled Markdown files without touching real project directories.

MDSYNC_BIN="${MDSYNC_BIN:-mdsync}"
OUT_DIR=""
ALLOW_NON_TMP=0
DOC_URL=""
PROJECT_TAB=""
EXTRA_ARGS=()

usage() {
  cat <<'EOF'
Usage:
  verify-mdsync-pilot.sh <doc_url> <project_tab> [options] [-- <extra mdsync pull args>]

Options:
  --out-dir <dir>       Output directory (default: /tmp/mdsync-pilot-<sanitized-tab>)
  --mdsync-bin <path>   Path/name of mdsync executable (default: mdsync)
  --allow-non-tmp       Allow output directory outside /tmp (not recommended for pilots)
  -h, --help            Show this help message

Example:
  ./scripts/migration/verify-mdsync-pilot.sh \
    "https://docs.google.com/document/d/<DOC_ID>/edit" \
    "Chattatutor"
EOF
}

sanitize_slug() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+//; s/-+$//'
}

parse_args() {
  local positional=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --out-dir)
        [[ $# -ge 2 ]] || { echo "[ERROR] --out-dir requires a value" >&2; exit 1; }
        OUT_DIR="$2"
        shift 2
        ;;
      --mdsync-bin)
        [[ $# -ge 2 ]] || { echo "[ERROR] --mdsync-bin requires a value" >&2; exit 1; }
        MDSYNC_BIN="$2"
        shift 2
        ;;
      --allow-non-tmp)
        ALLOW_NON_TMP=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      --)
        shift
        EXTRA_ARGS+=("$@")
        break
        ;;
      *)
        positional+=("$1")
        shift
        ;;
    esac
  done

  if [[ "${#positional[@]}" -lt 2 ]]; then
    echo "[ERROR] Expected <doc_url> and <project_tab>." >&2
    usage >&2
    exit 1
  fi

  DOC_URL="${positional[0]}"
  PROJECT_TAB="${positional[1]}"
  if [[ "${#positional[@]}" -gt 2 ]]; then
    EXTRA_ARGS+=("${positional[@]:2}")
  fi
}

main() {
  parse_args "$@"

  if ! command -v "$MDSYNC_BIN" >/dev/null 2>&1; then
    echo "[ERROR] mdsync binary not found: $MDSYNC_BIN" >&2
    exit 1
  fi

  if [[ -z "$OUT_DIR" ]]; then
    local slug
    slug="$(sanitize_slug "$PROJECT_TAB")"
    [[ -n "$slug" ]] || slug="tab"
    OUT_DIR="/tmp/mdsync-pilot-${slug}"
  fi

  if [[ "$ALLOW_NON_TMP" -eq 0 && "$OUT_DIR" != /tmp/* ]]; then
    echo "[ERROR] Pilot output directory must be under /tmp/ (got '$OUT_DIR'). Pass --allow-non-tmp to override." >&2
    exit 1
  fi

  echo "=== mdsync Live Pilot ==="
  echo "Doc URL:     $DOC_URL"
  echo "Project Tab: $PROJECT_TAB"
  echo "Output Dir:  $OUT_DIR"
  echo ""

  rm -rf "$OUT_DIR"
  mkdir -p "$OUT_DIR"

  echo "[1/3] Running: $MDSYNC_BIN pull \"$DOC_URL\" \"$OUT_DIR\" --project-tab \"$PROJECT_TAB\" ${EXTRA_ARGS[*]:-}"
  "$MDSYNC_BIN" pull "$DOC_URL" "$OUT_DIR" --project-tab "$PROJECT_TAB" "${EXTRA_ARGS[@]}"

  echo ""
  echo "[2/3] Inspecting .mdsync.yaml"
  local config_file="$OUT_DIR/.mdsync.yaml"
  if [[ -f "$config_file" ]]; then
    echo "--- $config_file ---"
    cat "$config_file"
    echo "---------------------"
  else
    echo "[WARN] .mdsync.yaml was not generated in $OUT_DIR" >&2
  fi

  echo ""
  echo "[3/3] Inspecting pulled Markdown files"
  local md_files=()
  while IFS= read -r -d '' f; do
    md_files+=("$f")
  done < <(find "$OUT_DIR" -type f -name '*.md' -print0 | sort -z)

  if [[ "${#md_files[@]}" -eq 0 ]]; then
    echo "[WARN] No .md files found under $OUT_DIR" >&2
    exit 1
  fi

  local f rel lines first_h1
  for f in "${md_files[@]}"; do
    rel="${f#"$OUT_DIR"/}"
    lines="$(wc -l < "$f" | tr -d ' ')"
    first_h1="$(grep -m1 '^# ' "$f" 2>/dev/null || echo '(no H1 heading)')"
    printf '  - %-40s (%4s lines)  %s\n' "$rel" "$lines" "$first_h1"
  done

  echo ""
  echo "Pilot succeeded (${#md_files[@]} Markdown file(s) pulled into $OUT_DIR)."
  echo "Next: preview locally with the VitePress portal:"
  echo "  cd portal && DOCS_DIR=\"$OUT_DIR\" npm run dev"
}

main "$@"
