# onix-flow: flow-state shield with a Return Brief.
#
# Usage:
#   onix-flow on [--minutes N] [--reason manual|focus]
#   onix-flow off [--deck]
#   onix-flow toggle [--deck] [--minutes N] [--reason manual|focus]
#   onix-flow status [--json]
#
# `on` records the shield in $XDG_STATE_HOME/onix-flow/state.json, turns on
# Noctalia's Do Not Disturb and refreshes the fleet-cockpit widget, which then
# shows a calm shield instead of a red badge unless something is critical.
# With --minutes the shield ends by itself through a transient systemd user
# timer; status treats an elapsed shield as off even without that timer.
#
# `off` clears the shield, restores Do Not Disturb if the shield turned it on,
# and writes a three-bullet Return Brief of the cards queued in onix-deck
# since the shield went up. A local OpenAI-compatible model writes the brief
# when it answers in time; otherwise a deterministic summary is used. --deck
# then opens onix-deck when cards are waiting.
#
# Environment:
#   ONIX_FLOW_LLM_URL      chat completions endpoint
#                          (http://127.0.0.1:8080/v1/chat/completions; empty disables)
#   ONIX_FLOW_LLM_MODEL    model name sent to it (qwen3.8-27b)
#   ONIX_FLOW_LLM_API_KEY  bearer token, when the endpoint needs one
#   ONIX_FLOW_LLM_TIMEOUT  seconds allowed for the model (3)

state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
state_dir="$state_home/onix-flow"
state_file="$state_dir/state.json"
dnd_prior_file="$state_dir/dnd-prior"
brief_file="$state_dir/last-brief.md"
llm_url="${ONIX_FLOW_LLM_URL-http://127.0.0.1:8080/v1/chat/completions}"
llm_model="${ONIX_FLOW_LLM_MODEL:-qwen3.8-27b}"
llm_timeout="${ONIX_FLOW_LLM_TIMEOUT:-3}"
expire_unit="onix-flow-expire"
cockpit_entry="brittonr/fleet-cockpit:cockpit"

usage() {
  cat <<'EOF'
usage: onix-flow on [--minutes N] [--reason manual|focus]
       onix-flow off [--deck]
       onix-flow toggle [--deck] [--minutes N] [--reason manual|focus]
       onix-flow status [--json]
EOF
}

die_usage() {
  echo "onix-flow: $1" >&2
  usage >&2
  exit 2
}

now_rfc3339() {
  date -u +%Y-%m-%dT%H:%M:%SZ
}

read_state() {
  if [ -s "$state_file" ] && jq -e 'type == "object"' "$state_file" >/dev/null 2>&1; then
    cat "$state_file"
  else
    jq -n -c '{schema_version: 1, active: false, since: null, until: null, reason: "manual"}'
  fi
}

# Prints true while the shield is up and its end time (if any) is ahead.
effective_active() {
  jq -r --argjson now "$(date +%s)" '
    .active == true
    and (.until == null or ((.until | fromdateiso8601? // 0) > $now))
  ' <<<"$1"
}

write_state() {
  mkdir -p "$state_dir"
  local temp
  temp="$(mktemp "$state_dir/.state.XXXXXX")"
  printf '%s\n' "$1" >"$temp"
  mv -f "$temp" "$state_file"
}

noctalia_msg() {
  command -v noctalia >/dev/null || return 1
  timeout 1 noctalia msg "$@" 2>/dev/null
}

refresh_cockpit() {
  noctalia_msg plugin "$cockpit_entry" all refresh >/dev/null || true
}

notify() {
  command -v notify-send >/dev/null || return 0
  notify-send -a "Flow" -u "${3:-low}" "$1" "$2" >/dev/null 2>&1 || true
}

stop_timer() {
  command -v systemctl >/dev/null || return 0
  systemctl --user stop "$expire_unit.timer" "$expire_unit.service" >/dev/null 2>&1 || true
  systemctl --user reset-failed "$expire_unit.service" >/dev/null 2>&1 || true
}

start_timer() {
  # $1: minutes until the shield drops by itself.
  local self
  self="$(readlink -f "$0")"
  if ! command -v systemd-run >/dev/null ||
    ! systemd-run --user --quiet --collect --unit="$expire_unit" \
      --on-active="${1}m" --timer-property=AccuracySec=15s \
      --setenv=XDG_STATE_HOME="$state_home" --setenv=PATH="$PATH" \
      "$self" off --expired >/dev/null 2>&1; then
    echo "onix-flow: no auto-off timer; the shield reads as off after its end time" >&2
  fi
}

deck_json() {
  # $1: RFC 3339 lower bound for card creation.
  local output
  if command -v onix-deck >/dev/null &&
    output="$(timeout 6 onix-deck --list --json --since "$1" 2>/dev/null)" &&
    jq -e '.cards | type == "array"' >/dev/null 2>&1 <<<"$output"; then
    printf '%s\n' "$output"
  else
    jq -n -c '{count: 0, total: 0, cards: [], unavailable: true}'
  fi
}

deck_count() {
  command -v onix-deck >/dev/null || {
    echo null
    return
  }
  local count
  count="$(timeout 4 onix-deck --count 2>/dev/null || true)"
  case "$count" in
    '' | *[!0-9]*) echo null ;;
    *) echo "$count" ;;
  esac
}

minutes_between() {
  # $1, $2: RFC 3339 times; prints whole minutes from $1 to $2.
  local start end
  start="$(date -d "$1" +%s 2>/dev/null || echo 0)"
  end="$(date -d "$2" +%s 2>/dev/null || echo 0)"
  if [ "$start" -eq 0 ] || [ "$end" -lt "$start" ]; then
    echo 0
  else
    echo $(((end - start) / 60))
  fi
}

fallback_brief() {
  # $1: deck JSON, $2: shield start, $3: minutes shielded.
  local start_label
  start_label="$(date -d "$2" +%H:%M 2>/dev/null || echo "$2")"
  jq -r --arg start "$start_label" --argjson minutes "$3" '
    def plural($n; $word): "\($n) \($word)\(if $n == 1 then "" else "s" end)";
    .cards as $new
    | (.total // ($new | length)) as $total
    | ($new | length) as $count
    | [
        "- Shielded \($minutes)m since \($start): \(plural($count; "new card")), \($total) pending in the deck.",
        (if $count > 0 then
           ($new[0] | "- Most urgent: [\(.severity)] \(.title) (\(.kind)\(if .project != "" then ", " + .project else "" end)).")
         elif $total > 0 then
           "- Nothing new arrived; \(plural($total; "older card")) still \(if $total == 1 then "waits" else "wait" end)."
         else
           "- Nothing new arrived and nothing is waiting."
         end),
        (if $count > 0 then
           "- By kind: "
           + ($new | group_by(.kind) | map("\(length) \(.[0].kind)") | join(", "))
           + "; by severity: "
           + ($new | group_by(.severity) | map("\(length) \(.[0].severity)") | join(", "))
           + "."
         elif $total > 0 then
           "- Open onix-deck when you are ready to clear them."
         else
           "- Inbox zero: straight back to work."
         end)
      ]
    | .[]
  ' <<<"$1"
}

llm_brief() {
  # $1: deck JSON, $2: shield start, $3: shield end. Prints exactly three
  # bullets or fails.
  [ -n "$llm_url" ] || return 1
  command -v curl >/dev/null || return 1
  local payload response bullets
  payload="$(jq -c --arg model "$llm_model" --arg start "$2" --arg end "$3" '{
    model: $model,
    temperature: 0.2,
    max_tokens: 240,
    stream: false,
    messages: [
      {role: "system", content: "You write a Return Brief for an engineer leaving deep focus. Reply with exactly three markdown bullets that start with \"- \", each under 22 words, most urgent first. No preamble, no closing line."},
      {role: "user", content: ("The flow shield ran from \($start) to \($end). \(.total // 0) cards are pending in total. Cards queued meanwhile:\n"
        + (.cards[:40] | map({title, kind, severity, project, proof_status, summary: (.summary[0] // "")}) | tojson))}
    ]
  }' <<<"$1")" || return 1
  local headers=(-H "Content-Type: application/json")
  if [ -n "${ONIX_FLOW_LLM_API_KEY:-}" ]; then
    headers+=(-H "Authorization: Bearer $ONIX_FLOW_LLM_API_KEY")
  fi
  response="$(curl -sS --fail --max-time "$llm_timeout" "${headers[@]}" \
    --data-binary "$payload" "$llm_url" 2>/dev/null)" || return 1
  # Reasoning models may wrap their thinking in <think> tags; drop it.
  bullets="$(jq -r '.choices[0].message.content // empty' <<<"$response" 2>/dev/null |
    awk '
      /<think>/ { thinking = 1 }
      thinking && /<\/think>/ { thinking = 0; next }
      !thinking && /^[[:space:]]*[-*•][[:space:]]+/ {
        sub(/^[[:space:]]*[-*•][[:space:]]+/, "- ")
        print
      }
    ' | head -n 3)"
  [ "$(grep -c '^- ' <<<"$bullets")" -eq 3 ] || return 1
  printf '%s\n' "$bullets"
}

cmd_on() {
  local minutes="" reason="manual"
  while [ $# -gt 0 ]; do
    case "$1" in
      --minutes)
        [ $# -ge 2 ] || die_usage "--minutes needs a value"
        minutes="$2"
        shift 2
        ;;
      --reason)
        [ $# -ge 2 ] || die_usage "--reason needs a value"
        reason="$2"
        shift 2
        ;;
      *) die_usage "unknown argument for on: $1" ;;
    esac
  done
  case "$minutes" in
    "") ;;
    *[!0-9]* | 0*) die_usage "--minutes takes a whole number from 1 to 1440" ;;
    *) [ "$minutes" -le 1440 ] || die_usage "--minutes takes a whole number from 1 to 1440" ;;
  esac
  case "$reason" in
    manual | focus) ;;
    *) die_usage "--reason takes manual or focus" ;;
  esac

  local state since until="null" was_active
  state="$(read_state)"
  was_active="$(effective_active "$state")"
  if [ "$was_active" = true ]; then
    since="$(jq -r '.since // empty' <<<"$state")"
  fi
  [ -n "${since:-}" ] || since="$(now_rfc3339)"
  if [ -n "$minutes" ]; then
    until="\"$(date -u -d "@$(($(date +%s) + minutes * 60))" +%Y-%m-%dT%H:%M:%SZ)\""
  fi
  write_state "$(jq -n -c --arg since "$since" --argjson until "$until" --arg reason "$reason" \
    '{schema_version: 1, active: true, since: $since, until: $until, reason: $reason}')"

  if [ "$was_active" != true ]; then
    # Remember Do Not Disturb as it was, so `off` only undoes its own change.
    local prior
    prior="$(noctalia_msg notification-dnd-status || true)"
    case "$prior" in
      on | off) printf '%s\n' "$prior" >"$dnd_prior_file" ;;
      *) rm -f "$dnd_prior_file" ;;
    esac
    [ "$prior" != off ] || noctalia_msg notification-dnd-set on >/dev/null || true
  fi

  stop_timer
  [ -z "$minutes" ] || start_timer "$minutes"
  refresh_cockpit
  if [ -n "$minutes" ]; then
    echo "flow shield on since $since until $(jq -r . <<<"$until")"
  else
    echo "flow shield on since $since"
  fi
}

cmd_off() {
  local open_deck=false expired=false
  while [ $# -gt 0 ]; do
    case "$1" in
      --deck) open_deck=true ;;
      --expired) expired=true ;;
      *) die_usage "unknown argument for off: $1" ;;
    esac
    shift
  done

  local state since ended
  state="$(read_state)"
  if [ "$(jq -r '.active' <<<"$state")" != true ]; then
    echo "flow shield is already off"
    return 0
  fi
  if [ "$expired" = true ] && [ "$(effective_active "$state")" = true ]; then
    # A stale timer from an earlier, since-extended shield: leave it up.
    return 0
  fi
  since="$(jq -r '.since // empty' <<<"$state")"
  [ -n "$since" ] || since="$(now_rfc3339)"
  ended="$(now_rfc3339)"
  if [ "$expired" = true ]; then
    ended="$(jq -r '.until // empty' <<<"$state")"
    [ -n "$ended" ] || ended="$(now_rfc3339)"
  fi
  write_state "$(jq -c --arg ended "$ended" '.schema_version = 1 | .active = false | .until = $ended' <<<"$state")"
  [ "$expired" = true ] || stop_timer

  if [ "$(cat "$dnd_prior_file" 2>/dev/null || true)" = off ]; then
    noctalia_msg notification-dnd-set off >/dev/null || true
  fi
  rm -f "$dnd_prior_file"
  refresh_cockpit

  local cards minutes brief source=local
  cards="$(deck_json "$since")"
  minutes="$(minutes_between "$since" "$ended")"
  brief=""
  if [ "$(jq -r '.count // 0' <<<"$cards")" -gt 0 ]; then
    brief="$(llm_brief "$cards" "$since" "$ended" || true)"
    [ -z "$brief" ] || source=model
  fi
  [ -n "$brief" ] || brief="$(fallback_brief "$cards" "$since" "$minutes")"

  mkdir -p "$state_dir"
  {
    printf '# Return Brief %s (%s)\n\n' "$ended" "$source"
    printf '%s\n' "$brief"
  } >"$brief_file"
  echo "flow shield off after ${minutes}m"
  printf '%s\n' "$brief"
  notify "Return Brief" "$brief" normal

  if [ "$open_deck" = true ] && [ "$(jq -r '.total // 0' <<<"$cards")" -gt 0 ]; then
    onix-deck --spawn >/dev/null 2>&1 || true
  fi
}

cmd_status() {
  local json=false
  case "${1:-}" in
    --json) json=true ;;
    "") ;;
    *) die_usage "unknown argument for status: $1" ;;
  esac
  local state active queued
  state="$(read_state)"
  active="$(effective_active "$state")"
  queued="$(deck_count)"
  if [ "$json" = true ]; then
    jq -c --argjson active "$active" --argjson queued "$queued" \
      '{schema_version: 1, active: $active, since, until, reason, queued: $queued}' <<<"$state"
    return
  fi
  local queued_text="deck unavailable"
  [ "$queued" = null ] || queued_text="$queued card(s) queued"
  if [ "$active" = true ]; then
    jq -r --arg queued "$queued_text" \
      '"flow shield on since \(.since)" + (if .until then " until \(.until)" else "" end) + " (\(.reason)); \($queued)"' <<<"$state"
  else
    echo "flow shield off; $queued_text"
  fi
}

cmd_toggle() {
  local deck_args=() on_args=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --deck) deck_args=(--deck) ;;
      --minutes | --reason)
        [ $# -ge 2 ] || die_usage "$1 needs a value"
        on_args+=("$1" "$2")
        shift
        ;;
      *) die_usage "unknown argument for toggle: $1" ;;
    esac
    shift
  done
  if [ "$(effective_active "$(read_state)")" = true ]; then
    cmd_off "${deck_args[@]}"
  else
    cmd_on "${on_args[@]}"
  fi
}

command="${1:-}"
[ $# -eq 0 ] || shift
case "$command" in
  on) cmd_on "$@" ;;
  off) cmd_off "$@" ;;
  toggle) cmd_toggle "$@" ;;
  status) cmd_status "$@" ;;
  -h | --help) usage ;;
  *) die_usage "unknown command '${command}'" ;;
esac
