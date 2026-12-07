# shellcheck shell=bash
# fx / fleet-attach: one-command attach to persistent Herdr sessions across the
# fleet. fleet-cli.nix prepends FLEET_HOSTS (ordered names) and FLEET_USER
# (name -> session account) from fleet.ncl.

usage() {
  cat <<EOF
Usage: fx                      pick a host and Herdr session with fzf
       fx HOST [SESSION]       attach to SESSION on HOST (default session if omitted;
                               a new name creates that session)
       fx -l | --list          list Herdr sessions on every fleet host
       fx -s | --ssh HOST      open a plain SSH shell on HOST

Fleet hosts: ${FLEET_HOSTS[*]}
EOF
}

self=$(uname -n)
self=${self%%.*}
self=${FLEET_SELF:-${self,,}}
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=2)

target_of() {
  local user=${FLEET_USER[$1]:-}
  printf '%s\n' "${user:+$user@}$1"
}

# Non-interactive SSH on Darwin has no Nix profile on PATH; spell it out
# without shell syntax so it works under any remote login shell.
remote_path_of() {
  printf 'PATH=/run/current-system/sw/bin:/etc/profiles/per-user/%s/bin:/usr/bin:/bin\n' \
    "${FLEET_USER[$1]:-$(id -un)}"
}

# list_sessions HOST: print "HOST<TAB>SESSION<TAB>STATE" rows.
list_sessions() {
  local host=$1 out
  if [[ $host == "$self" ]]; then
    out=$(herdr session list --json 2>/dev/null) || out=""
  else
    out=$(timeout 5 ssh "${ssh_opts[@]}" "$(target_of "$host")" \
      env "$(remote_path_of "$host")" herdr session list --json 2>/dev/null) || out=""
  fi
  if [[ -z $out ]]; then
    printf '%s\t-\tunreachable\n' "$host"
    return
  fi
  jq -r --arg host "$host" '.sessions[]
    | [$host, (if .default then "default" else .name end), (if .running then "running" else "stopped" end)]
    | @tsv' <<<"$out"
}

# Query every host in parallel; each host's rows go out in one write so
# lines from different hosts never interleave.
list_all() {
  local host rows
  for host in "${FLEET_HOSTS[@]}"; do
    (
      rows=$(list_sessions "$host")
      printf '%s\n' "$rows"
    ) &
  done
  wait
}

attach() {
  local host=$1 session=${2:-} args=()
  if [[ -n $session && $session != default ]]; then
    args=(--session "$session")
  fi
  if [[ $host == "$self" ]]; then
    exec herdr "${args[@]}"
  fi
  if command -v herdr >/dev/null 2>&1; then
    exec herdr --remote "$(target_of "$host")" "${args[@]}"
  fi
  exec ssh -t "$(target_of "$host")" env "$(remote_path_of "$host")" herdr "${args[@]}"
}

open_ssh() {
  exec ssh "$(target_of "$1")"
}

pick() {
  local selection host session
  selection=$(
    {
      for host in "${FLEET_HOSTS[@]}"; do
        printf '%s\t(ssh)\tplain shell\n' "$host"
      done
      list_all
    } | fzf --delimiter=$'\t' --tabstop=18 --tiebreak=index --prompt='fx> ' \
      --header='host / herdr session (fx HOST NAME creates a session)'
  ) || return 130
  IFS=$'\t' read -r host session _ <<<"$selection"
  case "$session" in
    "(ssh)") open_ssh "$host" ;;
    -) attach "$host" ;;
    *) attach "$host" "$session" ;;
  esac
}

case "${1:-}" in
  -h | --help)
    usage
    ;;
  -l | --list)
    list_all | sort -t $'\t' -k1,1 -k2,2 | awk -F '\t' '{ printf "%-18s %-24s %s\n", $1, $2, $3 }'
    ;;
  -s | --ssh)
    if [[ -z ${2:-} ]]; then
      usage >&2
      exit 64
    fi
    open_ssh "$2"
    ;;
  -*)
    echo "fx: unknown option: $1" >&2
    usage >&2
    exit 64
    ;;
  "")
    if [[ ! -t 0 || ! -t 1 ]]; then
      list_all
      exit 0
    fi
    pick
    ;;
  *)
    if (($# > 2)); then
      usage >&2
      exit 64
    fi
    attach "$1" "${2:-}"
    ;;
esac
