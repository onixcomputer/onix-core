#!/usr/bin/env bash
# Apply the diagnosed patch inside the sandbox and prove it: every check must
# pass for `.verification.proof_status` to be "verified". Reads the diagnose
# JSON on stdin and writes it back with `.verification` added. An attempt that
# has no patch, whose patch does not apply, or whose checks fail is reported as
# "failed" and its sandbox is removed. The exit status is 0 for any verdict and
# nonzero only for unusable input.
#
# Checks: each SPECULATIVE_VERIFY_ATTRS flake attribute (default: the failing
# attribute for an eval failure, otherwise this host's toplevel drvPath) must
# evaluate, and a failed system unit's generated unit file must build.
set -euo pipefail

usage() {
  cat <<'EOF'
usage: speculative-verify [--state-dir DIR] [--keep-sandbox]

Environment: SPECULATIVE_VERIFY_ATTRS (space-separated flake attributes),
SPECULATIVE_VERIFY_TIMEOUT (seconds per check), SPECULATIVE_HOST,
SPECULATIVE_STATE_DIR.
EOF
}

state_root="${XDG_STATE_HOME:-$HOME/.local/state}"
state_dir="${SPECULATIVE_STATE_DIR:-$state_root/speculative-coexec}"
host="${SPECULATIVE_HOST:-$(uname -n)}"
check_timeout="${SPECULATIVE_VERIFY_TIMEOUT:-1200}"
max_log_lines=30
keep_sandbox=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --state-dir) state_dir="$2"; shift 2 ;;
    --keep-sandbox) keep_sandbox=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) echo "speculative-verify: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log() {
  echo "speculative-verify: $*" >&2
}

context="$(cat)"
sandbox="$(printf '%s' "$context" | jq -r '.sandbox.path // empty')"
fingerprint="$(printf '%s' "$context" | jq -r '.failure.fingerprint // empty')"
if [ -z "$sandbox" ] || [ -z "$fingerprint" ] || ! printf '%s' "$context" | jq -e '.diagnosis | type == "object"' >/dev/null; then
  log "context needs .failure, .sandbox and .diagnosis"
  exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
checks="$work/checks.jsonl"
: >"$checks"
reason=""

# record_check NAME STATUS EXIT LOG_FILE
record_check() {
  jq -cn --arg name "$1" --arg status "$2" --argjson exit "$3" --rawfile log "$4" \
    '{name: $name, status: $status, exit: $exit,
      log_tail: ($log | split("\n") | map(select(length > 0)))}' >>"$checks"
}

# run_check NAME COMMAND... -> 0 when the command passes.
run_check() {
  local name="$1" status=0 out="$work/check.log"
  shift
  log "check: $name"
  ( cd "$sandbox" && timeout "$check_timeout" "$@" ) >"$out.full" 2>&1 || status=$?
  tail -n "$max_log_lines" "$out.full" >"$out"
  if [ "$status" -eq 0 ]; then
    record_check "$name" passed 0 "$out"
    return 0
  fi
  record_check "$name" failed "$status" "$out"
  return 1
}

has_patch="$(printf '%s' "$context" | jq -r '.diagnosis.has_patch')"
patch="$(printf '%s' "$context" | jq -r '.diagnosis.patch_path // empty')"
proof_status=failed
if [ "$has_patch" != true ] || [ ! -f "$patch" ]; then
  reason="$(printf '%s' "$context" | jq -r '.diagnosis.reason // "no patch was produced"')"
elif ! run_check "git apply --check" git apply --check "$patch"; then
  reason="the patch does not apply to the sandbox"
else
  git -C "$sandbox" apply "$patch"
  # Flakes see only files git knows. Stage just the paths the patch touches,
  # in the sandbox's own index (a branchfs delta or the worktree's index),
  # never the canonical one, so new and deleted files reach the evaluation.
  mapfile -t touched < <(sed -nE 's#^(\+\+\+ b/|--- a/)##p' "$patch" | sed 's/\t.*$//' | sort -u)
  if [ "${#touched[@]}" -gt 0 ]; then
    git -C "$sandbox" add -A -- "${touched[@]}"
  fi
  flake="git+file://$sandbox"

  attrs=()
  if [ -n "${SPECULATIVE_VERIFY_ATTRS:-}" ]; then
    read -r -a attrs <<<"$SPECULATIVE_VERIFY_ATTRS"
  elif [ "$(printf '%s' "$context" | jq -r '.failure.source')" = nix-eval ]; then
    attrs=("$(printf '%s' "$context" | jq -r '.failure.subject')")
  else
    attrs=("nixosConfigurations.$host.config.system.build.toplevel.drvPath")
  fi

  proof_status=verified
  for attr in "${attrs[@]}"; do
    if ! run_check "nix eval $attr" nix eval --raw "$flake#$attr"; then
      proof_status=failed
      reason="nix eval of $attr failed with the patch applied"
      break
    fi
  done

  if [ "$proof_status" = verified ] && [ "$(printf '%s' "$context" | jq -r '.failure.source')" = systemd ]; then
    unit="$(printf '%s' "$context" | jq -r '.failure.subject')"
    unit_attr="nixosConfigurations.$host.config.systemd.units.\"$unit\".unit"
    if ! run_check "nix build $unit_attr" nix build --no-link --option builders '' "$flake#$unit_attr"; then
      proof_status=failed
      reason="the generated $unit does not build with the patch applied"
    fi
  fi
fi

result="$(printf '%s' "$context" | jq -c \
  --arg status "$proof_status" --arg reason "$reason" \
  --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --slurpfile checks "$checks" \
  '.verification = {
    proof_status: $status,
    checks: $checks,
    reason: (if $reason == "" then null else $reason end),
    verified_at: $at
  }')"

marker="$state_dir/attempts/$fingerprint.json"
if [ -f "$marker" ]; then
  jq --arg status "$proof_status" '.proof_status = $status' "$marker" >"$marker.tmp"
  mv "$marker.tmp" "$marker"
fi

if [ "$proof_status" != verified ] && [ "$keep_sandbox" -eq 0 ]; then
  log "attempt failed: $reason; removing the sandbox"
  result="$(printf '%s' "$result" | speculative-stage-sandbox --teardown)"
fi
printf '%s\n' "$result"
