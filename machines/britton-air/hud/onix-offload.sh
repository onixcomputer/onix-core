# shellcheck shell=bash
# onix-offload: run a command on a headless fleet host while britton-air is
# on battery, so the laptop stays cool and quiet.
#
# Usage:
#   onix-offload [options] [--] COMMAND [ARG...]
#   onix-offload --status [--json]
#
# Placement:
#   --auto          offload on battery when the target answers; run locally
#                   on AC power or when the target is offline (default)
#   --remote        always offload; fail when the target is unreachable
#   --local         always run locally
#   --host HOST     offload to HOST (implies --remote)
#   --arch ARCH     pick the target for ARCH: aarch64-linux -> the ARM host,
#                   x86_64-linux -> the x86 host. Without it, an argument that
#                   names aarch64-linux or MLX selects the ARM host.
#
# Remote execution:
#   --sync          first mirror the local working tree (tracked and
#                   untracked, unignored files) into the remote path. Only an
#                   absent path or an earlier mirror is written; an existing
#                   checkout is used as it is.
#   --direnv        run through `direnv exec` when the remote path has .envrc
#   --slice SLICE   remote systemd slice (agents.slice); `none` skips it
#   --tty/--no-tty  force or refuse a remote pseudo-terminal (default: when
#                   stdin and stdout are terminals and the host allows one)
#
# Reporting:
#   --dry-run       print the decision and the remote command; run nothing
#   --json          with --status or --dry-run, print JSON
#   --status        print the power source and the offload default
#
# A local directory under the Git root maps to the same relative path under
# the remote account's ~/git; anywhere else maps to the remote home. The
# remote command keeps its streaming output and exit status. onix-offload's
# own failures exit 125.
#
# Environment (hud-macos/liquid-compute.nix sets the defaults):
#   ONIX_OFFLOAD_X86_HOST       x86_64-linux target (britton-desktop)
#   ONIX_OFFLOAD_ARM_HOST       aarch64-linux target (britton-mac-pro)
#   ONIX_OFFLOAD_NOPTY_HOSTS    space-separated hosts that refuse a PTY
#   ONIX_OFFLOAD_GIT_ROOT       local Git root ($HOME/git)
#   ONIX_OFFLOAD_POWER          force the power source: battery | ac
#   ONIX_OFFLOAD_PROBE_TIMEOUT  seconds allowed for the reachability probe (2)
#
# r[impl onix.britton-air.liquid-offload]

x86_host="${ONIX_OFFLOAD_X86_HOST:-britton-desktop}"
arm_host="${ONIX_OFFLOAD_ARM_HOST:-britton-mac-pro}"
nopty_hosts="${ONIX_OFFLOAD_NOPTY_HOSTS:-britton-mac-pro}"
git_root="${ONIX_OFFLOAD_GIT_ROOT:-$HOME/git}"
probe_timeout="${ONIX_OFFLOAD_PROBE_TIMEOUT:-2}"

die() {
  printf 'onix-offload: %s\n' "$*" >&2
  exit 125
}

usage() {
  cat <<'EOF'
usage: onix-offload [options] [--] COMMAND [ARG...]
       onix-offload --status [--json]

  --auto           offload on battery when the target answers, else run locally (default)
  --remote         always offload; fail when the target is unreachable
  --local          always run locally
  --host HOST      offload to HOST (implies --remote)
  --arch ARCH      aarch64-linux -> the ARM host, x86_64-linux -> the x86 host
  --sync           first mirror the local tree into an absent or mirrored remote path
  --direnv         run through `direnv exec` when the remote path has .envrc
  --slice SLICE    remote systemd slice (agents.slice); `none` skips systemd-run
  --tty, --no-tty  force or refuse a remote pseudo-terminal
  --dry-run        print the decision and the remote command; run nothing
  --json           JSON output for --status and --dry-run
  --status         print the power source and the offload default
EOF
}

# --- Power ------------------------------------------------------------------

power_source() {
  case "${ONIX_OFFLOAD_POWER:-}" in
  battery | ac)
    echo "$ONIX_OFFLOAD_POWER"
    return
    ;;
  "") ;;
  *) die "ONIX_OFFLOAD_POWER must be battery or ac, not '$ONIX_OFFLOAD_POWER'" ;;
  esac
  if [ ! -x /usr/bin/pmset ]; then
    echo unknown
  elif /usr/bin/pmset -g batt 2>/dev/null | grep -q "'Battery Power'"; then
    echo battery
  else
    echo ac
  fi
}

battery_percent() {
  [ -x /usr/bin/pmset ] || return 0
  /usr/bin/pmset -g batt 2>/dev/null | grep -o '[0-9]\{1,3\}%' | head -n 1 | tr -d '%' || true
}

# --- Remote side ------------------------------------------------------------
# These functions run on the target. They are sent with `declare -f`, so they
# may only use each other and the remote host's own commands.

offload_remote() {
  local rel=$1 slice=$2 use_direnv=$3 local_head=$4 dir remote_head
  shift 4
  dir=$HOME
  [ -z "$rel" ] || dir="$HOME/git/$rel"
  if [ ! -d "$dir" ]; then
    printf 'onix-offload: %s has no %s (rerun with --sync to mirror it)\n' "$(uname -n)" "$dir" >&2
    exit 125
  fi
  cd "$dir" || exit 125
  if [ -n "$local_head" ] && command -v git >/dev/null 2>&1; then
    remote_head=$(git rev-parse HEAD 2>/dev/null || true)
    if [ -n "$remote_head" ] && [ "$remote_head" != "$local_head" ]; then
      printf 'onix-offload: %s:%s is at %.12s, the local checkout at %.12s\n' \
        "$(uname -n)" "$dir" "$remote_head" "$local_head" >&2
    fi
  fi
  if [ "$use_direnv" = 1 ] && [ -f .envrc ]; then
    command -v direnv >/dev/null 2>&1 || {
      printf 'onix-offload: %s has .envrc but no direnv\n' "$(uname -n)" >&2
      exit 125
    }
    set -- direnv exec "$dir" "$@"
  fi
  # System scopes need root; other accounts get the slice of the same name
  # under their user manager.
  if [ "$slice" != none ] && command -v systemd-run >/dev/null 2>&1; then
    if [ "$(id -u)" -eq 0 ]; then
      set -- systemd-run --quiet --collect --scope --slice="$slice" -- "$@"
    elif systemctl --user show-environment >/dev/null 2>&1; then
      set -- systemd-run --user --quiet --collect --scope --slice="$slice" -- "$@"
    fi
  fi
  exec "$@"
}

# Reads a tar stream of the local tree on stdin. The manifest of the previous
# sync lets files deleted locally disappear from the mirror as well.
offload_sync() {
  local rel=$1 dir marker tmp file
  dir="$HOME/git/$rel"
  marker="$dir/.onix-offload-mirror"
  if [ -e "$dir" ] && [ ! -f "$marker" ]; then
    printf 'onix-offload: %s:%s exists and is not an offload mirror; using it as it is\n' \
      "$(uname -n)" "$dir" >&2
    cat >/dev/null
    return 0
  fi
  mkdir -p "$dir" || exit 125
  tmp=$(mktemp) || exit 125
  trap 'rm -f "$tmp" "$tmp.list"' EXIT
  cat >"$tmp"
  tar -xf "$tmp" -C "$dir" || exit 125
  tar -tf "$tmp" | LC_ALL=C sort >"$tmp.list"
  if [ -f "$marker" ]; then
    LC_ALL=C comm -23 "$marker" "$tmp.list" | while IFS= read -r file; do
      rm -f -- "$dir/$file"
    done
  fi
  mv "$tmp.list" "$marker"
  printf 'onix-offload: mirrored %s files into %s:%s\n' "$(wc -l <"$marker" | tr -d ' ')" "$(uname -n)" "$dir" >&2
}

# One remote word that bash, fish and sh all pass through unchanged: the
# function definitions and quoted call, base64-encoded.
remote_invocation() {
  local fn=$1 payload encoded
  shift
  payload="$(declare -f "$fn"); $(printf '%q ' "$fn" "$@")"
  encoded=$(printf '%s' "$payload" | base64 | tr -d '\n')
  printf "bash -c 'eval \"\$(printf %%s %s | base64 -d)\"'" "$encoded"
}

# --- Arguments --------------------------------------------------------------

mode=auto
host=""
host_given=0
arch=""
sync=0
use_direnv=0
slice=agents.slice
tty=auto
dry_run=0
json=0
status=0

while (($#)); do
  case "$1" in
  --auto) mode=auto ;;
  --remote) mode=remote ;;
  --local) mode=local ;;
  --host)
    [ $# -ge 2 ] || die "--host needs a host"
    host=$2
    host_given=1
    mode=remote
    shift
    ;;
  --host=*)
    host=${1#--host=}
    host_given=1
    mode=remote
    ;;
  --arch)
    [ $# -ge 2 ] || die "--arch needs an architecture"
    arch=$2
    shift
    ;;
  --arch=*) arch=${1#--arch=} ;;
  --sync) sync=1 ;;
  --direnv) use_direnv=1 ;;
  --slice)
    [ $# -ge 2 ] || die "--slice needs a slice name or none"
    slice=$2
    shift
    ;;
  --slice=*) slice=${1#--slice=} ;;
  --tty) tty=yes ;;
  --no-tty) tty=no ;;
  --dry-run) dry_run=1 ;;
  --json) json=1 ;;
  --status) status=1 ;;
  -h | --help)
    usage
    exit 0
    ;;
  --)
    shift
    break
    ;;
  -*) die "unknown option $1 (see --help)" ;;
  *) break ;;
  esac
  shift
done

case "$arch" in
"" | aarch64-linux | x86_64-linux) ;;
*) die "--arch must be aarch64-linux or x86_64-linux, not '$arch'" ;;
esac

power=$(power_source)
percent=$(battery_percent)
if [ "$power" = battery ]; then
  policy=remote
else
  policy=local
fi

if ((status)); then
  if ((json)); then
    jq -n -c --arg source "$power" --arg percent "${percent:-}" --arg offload "$policy" \
      --arg x86 "$x86_host" --arg arm "$arm_host" '{
        source: $source,
        percent: ($percent | tonumber? // null),
        offload: $offload,
        hosts: {"x86_64-linux": $x86, "aarch64-linux": $arm}
      }'
  else
    printf 'power:   %s%s\n' "$power" "${percent:+ ($percent%)}"
    printf 'offload: %s (x86_64-linux -> %s, aarch64-linux -> %s)\n' "$policy" "$x86_host" "$arm_host"
  fi
  exit 0
fi

(($#)) || die "no command given (see --help)"

# --- Target -----------------------------------------------------------------

if [ -z "$arch" ]; then
  arch=x86_64-linux
  for arg in "$@"; do
    case "$arg" in
    *aarch64-linux* | *aarch64-unknown-linux* | mlx | mlx[-_.]* | *[/=]mlx[-_.]* | *mlx_lm* | *mlx-lm*)
      arch=aarch64-linux
      break
      ;;
    esac
  done
fi
if [ -z "$host" ]; then
  if [ "$arch" = aarch64-linux ]; then
    host=$arm_host
  else
    host=$x86_host
  fi
fi

# --- Path mapping -----------------------------------------------------------

cwd=$(pwd -P)
root=$(cd "$git_root" 2>/dev/null && pwd -P || true)
rel=""
if [ -n "$root" ] && [[ $cwd == "$root"/* ]]; then
  rel=${cwd#"$root"/}
fi
# Relative to the remote account's home, as in scp's host:path.
remote_path=""
[ -z "$rel" ] || remote_path="git/$rel"
local_head=""
repo_top=""
if command -v git >/dev/null 2>&1 && repo_top=$(git rev-parse --show-toplevel 2>/dev/null); then
  local_head=$(git rev-parse HEAD 2>/dev/null || true)
fi
repo_rel=""
if [ -n "$repo_top" ] && [ -n "$root" ] && [[ $repo_top == "$root"/* ]]; then
  repo_rel=${repo_top#"$root"/}
fi
if ((sync)) && [ -z "$repo_rel" ]; then
  die "--sync needs a Git checkout under $git_root"
fi

# --- Decision ---------------------------------------------------------------

reachable=unknown
probe() {
  ssh -o BatchMode=yes -o ConnectTimeout="$probe_timeout" "$host" true </dev/null >/dev/null 2>&1
}

case "$mode" in
local)
  decision=local
  reason="--local"
  ;;
remote)
  decision=remote
  reason="--remote"
  ((! host_given)) || reason="--host $host"
  ;;
auto)
  if [ "$power" != battery ]; then
    decision=local
    reason="on $power power"
  elif probe; then
    reachable=yes
    decision=remote
    reason="on battery"
  else
    reachable=no
    decision=local
    reason="on battery, but $host is unreachable"
  fi
  ;;
esac

ssh_opts=(-o BatchMode=yes -o ConnectTimeout="$probe_timeout")
want_tty=$tty
if [ "$want_tty" = auto ]; then
  want_tty=no
  if [ -t 0 ] && [ -t 1 ] && [[ " $nopty_hosts " != *" $host "* ]]; then
    want_tty=yes
  fi
fi
if [ "$want_tty" = yes ]; then
  ssh_opts+=(-t)
else
  ssh_opts+=(-T)
fi

run_cmd=$(remote_invocation offload_remote "$rel" "$slice" "$use_direnv" "$local_head" "$@")

if ((dry_run)); then
  if ((json)); then
    jq -n -c \
      --arg mode "$mode" --arg power "$power" --arg decision "$decision" --arg reason "$reason" \
      --arg host "$host" --arg arch "$arch" --arg reachable "$reachable" \
      --arg remote_path "$remote_path" --arg slice "$slice" \
      --argjson sync "$sync" --argjson direnv "$use_direnv" \
      --arg tty "$want_tty" --arg remote "$run_cmd" \
      '{mode: $mode, power: $power, decision: $decision, reason: $reason,
        host: $host, arch: $arch, reachable: $reachable, remote_path: $remote_path,
        slice: $slice, sync: ($sync == 1), direnv: ($direnv == 1), tty: ($tty == "yes"),
        command: $ARGS.positional, remote_command: $remote}' \
      --args -- "$@"
  else
    printf 'decision: %s (%s)\n' "$decision" "$reason"
    printf 'power:    %s%s\n' "$power" "${percent:+ ($percent%)}"
    printf 'target:   %s (%s)\n' "$host" "$arch"
    printf 'path:     %s -> %s:%s\n' "$cwd" "$host" "${remote_path:-(home)}"
    printf 'command: '
    printf ' %q' "$@"
    printf '\n'
    if [ "$decision" = remote ]; then
      printf 'ssh:      ssh %s %s %s\n' "${ssh_opts[*]}" "$host" "$run_cmd"
    fi
  fi
  exit 0
fi

if [ "$decision" = local ]; then
  [ "$reachable" != no ] || printf 'onix-offload: running locally (%s)\n' "$reason" >&2
  exec "$@"
fi

if [ "$mode" = remote ] && ! probe; then
  die "$host is unreachable"
fi

if ((sync)); then
  sync_cmd=$(remote_invocation offload_sync "$repo_rel")
  git -C "$repo_top" ls-files -z --cached --others --exclude-standard |
    (
      cd "$repo_top" || exit 125
      while IFS= read -r -d '' file; do
        if [ -e "$file" ] || [ -L "$file" ]; then
          printf '%s\0' "$file"
        fi
      done | tar --null -T - -cf -
    ) |
    ssh -T -o BatchMode=yes -o ConnectTimeout="$probe_timeout" "$host" "$sync_cmd" ||
    die "syncing $repo_top to $host failed"
elif [ -n "$repo_top" ] && [ -n "$(git -C "$repo_top" status --porcelain 2>/dev/null | head -n 1)" ]; then
  printf 'onix-offload: local changes stay on this machine; %s runs its own checkout (--sync mirrors them)\n' "$host" >&2
fi

printf 'onix-offload: %s → %s:%s\n' "$reason" "$host" "${remote_path:-(home)}" >&2
exec ssh "${ssh_opts[@]}" "$host" "$run_cmd"
