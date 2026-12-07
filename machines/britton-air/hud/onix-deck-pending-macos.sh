# shellcheck shell=bash
# onix-deck-pending-macos: britton-air's pending Decision Cards, as onix-deck
# counts them. fleet-cockpit-macos, onix-flow-macos and onix-jump-macos all
# read cards through it, so the bar, the Return Brief and the palette agree.
#
# Usage: onix-deck-pending-macos
#
# Reads $XDG_STATE_HOME/onix-deck/cards/*.json in byte order and applies
# onix-deck.py's normalize_card and gather rules for its local source:
#   - a card is an object with schema_version 1, a non-empty string id and
#     title, a known kind, severity (default info) and proof_status (default
#     none), a string or string-list summary, an object of actions whose
#     approve_cmd is an argv list and jump_target a string, and an RFC 3339
#     created_at; any other file is counted as invalid and skipped;
#   - the first card with a given id wins;
#   - an id archived by onix-deck (archive/<safe>-<sha256[:12]>.json) or with
#     an unexpired entry in snoozed.json is not pending.
#
# Prints one JSON object:
#   {total, critical, snoozed, invalid, cards}
# where cards are the normalized pending cards plus `path` (the card file) and
# `created_epoch`, in onix-deck's order (severity, newest first, id).
#
# r[impl onix.britton-air.twin-hud]

export LC_ALL=C
deck_dir="${XDG_STATE_HOME:-$HOME/.local/state}/onix-deck"
cards_dir="$deck_dir/cards"
archive_dir="$deck_dir/archive"
snooze_file="$deck_dir/snoozed.json"

case "${1:-}" in
"") ;;
-h | --help)
  echo "usage: onix-deck-pending-macos"
  exit 0
  ;;
*)
  echo "usage: onix-deck-pending-macos" >&2
  exit 2
  ;;
esac

# RFC 3339 (fractional seconds and a Z or ±HH:MM offset optional; no offset
# means UTC, as in onix-deck.py's parse_time) to epoch seconds, else null.
# shellcheck disable=SC2016
epoch_def='
  def epoch:
    if type != "string" then null
    else (capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2})[Tt ](?<t>[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>[Zz]|[+-][0-9]{2}:?[0-9]{2})?$") // null)
      | if . == null then null
        else (try ((.d + "T" + .t + "Z") | fromdateiso8601) catch null) as $local
          | if $local == null then null
            elif .z == null or .z == "Z" or .z == "z" then $local
            else (.z | sub(":"; "")) as $z
              | ($z[0:1] | if . == "-" then -1 else 1 end) as $sign
              | $local - $sign * (($z[1:3] | tonumber) * 3600 + ($z[3:5] | tonumber) * 60)
            end
        end
    end;'

# shellcheck disable=SC2016
normalize='
  def string_list: type == "array" and all(.[]; type == "string");
  def nonblank_str: type == "string" and test("\\S");
  # Python `x or default`: every falsy value takes the default.
  def or_default($d): if . == null or . == false or . == 0 or . == "" or . == [] or . == {} then $d else . end;
  # json.load rejects a file holding more than one document.
  select(length == 1) | .[0]
  | select(type == "object" and .schema_version == 1)
  | select((.id | type) == "string" and (.id | test("^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")))
  # Mirror onix-deck.py (B1): local files may never claim kind "kiln-decision".
  | select(.kind | IN("speculative-fix", "swarm-gate", "sketch-cairn", "health-alert", "taste-rule"))
  | select(.title | nonblank_str)
  | select((.summary | type) == "array" and (.summary | length) > 0 and (.summary | string_list))
  | select(.severity | IN("critical", "warn", "info"))
  | select(.project | nonblank_str)
  | select(.proof_status | IN("verified", "pending", "failed", "none"))
  | (.diff_path // "") as $diff_path
  | select($diff_path | type == "string")
  | (.diff_sha256 // "") as $diff_sha256
  | select($diff_sha256 | type == "string")
  | select($diff_sha256 == "" or (($diff_sha256 | test("^[0-9a-f]{64}$")) and ($diff_path | nonblank_str)))
  | (.worktree_path // "") as $worktree_path
  | select($worktree_path | type == "string")
  | (.actions | or_default({})) as $actions
  | select($actions | type == "object")
  | ($actions.approve_cmd | or_default([])) as $approve
  | select(($approve | string_list) and (($approve | length) == 0 or ($approve[0] | nonblank_str)))
  | ($actions.jump_target | or_default("")) as $jump
  | select($jump | type == "string")
  | (.created_at | epoch) as $created
  | select($created != null)
  | {
      schema_version: 1,
      id,
      kind,
      title,
      summary: .summary,
      severity,
      project,
      created_at,
      created_epoch: $created,
      proof_status,
      diff_path: $diff_path,
      diff_sha256: $diff_sha256,
      worktree_path: $worktree_path,
      actions: {approve_cmd: $approve, jump_target: $jump},
      source: "local",
      path: $path
    }'

scratch="$(mktemp -d "${TMPDIR:-/tmp}/onix-deck-pending.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
: >"$scratch/valid"
invalid=0

for file in "$cards_dir"/*.json; do
  [ -f "$file" ] || continue
  card=$(jq -s -c --arg path "$file" "$epoch_def $normalize" "$file" 2>/dev/null || true)
  if [ -z "$card" ]; then
    invalid=$((invalid + 1))
    continue
  fi
  # onix-deck's archive_file(): the id with runs outside [A-Za-z0-9._-]
  # replaced by `_`, cut to 80 characters, then the first 12 hex digits of
  # the id's SHA-256.
  safe=$(jq -r '.id | gsub("[^A-Za-z0-9._-]+"; "_") | .[0:80]' <<<"$card")
  digest=$(jq -j '.id' <<<"$card" | sha256sum | cut -c1-12)
  if [ -e "$archive_dir/$safe-$digest.json" ]; then
    continue
  fi
  printf '%s\n' "$card" >>"$scratch/valid"
done

snoozes='{}'
if [ -s "$snooze_file" ] && jq -e 'type == "object"' "$snooze_file" >/dev/null 2>&1; then
  snoozes=$(cat "$snooze_file")
fi

jq -s -c --argjson invalid "$invalid" --argjson snoozes "$snoozes" "$epoch_def"'
  ($snoozes | with_entries(select((.value | epoch) as $until | $until != null and $until > now))) as $active
  | reduce .[] as $card ({seen: {}, cards: [], snoozed: 0};
      if .seen[$card.id] then .
      elif ($active | has($card.id)) then .seen[$card.id] = true | .snoozed += 1
      else .seen[$card.id] = true | .cards += [$card] end)
  | (.cards | sort_by(({critical: 0, warn: 1, info: 2}[.severity]), -.created_epoch, .id)) as $cards
  | {
      total: ($cards | length),
      critical: ($cards | map(select(.severity == "critical")) | length),
      snoozed,
      invalid: $invalid,
      cards: $cards
    }' "$scratch/valid"
