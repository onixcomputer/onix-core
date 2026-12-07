#!/usr/bin/env bash
# Stage an isolated copy-on-write sandbox of the repository for the failure
# selected by speculative-probe-failures. Reads the probe JSON on stdin and
# writes it back with a `.sandbox` object added.
#
# branchfs is preferred when the repo working tree is clean at the probed
# base_rev and the setuid /run/wrappers/bin/fusermount3 helper is present.
# Otherwise, the sandbox falls back to a detached worktree at the exact probed
# base_rev from `onix-worktree-gc new`. Refuses to stage if repo HEAD differs
# from the probed base_rev.
#
# On creation, writes a private (0600) creation record under
# `$state_dir/sandboxes/<id>.json`. `--teardown --id <id>` reads ONLY that
# private creation record (never stdin JSON) and enforces canonical path
# containment and exact unit identity before mutating or removing anything.
set -euo pipefail
umask 077

usage() {
  cat <<'EOF'
usage: speculative-stage-sandbox [--mode auto|branchfs|worktree] [--repo PATH]
                                 [--repo-slug ORG/REPO] [--state-dir DIR]
       speculative-stage-sandbox --teardown --id ID [--state-dir DIR]

Environment defaults: SPECULATIVE_REPO, SPECULATIVE_REPO_SLUG,
SPECULATIVE_STATE_DIR, SPECULATIVE_SANDBOX (mode),
SPECULATIVE_WORKTREE_ROOTS (space-separated onix-worktree-gc --roots),
ONIX_WORKTREE_ROOT.
EOF
}

state_root="${XDG_STATE_HOME:-$HOME/.local/state}"
repo="${SPECULATIVE_REPO:-$HOME/git/onix-core}"
repo_slug="${SPECULATIVE_REPO_SLUG:-onixcomputer/onix-core}"
state_dir="${SPECULATIVE_STATE_DIR:-$state_root/speculative-coexec}"
worktree_root="${ONIX_WORKTREE_ROOT:-$state_root/worktrees}"
retry_base_secs="${SPECULATIVE_RETRY_BASE_SECS:-300}"
mode="${SPECULATIVE_SANDBOX:-auto}"
teardown=0
teardown_id=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --mode) mode="$2"; shift 2 ;;
    --repo) repo="$2"; shift 2 ;;
    --repo-slug) repo_slug="$2"; shift 2 ;;
    --state-dir) state_dir="$2"; shift 2 ;;
    --teardown) teardown=1; shift ;;
    --id) teardown_id="$2"; shift 2 ;;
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

valid_id() {
  [[ "$1" =~ ^[a-z0-9][a-z0-9_-]{3,63}$ ]]
}

valid_fingerprint() {
  [[ "$1" =~ ^[0-9a-f]{8,64}$ ]]
}

valid_sha40() {
  [[ "$1" =~ ^[0-9a-f]{40}$ ]]
}

write_json_private() {
  local dest="$1" content="$2" dir tmp
  dir="$(dirname "$dest")"
  mkdir -p "$dir"
  chmod 0700 "$dir"
  tmp="$(mktemp "$dir/.tmp.XXXXXX")"
  printf '%s\n' "$content" >"$tmp"
  chmod 0600 "$tmp"
  mv -f "$tmp" "$dest"
}

teardown_sandbox() {
  local record sandboxes_canon record_canon state_canon wt_root_canon
  local rec_id kind path storage unit canonical
  local path_canon storage_canon expected_unit expected_storage expected_mount
  local main_wt_canon is_secondary

  if [ -z "$teardown_id" ]; then
    log "--teardown requires --id <id>"
    exit 2
  fi
  if ! valid_id "$teardown_id"; then
    log "refusing invalid sandbox id: $teardown_id"
    exit 2
  fi

  state_canon="$(realpath -m "$state_dir")"
  sandboxes_canon="$(realpath -m "$state_dir/sandboxes")"
  record="$state_dir/sandboxes/$teardown_id.json"
  if [ ! -f "$record" ] || [ -L "$record" ]; then
    log "no private creation record for sandbox $teardown_id at $record"
    exit 2
  fi
  record_canon="$(realpath -m "$record")"
  if [[ "$record_canon" != "$sandboxes_canon/$teardown_id.json" ]]; then
    log "creation record escapes sandboxes directory: $record_canon"
    exit 2
  fi

  rec_id="$(jq -r '.id // empty' "$record")"
  kind="$(jq -r '.kind // empty' "$record")"
  path="$(jq -r '.path // empty' "$record")"
  canonical="$(jq -r '.canonical_repo // empty' "$record")"
  if [ "$rec_id" != "$teardown_id" ] || [ -z "$kind" ] || [ -z "$path" ]; then
    log "creation record $record is invalid or mismatched"
    exit 2
  fi

  case "$kind" in
    branchfs)
      storage="$(jq -r '.storage // empty' "$record")"
      unit="$(jq -r '.unit // empty' "$record")"
      expected_unit="speculative-branchfs-${teardown_id}.service"
      expected_storage="$state_canon/branchfs/$teardown_id"
      expected_mount="$state_canon/mounts/$teardown_id"
      if [ "$unit" != "$expected_unit" ]; then
        log "refusing unexpected unit name in record: $unit"
        exit 2
      fi
      storage_canon="$(realpath -m "$storage")"
      path_canon="$(realpath -m "$path")"
      if [ "$storage_canon" != "$expected_storage" ]; then
        log "refusing storage path outside state dir: $storage_canon"
        exit 2
      fi
      if [ "$path_canon" != "$expected_mount" ]; then
        log "refusing mount path outside state dir: $path_canon"
        exit 2
      fi
      branchfs unmount "$path_canon" --storage "$storage_canon" >&2 \
        || log "branchfs unmount of $path_canon failed; stopping $unit"
      systemctl --user stop "$unit" >/dev/null 2>&1 || true
      rm -rf -- "$storage_canon"
      rmdir -- "$path_canon" 2>/dev/null || true
      ;;
    worktree)
      wt_root_canon="$(realpath -m "$worktree_root")"
      path_canon="$(realpath -m "$path")"
      if [[ "$path_canon" != "$wt_root_canon/"* ]] || [[ "$path_canon" != */"$teardown_id" ]]; then
        log "refusing worktree path outside worktree root: $path_canon (root: $wt_root_canon)"
        exit 2
      fi
      if [ -z "$canonical" ] || [ ! -d "$canonical" ]; then
        log "canonical repo $canonical is missing for worktree $teardown_id"
        exit 2
      fi
      main_wt_canon="$(realpath -m "$canonical")"
      if [ "$path_canon" = "$main_wt_canon" ]; then
        log "refusing to remove canonical repo path: $path_canon"
        exit 2
      fi
      is_secondary=0
      while IFS= read -r line; do
        case "$line" in
          "worktree "*)
            wt_entry="$(realpath -m "${line#worktree }")"
            if [ "$wt_entry" = "$path_canon" ]; then
              is_secondary=1
              break
            fi
            ;;
        esac
      done < <(git -C "$canonical" worktree list --porcelain 2>/dev/null || true)
      if [ "$is_secondary" -eq 1 ]; then
        git -C "$canonical" worktree remove --force -- "$path_canon" >&2
      else
        log "worktree $path_canon is not registered in $canonical; skipping git worktree remove"
      fi
      ;;
    *)
      log "unknown sandbox kind in record: $kind"
      exit 2
      ;;
  esac

  rm -f -- "$record"
  jq -cn --arg id "$teardown_id" --arg kind "$kind" --arg at "$(now)" \
    '{id: $id, kind: $kind, removed_at: $at}'
}

if [ "$teardown" -eq 1 ]; then
  teardown_sandbox
  exit 0
fi

context="$(cat)"
if ! printf '%s' "$context" | jq -e 'type == "object"' >/dev/null 2>&1; then
  log "stdin is not a JSON object"
  exit 2
fi

id="$(printf '%s' "$context" | jq -r '.failure.id // empty')"
fingerprint="$(printf '%s' "$context" | jq -r '.failure.fingerprint // empty')"
subject="$(printf '%s' "$context" | jq -r '.failure.subject // empty')"
probed_rev="$(printf '%s' "$context" | jq -r '.base_rev // .repo_head // empty')"

if [ -z "$id" ] || [ -z "$fingerprint" ]; then
  log "context has no selected failure"
  exit 2
fi
if ! valid_id "$id"; then
  log "refusing unexpected failure id: $id"
  exit 2
fi
if ! valid_fingerprint "$fingerprint"; then
  log "refusing unexpected failure fingerprint: $fingerprint"
  exit 2
fi
if ! valid_sha40 "$probed_rev"; then
  log "refusing to stage without a pinned 40-char base_rev/repo_head"
  exit 2
fi
if [ ! -d "$repo/.git" ] && [ ! -f "$repo/.git" ]; then
  log "repository $repo is not a git checkout"
  exit 1
fi

canonical="$(cd "$repo" && pwd -P)"
current_head="$(git -C "$canonical" rev-parse --verify HEAD)"
if [ "$current_head" != "$probed_rev" ]; then
  log "refusing to stage: repo HEAD ($current_head) differs from probed snapshot ($probed_rev)"
  exit 1
fi

mkdir -p "$state_dir/attempts" "$state_dir/sandboxes" "$state_dir/mounts" "$state_dir/branchfs"
chmod 0700 "$state_dir" "$state_dir/attempts" "$state_dir/sandboxes" "$state_dir/mounts" "$state_dir/branchfs"

attempt_file="$state_dir/attempts/$fingerprint.json"
prev_attempts=0
if [ -f "$attempt_file" ] && [ ! -L "$attempt_file" ]; then
  prev_attempts="$(jq -r '.attempts // 0' "$attempt_file" 2>/dev/null || echo 0)"
  case "$prev_attempts" in
    '' | *[!0-9]*) prev_attempts=0 ;;
  esac
fi
attempt_num=$((prev_attempts + 1))

record_attempt() {
  local status="$1" retry_epoch="$2" reason="${3:-}" payload
  payload="$(jq -cn \
    --arg fp "$fingerprint" \
    --arg id "$id" \
    --arg subject "$subject" \
    --arg status "$status" \
    --arg base_rev "$probed_rev" \
    --arg reason "$reason" \
    --arg at "$(now)" \
    --argjson attempts "$attempt_num" \
    --argjson retry_epoch "$retry_epoch" \
    '{
      fingerprint: $fp,
      id: $id,
      subject: $subject,
      base_rev: $base_rev,
      status: $status,
      attempts: $attempts,
      started_at: $at,
      updated_at: $at,
      retry_after_epoch: (if $retry_epoch > 0 then $retry_epoch else null end),
      reason: (if $reason == "" then null else $reason end)
    }')"
  write_json_private "$attempt_file" "$payload"
}

backoff_epoch() {
  local exp=$((attempt_num - 1)) delay
  if [ "$exp" -gt 4 ]; then exp=4; fi
  delay=$((retry_base_secs * (1 << exp)))
  if [ "$delay" -gt 3600 ]; then delay=3600; fi
  echo $(($(date +%s) + delay))
}

fuse_helper_present() {
  [ -u /run/wrappers/bin/fusermount3 ] && [ -x /run/wrappers/bin/fusermount3 ]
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
    echo "the setuid /run/wrappers/bin/fusermount3 wrapper is missing"
  elif ! user_manager_present; then
    echo "the user systemd manager is unreachable"
  elif [ -n "$(git -C "$canonical" status --porcelain)" ]; then
    echo "the repository working tree is dirty; refusing dirty branchfs overlay against pinned base_rev"
  fi
}

sandbox_json=""

stage_branchfs() {
  local mount="$state_dir/mounts/$id" storage="$state_dir/branchfs/$id"
  local unit="speculative-branchfs-${id}.service"
  local attempt mount_canon storage_canon
  mkdir -p "$mount" "$storage"
  chmod 0700 "$mount" "$storage"
  # branchfs forks its daemon and exits; the forking unit then tracks it.
  if ! systemd-run --user --quiet --collect --unit="$unit" --service-type=forking \
    --property=TimeoutStartSec=60 \
    branchfs mount --base "$canonical" --storage "$storage" "$mount" >&2; then
    log "branchfs mount failed"
    rm -rf -- "$storage"
    rmdir -- "$mount" 2>/dev/null || true
    return 1
  fi
  attempt=0
  until mountpoint -q "$mount"; do
    attempt=$((attempt + 1))
    if [ "$attempt" -gt 50 ]; then
      log "branchfs mount at $mount did not appear"
      systemctl --user stop "$unit" >/dev/null 2>&1 || true
      rm -rf -- "$storage"
      rmdir -- "$mount" 2>/dev/null || true
      return 1
    fi
    sleep 0.2
  done
  if ! branchfs create "$id" "$mount" --storage "$storage" >&2; then
    log "branchfs create failed"
    branchfs unmount "$mount" --storage "$storage" >&2 || true
    systemctl --user stop "$unit" >/dev/null 2>&1 || true
    rm -rf -- "$storage"
    rmdir -- "$mount" 2>/dev/null || true
    return 1
  fi
  mount_canon="$(realpath -m "$mount")"
  storage_canon="$(realpath -m "$storage")"
  sandbox_json="$(jq -cn \
    --arg id "$id" --arg path "$mount_canon" --arg canonical "$canonical" \
    --arg storage "$storage_canon" --arg unit "$unit" --arg base_rev "$probed_rev" \
    --arg at "$(now)" \
    '{id: $id, kind: "branchfs", path: $path, canonical_repo: $canonical,
      storage: $storage, unit: $unit, base_ref: $base_rev, base_rev: $base_rev,
      created_at: $at}')"
}

stage_worktree() {
  local roots=() output wt_path wt_canonical wt_head wt_root_canon wt_path_canon
  if [ -n "${SPECULATIVE_WORKTREE_ROOTS:-}" ]; then
    read -r -a roots <<<"$SPECULATIVE_WORKTREE_ROOTS"
    output="$(onix-worktree-gc new --json --worktree-root "$worktree_root" --roots "${roots[@]}" -- "$repo_slug" "$id" "$probed_rev")"
  else
    output="$(onix-worktree-gc new --json --worktree-root "$worktree_root" -- "$repo_slug" "$id" "$probed_rev")"
  fi
  wt_path="$(printf '%s' "$output" | jq -r '.worktree_path // empty')"
  wt_canonical="$(printf '%s' "$output" | jq -r '.canonical_repo // empty')"
  if [ -z "$wt_path" ] || [ ! -d "$wt_path" ]; then
    log "onix-worktree-gc did not return a valid worktree_path"
    return 1
  fi
  wt_root_canon="$(realpath -m "$worktree_root")"
  wt_path_canon="$(realpath -m "$wt_path")"
  if [[ "$wt_path_canon" != "$wt_root_canon/"* ]] || [[ "$wt_path_canon" != */"$id" ]]; then
    log "worktree path escapes worktree root: $wt_path_canon"
    return 1
  fi
  if [ "$(realpath -m "$wt_canonical")" != "$canonical" ]; then
    log "worktree canonical_repo ($wt_canonical) does not match probed repo ($canonical)"
    git -C "$wt_canonical" worktree remove --force -- "$wt_path_canon" >&2 || true
    return 1
  fi
  wt_head="$(git -C "$wt_path_canon" rev-parse --verify HEAD)"
  if [ "$wt_head" != "$probed_rev" ]; then
    log "worktree HEAD ($wt_head) differs from probed base_rev ($probed_rev)"
    git -C "$canonical" worktree remove --force -- "$wt_path_canon" >&2 || true
    return 1
  fi
  sandbox_json="$(jq -cn \
    --arg id "$id" --arg path "$wt_path_canon" --arg canonical "$canonical" \
    --arg base_rev "$probed_rev" --arg at "$(now)" \
    '{id: $id, kind: "worktree", path: $path, canonical_repo: $canonical,
      base_ref: $base_rev, base_rev: $base_rev, created_at: $at}')"
}

fallback_reason=""
if [ "$mode" != worktree ]; then
  fallback_reason="$(branchfs_unavailable_reason)"
  if [ -z "$fallback_reason" ]; then
    stage_branchfs || fallback_reason="the branchfs mount failed"
  fi
  if [ -n "$fallback_reason" ] && [ "$mode" = branchfs ]; then
    record_attempt "transient-error" "$(backoff_epoch)" "branchfs sandbox required: $fallback_reason"
    log "branchfs sandbox required but $fallback_reason"
    exit 1
  fi
fi
if [ -z "$sandbox_json" ]; then
  if [ -n "$fallback_reason" ]; then
    log "falling back to a worktree: $fallback_reason"
  fi
  if ! stage_worktree; then
    record_attempt "transient-error" "$(backoff_epoch)" "worktree staging failed"
    exit 1
  fi
fi

# Persist private creation record (0600) so teardown never trusts caller paths.
write_json_private "$state_dir/sandboxes/$id.json" "$sandbox_json"

# Record in-progress attempt with a 2-hour crash-recovery lease; verify updates
# it to verified / pending / rejected / transient-error.
record_attempt "pending" "$(($(date +%s) + 7200))"

printf '%s' "$context" | jq -c \
  --argjson sandbox "$sandbox_json" \
  --arg fallback "$fallback_reason" \
  '.sandbox = ($sandbox + (if $fallback == "" then {} else {fallback_reason: $fallback} end))'
