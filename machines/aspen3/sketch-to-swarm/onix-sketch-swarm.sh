# onix-sketch-swarm: sketch (and speak) a change on the tablet, get a
# Decision Card to approve in onix-deck.
#
# Usage:
#   onix-sketch-swarm [--region | --file PATH | --latest-rnote | --clipboard]
#                     [--voice | --note TEXT] [--project NAME]
#                     [--dry-run] [--allow-remote]
#   onix-sketch-swarm --stop-voice
#
# Prefers running /etc/onix/workflows/multimodal/sketch-to-cairn.ncl via
# `lattice run --allow-local-effects` when available, with a clean fallback to
# chaining the same three stages directly:
#   sketch-capture  ->  sketch-compile compile --capture -  ->  sketch-compile card
# The default source is --region. --dry-run compiles with the offline
# template instead of the vision model ($ONIX_VISION_URL).
# stdout: the Decision Card JSON ({"card_path": ..., "card": ...}).

notify() {
  notify-send -a "Sketch to Swarm" -u "${2:-normal}" "Sketch to Swarm" "$1" 2>/dev/null || true
}

fail() {
  echo "onix-sketch-swarm: $1" >&2
  notify "$1" critical
  exit 1
}

usage() {
  cat >&2 <<'EOF'
usage: onix-sketch-swarm [--region | --file PATH | --latest-rnote | --clipboard]
                         [--voice | --note TEXT] [--project NAME]
                         [--dry-run] [--allow-remote]
       onix-sketch-swarm --stop-voice
EOF
  exit 2
}

capture_args=()
compile_args=()
source_set=0
lattice_source="region"
voice=0
note_set=0
note=""
project_set=0
project=""
dry_run=0
allow_remote=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --region)
      capture_args+=(--region)
      lattice_source="region"
      source_set=1
      ;;
    --latest-rnote)
      capture_args+=(--latest-rnote)
      lattice_source="latest-rnote"
      source_set=1
      ;;
    --clipboard)
      capture_args+=(--clipboard)
      lattice_source="clipboard"
      source_set=1
      ;;
    --file)
      [ "$#" -ge 2 ] || usage
      capture_args+=(--file "$2")
      lattice_source="file:$2"
      source_set=1
      shift
      ;;
    --voice)
      capture_args+=(--voice)
      voice=1
      ;;
    --note)
      [ "$#" -ge 2 ] || usage
      capture_args+=(--note "$2")
      note="$2"
      note_set=1
      shift
      ;;
    --project)
      [ "$#" -ge 2 ] || usage
      capture_args+=(--project "$2")
      compile_args+=(--project "$2")
      project="$2"
      project_set=1
      shift
      ;;
    --dry-run)
      compile_args+=(--dry-run)
      dry_run=1
      ;;
    --allow-remote)
      compile_args+=(--allow-remote)
      allow_remote=1
      ;;
    --stop-voice) exec sketch-capture --stop-voice ;;
    -h | --help) usage ;;
    *) usage ;;
  esac
  shift
done
[ "$source_set" = 1 ] || capture_args=(--region "${capture_args[@]}")

workflow_file="${ONIX_SKETCH_WORKFLOW:-/etc/onix/workflows/multimodal/sketch-to-cairn.ncl}"
cards_dir="${ONIX_DECK_CARDS:-${XDG_STATE_HOME:-$HOME/.local/state}/onix-deck/cards}"

run_via_lattice() {
  [ "${ONIX_SKETCH_NO_LATTICE:-0}" != "1" ] || return 1
  command -v lattice >/dev/null 2>&1 || return 1
  [ -r "$workflow_file" ] || return 1
  lattice run --help 2>&1 | grep -q -- '--allow-local-effects' || return 1
  lattice import "$workflow_file" >/dev/null 2>&1 || return 1

  local session_id run_out run_status card_path
  local -a lattice_env=()
  session_id="$(date -u +%Y%m%dT%H%M%SZ)-$(od -An -N2 -tx1 /dev/urandom | tr -d ' \n')"
  lattice_env+=(--env "ONIX_SKETCH_SESSION_ID=$session_id")
  lattice_env+=(--env "ONIX_SKETCH_SOURCE=$lattice_source")
  [ "$voice" = 1 ] && lattice_env+=(--env "ONIX_SKETCH_VOICE=1")
  [ "$note_set" = 1 ] && lattice_env+=(--env "ONIX_SKETCH_NOTE=$note")
  [ "$project_set" = 1 ] && lattice_env+=(--env "ONIX_SKETCH_PROJECT=$project")
  [ "$dry_run" = 1 ] && lattice_env+=(--env "ONIX_SKETCH_DRY_RUN=1")
  [ "$allow_remote" = 1 ] && lattice_env+=(--env "ONIX_VISION_ALLOW_REMOTE=1")

  notify "Running sketch-to-cairn workflow…" low
  run_out="$(lattice run --allow-local-effects --output json sketch-to-cairn "${lattice_env[@]}")" ||
    fail "sketch-to-cairn workflow failed; retry with --dry-run to use the offline template."
  run_status="$(printf '%s\n' "$run_out" | tail -n 1 | jq -r '.status // ""' 2>/dev/null || true)"
  [ "$run_status" = "succeeded" ] ||
    fail "sketch-to-cairn workflow ended with status '${run_status:-unknown}'."

  card_path="$cards_dir/sketch-$session_id.json"
  [ -f "$card_path" ] && [ ! -L "$card_path" ] ||
    fail "Workflow completed but Decision Card $card_path was not found."
  card_json="$(jq -cn --arg card_path "$card_path" --slurpfile card "$card_path" \
    '{card_path: $card_path, card: $card[0]}')"
  return 0
}

card_json=""
if ! run_via_lattice; then
  capture_json="$(sketch-capture "${capture_args[@]}")" ||
    fail "Capture failed; nothing was compiled."

  notify "Compiling the sketch into a Cairn change…" low
  compile_json="$(printf '%s\n' "$capture_json" |
    sketch-compile compile --capture - "${compile_args[@]}")" ||
    fail "Compile failed; the sketch is kept in $(printf '%s' "$capture_json" | jq -r .dir). Retry with --dry-run to use the offline template."

  card_json="$(printf '%s\n' "$compile_json" | sketch-compile card --result -)" ||
    fail "Could not write the Decision Card."
fi

title="$(printf '%s' "$card_json" | jq -r .card.title)"
notify "\"$title\" is ready. Approve it in onix-deck."
printf '%s\n' "$card_json"
