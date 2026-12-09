# onix-jump: one fuzzy palette over everything worth switching to.
#
# Usage: onix-jump [--list]
#
# Sources, gathered concurrently so a slow host never delays the others:
#   - open Niri windows                       -> focus the window
#   - local Rex sessions and Rex hosts         -> open a Rex client there
#   - local Herdr sessions and Herdr machines  -> attach to the session/machine
#   - Git repositories under ~/git             -> terminal in the repository
#   - Kiln cockpit and open Kiln decisions     -> open the cockpit
#
# --list prints the candidate table (label<TAB>kind<TAB>args...) instead of
# opening fuzzel, which is what the menu is built from.
#
# Environment:
#   ONIX_JUMP_TERMINAL        terminal command (kitty or rio; defaults to kitty)
#   ONIX_JUMP_GIT_ROOT        repository root ($HOME/git)
#   ONIX_JUMP_REMOTE_TIMEOUT  seconds allowed for each remote host query (1)
#   KILN_FLEET_SERVER         Kiln base URL used when kiln-cockpit-gui is absent

terminal="${ONIX_JUMP_TERMINAL:-kitty}"
git_root="${ONIX_JUMP_GIT_ROOT:-$HOME/git}"
remote_timeout="${ONIX_JUMP_REMOTE_TIMEOUT:-1}"

mode=menu
case "${1:-}" in
  --list) mode=list ;;
  "") ;;
  *)
    echo "usage: onix-jump [--list]" >&2
    exit 2
    ;;
esac

scratch="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/onix-jump.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

# Each source prints rows of: label <TAB> kind <TAB> arg1 [<TAB> arg2].
niri_windows() {
  command -v niri >/dev/null || return 0
  timeout 1 niri msg -j windows 2>/dev/null |
    jq -r '.[] | ["window \(.app_id // "?") — \(.title // "")", "window", (.id | tostring)] | @tsv'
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
        | .sessions[]?
        | (if (.label // "") != "" then .label else (.id // "") end) as $label
        | (if (.status // "") != "" then " [\(.status)]" else "" end) as $st
        | (if (.open_in_niri // false) then " [open]" else "" end) as $open
        | ["rex \($host): \($label)\($st)\($open)", "rex", $arg_host, (.id // "")]
        | @tsv
      ' || true
      return 0
    fi
  fi
  command -v rex >/dev/null || return 0
  # Never autostart a server just to list it.
  timeout "$remote_timeout" rex --autostart=false --timeout "${remote_timeout}s" ls --json 2>/dev/null |
    jq -r '.sessions[]? | ["rex local: \(.label // .session_id)", "rex", "local", (.session_id // "")] | @tsv' || true
  timeout "$remote_timeout" rex --autostart=false hosts list --json 2>/dev/null |
    jq -r '.hosts[]?.label // empty' >"$scratch/rex-hosts" || true
  local host
  while IFS= read -r host; do
    [ -n "$host" ] || continue
    (
      timeout "$remote_timeout" rex --autostart=false -S "$host" --timeout "${remote_timeout}s" ls --json 2>/dev/null |
        jq -r --arg host "$host" '.sessions[]? | ["rex \($host): \(.label // .session_id)", "rex", $host, (.session_id // "")] | @tsv' || true
    ) &
  done <"$scratch/rex-hosts"
  wait
}

herdr_sessions() {
  command -v herdr >/dev/null || return 0
  timeout 1 herdr session list 2>/dev/null |
    awk 'NR > 1 && $2 == "running" { printf "herdr local: %s\therdr-session\t%s\n", $1, $1 }' || true
  # Saved machines: id, label, ssh target, session, enabled.
  timeout 1 herdr machine list 2>/dev/null |
    awk -F '\t' '$5 == "enabled" { print $2 "\t" $3 "\t" $4 }' >"$scratch/herdr-machines" || true
  local label target session
  while IFS=$'\t' read -r label target session; do
    [ -n "$label" ] || continue
    (
      workspaces="$(timeout "$remote_timeout" herdr --machine "$label" workspace list 2>/dev/null |
        jq -r '.result.workspaces[]? | .label // .workspace_id' || true)"
      if [ -z "$workspaces" ]; then
        printf 'herdr %s (%s)\therdr-remote\t%s\t%s\n' "$label" "$session" "$target" "$session"
      else
        while IFS= read -r workspace; do
          printf 'herdr %s: %s\therdr-remote\t%s\t%s\n' "$label" "$workspace" "$target" "$session"
        done <<<"$workspaces"
      fi
    ) &
  done <"$scratch/herdr-machines"
  wait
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
  command -v kiln-cockpit-gui >/dev/null || [ -n "${KILN_FLEET_SERVER:-}" ] || return 0
  printf 'kiln cockpit\tkiln\t\n'
  command -v kiln-fleet >/dev/null || return 0
  timeout "$remote_timeout" kiln-fleet decisions 2>/dev/null |
    jq -r '
      .decisions
      | (if type == "object" then to_entries | map(.value) else . end)
      | .[]?
      | select((.answer // null) == null and (.closed_ms // null) == null)
      | ["kiln decision: \(.question // .text // "open decision")", "kiln", ""]
      | @tsv' || true
}

niri_windows >"$scratch/10-windows" &
rex_sessions >"$scratch/20-rex" &
herdr_sessions >"$scratch/30-herdr" &
kiln_entries >"$scratch/40-kiln" &
repositories >"$scratch/50-repos" &
wait

# Number each row so the menu can return a stable key instead of a label.
cat "$scratch"/[0-9]*-* | awk -F '\t' 'NF >= 2 { print NR "\t" $0 }' >"$scratch/table"

if [ "$mode" = list ]; then
  cut -f2- "$scratch/table"
  exit 0
fi

[ -s "$scratch/table" ] || {
  notify-send -u low "onix-jump" "Nothing to jump to"
  exit 0
}

choice="$(cut -f1,2 "$scratch/table" |
  fuzzel --dmenu --prompt 'jump › ' --with-nth=2 --match-nth=2 --accept-nth=1 --width 80 || true)"
[ -n "$choice" ] || exit 0

row="$(awk -F '\t' -v key="$choice" '$1 == key' "$scratch/table")"
IFS=$'\t' read -r _ _ kind arg1 arg2 <<<"$row"

open_cockpit() {
  if command -v kiln-cockpit-gui >/dev/null; then
    setsid -f kiln-cockpit-gui >/dev/null 2>&1
  else
    setsid -f xdg-open "$KILN_FLEET_SERVER" >/dev/null 2>&1
  fi
}

is_rio_terminal() {
  [ "$(basename "$terminal")" = "rio" ]
}

launch_terminal_cmd() {
  if is_rio_terminal; then
    setsid -f "$terminal" -e "$@" >/dev/null 2>&1
  else
    setsid -f "$terminal" "$@" >/dev/null 2>&1
  fi
}

launch_terminal_dir() {
  if is_rio_terminal; then
    setsid -f "$terminal" --working-dir "$1" >/dev/null 2>&1
  else
    setsid -f "$terminal" --directory "$1" >/dev/null 2>&1
  fi
}

case "$kind" in
  window) niri msg action focus-window --id "$arg1" ;;
  rex)
    if command -v rex-niri >/dev/null; then
      setsid -f rex-niri open "${arg1:-local}" ${arg2:+"$arg2"} >/dev/null 2>&1
    elif [ -n "${arg1:-}" ] && [ "$arg1" != "local" ]; then
      launch_terminal_cmd rex -S "$arg1"
    else
      launch_terminal_cmd rex
    fi
    ;;
  herdr-session) launch_terminal_cmd herdr session attach "$arg1" ;;
  herdr-remote) launch_terminal_cmd herdr --remote "$arg1" --session "$arg2" ;;
  repo) launch_terminal_dir "$arg1" ;;
  kiln) open_cockpit ;;
  *)
    echo "onix-jump: unknown entry kind '$kind'" >&2
    exit 1
    ;;
esac
