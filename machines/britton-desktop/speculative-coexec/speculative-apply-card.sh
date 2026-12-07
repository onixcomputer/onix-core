#!/usr/bin/env bash
# Trusted atomic approval helper for speculative-fix Decision Cards.
#
# Loads the immutable patch ONLY from the private speculative state directory
# (`$state_dir/patches/<card-id>.diff`), snapshots its bytes to a private temp
# file, verifies its SHA-256 equals `--expected-patch-sha256`, verifies the
# repository HEAD equals `--expected-base`, requires a clean git worktree, and
# applies the exact verified bytes. Reclaims the verified sandbox afterward.
set -euo pipefail
umask 077

usage() {
  cat <<'EOF'
usage: speculative-apply-card --card-id ID --expected-base SHA40
                              --expected-patch-sha256 SHA64
                              [--state-dir DIR] [--repo PATH]
                              [--dry-run] [--no-cleanup]

Environment defaults: SPECULATIVE_STATE_DIR, SPECULATIVE_REPO.
EOF
}

state_root="${XDG_STATE_HOME:-$HOME/.local/state}"
state_dir="${SPECULATIVE_STATE_DIR:-$state_root/speculative-coexec}"
repo="${SPECULATIVE_REPO:-$HOME/git/onix-core}"
card_id=""
expected_base=""
expected_patch_sha256=""
dry_run=0
no_cleanup=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --card-id) card_id="$2"; shift 2 ;;
    --expected-base) expected_base="$2"; shift 2 ;;
    --expected-patch-sha256) expected_patch_sha256="$2"; shift 2 ;;
    --state-dir) state_dir="$2"; shift 2 ;;
    --repo) repo="$2"; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    --no-cleanup) no_cleanup=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) echo "speculative-apply-card: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log() {
  echo "speculative-apply-card: $*" >&2
}

if [ -z "$card_id" ] || [ -z "$expected_base" ] || [ -z "$expected_patch_sha256" ]; then
  log "--card-id, --expected-base, and --expected-patch-sha256 are required"
  usage >&2
  exit 2
fi

if ! [[ "$card_id" =~ ^[a-z0-9][a-z0-9_-]{3,63}$ ]]; then
  log "refusing invalid card id: $card_id"
  exit 2
fi
if ! [[ "$expected_base" =~ ^[0-9a-f]{40}$ ]]; then
  log "refusing invalid expected-base SHA: $expected_base"
  exit 2
fi
if ! [[ "$expected_patch_sha256" =~ ^[0-9a-f]{64}$ ]]; then
  log "refusing invalid expected-patch-sha256 digest: $expected_patch_sha256"
  exit 2
fi

patches_canon="$(realpath -m "$state_dir/patches")"
patch_src="$state_dir/patches/$card_id.diff"
if [ ! -f "$patch_src" ] || [ -L "$patch_src" ]; then
  log "private patch artifact missing or symlink: $patch_src"
  exit 1
fi
patch_canon="$(realpath -m "$patch_src")"
if [ "$patch_canon" != "$patches_canon/$card_id.diff" ]; then
  log "patch artifact escapes private patches directory: $patch_canon"
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
staged_patch="$work/patch.diff"
cat "$patch_src" >"$staged_patch"
chmod 0600 "$staged_patch"

actual_sha="$(sha256sum "$staged_patch" | cut -c1-64)"
if [ "$actual_sha" != "$expected_patch_sha256" ]; then
  log "patch digest mismatch for $card_id: expected $expected_patch_sha256, got $actual_sha"
  exit 1
fi

if [ ! -d "$repo/.git" ] && [ ! -f "$repo/.git" ]; then
  log "repository $repo is not a git checkout"
  exit 1
fi
repo_canon="$(cd "$repo" && pwd -P)"
actual_head="$(git -C "$repo_canon" rev-parse --verify HEAD)"
if [ "$actual_head" != "$expected_base" ]; then
  log "base revision drift in $repo_canon: expected $expected_base, got $actual_head"
  exit 1
fi

if [ -n "$(git -C "$repo_canon" status --porcelain)" ]; then
  log "refusing to apply patch: repository worktree $repo_canon is dirty"
  exit 1
fi

if ! git -C "$repo_canon" apply --check -- "$staged_patch" >&2; then
  log "patch $card_id does not apply cleanly to $repo_canon at $expected_base"
  exit 1
fi

if [ "$dry_run" -eq 1 ]; then
  jq -cn \
    --arg card_id "$card_id" \
    --arg base_rev "$expected_base" \
    --arg patch_sha256 "$actual_sha" \
    --arg repo "$repo_canon" \
    '{applied: false, dry_run: true, card_id: $card_id, base_rev: $base_rev,
      patch_sha256: $patch_sha256, repo: $repo}'
  exit 0
fi

git -C "$repo_canon" apply -- "$staged_patch"
applied_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# Update matching attempt record status to "applied" if present.
if [ -d "$state_dir/attempts" ]; then
  for marker in "$state_dir/attempts"/*.json; do
    [ -f "$marker" ] && [ ! -L "$marker" ] || continue
    if [ "$(jq -r '.id // empty' "$marker" 2>/dev/null || true)" = "$card_id" ]; then
      tmp="$(mktemp "$state_dir/attempts/.tmp.XXXXXX")"
      jq --arg at "$applied_at" \
        '.status = "applied" | .applied_at = $at | .updated_at = $at | .retry_after_epoch = null' \
        "$marker" >"$tmp"
      chmod 0600 "$tmp"
      mv -f "$tmp" "$marker"
      break
    fi
  done
fi

# Reclaim verified sandbox after resolution.
sandbox_removed=false
if [ "$no_cleanup" -eq 0 ] && [ -f "$state_dir/sandboxes/$card_id.json" ] && [ ! -L "$state_dir/sandboxes/$card_id.json" ]; then
  if command -v speculative-stage-sandbox >/dev/null 2>&1; then
    stage_sandbox_cmd=(speculative-stage-sandbox)
  else
    stage_sandbox_cmd=(bash "$(dirname "${BASH_SOURCE[0]}")/speculative-stage-sandbox.sh")
  fi
  if "${stage_sandbox_cmd[@]}" --teardown --id "$card_id" --state-dir "$state_dir" >/dev/null; then
    sandbox_removed=true
  else
    log "warning: failed to reclaim sandbox $card_id after apply"
  fi
fi

jq -cn \
  --arg card_id "$card_id" \
  --arg base_rev "$expected_base" \
  --arg patch_sha256 "$actual_sha" \
  --arg repo "$repo_canon" \
  --arg applied_at "$applied_at" \
  --argjson sandbox_removed "$sandbox_removed" \
  '{applied: true, card_id: $card_id, base_rev: $base_rev,
    patch_sha256: $patch_sha256, repo: $repo, applied_at: $applied_at,
    sandbox_removed: $sandbox_removed}'
