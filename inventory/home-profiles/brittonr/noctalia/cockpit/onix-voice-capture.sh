# onix-voice-capture: dictate (or type) a note, keep it, and route it.
#
# Usage:
#   onix-voice-capture          first press starts recording, second press stops,
#                               transcribes it with Earwig and opens the router
#   onix-voice-capture --type   skip audio and type the note instead
#   onix-voice-capture --cancel discard a recording in progress
#
# Every capture is appended to $XDG_STATE_HOME/onix-capture/captures.log before
# routing, so nothing is lost when a destination is unreachable. Destinations:
#   clipboard  wl-copy
#   mneme      imports an AsciiDoc note into the local Mneme vault
#   swarm      posts it with swarm-news
#
# Environment:
#   ONIX_CAPTURE_MAX_SECONDS   recording limit (300)
#   ONIX_CAPTURE_MNEME_ROOT    Mneme vault ($HOME/.local/share/mneme)
#   ONIX_CAPTURE_MNEME_SCOPE   Mneme scope for captures (project:inbox)
#   ONIX_CAPTURE_SWARM_GROUP   newsgroup for swarm posts (bots.general)

max_seconds="${ONIX_CAPTURE_MAX_SECONDS:-300}"
mneme_root="${ONIX_CAPTURE_MNEME_ROOT:-$HOME/.local/share/mneme}"
mneme_scope="${ONIX_CAPTURE_MNEME_SCOPE:-project:inbox}"
swarm_group="${ONIX_CAPTURE_SWARM_GROUP:-bots.general}"

runtime_dir="${XDG_RUNTIME_DIR:-/tmp}/onix-voice-capture"
state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/onix-capture"
pid_file="$runtime_dir/recorder.pid"
wav_file="$runtime_dir/capture.wav"
mkdir -p "$runtime_dir" "$state_dir"
chmod 700 "$runtime_dir" "$state_dir"

notify() {
  notify-send -a "Capture" -u "${2:-low}" "Capture" "$1" || true
}

earwig_bin() {
  command -v earwig || true
}

recorder_alive() {
  [ -s "$pid_file" ] && kill -0 "$(cat "$pid_file")" 2>/dev/null
}

start_recording() {
  rm -f "$wav_file"
  # timeout relays SIGINT to pw-record, which then finalizes the WAV header.
  setsid timeout -s INT "$max_seconds" \
    pw-record --rate 16000 --channels 1 --format s16 "$wav_file" >/dev/null 2>&1 &
  echo $! >"$pid_file"
  notify "Recording… press the capture key again to stop."
}

stop_recording() {
  if recorder_alive; then
    kill -INT "$(cat "$pid_file")" 2>/dev/null || true
    for _ in $(seq 50); do
      recorder_alive || break
      sleep 0.1
    done
  fi
  rm -f "$pid_file"
}

prompt_text() {
  # $1: prompt, $2: initial text
  fuzzel --dmenu --prompt-only "$1" --search "${2:-}" --width 100 </dev/null || true
}

save_log() {
  {
    printf '## %s\n\n' "$(date -Iseconds)"
    printf '%s\n\n' "$1"
  } >>"$state_dir/captures.log"
}

to_mneme() {
  if ! command -v mneme >/dev/null || [ ! -d "$mneme_root/working" ]; then
    notify "Mneme vault not found at $mneme_root; kept in captures.log" normal
    return 1
  fi
  local stamp relative key output
  stamp="$(date +%Y%m%dT%H%M%S)"
  relative="inbox/capture-$stamp.adoc"
  mkdir -p "$mneme_root/working/inbox"
  {
    printf '= Capture %s\n\n' "$(date -Iseconds)"
    printf '%s\n' "$1"
  } >"$mneme_root/working/$relative"
  key="onix-capture-$(printf '%s\n%s' "$stamp" "$1" | sha256sum | cut -c1-32)"
  if output="$(mneme document import --scope "$mneme_scope" --actor "$USER" \
    --idempotency-key "$key" --title "Capture $stamp" "$mneme_root" "$relative" 2>&1)"; then
    notify "Saved to Mneme ($mneme_scope)"
  else
    notify "Mneme import failed: $output" critical
    return 1
  fi
}

to_swarm() {
  if ! command -v swarm-news >/dev/null; then
    notify "swarm-news is not installed; kept in captures.log" normal
    return 1
  fi
  local subject output
  subject="$(printf '%s' "$1" | tr '\n' ' ' | cut -c1-72)"
  if output="$(printf '%s\n' "$1" | timeout 15 swarm-news post --group "$swarm_group" \
    --subject "$subject" --session "onix-voice-capture on $(uname -n)" 2>&1)"; then
    notify "Posted to $swarm_group"
  else
    notify "Swarm post failed: $output" critical
    return 1
  fi
}

route() {
  local text="$1" choice
  [ -n "$text" ] || {
    notify "Nothing captured"
    return 0
  }
  save_log "$text"
  while :; do
    choice="$(printf '%s\n' clipboard mneme swarm edit discard |
      fuzzel --dmenu --prompt 'send to › ' --mesg "$text" --lines 5 || true)"
    case "$choice" in
      clipboard)
        printf '%s' "$text" | wl-copy
        notify "Copied to clipboard"
        return 0
        ;;
      mneme)
        to_mneme "$text"
        return 0
        ;;
      swarm)
        to_swarm "$text"
        return 0
        ;;
      edit) text="$(prompt_text 'edit › ' "$text")" ;;
      discard | "") return 0 ;;
      *) return 0 ;;
    esac
    [ -n "$text" ] || return 0
  done
}

case "${1:-}" in
  --type)
    route "$(prompt_text 'capture › ')"
    exit 0
    ;;
  --cancel)
    stop_recording
    rm -f "$wav_file"
    notify "Recording discarded"
    exit 0
    ;;
  "") ;;
  *)
    echo "usage: onix-voice-capture [--type | --cancel]" >&2
    exit 2
    ;;
esac

earwig="$(earwig_bin)"
if [ -z "$earwig" ]; then
  # No local speech model: typed capture is the whole feature here.
  route "$(prompt_text 'capture › ')"
  exit 0
fi

if [ ! -e "$pid_file" ]; then
  start_recording
  exit 0
fi

stop_recording
if [ ! -s "$wav_file" ]; then
  notify "No audio was recorded" normal
  exit 1
fi
notify "Transcribing…"
text="$("$earwig" transcribe "$wav_file" 2>"$runtime_dir/transcribe.log" | sed '/^[[:space:]]*$/d' || true)"
rm -f "$wav_file"
if [ -z "$text" ]; then
  notify "No speech recognized; see $runtime_dir/transcribe.log" normal
  exit 1
fi
route "$text"
