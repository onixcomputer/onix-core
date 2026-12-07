#!/usr/bin/env bash
# Apply the diagnosed patch inside the sandbox and verify it honestly:
# - For `nix-eval` failures, the exact failing attribute (plus any configured
#   SPECULATIVE_VERIFY_ATTRS) must evaluate cleanly for `proof_status` to be
#   "verified".
# - For runtime unit failures (`systemd` / `systemd-user`), evaluating the
#   toplevel and building a unit file proves Nix packaging, NOT runtime service
#   recovery. Unless an explicit failure-specific regression gate
#   (`--regression-cmd` / `SPECULATIVE_REGRESSION_CMD`) runs and passes,
#   `proof_status` is marked "pending" (never "verified").
#
# Reads the diagnose JSON on stdin and writes it back with `.verification`
# added. Unverified sandboxes are torn down via `speculative-stage-sandbox
# --teardown --id <id>` (never passing caller paths).
set -euo pipefail
umask 077

usage() {
  cat <<'EOF'
usage: speculative-verify [--state-dir DIR] [--keep-sandbox] [--regression-cmd CMD]

Environment: SPECULATIVE_VERIFY_ATTRS (space-separated flake attributes),
SPECULATIVE_REGRESSION_CMD (shell command run inside sandbox as a failure-specific
regression check), SPECULATIVE_VERIFY_TIMEOUT (seconds per check),
SPECULATIVE_HOST, SPECULATIVE_STATE_DIR, SPECULATIVE_RETRY_BASE_SECS.
EOF
}

state_root="${XDG_STATE_HOME:-$HOME/.local/state}"
state_dir="${SPECULATIVE_STATE_DIR:-$state_root/speculative-coexec}"
host="${SPECULATIVE_HOST:-$(uname -n)}"
check_timeout="${SPECULATIVE_VERIFY_TIMEOUT:-1200}"
regression_cmd="${SPECULATIVE_REGRESSION_CMD:-}"
retry_base_secs="${SPECULATIVE_RETRY_BASE_SECS:-300}"
max_log_lines=30
keep_sandbox=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --state-dir) state_dir="$2"; shift 2 ;;
    --keep-sandbox) keep_sandbox=1; shift ;;
    --regression-cmd) regression_cmd="$2"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) echo "speculative-verify: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log() {
  echo "speculative-verify: $*" >&2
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

valid_sha64() {
  [[ "$1" =~ ^[0-9a-f]{64}$ ]]
}

if command -v speculative-redact >/dev/null 2>&1; then
  redact_cmd=(speculative-redact --max-line-chars 512)
else
  redact_cmd=(bash "$(dirname "${BASH_SOURCE[0]}")/speculative-redact.sh" --max-line-chars 512)
fi

if command -v speculative-stage-sandbox >/dev/null 2>&1; then
  stage_sandbox_cmd=(speculative-stage-sandbox)
else
  stage_sandbox_cmd=(bash "$(dirname "${BASH_SOURCE[0]}")/speculative-stage-sandbox.sh")
fi

context="$(cat)"
id="$(printf '%s' "$context" | jq -r '.failure.id // empty')"
sandbox="$(printf '%s' "$context" | jq -r '.sandbox.path // empty')"
fingerprint="$(printf '%s' "$context" | jq -r '.failure.fingerprint // empty')"
base_rev="$(printf '%s' "$context" | jq -r '.sandbox.base_rev // .diagnosis.base_rev // .base_rev // .repo_head // empty')"
source_kind="$(printf '%s' "$context" | jq -r '.failure.source // empty')"
subject="$(printf '%s' "$context" | jq -r '.failure.subject // empty')"

if [ -z "$id" ] || [ -z "$sandbox" ] || [ -z "$fingerprint" ] || ! printf '%s' "$context" | jq -e '.diagnosis | type == "object"' >/dev/null; then
  log "context needs .failure, .sandbox and .diagnosis"
  exit 2
fi
if ! valid_id "$id"; then
  log "refusing invalid failure id: $id"
  exit 2
fi
if ! valid_fingerprint "$fingerprint"; then
  log "refusing invalid failure fingerprint: $fingerprint"
  exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/home" "$work/config" "$work/cache" "$work/state"
checks="$work/checks.jsonl"
: >"$checks"
reason=""

# record_check NAME STATUS EXIT LOG_FILE
record_check() {
  jq -cn --arg name "$1" --arg status "$2" --argjson exit "$3" --rawfile log "$4" \
    '{name: $name, status: $status, exit: $exit,
      log_tail: ($log | split("\n") | map(select(length > 0)))}' >>"$checks"
}

# run_check NAME COMMAND... -> 0 when the command passes (sanitized env).
run_check() {
  local name="$1" status=0 out="$work/check.log"
  shift
  log "check: $name"
  (
    cd "$sandbox"
    env -u DBUS_SESSION_BUS_ADDRESS -u SSH_AUTH_SOCK -u SSH_AGENT_PID \
      -u GITHUB_TOKEN -u GH_TOKEN -u OPENAI_API_KEY -u ANTHROPIC_API_KEY \
      HOME="$work/home" \
      XDG_CONFIG_HOME="$work/config" \
      XDG_CACHE_HOME="$work/cache" \
      XDG_STATE_HOME="$work/state" \
      timeout "$check_timeout" "$@"
  ) >"$out.full" 2>&1 || status=$?
  tail -n "$max_log_lines" "$out.full" | "${redact_cmd[@]}" >"$out"
  if [ "$status" -eq 0 ]; then
    record_check "$name" passed 0 "$out"
    return 0
  fi
  record_check "$name" failed "$status" "$out"
  return 1
}

has_patch="$(printf '%s' "$context" | jq -r '.diagnosis.has_patch')"
expected_patch_sha="$(printf '%s' "$context" | jq -r '.diagnosis.patch_sha256 // empty')"
is_transient="$(printf '%s' "$context" | jq -r 'if .diagnosis.transient == true or .diagnosis.backend == null then "true" else "false" end')"
private_patch="$state_dir/patches/$id.diff"
patches_canon="$(realpath -m "$state_dir/patches")"
staged_patch="$work/patch.diff"
proof_status=failed

if [ "$has_patch" != true ]; then
  reason="$(printf '%s' "$context" | jq -r '.diagnosis.reason // "no patch was produced"')"
elif ! valid_sha40 "$base_rev"; then
  reason="missing or invalid pinned base_rev"
elif ! valid_sha64 "$expected_patch_sha"; then
  reason="missing or invalid diagnosis patch_sha256"
elif [ ! -f "$private_patch" ] || [ -L "$private_patch" ] || [ "$(realpath -m "$private_patch")" != "$patches_canon/$id.diff" ]; then
  reason="private patch artifact $private_patch is missing or invalid"
elif [ ! -d "$sandbox" ]; then
  reason="sandbox directory $sandbox is missing"
else
  cat "$private_patch" >"$staged_patch"
  chmod 0600 "$staged_patch"
  actual_patch_sha="$(sha256sum "$staged_patch" | cut -c1-64)"
  sandbox_head="$(git -C "$sandbox" rev-parse --verify HEAD 2>/dev/null || true)"
  if [ "$actual_patch_sha" != "$expected_patch_sha" ]; then
    reason="patch digest mismatch (expected $expected_patch_sha, got $actual_patch_sha)"
  elif [ "$sandbox_head" != "$base_rev" ]; then
    reason="sandbox HEAD ($sandbox_head) differs from pinned base_rev ($base_rev)"
  elif ! run_check "git apply --check" git apply --check "$staged_patch"; then
    reason="the patch does not apply to the sandbox"
  else
    git -C "$sandbox" apply -- "$staged_patch"
    # Flakes see only files git knows. Stage just the paths the patch touches,
    # in the sandbox's own index (a branchfs delta or the worktree's index),
    # never the canonical one, so new and deleted files reach the evaluation.
    mapfile -t touched < <(sed -nE 's#^(\+\+\+ b/|--- a/)##p' "$staged_patch" | sed 's/\t.*$//' | grep -v '^/dev/null$' | sort -u || true)
    if [ "${#touched[@]}" -gt 0 ]; then
      git -C "$sandbox" add -A -- "${touched[@]}"
    fi
    flake="git+file://$sandbox"

    attrs=()
    if [ -n "${SPECULATIVE_VERIFY_ATTRS:-}" ]; then
      read -r -a attrs <<<"$SPECULATIVE_VERIFY_ATTRS"
    elif [ "$source_kind" = nix-eval ]; then
      attrs=("$subject")
    else
      attrs=("nixosConfigurations.$host.config.system.build.toplevel.drvPath")
    fi

    checks_ok=1
    for attr in "${attrs[@]}"; do
      if ! run_check "nix eval $attr" nix eval --raw "$flake#$attr"; then
        checks_ok=0
        reason="nix eval of $attr failed with the patch applied"
        break
      fi
    done

    if [ "$checks_ok" -eq 1 ] && [ "$source_kind" = systemd ]; then
      unit_attr="nixosConfigurations.$host.config.systemd.units.\"$subject\".unit"
      if ! run_check "nix build $unit_attr" nix build --no-link --option builders '' "$flake#$unit_attr"; then
        checks_ok=0
        reason="the generated $subject does not build with the patch applied"
      fi
    fi

    if [ "$checks_ok" -eq 1 ]; then
      if [ "$source_kind" = nix-eval ]; then
        proof_status=verified
      elif [ -n "$regression_cmd" ]; then
        if run_check "regression check" bash -euo pipefail -c "$regression_cmd"; then
          proof_status=verified
        else
          proof_status=failed
          reason="regression check failed for $source_kind failure $subject"
        fi
      else
        proof_status=pending
        reason="nix evaluation passed, but no failure-specific runtime regression check ran for $source_kind failure $subject"
      fi
    fi
  fi
fi

result="$(printf '%s' "$context" | jq -c \
  --arg status "$proof_status" --arg reason "$reason" \
  --arg base_rev "$base_rev" --arg patch_sha "$expected_patch_sha" \
  --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --slurpfile checks "$checks" \
  '.verification = {
    proof_status: $status,
    base_rev: (if $base_rev == "" then null else $base_rev end),
    patch_sha256: (if $patch_sha == "" then null else $patch_sha end),
    checks: $checks,
    reason: (if $reason == "" then null else $reason end),
    verified_at: $at
  }')"

marker="$state_dir/attempts/$fingerprint.json"
if [ -f "$marker" ] && [ ! -L "$marker" ]; then
  attempt_status="rejected"
  retry_epoch=0
  if [ "$proof_status" = verified ]; then
    attempt_status="verified"
  elif [ "$proof_status" = pending ]; then
    attempt_status="pending"
  elif [ "$is_transient" = true ]; then
    attempt_status="transient-error"
    prev_attempts="$(jq -r '.attempts // 1' "$marker" 2>/dev/null || echo 1)"
    case "$prev_attempts" in
      '' | *[!0-9]*) prev_attempts=1 ;;
    esac
    exp=$((prev_attempts > 0 ? prev_attempts - 1 : 0))
    if [ "$exp" -gt 4 ]; then exp=4; fi
    delay=$((retry_base_secs * (1 << exp)))
    if [ "$delay" -gt 3600 ]; then delay=3600; fi
    retry_epoch=$(($(date +%s) + delay))
  fi
  tmp="$(mktemp "$state_dir/attempts/.tmp.XXXXXX")"
  jq --arg status "$attempt_status" \
    --arg proof "$proof_status" \
    --arg reason "$reason" \
    --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson retry_epoch "$retry_epoch" \
    '.status = $status
     | .proof_status = $proof
     | .updated_at = $at
     | .reason = (if $reason == "" then null else $reason end)
     | .retry_after_epoch = (if $retry_epoch > 0 then $retry_epoch else null end)' \
    "$marker" >"$tmp"
  chmod 0600 "$tmp"
  mv -f "$tmp" "$marker"
fi

if [ "$proof_status" != verified ] && [ "$keep_sandbox" -eq 0 ]; then
  log "attempt $proof_status: $reason; removing sandbox $id"
  if teardown_out="$("${stage_sandbox_cmd[@]}" --teardown --id "$id" --state-dir "$state_dir")"; then
    removed_at="$(printf '%s' "$teardown_out" | jq -r '.removed_at // empty')"
    if [ -n "$removed_at" ]; then
      result="$(printf '%s' "$result" | jq -c --arg at "$removed_at" '.sandbox.removed_at = $at')"
    fi
  else
    log "teardown of sandbox $id failed"
  fi
fi
printf '%s\n' "$result"
