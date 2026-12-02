# Fail-open harness hook helper for Kiln narrow claims.
#
# Supports three modes for coding-agent hooks (Claude Code, Codex, OMP,
# Antigravity) or direct CLI invocation:
#   pre-edit  [FILE] [--session ID] [--tool TOOL] [--repo OWNER/REPO] [--purpose TEXT] [--server URL]
#             Runs `kiln-fleet guard <file>`. Propagates exit code 2 on real
#             409 claim conflicts; fails open (exit 0) on transport errors,
#             timeouts, or older `kiln-fleet` builds without `guard`.
#   post-edit [--session ID] [--repo OWNER/REPO] [--debounce-secs N] [--files CSV] [--pin UNIT] [--server URL]
#             Runs `kiln-fleet touched --debounce-secs 15` (fail-open).
#   stop      [--session ID] [--tool TOOL] [--note TEXT] [--server URL]
#             Runs `kiln-fleet release --session <id>` (fail-open).
#
# When stdin is not a terminal, optional JSON hook payloads (e.g. Claude Code
# PreToolUse/PostToolUse/SessionEnd) are parsed for `tool_input.file_path`,
# `session_id`, and `cwd`.

export PATH="$PATH:/etc/profiles/per-user/${USER:-$(id -un)}/bin:/run/current-system/sw/bin"

usage() {
  cat >&2 <<'EOF'
usage:
  swarm-news-claim-guard pre-edit [FILE] [--session ID] [--tool TOOL] [--repo OWNER/REPO] [--purpose TEXT] [--server URL]
  swarm-news-claim-guard post-edit [--session ID] [--repo OWNER/REPO] [--debounce-secs N] [--files CSV] [--pin UNIT] [--server URL]
  swarm-news-claim-guard stop [--session ID] [--tool TOOL] [--note TEXT] [--server URL]
EOF
}

mode=${1:-}
case "$mode" in
pre-edit | post-edit | stop)
  shift
  ;;
-h | --help)
  usage
  exit 0
  ;;
*)
  usage
  exit 1
  ;;
esac

kiln_fleet=$(command -v kiln-fleet || true)
[ -n "$kiln_fleet" ] || exit 0

help_text=$("$kiln_fleet" --help 2>&1 || true)
supports_subcmd() {
  grep -Eq "$1" <<<"$help_text"
}

stdin_payload=""
if [ ! -t 0 ]; then
  stdin_payload=$(cat || true)
fi

hook_file=""
hook_session=""
hook_cwd=""
hook_tool=""
if [ -n "$stdin_payload" ] && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$stdin_payload"; then
  hook_file=$(jq -r '.tool_input.file_path // .tool_input.path // .tool_input.Path // .tool_input.TargetFile // .file_path // .path // empty' <<<"$stdin_payload" 2>/dev/null || true)
  hook_session=$(jq -r '.session_id // .session // empty' <<<"$stdin_payload" 2>/dev/null || true)
  hook_cwd=$(jq -r '.cwd // empty' <<<"$stdin_payload" 2>/dev/null || true)
  hook_tool=$(jq -r '.tool // empty' <<<"$stdin_payload" 2>/dev/null || true)
fi

if [ -n "$hook_cwd" ] && [ -d "$hook_cwd" ]; then
  cd "$hook_cwd" 2>/dev/null || true
fi

file=""
session=""
tool=""
repo=""
purpose=""
server=""
files_csv=""
note=""
debounce_secs="${KILN_TOUCHED_DEBOUNCE_SECS:-15}"
pins=()

while [ $# -gt 0 ]; do
  case "$1" in
  --session)
    session=${2:-}
    shift 2
    ;;
  --tool)
    tool=${2:-}
    shift 2
    ;;
  --repo)
    repo=${2:-}
    shift 2
    ;;
  --purpose)
    purpose=${2:-}
    shift 2
    ;;
  --server)
    server=${2:-}
    shift 2
    ;;
  --debounce-secs)
    debounce_secs=${2:-15}
    shift 2
    ;;
  --files)
    files_csv=${2:-}
    shift 2
    ;;
  --pin)
    if [ -n "${2:-}" ]; then
      pins+=("$2")
    fi
    shift 2
    ;;
  --note)
    note=${2:-}
    shift 2
    ;;
  --)
    shift
    if [ "$mode" = "pre-edit" ] && [ -z "$file" ] && [ $# -gt 0 ]; then
      file=$1
    fi
    break
    ;;
  -*)
    shift
    ;;
  *)
    if [ "$mode" = "pre-edit" ] && [ -z "$file" ]; then
      file=$1
    fi
    shift
    ;;
  esac
done

resolve_session() {
  if [ -n "$session" ]; then
    printf '%s' "$session"
  elif [ -n "$hook_session" ]; then
    printf '%s' "$hook_session"
  elif [ -n "${KILN_CLAIM_SESSION:-}" ]; then
    printf '%s' "$KILN_CLAIM_SESSION"
  elif [ -n "${SWARM_SESSION:-}" ]; then
    case "$SWARM_SESSION" in
    *"session "*)
      printf '%s' "${SWARM_SESSION##*session }"
      ;;
    *)
      printf '%s' "$SWARM_SESSION"
      ;;
    esac
  elif [ -n "${CLAUDE_SESSION_ID:-}" ]; then
    printf '%s' "$CLAUDE_SESSION_ID"
  elif [ -n "${CODEX_SESSION_ID:-}" ]; then
    printf '%s' "$CODEX_SESSION_ID"
  fi
}

resolve_tool() {
  if [ -n "$tool" ]; then
    printf '%s' "$tool"
  elif [ -n "$hook_tool" ]; then
    printf '%s' "$hook_tool"
  elif [ -n "${KILN_CLAIM_TOOL:-}" ]; then
    printf '%s' "$KILN_CLAIM_TOOL"
  elif [ -n "${SWARM_SESSION:-}" ]; then
    case "$SWARM_SESSION" in
    *" on "*)
      printf '%s' "${SWARM_SESSION%% on *}"
      ;;
    esac
  elif [ -n "${CLAUDE_SESSION_ID:-}" ]; then
    printf '%s' "claude-code"
  elif [ -n "${CODEX_SESSION_ID:-}" ]; then
    printf '%s' "codex"
  fi
}

resolved_session=$(resolve_session)
resolved_tool=$(resolve_tool)
timeout_secs="${KILN_GUARD_TIMEOUT:-5}"

case "$mode" in
pre-edit)
  supports_subcmd '(^|[[:space:]])kiln-fleet guard([[:space:]]|$)' || exit 0
  target_file=${file:-$hook_file}
  [ -n "$target_file" ] || exit 0

  args=(guard "$target_file")
  [ -n "$resolved_session" ] && args+=(--session "$resolved_session")
  [ -n "$resolved_tool" ] && args+=(--tool "$resolved_tool")
  [ -n "$repo" ] && args+=(--repo "$repo")
  [ -n "$purpose" ] && args+=(--purpose "$purpose")
  [ -n "$server" ] && args+=(--server "$server")

  rc=0
  err_out=$(timeout "$timeout_secs" "$kiln_fleet" "${args[@]}" 2>&1 >/dev/null) || rc=$?
  if [ "$rc" -eq 0 ]; then
    exit 0
  elif [ "$rc" -eq 2 ]; then
    # Real HTTP 409 claim conflict: surface actionable stderr and block edit.
    [ -n "$err_out" ] && printf '%s\n' "$err_out" >&2
    exit 2
  else
    # Transport error, timeout, or non-conflict failure: fail open.
    if [ "${KILN_GUARD_DEBUG:-0}" = "1" ] && [ -n "$err_out" ]; then
      printf '%s\n' "$err_out" >&2
    fi
    exit 0
  fi
  ;;

post-edit)
  supports_subcmd '(^|[[:space:]])kiln-fleet touched([[:space:]]|$)' || exit 0

  args=(touched --debounce-secs "$debounce_secs")
  [ -n "$resolved_session" ] && args+=(--session "$resolved_session")
  [ -n "$repo" ] && args+=(--repo "$repo")
  [ -n "$files_csv" ] && args+=(--files "$files_csv")
  [ -n "$server" ] && args+=(--server "$server")
  for pin in "${pins[@]}"; do
    args+=(--pin "$pin")
  done

  timeout "$timeout_secs" "$kiln_fleet" "${args[@]}" >/dev/null 2>&1 || true
  exit 0
  ;;

stop)
  supports_subcmd '(^|[[:space:]])kiln-fleet release[[:space:]].*--session([[:space:]]|$)' || exit 0
  [ -n "$resolved_session" ] || exit 0

  args=(release --session "$resolved_session")
  [ -n "$resolved_tool" ] && args+=(--tool "$resolved_tool")
  [ -n "$note" ] && args+=(--note "$note")
  [ -n "$server" ] && args+=(--server "$server")

  timeout "$timeout_secs" "$kiln_fleet" "${args[@]}" >/dev/null 2>&1 || true
  exit 0
  ;;
esac
