#!/usr/bin/env bash
# Stage an isolated copy-on-write sandbox of the repository for the failure
# selected by speculative-probe-failures. Reads the probe JSON on stdin and
# writes it back with a `.sandbox` object added.
#
# branchfs is preferred: it snapshots the operator's working tree, uncommitted
# edits included, and every write lands in a branch delta. Its FUSE daemon runs
# in a transient user unit so the mount outlives this workflow run and the
# Decision Card's jump target stays valid. When branchfs, /dev/fuse, the
# fusermount3 helper or the user manager is unavailable, or the mount fails,
# the sandbox falls back to a detached worktree from `onix-worktree-gc new`.
#
# `--teardown` reads a context carrying `.sandbox` and removes that sandbox.
set -euo pipefail

usage() {
  cat <<'EOF'
usage: speculative-stage-sandbox [--mode auto|branchfs|worktree] [--repo PATH]
                                 [--repo-slug ORG/REPO] [--state-dir DIR]
       speculative-stage-sandbox --teardown

Environment defaults: SPECULATIVE_REPO, SPECULATIVE_REPO_SLUG,
SPECULATIVE_STATE_DIR, SPECULATIVE_SANDBOX (mode),
SPECULATIVE_WORKTREE_ROOTS (space-separated onix-worktree-gc --roots).
EOF
}

state_root="${XDG_STATE_HOME:-$HOME/.local/state}"
repo="${SPECULATIVE_REPO:-$HOME/git/onix-core}"
repo_slug="${SPECULATIVE_REPO_SLUG:-onixcomputer/onix-core}"
state_dir="${SPECULATIVE_STATE_DIR:-$state_root/speculative-coexec}"
mode="${SPECULATIVE_SANDBOX:-auto}"
teardown=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --mode) mode="$2"; shift 2 ;;
    --repo) repo="$2"; shift 2 ;;
    --repo-slug) repo_slug="$2"; shift 2 ;;
    --state-dir) state_dir="$2"; shift 2 ;;
    --teardown) teardown=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) echo "speculative-stage-sandbox: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$mode" in
  auto | branchfs | worktree) ;;
  *) echo "speculative-stage-sandbox: unknown mode: $mode" >&2; exit 2 ;;
esac

log() {
  echo "speculative-stage-sandbox: $*" >&2
}

now() {
  date -u +%Y-%m-%dT%H:%M:%SZ
}

context="$(cat)"
if ! printf '%s' "$context" | jq -e 'type == "object"' >/dev/null 2>&1; then
  log "stdin is not a JSON object"
  exit 2
fi

teardown_sandbox() {
  local kind path storage unit canonical
  kind="$(printf '%s' "$context" | jq -r '.sandbox.kind // empty')"
  path="$(printf '%s' "$context" | jq -r '.sandbox.path // empty')"
  if [ -z "$kind" ] || [ -z "$path" ]; then
    log "context has no sandbox to tear down"
    exit 2
  fi
  case "$kind" in
    branchfs)
      storage="$(printf '%s' "$context" | jq -r '.sandbox.storage')"
      unit="$(printf '%s' "$context" | jq -r '.sandbox.unit')"
      branchfs unmount "$path" --storage "$storage" >&2 || log "branchfs unmount of $path failed; stopping $unit"
      systemctl --user stop "$unit" >/dev/null 2>&1 || true
      rm -rf "$storage"
      rmdir "$path" 2>/dev/null || true
      ;;
    worktree)
      canonical="$(printf '%s' "$context" | jq -r '.sandbox.canonical_repo')"
      git -C "$canonical" worktree remove --force "$path" >&2
      ;;
    *)
      log "unknown sandbox kind: $kind"
      exit 2
      ;;
  esac
  printf '%s' "$context" | jq -c --arg at "$(now)" '.sandbox.removed_at = $at'
}

if [ "$teardown" -eq 1 ]; then
  teardown_sandbox
  exit 0
fi

id="$(printf '%s' "$context" | jq -r '.failure.id // empty')"
fingerprint="$(printf '%s' "$context" | jq -r '.failure.fingerprint // empty')"
if [ -z "$id" ] || [ -z "$fingerprint" ]; then
  log "context has no selected failure"
  exit 2
fi
case "$id" in
  speculative-[0-9a-f]*) ;;
  *) log "refusing unexpected failure id: $id"; exit 2 ;;
esac
if [ ! -d "$repo/.git" ] && [ ! -f "$repo/.git" ]; then
  log "repository $repo is not a git checkout"
  exit 1
fi

# Record the attempt before any work so a failure instance is tried once even
# when a later stage fails; the probe skips fingerprints with a marker.
mkdir -p "$state_dir/attempts" "$state_dir/sandboxes"
chmod 0700 "$state_dir"
printf '%s' "$context" | jq -c --arg at "$(now)" \
  '{fingerprint: .failure.fingerprint, id: .failure.id, subject: .failure.subject, started_at: $at}' \
  >"$state_dir/attempts/$fingerprint.json"

fuse_helper_present() {
  [ -x /run/wrappers/bin/fusermount3 ] || command -v fusermount3 >/dev/null 2>&1
}

user_manager_present() {
  [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -S "$XDG_RUNTIME_DIR/systemd/private" ]
}

branchfs_unavailable_reason() {
  if ! command -v branchfs >/dev/null 2>&1; then
    echo "branchfs is not installed"
  elif [ ! -r /dev/fuse ] || [ ! -w /dev/fuse ]; then
    echo "/dev/fuse is not accessible"
  elif ! fuse_helper_present; then
    echo "the fusermount3 helper is missing"
  elif ! user_manager_present; then
    echo "the user systemd manager is unreachable"
  fi
}

sandbox_json=""

stage_branchfs() {
  local mount="$state_dir/sandboxes/$id" storage="$state_dir/branchfs/$id" unit="speculative-branchfs-$id"
  local canonical attempt
  canonical="$(cd "$repo" && pwd -P)"
  mkdir -p "$mount" "$storage"
  # branchfs forks its daemon and exits; the forking unit then tracks it.
  if ! systemd-run --user --quiet --collect --unit="$unit" --service-type=forking \
    --property=TimeoutStartSec=60 \
    branchfs mount --base "$canonical" --storage "$storage" "$mount" >&2; then
    log "branchfs mount failed"
    rm -rf "$storage"
    rmdir "$mount" 2>/dev/null || true
    return 1
  fi
  attempt=0
  until mountpoint -q "$mount"; do
    attempt=$((attempt + 1))
    if [ "$attempt" -gt 50 ]; then
      log "branchfs mount at $mount did not appear"
      systemctl --user stop "$unit" >/dev/null 2>&1 || true
      rm -rf "$storage"
      rmdir "$mount" 2>/dev/null || true
      return 1
    fi
    sleep 0.2
  done
  if ! branchfs create "$id" "$mount" --storage "$storage" >&2; then
    log "branchfs create failed"
    branchfs unmount "$mount" --storage "$storage" >&2 || true
    systemctl --user stop "$unit" >/dev/null 2>&1 || true
    rm -rf "$storage"
    rmdir "$mount" 2>/dev/null || true
    return 1
  fi
  sandbox_json="$(jq -cn \
    --arg id "$id" --arg path "$mount" --arg canonical "$canonical" \
    --arg storage "$storage" --arg unit "$unit" --arg at "$(now)" \
    '{id: $id, kind: "branchfs", path: $path, canonical_repo: $canonical,
      storage: $storage, unit: $unit, base_ref: "working-tree", created_at: $at}')"
}

stage_worktree() {
  local roots=() output
  if [ -n "${SPECULATIVE_WORKTREE_ROOTS:-}" ]; then
    read -r -a roots <<<"$SPECULATIVE_WORKTREE_ROOTS"
    output="$(onix-worktree-gc new --json --roots "${roots[@]}" -- "$repo_slug" "$id")"
  else
    output="$(onix-worktree-gc new --json "$repo_slug" "$id")"
  fi
  sandbox_json="$(printf '%s' "$output" | jq -c --arg id "$id" --arg at "$(now)" \
    '{id: $id, kind: "worktree", path: .worktree_path, canonical_repo: .canonical_repo,
      base_ref: .base_ref, created_at: $at}')"
}

fallback_reason=""
if [ "$mode" != worktree ]; then
  fallback_reason="$(branchfs_unavailable_reason)"
  if [ -z "$fallback_reason" ]; then
    stage_branchfs || fallback_reason="the branchfs mount failed"
  fi
  if [ -n "$fallback_reason" ] && [ "$mode" = branchfs ]; then
    log "branchfs sandbox required but $fallback_reason"
    exit 1
  fi
fi
if [ -z "$sandbox_json" ]; then
  if [ -n "$fallback_reason" ]; then
    log "falling back to a worktree: $fallback_reason"
  fi
  stage_worktree
fi

printf '%s' "$context" | jq -c \
  --argjson sandbox "$sandbox_json" \
  --arg fallback "$fallback_reason" \
  '.sandbox = ($sandbox + (if $fallback == "" then {} else {fallback_reason: $fallback} end))'
