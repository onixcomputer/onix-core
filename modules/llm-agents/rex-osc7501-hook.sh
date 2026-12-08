#!/usr/bin/env bash
# Universal Rex OSC 7501 + OSC 9;4 status hook for Antigravity CLI, Claude Code,
# Codex, Gemini CLI, Hermes, and shell scripts. No-ops silently when not inside
# a Rex session or without a writable controlling TTY (still emitting `{}` on
# stdout in `--antigravity` mode).
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage:
  rex-osc7501-hook <working|blocked|done|error|idle> [title] [msg] [kind]
  rex-osc7501-hook --antigravity <SessionStart|PreInvocation|PostToolUse|PostInvocation|Stop>
  rex-osc7501-hook --claude <PreToolUse|PostToolUse|PermissionRequest|Notification|Stop|SubagentStop|UserPromptSubmit>
  rex-osc7501-hook --codex [json_payload]
  rex-osc7501-hook --gemini <BeforeAgent|BeforeTool|AfterTool|Notification|AfterAgent>
  rex-osc7501-hook --hermes <working|blocked|done|error|idle> [title] [msg] [kind]
EOF
}

case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
esac

if [ -z "${REX_SESSION:-}${REX_BLOCK:-}" ]; then
  if [ "${1:-}" = "--antigravity" ]; then
    printf '{}\n'
  fi
  exit 0
fi

if [ ! -w /dev/tty ] || ! { : >/dev/tty; } 2>/dev/null; then
  if [ "${1:-}" = "--antigravity" ]; then
    printf '{}\n'
  fi
  exit 0
fi

sanitize_field() {
  local raw="$1"
  local max_len="$2"
  printf '%s' "$raw" \
    | LC_ALL=C tr -s '\000-\037\177;' '[ *]' \
    | LC_ALL=C sed -E 's/\xc2[\x80-\x9f]/ /g; s/[[:space:]]+/ /g; s/^ //; s/ $//' \
    | LC_ALL=C.UTF-8 cut -c1-"$max_len"
}

sanitize_app() {
  printf '%s' "$1" | LC_ALL=C tr -cd 'A-Za-z0-9_.,+/=-' | LC_ALL=C cut -c1-32
}

b64_encode() {
  printf '%s' "$1" | base64 | tr -d '\r\n'
}

emit_status() {
  local state="$1"
  local title="${2:-}"
  local msg="${3:-}"
  local kind="${4:-}"
  local app="${5:-}"
  local osc94="0"

  case "$state" in
    working) osc94="3" ;;
    blocked) osc94="4" ;;
    error) osc94="2" ;;
    done | idle) osc94="0" ;;
    *)
      usage
      exit 1
      ;;
  esac

  local pairs="state=${state}"
  if [ "$state" = "blocked" ]; then
    case "$kind" in
      permission | question | auth) ;;
      *) kind="question" ;;
    esac
    pairs="${pairs}:kind=${kind}"
  fi

  if [ -n "$app" ]; then
    app="$(sanitize_app "$app")"
    if [ -n "$app" ]; then
      pairs="${pairs}:app=${app}"
    fi
  fi

  if [ -n "$title" ]; then
    title="$(sanitize_field "$title" 48)"
    if [ -n "$title" ]; then
      pairs="${pairs}:title=$(b64_encode "$title")"
    fi
  fi

  if [ -n "$msg" ]; then
    msg="$(sanitize_field "$msg" 96)"
    if [ -n "$msg" ]; then
      pairs="${pairs}:msg=$(b64_encode "$msg")"
    fi
  fi

  { printf '\033]9;4;%s\007\033]7501;%s\007' "$osc94" "$pairs" >/dev/tty; } 2>/dev/null || true
}

payload=""

jq_str() {
  local expr="$1"
  if [ -z "$payload" ] || ! command -v jq >/dev/null 2>&1; then
    return 0
  fi
  printf '%s' "$payload" | jq -r "(${expr}) | if type == \"string\" then . else \"\" end" 2>/dev/null || true
}

if [ "${1:-}" = "--antigravity" ]; then
  event="${2:-}"
  if [ ! -t 0 ]; then
    payload="$(cat 2>/dev/null || true)"
  fi

  case "$event" in
    SessionStart)
      emit_status "idle" "agy" "" "" "agy"
      ;;
    PreInvocation)
      prompt="$(jq_str '.lastUserInput // ""')"
      emit_status "working" "${prompt:-agy}" "" "" "agy"
      ;;
    PostToolUse)
      tool="$(jq_str '.toolCall.name // ""')"
      err_msg="$(jq_str 'if (.error | type) == "object" then (.error.message // (.error | tojson)) elif (.error | type) == "string" then .error elif .error then (.error | tostring) else "" end')"
      prompt="$(jq_str '.lastUserInput // ""')"
      title="${prompt:-agy}"
      if [ -n "$err_msg" ]; then
        if [ -n "$tool" ]; then
          msg="tool failed: ${tool}"
        else
          msg="tool failed: ${err_msg}"
        fi
      elif [ -n "$tool" ]; then
        msg="after ${tool}"
      else
        msg=""
      fi
      emit_status "working" "$title" "$msg" "" "agy"
      ;;
    PostInvocation)
      prompt="$(jq_str '.lastUserInput // ""')"
      emit_status "working" "${prompt:-agy}" "" "" "agy"
      ;;
    Stop)
      reason="$(jq_str '.terminationReason // ""')"
      err_msg="$(jq_str 'if (.error | type) == "object" then (.error.message // (.error | tojson)) elif (.error | type) == "string" then .error elif .error then (.error | tostring) else "" end')"
      prompt="$(jq_str '.lastUserInput // ""')"
      fully_idle="$(jq_str 'if (.fullyIdle | type) == "boolean" then (.fullyIdle | tostring) else "" end')"
      title="${prompt:-agy}"
      if [ "$reason" = "ERROR" ] || [ -n "$err_msg" ]; then
        emit_status "error" "$title" "${err_msg:-agy error}" "" "agy"
      elif [ "$reason" = "USER_CANCELED" ]; then
        emit_status "idle" "$title" "" "" "agy"
      else
        msg=""
        if [ "$fully_idle" = "false" ]; then
          msg="background tasks active"
        fi
        emit_status "done" "$title" "$msg" "" "agy"
      fi
      ;;
    *)
      ;;
  esac
  printf '{}\n'
  exit 0
fi

if [ "${1:-}" = "--claude" ]; then
  event="${2:-}"
  if [ ! -t 0 ]; then
    payload="$(cat 2>/dev/null || true)"
  fi

  case "$event" in
    UserPromptSubmit)
      prompt="$(jq_str '.prompt // ""')"
      emit_status "working" "${prompt:-claude}" "" "" "claude"
      ;;
    PreToolUse)
      tool="$(jq_str '.tool_name // ""')"
      if [ "$tool" = "AskUserQuestion" ]; then
        emit_status "blocked" "claude" "waiting for answer" "question" "claude"
      else
        detail="$(jq_str '.tool_input.description // .tool_input.command // .tool_input.file_path // .tool_input.pattern // ""')"
        if [ -n "$tool" ] && [ -n "$detail" ]; then
          msg="${tool}: ${detail}"
        else
          msg="${tool:-tool}"
        fi
        emit_status "working" "claude" "$msg" "" "claude"
      fi
      ;;
    PostToolUse)
      tool="$(jq_str '.tool_name // ""')"
      msg=""
      if [ -n "$tool" ]; then
        msg="after ${tool}"
      fi
      emit_status "working" "claude" "$msg" "" "claude"
      ;;
    PermissionRequest)
      tool="$(jq_str '.tool_name // ""')"
      detail="$(jq_str '.message // .tool_input.command // .tool_input.file_path // ""')"
      if [ -n "$tool" ] && [ -n "$detail" ]; then
        msg="${tool}: ${detail}"
      elif [ -n "$tool" ]; then
        msg="$tool"
      else
        msg="${detail:-permission required}"
      fi
      emit_status "blocked" "claude" "$msg" "permission" "claude"
      ;;
    Notification)
      ntype="$(jq_str '.notification_type // ""')"
      ntitle="$(jq_str '.title // ""')"
      nmsg="$(jq_str '.message // ""')"
      title="${ntitle:-claude}"
      case "$ntype" in
        permission_prompt)
          emit_status "blocked" "$title" "${nmsg:-permission required}" "permission" "claude"
          ;;
        elicitation_dialog | question)
          emit_status "blocked" "$title" "${nmsg:-waiting for answer}" "question" "claude"
          ;;
        idle_prompt)
          emit_status "idle" "$title" "$nmsg" "" "claude"
          ;;
        auth_success)
          emit_status "working" "$title" "$nmsg" "" "claude"
          ;;
        *)
          emit_status "blocked" "$title" "${nmsg:-notification}" "question" "claude"
          ;;
      esac
      ;;
    Stop)
      err_msg="$(jq_str '.error // ""')"
      if [ -n "$err_msg" ]; then
        emit_status "error" "claude" "$err_msg" "" "claude"
      else
        emit_status "done" "claude" "" "" "claude"
      fi
      ;;
    SubagentStop)
      emit_status "working" "claude" "subagent done" "" "claude"
      ;;
    *)
      exit 0
      ;;
  esac
  exit 0
fi

if [ "${1:-}" = "--codex" ]; then
  if [ $# -ge 2 ] && [ -n "${2:-}" ]; then
    payload="$2"
  elif [ ! -t 0 ]; then
    payload="$(cat 2>/dev/null || true)"
  fi

  ctype="$(jq_str '.type // .event // ""')"
  cmsg="$(jq_str '."last-assistant-message" // .message // .prompt // ""')"
  ctitle="$(jq_str '.title // ""')"
  title="${ctitle:-codex}"

  case "$ctype" in
    agent-turn-complete | turn-complete | complete | done)
      emit_status "done" "$title" "$cmsg" "" "codex"
      ;;
    approval-requested | permission-requested | permission_prompt | permission)
      emit_status "blocked" "$title" "${cmsg:-approval required}" "permission" "codex"
      ;;
    input-required | question | elicitation)
      emit_status "blocked" "$title" "${cmsg:-waiting for input}" "question" "codex"
      ;;
    error | failed | turn-failed)
      emit_status "error" "$title" "${cmsg:-codex error}" "" "codex"
      ;;
    turn-start | working | in-progress)
      emit_status "working" "$title" "$cmsg" "" "codex"
      ;;
    "")
      emit_status "done" "$title" "$cmsg" "" "codex"
      ;;
    *)
      emit_status "working" "$title" "${cmsg:-$ctype}" "" "codex"
      ;;
  esac
  exit 0
fi

if [ "${1:-}" = "--gemini" ]; then
  event="${2:-}"
  if [ ! -t 0 ]; then
    payload="$(cat 2>/dev/null || true)"
  fi

  case "$event" in
    BeforeAgent)
      prompt="$(jq_str '.prompt // ""')"
      emit_status "working" "${prompt:-gemini}" "" "" "gemini"
      ;;
    BeforeTool)
      tool="$(jq_str '.tool_name // ""')"
      detail="$(jq_str '.tool_input.description // .tool_input.command // .tool_input.file_path // .tool_input.path // .tool_input.pattern // .tool_input.query // ""')"
      if [ -n "$tool" ] && [ -n "$detail" ]; then
        msg="${tool}: ${detail}"
      else
        msg="${tool:-tool}"
      fi
      emit_status "working" "gemini" "$msg" "" "gemini"
      ;;
    AfterTool)
      tool="$(jq_str '.tool_name // ""')"
      msg=""
      if [ -n "$tool" ]; then
        msg="after ${tool}"
      fi
      emit_status "working" "gemini" "$msg" "" "gemini"
      ;;
    Notification)
      ntype="$(jq_str '.notification_type // ""')"
      ntitle="$(jq_str '.title // ""')"
      nmsg="$(jq_str '.message // ""')"
      title="${ntitle:-gemini}"
      ntype_lc="${ntype,,}"
      case "$ntype_lc" in
        *permission* | *approval*)
          emit_status "blocked" "$title" "${nmsg:-permission required}" "permission" "gemini"
          ;;
        *)
          emit_status "blocked" "$title" "${nmsg:-waiting for answer}" "question" "gemini"
          ;;
      esac
      ;;
    AfterAgent)
      err_msg="$(jq_str 'if (.error | type) == "object" then (.error.message // (.error | tojson)) elif (.error | type) == "string" then .error elif .error then (.error | tostring) else "" end')"
      if [ -n "$err_msg" ]; then
        emit_status "error" "gemini" "$err_msg" "" "gemini"
      else
        emit_status "done" "gemini" "" "" "gemini"
      fi
      ;;
    *)
      exit 0
      ;;
  esac
  exit 0
fi

if [ "${1:-}" = "--hermes" ]; then
  if [ $# -lt 2 ]; then
    usage
    exit 1
  fi
  hstate="$2"
  htitle="${3:-hermes}"
  hmsg="${4:-}"
  hkind="${5:-}"
  emit_status "$hstate" "$htitle" "$hmsg" "$hkind" "hermes"
  exit 0
fi

if [ $# -lt 1 ]; then
  usage
  exit 1
fi

emit_status "$1" "${2:-}" "${3:-}" "${4:-}" "${REX_OSC7501_APP:-}"
