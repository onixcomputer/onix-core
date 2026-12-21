#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
HOOK="${SCRIPT_DIR}/rex-osc7501-hook.sh"

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/test-rex-osc7501-hook.XXXXXX")"
trap 'rm -rf "$TMP_ROOT"' EXIT

PASS=0
FAIL=0

assert_eq() {
  local name="$1"
  local expected="$2"
  local actual="$3"
  if [ "$expected" = "$actual" ]; then
    PASS=$((PASS + 1))
  else
    printf 'FAIL [%s]: expected %q, got %q\n' "$name" "$expected" "$actual" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_contains() {
  local name="$1"
  local needle="$2"
  local haystack="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    PASS=$((PASS + 1))
  else
    printf 'FAIL [%s]: expected to contain %q in %q\n' "$name" "$needle" "$haystack" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_not_contains() {
  local name="$1"
  local needle="$2"
  local haystack="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    PASS=$((PASS + 1))
  else
    printf 'FAIL [%s]: expected NOT to contain %q in %q\n' "$name" "$needle" "$haystack" >&2
    FAIL=$((FAIL + 1))
  fi
}

# Runs rex-osc7501-hook.sh inside a real PTY via util-linux `script`, separating
# stdout JSON from raw /dev/tty OSC output.
# Sets global LAST_STDOUT and LAST_TTY.
LAST_STDOUT=""
LAST_TTY=""
run_hook_pty() {
  local env_file="$1"
  local event="$2"
  local payload="$3"
  local in_file="${TMP_ROOT}/stdin.json"
  local out_file="${TMP_ROOT}/stdout.txt"
  local tty_file="${TMP_ROOT}/tty.raw"
  local runner="${TMP_ROOT}/run_one.sh"

  printf '%s' "$payload" >"$in_file"
  rm -f "$out_file" "$tty_file"

  cat >"$runner" <<EOF
#!/usr/bin/env bash
set -euo pipefail
source "${env_file}"
bash "${HOOK}" --antigravity "${event}" <"${in_file}" >"${out_file}"
EOF
  chmod +x "$runner"

  script -qec "$runner" "$tty_file" >/dev/null 2>&1
  LAST_STDOUT="$(cat "$out_file" 2>/dev/null || true)"
  LAST_TTY="$(cat "$tty_file" 2>/dev/null || true)"
}

b64() {
  printf '%s' "$1" | base64 | tr -d '\r\n'
}

APP_DIR="${TMP_ROOT}/antigravity-cli"
RUNTIME_DIR="${TMP_ROOT}/runtime"
mkdir -p "${APP_DIR}/cache" "${APP_DIR}/brain" "${RUNTIME_DIR}"
chmod 0700 "${RUNTIME_DIR}"

ROOT_ID="11111111-1111-4111-8111-111111111111"
NEW_ROOT_ID="22222222-2222-4222-8222-222222222222"
SUB_META_ID="aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
SUB_ENV_ID="bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
SUB_REG_ID="cccccccc-cccc-4ccc-8ccc-cccccccccccc"
SUB_LAST_ID="dddddddd-dddd-4ddd-8ddd-dddddddddddd"
SUB_TRANSCRIPT_ID="eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"
WORK_CWD="/tmp/fake-workspace-repo"

cat >"${APP_DIR}/cache/conversation_metadata.json" <<EOF
{
  "conversations": {
    "${ROOT_ID}": {
      "is_internal": false,
      "summary": { "ID": "${ROOT_ID}", "Internal": false }
    },
    "${SUB_META_ID}": {
      "is_internal": true,
      "summary": { "ID": "${SUB_META_ID}", "Internal": true }
    }
  }
}
EOF

cat >"${APP_DIR}/cache/last_conversations.json" <<EOF
{
  "${WORK_CWD}": "${ROOT_ID}"
}
EOF

mkdir -p "${APP_DIR}/brain/${ROOT_ID}/.system_generated/subagents"
mkdir -p "${APP_DIR}/brain/${ROOT_ID}/.system_generated/logs"
printf '{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","content":"hi"}\n' \
  >"${APP_DIR}/brain/${ROOT_ID}/.system_generated/logs/transcript.jsonl"
printf '{"conversationId":"%s","state":"SUBAGENT_STATE_ALIVE"}\n' "${SUB_REG_ID}" \
  >"${APP_DIR}/brain/${ROOT_ID}/.system_generated/subagents/${SUB_REG_ID}.json"
printf '{"conversationId":"%s","state":"SUBAGENT_STATE_ALIVE"}\n' "${SUB_LAST_ID}" \
  >"${APP_DIR}/brain/${ROOT_ID}/.system_generated/subagents/${SUB_LAST_ID}.json"

mkdir -p "${APP_DIR}/brain/${SUB_TRANSCRIPT_ID}/.system_generated/logs"
cat >"${APP_DIR}/brain/${SUB_TRANSCRIPT_ID}/.system_generated/logs/transcript.jsonl" <<'EOF'
{"step_index":0,"source":"SYSTEM_SDK","type":"SYSTEM_MESSAGE","status":"DONE","content":"brief"}
{"step_index":1,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","content":"[Message] timestamp=2026-12-21T00:00:00Z sender=11111111-1111-4111-8111-111111111111"}
EOF

mkdir -p "${APP_DIR}/brain/${NEW_ROOT_ID}/.system_generated/logs"
printf '{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","content":"new chat"}\n' \
  >"${APP_DIR}/brain/${NEW_ROOT_ID}/.system_generated/logs/transcript.jsonl"

BASE_ENV="${TMP_ROOT}/base.env"
cat >"$BASE_ENV" <<EOF
export REX_SESSION="session:test"
export REX_BLOCK="block:test"
export OSC7577_TOKEN="test-secret-token"
export REX_OSC7577_OWNER_PID="424242"
export ANTIGRAVITY_APP_DATA_DIR="${APP_DIR}"
export XDG_RUNTIME_DIR="${RUNTIME_DIR}"
unset ANTIGRAVITY_CONVERSATION_ID
EOF

# 1. Stop with fullyIdle: false -> working (NOT done)
run_hook_pty "$BASE_ENV" "Stop" \
  "{\"conversationId\":\"${ROOT_ID}\",\"cwd\":\"${WORK_CWD}\",\"lastUserInput\":\"run tests\",\"terminationReason\":\"NO_TOOL_CALL\",\"fullyIdle\":false}"
assert_eq "stop_not_idle_stdout" "{}" "$LAST_STDOUT"
assert_contains "stop_not_idle_working_osc7501" "]7501;state=working:app=agy:" "$LAST_TTY"
assert_contains "stop_not_idle_msg" ":msg=$(b64 "background tasks active")" "$LAST_TTY"
assert_contains "stop_not_idle_osc94_3" "]9;4;3" "$LAST_TTY"
assert_not_contains "stop_not_idle_no_done" "state=done" "$LAST_TTY"
assert_contains "stop_not_idle_osc7577" "]7577;pid=424242:" "$LAST_TTY"

# 2. Stop with fullyIdle: true -> done
run_hook_pty "$BASE_ENV" "Stop" \
  "{\"conversationId\":\"${ROOT_ID}\",\"cwd\":\"${WORK_CWD}\",\"lastUserInput\":\"run tests\",\"terminationReason\":\"NO_TOOL_CALL\",\"fullyIdle\":true}"
assert_eq "stop_idle_stdout" "{}" "$LAST_STDOUT"
assert_contains "stop_idle_done_osc7501" "]7501;state=done:app=agy:" "$LAST_TTY"
assert_contains "stop_idle_osc94_0" "]9;4;0" "$LAST_TTY"

# 3. Stop with ERROR + fullyIdle: false -> error
run_hook_pty "$BASE_ENV" "Stop" \
  "{\"conversationId\":\"${ROOT_ID}\",\"cwd\":\"${WORK_CWD}\",\"lastUserInput\":\"run tests\",\"terminationReason\":\"ERROR\",\"error\":\"boom\",\"fullyIdle\":false}"
assert_eq "stop_error_stdout" "{}" "$LAST_STDOUT"
assert_contains "stop_error_osc7501" "]7501;state=error:app=agy:" "$LAST_TTY"

# 4. Stop with USER_CANCELED -> idle
run_hook_pty "$BASE_ENV" "Stop" \
  "{\"conversationId\":\"${ROOT_ID}\",\"cwd\":\"${WORK_CWD}\",\"lastUserInput\":\"run tests\",\"terminationReason\":\"USER_CANCELED\",\"fullyIdle\":false}"
assert_eq "stop_canceled_stdout" "{}" "$LAST_STDOUT"
assert_contains "stop_canceled_osc7501" "]7501;state=idle:app=agy:" "$LAST_TTY"

# 5. PreToolUse ask_question -> blocked (kind=question) + {"decision":"allow"}
run_hook_pty "$BASE_ENV" "PreToolUse" \
  "{\"conversationId\":\"${ROOT_ID}\",\"cwd\":\"${WORK_CWD}\",\"lastUserInput\":\"ship it\",\"toolCall\":{\"name\":\"ask_question\",\"args\":{}}}"
assert_eq "pretool_ask_stdout" '{"decision":"allow"}' "$LAST_STDOUT"
assert_contains "pretool_ask_blocked" "]7501;state=blocked:kind=question:app=agy:" "$LAST_TTY"
assert_contains "pretool_ask_msg" ":msg=$(b64 "waiting for answer")" "$LAST_TTY"
assert_contains "pretool_ask_osc94_4" "]9;4;4" "$LAST_TTY"

# 6. PreToolUse non-ask_question -> no OSC 7501 + {"decision":"allow"}
run_hook_pty "$BASE_ENV" "PreToolUse" \
  "{\"conversationId\":\"${ROOT_ID}\",\"cwd\":\"${WORK_CWD}\",\"lastUserInput\":\"ship it\",\"toolCall\":{\"name\":\"run_command\",\"args\":{}}}"
assert_eq "pretool_other_stdout" '{"decision":"allow"}' "$LAST_STDOUT"
assert_not_contains "pretool_other_no_osc" "]7501;" "$LAST_TTY"

# 7. PreToolUse outside Rex -> no OSC 7501 + {"decision":"allow"}
NOREX_ENV="${TMP_ROOT}/norex.env"
cat >"$NOREX_ENV" <<EOF
unset REX_SESSION REX_BLOCK ANTIGRAVITY_CONVERSATION_ID
export ANTIGRAVITY_APP_DATA_DIR="${APP_DIR}"
export XDG_RUNTIME_DIR="${RUNTIME_DIR}"
EOF
run_hook_pty "$NOREX_ENV" "PreToolUse" \
  "{\"conversationId\":\"${ROOT_ID}\",\"toolCall\":{\"name\":\"ask_question\"}}"
assert_eq "pretool_norex_stdout" '{"decision":"allow"}' "$LAST_STDOUT"
assert_not_contains "pretool_norex_no_osc" "]7501;" "$LAST_TTY"

# 8. Subagent via conversation_metadata.json (is_internal: true) -> zero OSC 7501/7577
run_hook_pty "$BASE_ENV" "Stop" \
  "{\"conversationId\":\"${SUB_META_ID}\",\"cwd\":\"${WORK_CWD}\",\"terminationReason\":\"NO_TOOL_CALL\",\"fullyIdle\":true}"
assert_eq "sub_meta_stop_stdout" "{}" "$LAST_STDOUT"
assert_not_contains "sub_meta_stop_no_7501" "]7501;" "$LAST_TTY"
assert_not_contains "sub_meta_stop_no_7577" "]7577;" "$LAST_TTY"

run_hook_pty "$BASE_ENV" "PreToolUse" \
  "{\"conversationId\":\"${SUB_META_ID}\",\"cwd\":\"${WORK_CWD}\",\"toolCall\":{\"name\":\"ask_question\"}}"
assert_eq "sub_meta_pretool_stdout" '{"decision":"allow"}' "$LAST_STDOUT"
assert_not_contains "sub_meta_pretool_no_7501" "]7501;" "$LAST_TTY"

# 9. Subagent via ANTIGRAVITY_CONVERSATION_ID mismatch -> zero OSC 7501/7577
ENV_MISMATCH="${TMP_ROOT}/mismatch.env"
cat "$BASE_ENV" >"$ENV_MISMATCH"
printf 'export ANTIGRAVITY_CONVERSATION_ID="%s"\n' "${ROOT_ID}" >>"$ENV_MISMATCH"
run_hook_pty "$ENV_MISMATCH" "Stop" \
  "{\"conversationId\":\"${SUB_ENV_ID}\",\"cwd\":\"${WORK_CWD}\",\"terminationReason\":\"NO_TOOL_CALL\",\"fullyIdle\":true}"
assert_eq "sub_env_stop_stdout" "{}" "$LAST_STDOUT"
assert_not_contains "sub_env_stop_no_7501" "]7501;" "$LAST_TTY"
assert_not_contains "sub_env_stop_no_7577" "]7577;" "$LAST_TTY"

# 10a. Fresh subagent at SessionStart caught via tracked root's subagents/<id>.json
run_hook_pty "$BASE_ENV" "SessionStart" \
  "{\"conversationId\":\"${SUB_REG_ID}\",\"cwd\":\"/tmp/other-cwd\"}"
assert_eq "sub_reg_start_stdout" "{}" "$LAST_STDOUT"
assert_not_contains "sub_reg_start_no_7501" "]7501;" "$LAST_TTY"
assert_not_contains "sub_reg_start_no_7577" "]7577;" "$LAST_TTY"

# 10b. Fresh subagent at SessionStart caught via last_conversations.json[cwd] even without tracked file
rm -f "${RUNTIME_DIR}/rex-agy-root-424242.id"
run_hook_pty "$BASE_ENV" "SessionStart" \
  "{\"conversationId\":\"${SUB_LAST_ID}\",\"cwd\":\"${WORK_CWD}\"}"
assert_eq "sub_last_start_stdout" "{}" "$LAST_STDOUT"
assert_not_contains "sub_last_start_no_7501" "]7501;" "$LAST_TTY"
assert_not_contains "sub_last_start_no_7577" "]7577;" "$LAST_TTY"

# 11. Fresh subagent caught via transcript.jsonl starting with SYSTEM_SDK/SYSTEM_MESSAGE
run_hook_pty "$BASE_ENV" "Stop" \
  "{\"conversationId\":\"${SUB_TRANSCRIPT_ID}\",\"cwd\":\"/tmp/unrelated\",\"terminationReason\":\"NO_TOOL_CALL\",\"fullyIdle\":true}"
assert_eq "sub_transcript_stop_stdout" "{}" "$LAST_STDOUT"
assert_not_contains "sub_transcript_stop_no_7501" "]7501;" "$LAST_TTY"
assert_not_contains "sub_transcript_stop_no_7577" "]7577;" "$LAST_TTY"

# 12. /new top-level conversation in the same agy pane is NOT filtered and updates root tracker
run_hook_pty "$BASE_ENV" "PreInvocation" \
  "{\"conversationId\":\"${NEW_ROOT_ID}\",\"cwd\":\"${WORK_CWD}\",\"lastUserInput\":\"new top-level task\"}"
assert_eq "new_root_stdout" "{}" "$LAST_STDOUT"
assert_contains "new_root_working" "]7501;state=working:app=agy:" "$LAST_TTY"
assert_contains "new_root_7577" "]7577;pid=424242:" "$LAST_TTY"
assert_eq "new_root_tracker_updated" "${NEW_ROOT_ID}" "$(tr -d '\r\n' <"${RUNTIME_DIR}/rex-agy-root-424242.id")"

if [ "$FAIL" -ne 0 ]; then
  printf 'FAILED: %d passed, %d failed\n' "$PASS" "$FAIL" >&2
  exit 1
fi
printf 'PASS: %d assertions passed, 0 failed\n' "$PASS"
