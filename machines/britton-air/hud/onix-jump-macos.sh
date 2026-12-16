# shellcheck shell=bash
# onix-jump-macos: britton-air's twin of aspen3's onix-jump palette.
#
# Usage: onix-jump-macos [--deck] [--list]
#
# Sources, gathered concurrently so a slow host never delays the others:
#   - OmniWM windows                         -> focus the window
#   - local and fleet Rex sessions            -> open a Rex client there
#   - local Herdr sessions, saved machines and
#     the fleet's Kiln Herdr sessions         -> attach to the session
#   - Git repositories under ~/git            -> terminal in the repository
#   - Kiln cockpit and open Kiln decisions    -> open the cockpit
#   - pending Decision Cards                  -> follow the card's jump target
#
# --deck keeps only the Decision Cards, Kiln decisions and the cockpit; the
# HUD opens it as onix-deck-macos when something is pending. --list prints the
# candidate table (label<TAB>kind<TAB>args...) instead of opening a menu.
#
# The menu is choose (choose-gui) when started from the desktop, and fzf when
# stdout is a terminal. ONIX_JUMP_UI=choose|fzf overrides that.
#
# Environment (hud-macos.nix sets the defaults):
#   ONIX_JUMP_KITTY_APP       kitty.app bundle that new terminals open in
#   ONIX_JUMP_GIT_ROOT        repository root ($HOME/git)
#   ONIX_JUMP_REMOTE_TIMEOUT  seconds allowed for each remote query (1)
#   ONIX_FLEET_REX            optional CLI fallback name=rex-target pairs
#   ONIX_FLEET_HERDR          space-separated name=ssh-target pairs that run
#                             Kiln's `kiln` Herdr session
#   KILN_FLEET_SERVER         Kiln API base URL
#   KILN_CONSOLE_URL          Kiln cockpit URL
#
# r[impl onix.britton-air.onix-jump]

kitty_app="${ONIX_JUMP_KITTY_APP:-/Applications/kitty.app}"
git_root="${ONIX_JUMP_GIT_ROOT:-$HOME/git}"
remote_timeout="${ONIX_JUMP_REMOTE_TIMEOUT:-1}"
kiln_url="${KILN_FLEET_SERVER:-http://100.110.43.11:8095}"
console_url="${KILN_CONSOLE_URL:-https://britton-desktop.bison-tailor.ts.net:9443}"
read -r -a fleet_rex <<<"${ONIX_FLEET_REX:-}"
read -r -a fleet_herdr <<<"${ONIX_FLEET_HERDR:-}"

mode=menu
scope=all
for arg in "$@"; do
  case "$arg" in
  --list) mode=list ;;
  --deck) scope=deck ;;
  -h | --help)
    echo "usage: onix-jump-macos [--deck] [--list]"
    exit 0
    ;;
  *)
    echo "usage: onix-jump-macos [--deck] [--list]" >&2
    exit 2
    ;;
  esac
done

scratch="$(mktemp -d "${TMPDIR:-/tmp}/onix-jump-macos.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

# Each source prints rows of: label <TAB> kind <TAB> arg1 [<TAB> arg2].
omniwm_windows() {
  command -v omniwmctl >/dev/null || return 0
  timeout 1 omniwmctl query windows --json 2>/dev/null |
    jq -r '(.result.payload // .result // .).windows[]? | ["window \(.app.name // "?") — \(.title // "")", "window", (.id | tostring)] | @tsv' || true
}

rex_sessions() {
  if command -v rex-niri >/dev/null; then
    local status_json
    if status_json="$(timeout 2 rex-niri status --json --timeout-ms 900 2>/dev/null)" &&
      [ -n "$status_json" ] &&
      printf '%s\n' "$status_json" | jq -e '.hosts | type == "array"' >/dev/null 2>&1; then
      printf '%s\n' "$status_json" | jq -r '
        .hosts[]?
        | (.name // (if .local then "local" else "unknown" end)) as $host
        | (if .local then "local" else $host end) as $arg_host
        | select(.reachable)
        | (["rex \($host): + new session", "rex-new", $arg_host],
           (.sessions[]?
            | (if (.label // "") != "" then .label else .id end) as $label
            | (if (.status // "") != "" then " [\(.status)]" else "" end) as $st
            | (if (.open_in_niri // .open_in_wm // false) then " [open]" else "" end) as $open
            | ["rex \($host): \($label)\($st)\($open)", "rex", $arg_host, .id]))
        | @tsv
      ' || true
      return 0
    fi
  fi
  command -v rex >/dev/null || return 0
  # Derive the fallback from the same registry. Never start a server to list it.
  local entry name target
  if [ "${#fleet_rex[@]}" -eq 0 ]; then
    mapfile -t fleet_rex < <(
      timeout "$remote_timeout" rex --autostart=false hosts list --json 2>/dev/null |
        jq -r '.hosts[]? | (.host // .).label | select(test("^[a-zA-Z0-9][a-zA-Z0-9_.-]*$")) | "\(.)=\(.)"'
    )
  fi
  for entry in local= "${fleet_rex[@]}"; do
    name=${entry%%=*}
    target=${entry#*=}
    (
      args=()
      if [ -n "$target" ]; then args=(-S "$target"); fi
      timeout "$remote_timeout" rex --autostart=false "${args[@]}" --timeout "${remote_timeout}s" ls --json 2>/dev/null |
        jq -r --arg name "$name" '
          (["rex \($name): + new session", "rex-new", $name],
           (.sessions[]? | ["rex \($name): \(.label // .session_id)", "rex", $name, .session_id])) | @tsv' || true
    ) &
  done
  wait
}

herdr_sessions() {
  command -v herdr >/dev/null || return 0
  timeout 1 herdr session list 2>/dev/null |
    awk 'NR > 1 && $2 == "running" { printf "herdr local: %s\therdr-session\t%s\n", $1, $1 }' || true
  # Saved machines: id, label, ssh target, session, enabled.
  timeout 1 herdr machine list 2>/dev/null |
    awk -F '\t' '$5 == "enabled" { printf "herdr %s (%s)\therdr-remote\t%s\t%s\n", $2, $4, $3, $4 }' || true
  local entry name target
  for entry in "${fleet_herdr[@]}"; do
    name=${entry%%=*}
    target=${entry#*=}
    printf 'herdr %s: kiln agents\therdr-remote\t%s\tkiln\n' "$name" "$target"
  done
}

repositories() {
  [ -d "$git_root" ] || return 0
  find "$git_root" -mindepth 2 -maxdepth 3 -name .git -prune -printf '%h\n' 2>/dev/null |
    sort -u |
    while IFS= read -r repo; do
      printf 'repo %s\trepo\t%s\n' "${repo#"$git_root"/}" "$repo"
    done
}

kiln_entries() {
  printf 'kiln cockpit\tkiln\t\n'
  curl -sS --max-time "$remote_timeout" "$kiln_url/v1/decisions" 2>/dev/null |
    jq -r '
      .decisions
      | (if type == "object" then to_entries | map(.value) else . end)
      | .[]?
      | select((.answer // null) == null and (.closed_ms // null) == null)
      | ["kiln decision: \(.question // .text // "open decision")", "kiln", ""]
      | @tsv' 2>/dev/null || true
}

# Pending cards only, as onix-deck-pending-macos (and onix-deck) see them.
decision_cards() {
  local deck=""
  if command -v onix-deck-pending-macos >/dev/null 2>&1; then
    deck=$(onix-deck-pending-macos 2>/dev/null || true)
  elif [ -n "${BASH_SOURCE[0]:-}" ] && [ -r "${BASH_SOURCE[0]%/*}/onix-deck-pending-macos.sh" ]; then
    deck=$(bash "${BASH_SOURCE[0]%/*}/onix-deck-pending-macos.sh" 2>/dev/null || true)
  fi
  jq -r '.cards[]?
    | ["card [\(.severity)] \(.title)\(if .project != "" then " — \(.project)" else "" end)", "card", .path]
    | @tsv' <<<"$deck" 2>/dev/null || true
}

decision_cards >"$scratch/05-cards" &
kiln_entries >"$scratch/40-kiln" &
if [ "$scope" = all ]; then
  omniwm_windows >"$scratch/10-windows" &
  rex_sessions >"$scratch/20-rex" &
  herdr_sessions >"$scratch/30-herdr" &
  repositories >"$scratch/50-repos" &
fi
wait

# Number each row so the menu can return a stable key instead of a label.
cat "$scratch"/[0-9]*-* | awk -F '\t' 'NF >= 2 { print NR "\t" $0 }' >"$scratch/table"

if [ "$mode" = list ]; then
  cut -f2- "$scratch/table"
  exit 0
fi

notify() {
  [ -x /usr/bin/osascript ] || {
    echo "onix-jump-macos: $1" >&2
    return 0
  }
  /usr/bin/osascript - "$1" >/dev/null 2>&1 <<'EOF' || true
on run argv
  display notification (item 1 of argv) with title "onix-jump"
end run
EOF
}

[ -s "$scratch/table" ] || {
  notify "Nothing to jump to"
  exit 0
}

ui="${ONIX_JUMP_UI:-auto}"
if [ "$ui" = auto ]; then
  if [ -t 1 ] || ! command -v choose >/dev/null; then ui=fzf; else ui=choose; fi
fi
prompt="jump"
[ "$scope" = all ] || prompt="deck"

case "$ui" in
choose)
  index="$(cut -f2 "$scratch/table" | choose -i -n 15 -w 60 -p "$prompt" || true)"
  [[ $index =~ ^[0-9]+$ ]] || exit 0
  choice=$((index + 1))
  ;;
fzf)
  choice="$(cut -f1,2 "$scratch/table" |
    fzf --no-multi --delimiter='\t' --with-nth=2 --prompt "$prompt › " --height=60% --reverse | cut -f1 || true)"
  [ -n "$choice" ] || exit 0
  # fzf --filter can return both an OmniWM window and its Rex session.
  [[ $choice =~ ^[0-9]+$ ]] || {
    echo 'onix-jump-macos: select exactly one entry' >&2
    exit 2
  }
  ;;
*)
  echo "onix-jump-macos: ONIX_JUMP_UI must be auto, choose or fzf" >&2
  exit 2
  ;;
esac

row="$(awk -F '\t' -v key="$choice" '$1 == key' "$scratch/table")"
IFS=$'\t' read -r _ _ kind arg1 arg2 <<<"$row"

# New kitty windows start from launchd's environment, so pass absolute paths.
terminal() {
  /usr/bin/open -na "$kitty_app" --args "$@"
}

open_url() {
  /usr/bin/open "$1"
}

# A card's actions.jump_target: a URL, `kiln`, `rex:<target>`,
# `herdr:<ssh target>[#session]`, or a directory. Without one, a card opens on
# its worktree, else its diff, else the card itself.
open_card() {
  local card=$1 target worktree diff
  target=$(jq -r '.actions.jump_target // empty' "$card")
  worktree=$(jq -r '.worktree_path // empty' "$card")
  diff=$(jq -r '.diff_path // empty' "$card")
  case "$target" in
  http://* | https://*) open_url "$target" ;;
  kiln) open_url "$console_url" ;;
  rex:*) terminal "$(command -v rex)" -S "${target#rex:}" ;;
  herdr:*#*)
    target=${target#herdr:}
    terminal "$(command -v herdr)" --remote "${target%%#*}" --session "${target#*#}"
    ;;
  herdr:*) terminal "$(command -v herdr)" --remote "${target#herdr:}" ;;
  *)
    if [ -n "$target" ] && [ -d "$target" ]; then
      terminal --directory "$target"
    elif [ -n "$worktree" ] && [ -d "$worktree" ]; then
      terminal --directory "$worktree"
    elif [ -n "$diff" ] && [ -f "$diff" ]; then
      terminal /usr/bin/less -R -- "$diff"
    else
      # shellcheck disable=SC2016 # $1 and $2 expand in the terminal's sh
      terminal /bin/sh -c '"$1" -C . -- "$2" | /usr/bin/less -R' sh "$(command -v jq)" "$card"
    fi
    ;;
  esac
}

case "$kind" in
window) omniwmctl window focus "$arg1" ;;
rex | rex-new)
  if command -v rex-niri >/dev/null; then
    if [ "$kind" = rex-new ]; then
      rex-niri open --new "$arg1"
    else
      rex-niri open --existing-only "$arg1" "$arg2"
    fi
  elif [ "$kind" = rex-new ]; then
    terminal "$(command -v rex-attach)" --host "$arg1" --new
  else
    terminal "$(command -v rex-attach)" --host "$arg1" --session "$arg2"
  fi
  ;;
herdr-session) terminal "$(command -v herdr)" session attach "$arg1" ;;
herdr-remote) terminal "$(command -v herdr)" --remote "$arg1" --session "$arg2" ;;
repo) terminal --directory "$arg1" ;;
kiln) open_url "$console_url" ;;
card) open_card "$arg1" ;;
*)
  echo "onix-jump-macos: unknown entry kind '$kind'" >&2
  exit 1
  ;;
esac
