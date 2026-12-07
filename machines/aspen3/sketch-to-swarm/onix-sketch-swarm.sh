# onix-sketch-swarm: sketch (and speak) a change on the tablet, get a
# Decision Card to approve in onix-deck.
#
# Usage:
#   onix-sketch-swarm [--region | --file PATH | --latest-rnote | --clipboard]
#                     [--voice | --note TEXT] [--project NAME] [--dry-run]
#   onix-sketch-swarm --stop-voice
#
# Runs the same three stages as /etc/onix/workflows/multimodal/sketch-to-cairn.ncl,
# each feeding its JSON to the next:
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
                         [--voice | --note TEXT] [--project NAME] [--dry-run]
       onix-sketch-swarm --stop-voice
EOF
  exit 2
}

capture_args=()
compile_args=()
source_set=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --region | --latest-rnote | --clipboard)
      capture_args+=("$1")
      source_set=1
      ;;
    --file)
      [ "$#" -ge 2 ] || usage
      capture_args+=(--file "$2")
      source_set=1
      shift
      ;;
    --voice) capture_args+=(--voice) ;;
    --note)
      [ "$#" -ge 2 ] || usage
      capture_args+=(--note "$2")
      shift
      ;;
    --project)
      [ "$#" -ge 2 ] || usage
      compile_args+=(--project "$2")
      shift
      ;;
    --dry-run) compile_args+=(--dry-run) ;;
    --stop-voice) exec sketch-capture --stop-voice ;;
    -h | --help) usage ;;
    *) usage ;;
  esac
  shift
done
[ "$source_set" = 1 ] || capture_args=(--region "${capture_args[@]}")

capture_json="$(sketch-capture "${capture_args[@]}")" ||
  fail "Capture failed; nothing was compiled."

notify "Compiling the sketch into a Cairn change…" low
compile_json="$(printf '%s\n' "$capture_json" |
  sketch-compile compile --capture - "${compile_args[@]}")" ||
  fail "Compile failed; the sketch is kept in $(printf '%s' "$capture_json" | jq -r .dir). Retry with --dry-run to use the offline template."

card_json="$(printf '%s\n' "$compile_json" | sketch-compile card --result -)" ||
  fail "Could not write the Decision Card."

title="$(printf '%s' "$card_json" | jq -r .card.title)"
notify "\"$title\" is ready. Approve it in onix-deck."
printf '%s\n' "$card_json"
