# shellcheck shell=bash
# onix-doctor: fast daily-driver health check for Linux and macOS fleet hosts.
#
# fleet-cli.nix prepends the generated configuration:
#   FLEET_PEERS (array of "name ip"), UNDERCLASS_URL, DISK_WARN_PERCENT,
#   ZFS_FRAG_WARN_PERCENT, SWAP_WARN_MIB, MEM_AVAILABLE_WARN_PERCENT.

usage() {
  cat <<'EOF'
Usage: onix-doctor [--json]

Checks disk and ZFS headroom, memory and swap pressure, failed systemd units
(launchd agents on macOS), ssh-clipboard, the local Underclass endpoint, and
SSH reachability of the fleet's Tailscale peers.

  --json   print one JSON document instead of the colored report
Exit status: 0 healthy, 1 warnings, 2 failures.
EOF
}

json=0
for arg in "$@"; do
  case "$arg" in
    --json) json=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "onix-doctor: unknown argument: $arg" >&2
      usage >&2
      exit 64
      ;;
  esac
done

started=$EPOCHREALTIME
os=$(uname -s)
host=$(uname -n)
host=${host%%.*}
host=${host,,}
results=$(mktemp -d)
trap 'rm -rf "$results"' EXIT

# record ORDER-GROUP NAME STATUS DETAIL; STATUS is ok, warn, fail, or skip.
# Every check writes its own file so parallel checks never interleave.
record() {
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >>"$results/$1.tsv"
}

gib() {
  awk -v b="$1" 'BEGIN { printf "%.1f GiB", b / 1073741824 }'
}

check_disk() {
  local candidates=(/ /nix "$HOME" "$HOME/git" "$HOME/.cache" "$HOME/.cargo-target")
  local existing=() path
  for path in "${candidates[@]}"; do
    [[ -d $path ]] && existing+=("$path")
  done
  local -A seen=()
  local _fs size _used avail cap mount pct status
  while read -r _fs size _used avail cap mount; do
    [[ -n ${seen[$mount]:-} ]] && continue
    seen[$mount]=1
    pct=${cap%\%}
    [[ $pct =~ ^[0-9]+$ ]] || continue
    status=ok
    ((pct > DISK_WARN_PERCENT)) && status=warn
    record 10-disk "disk $mount" "$status" \
      "$pct% used, $(gib $((avail * 1024))) free of $(gib $((size * 1024)))"
  done < <(df -P -k "${existing[@]}" 2>/dev/null | tail -n +2)
}

check_zfs() {
  if ! command -v zpool >/dev/null 2>&1; then
    return
  fi
  local name cap frag health status notes
  while IFS=$'\t' read -r name cap frag health; do
    status=ok
    notes="$cap% full, ${frag}% fragmented, $health"
    [[ $frag =~ ^[0-9]+$ ]] || notes="$cap% full, $health"
    if [[ $health != ONLINE ]]; then
      status=fail
    elif ((cap > DISK_WARN_PERCENT)) || { [[ $frag =~ ^[0-9]+$ ]] && ((frag > ZFS_FRAG_WARN_PERCENT)); }; then
      status=warn
    fi
    record 20-zfs "zpool $name" "$status" "$notes"
  done < <(zpool list -H -p -o name,capacity,fragmentation,health 2>/dev/null)
}

check_memory() {
  local total_kib avail_kib swap_used_mib
  if [[ $os == Linux ]]; then
    local swap_total swap_free
    read -r total_kib avail_kib swap_total swap_free < <(awk '
      /^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2 }
      /^SwapTotal:/ { st = $2 } /^SwapFree:/ { sf = $2 }
      END { print t, a, st, sf }' /proc/meminfo)
    swap_used_mib=$(((swap_total - swap_free) / 1024))
  elif [[ $os == Darwin ]]; then
    local page_size
    total_kib=$(($(sysctl -n hw.memsize) / 1024))
    page_size=$(sysctl -n hw.pagesize)
    avail_kib=$(vm_stat | awk -v ps="$page_size" '
      /^Pages (free|inactive|speculative|purgeable):/ { gsub(/\./, "", $NF); n += $NF }
      END { printf "%d", n * ps / 1024 }')
    swap_used_mib=$(sysctl -n vm.swapusage | awk '{
      for (i = 1; i <= NF; i++) if ($i == "used") { v = $(i + 2); break }
      unit = substr(v, length(v)); v = substr(v, 1, length(v) - 1)
      printf "%d", (unit == "G" ? v * 1024 : (unit == "K" ? v / 1024 : v)) }')
  else
    record 30-memory memory skip "unsupported OS $os"
    return
  fi
  local avail_pct=$((avail_kib * 100 / total_kib)) status=ok
  ((avail_pct < MEM_AVAILABLE_WARN_PERCENT)) && status=warn
  record 30-memory "memory" "$status" \
    "$(gib $((avail_kib * 1024))) available of $(gib $((total_kib * 1024))) ($avail_pct%)"
  status=ok
  ((swap_used_mib > SWAP_WARN_MIB)) && status=warn
  record 30-memory "swap" "$status" "$swap_used_mib MiB used"
}

check_units() {
  if [[ $os == Darwin ]]; then
    local failed
    failed=$(launchctl list 2>/dev/null |
      awk 'NR > 1 && $1 == "-" && $2 != "0" && $3 !~ /^com\.apple\./ { print $3 }' | paste -sd ' ' -)
    if [[ -n $failed ]]; then
      record 40-units "launchd agents" warn "exited non-zero: $failed"
    else
      record 40-units "launchd agents" ok "none failed"
    fi
    return
  fi
  if ! command -v systemctl >/dev/null 2>&1; then
    record 40-units "systemd units" skip "systemctl not found"
    return
  fi
  local scope failed
  for scope in system user; do
    if failed=$(timeout 2 systemctl "--$scope" list-units --state=failed --no-legend --plain --no-pager 2>/dev/null); then
      failed=$(awk 'NF { print $1 }' <<<"$failed" | paste -sd ' ' -)
      if [[ -n $failed ]]; then
        record 40-units "$scope units" fail "failed: $failed"
      else
        record 40-units "$scope units" ok "none failed"
      fi
    else
      record 40-units "$scope units" skip "$scope manager unreachable"
    fi
  done
}

check_clipboard() {
  local bridge="$HOME/.local/bin/ssh-clipboard"
  if [[ -L $bridge && ! -e $bridge ]]; then
    record 50-clipboard "ssh-clipboard bridge" fail \
      "$bridge is dangling; peers cannot bridge (rerun the Home Manager switch)"
  elif [[ -x $bridge ]]; then
    record 50-clipboard "ssh-clipboard bridge" ok "$bridge"
  else
    record 50-clipboard "ssh-clipboard bridge" warn "$bridge missing; peers cannot bridge"
  fi

  if [[ $os == Darwin ]]; then
    local plist="$HOME/Library/LaunchAgents/dev.ssh-clipboard.plist" binary
    if [[ ! -f $plist ]]; then
      record 50-clipboard "ssh-clipboard daemon" skip "not set up (run: ssh-clipboard setup)"
      return
    fi
    binary=$(plutil -extract ProgramArguments.0 raw -o - "$plist" 2>/dev/null || true)
    if [[ ! -x $binary ]]; then
      record 50-clipboard "ssh-clipboard daemon" fail "LaunchAgent runs missing $binary (run: ssh-clipboard update)"
    elif [[ $(launchctl list dev.ssh-clipboard 2>/dev/null || true) == *'"PID"'* ]]; then
      record 50-clipboard "ssh-clipboard daemon" ok "running"
    else
      record 50-clipboard "ssh-clipboard daemon" fail "LaunchAgent not running (run: ssh-clipboard service start)"
    fi
    return
  fi

  if [[ ! -f $HOME/.config/systemd/user/ssh-clipboard.service ]]; then
    record 50-clipboard "ssh-clipboard daemon" skip "not set up (run: ssh-clipboard setup)"
    return
  fi
  local manager_env
  manager_env=$(timeout 2 systemctl --user show-environment 2>/dev/null || true)
  if ! grep -Eq '^(WAYLAND_DISPLAY|DISPLAY)=.' <<<"$manager_env"; then
    record 50-clipboard "ssh-clipboard daemon" skip "no graphical session"
    return
  fi
  local state
  state=$(timeout 2 systemctl --user is-active ssh-clipboard.service 2>/dev/null || true)
  if [[ $state == active ]]; then
    record 50-clipboard "ssh-clipboard daemon" ok "active"
  else
    record 50-clipboard "ssh-clipboard daemon" fail \
      "${state:-unknown} (run: systemctl --user reset-failed ssh-clipboard; systemctl --user start ssh-clipboard)"
  fi
}

check_underclass() {
  local code
  code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 1 "$UNDERCLASS_URL" 2>/dev/null || true)
  case "$code" in
    2??) record 60-underclass underclass ok "$UNDERCLASS_URL answered $code" ;;
    401 | 403) record 60-underclass underclass ok "$UNDERCLASS_URL up (auth required, $code)" ;;
    000 | "") record 60-underclass underclass warn "$UNDERCLASS_URL unreachable" ;;
    *) record 60-underclass underclass warn "$UNDERCLASS_URL answered $code" ;;
  esac
}

tailscale_bin() {
  if command -v tailscale >/dev/null 2>&1; then
    command -v tailscale
  elif [[ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]]; then
    echo /Applications/Tailscale.app/Contents/MacOS/Tailscale
  fi
}

check_tailscale() {
  local ts state self_ips="" entry name ip
  ts=$(tailscale_bin)
  if [[ -n $ts ]]; then
    state=$(timeout 1 "$ts" status --json 2>/dev/null | jq -r '.BackendState // empty' 2>/dev/null || true)
    if [[ $state == Running ]]; then
      record 70-tailscale tailscale ok "backend Running"
      self_ips=$(timeout 1 "$ts" ip -4 2>/dev/null || true)
    else
      record 70-tailscale tailscale fail "backend ${state:-unreachable}"
    fi
  else
    record 70-tailscale tailscale skip "tailscale CLI not found"
  fi

  for entry in "${FLEET_PEERS[@]}"; do
    read -r name ip <<<"$entry"
    if [[ $name == "$host" ]] || grep -qxF "$ip" <<<"$self_ips"; then
      continue
    fi
    (
      # shellcheck disable=SC2016 # $1 expands in the child shell.
      if timeout 1 "$BASH" -c 'exec 3<>"/dev/tcp/$1/22"' _ "$ip" 2>/dev/null; then
        record "71-peer-$name" "peer $name" ok "$ip:22 reachable"
      else
        record "71-peer-$name" "peer $name" warn "$ip:22 unreachable"
      fi
    ) &
  done
}

# Network checks run in the background; local checks fill the wait.
check_underclass &
check_tailscale
check_disk
check_zfs
check_memory
check_units
check_clipboard
wait

report=$(cat "$results"/*.tsv)
elapsed=$(awk -v s="$started" -v e="$EPOCHREALTIME" 'BEGIN { printf "%.2f", e - s }')
worst=ok
grep -q $'\twarn\t' <<<"$report" && worst=warn
grep -q $'\tfail\t' <<<"$report" && worst=fail

if ((json)); then
  jq -R -s --arg host "$host" --arg status "$worst" --argjson seconds "$elapsed" '{
    host: $host,
    status: $status,
    seconds: $seconds,
    checks: [split("\n")[] | select(length > 0) | split("\t")
      | { group: (.[0] | sub("^[0-9]+-"; "") | sub("^peer-.*"; "tailscale")), name: .[1], status: .[2], detail: .[3] }]
  }' <<<"$report"
else
  if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
    green=$'\e[32m' yellow=$'\e[33m' red=$'\e[31m' dim=$'\e[2m' bold=$'\e[1m' reset=$'\e[0m'
  else
    green="" yellow="" red="" dim="" bold="" reset=""
  fi
  while IFS=$'\t' read -r _group name status detail; do
    case "$status" in
      ok) mark="${green}ok  " ;;
      warn) mark="${yellow}WARN" ;;
      fail) mark="${red}FAIL" ;;
      *) mark="${dim}skip" ;;
    esac
    printf '%s%s %-26s %s%s\n' "$mark" "$reset" "$name" "$detail" "$reset"
  done <<<"$report"
  warns=$(grep -c $'\twarn\t' <<<"$report" || true)
  fails=$(grep -c $'\tfail\t' <<<"$report" || true)
  printf '%s%s%s: %s warning(s), %s failure(s) in %ss\n' "$bold" "$host" "$reset" "$warns" "$fails" "$elapsed"
fi

case "$worst" in
  fail) exit 2 ;;
  warn) exit 1 ;;
esac
