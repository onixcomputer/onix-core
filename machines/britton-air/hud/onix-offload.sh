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
#                   untracked, unignored regular files and symlinks; gitlinks
#                   and submodules are skipped) into the remote path. Only an
#                   absent path or a directory tracked by an owner-only
#                   manifest under ~/.local/state/onix-offload/manifests is
#                   written; an existing checkout is used as it is.
#   --direnv        run through `direnv exec` when the remote path has .envrc
#   --slice SLICE   remote systemd slice (agents.slice); `none` skips it
#   --tty/--no-tty  force or refuse a remote pseudo-terminal (default: when
#                   stdin and stdout are terminals and the host allows one)
#
# Reporting:
#   --dry-run       print the decision and the remote command; run nothing and
#                   do not probe SSH unless --probe is also given
#   --probe         with --dry-run, run the SSH reachability probe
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
  --dry-run        print the decision and the remote command; run nothing (no SSH probe)
  --probe          with --dry-run, also probe SSH reachability
  --json           JSON output for --status and --dry-run
  --status         print the power source and the offload default
EOF
}

validate_host() {
  local h=$1
  [[ -n $h && $h != -* && $h =~ ^[A-Za-z0-9._-]+(@[A-Za-z0-9._-]+)?$ ]] ||
    die "invalid host '$h'"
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

# --- Shared path validator (also shipped to the remote side) ----------------

# Reject empty paths, leading/trailing slashes, empty segments, `.` / `..`,
# and reserved `.git` or mirror manifest names anywhere in the path.
offload_validate_relpath() {
  local p=$1 seg rest
  [ -n "$p" ] || return 1
  [[ $p != /* && $p != */ ]] || return 1
  rest=$p
  while :; do
    if [[ $rest == */* ]]; then
      seg=${rest%%/*}
      rest=${rest#*/}
    else
      seg=$rest
      rest=""
    fi
    case "$seg" in
    "" | . | .. | .git | .onix-offload-mirror | .onix-offload-manifest) return 1 ;;
    esac
    [ -n "$rest" ] || break
  done
  return 0
}

# --- Remote side ------------------------------------------------------------
# These functions run on the target. They are sent with `declare -f`, so they
# may only use each other and the remote host's own commands.

offload_remote() {
  local rel=$1 slice=$2 use_direnv=$3 local_head=$4 dir remote_head
  shift 4
  dir=$HOME
  if [ -n "$rel" ]; then
    if ! offload_validate_relpath "$rel" || [[ $rel == *$'\n'* || $rel == *$'\r'* ]]; then
      printf 'onix-offload: invalid remote path %q\n' "$rel" >&2
      exit 125
    fi
    dir="$HOME/git/$rel"
  fi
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
  # System scopes need root; unprivileged accounts get the slice of the same
  # name under their user manager.
  if [ "$slice" != none ] && command -v systemd-run >/dev/null 2>&1; then
    if [ "$(id -u)" -eq 0 ]; then
      set -- systemd-run --quiet --collect --scope --slice="$slice" -- "$@"
    elif systemctl --user show-environment >/dev/null 2>&1; then
      set -- systemd-run --user --quiet --collect --scope --slice="$slice" -- "$@"
    fi
  fi
  exec "$@"
}

# Reads a tar stream of the local tree on stdin. Mirror ownership and the
# previous NUL-delimited file manifest live OUTSIDE the mirrored working tree
# in owner-only state (~/.local/state/onix-offload/manifests/<slug>.manifest,
# mode 0600), read BEFORE any tar extraction. Every incoming tar member and
# every deletion path is validated against the private mirror root without
# following symlinks.
offload_sync() {
  local rel=$1
  local state_base manifest_dir safe_slug rel_hash manifest
  local git_base dir real_dir work
  local check_path seg rest prefix parent real_parent target file count
  local perms _owner _size _date _time line_rest mtype member link_target
  local parsed_val="" parsed_rem=""
  local -A seen_symlinks=()
  local -A seen_ancestors=()

  die_sync() {
    printf 'onix-offload: %s\n' "$*" >&2
    exit 125
  }

  # Parse one GNU tar `--quoting-style=c` double-quoted string into
  # `parsed_val` and leave the unconsumed suffix in `parsed_rem`.
  parse_c_quoted() {
    local rest=${1#\"} chunk nxt oct byte out=""
    [[ ${1:0:1} == '"' ]] || return 1
    while :; do
      chunk=${rest%%[\"\\]*}
      out+=$chunk
      rest=${rest#"$chunk"}
      [ -n "$rest" ] || return 1
      if [[ ${rest:0:1} == '"' ]]; then
        parsed_val=$out
        parsed_rem=${rest#\"}
        return 0
      fi
      rest=${rest#\\}
      [ -n "$rest" ] || return 1
      nxt=${rest:0:1}
      case "$nxt" in
      \\ | \" | \')
        out+=$nxt
        rest=${rest:1}
        ;;
      a | b | f | n | r | t | v)
        printf -v byte '%b' "\\$nxt"
        out+=$byte
        rest=${rest:1}
        ;;
      [0-7])
        [ ${#rest} -ge 3 ] || return 1
        oct=${rest:0:3}
        [[ $oct =~ ^[0-7]{3}$ && $oct != 000 ]] || return 1
        printf -v byte '%b' "\\0$oct"
        out+=$byte
        rest=${rest:3}
        ;;
      *)
        return 1
        ;;
      esac
    done
  }

  # Verify that a symlink at $1 pointing to $2 is relative, stays inside the
  # mirror root, and does not resolve through any reserved component.
  validate_symlink_target() {
    local src=$1 dst=$2
    local -a stack=()
    local srest sseg
    [[ -n $dst && $dst != /* ]] || return 1
    if [[ $src == */* ]]; then
      srest=${src%/*}
      while :; do
        if [[ $srest == */* ]]; then
          stack+=("${srest%%/*}")
          srest=${srest#*/}
        else
          stack+=("$srest")
          break
        fi
      done
    fi
    srest=$dst
    while :; do
      if [[ $srest == */* ]]; then
        sseg=${srest%%/*}
        srest=${srest#*/}
      else
        sseg=$srest
        srest=""
      fi
      case "$sseg" in
      "" | .) ;;
      ..)
        ((${#stack[@]} > 0)) || return 1
        unset 'stack[${#stack[@]}-1]'
        ;;
      .git | .onix-offload-mirror | .onix-offload-manifest)
        return 1
        ;;
      *)
        stack+=("$sseg")
        ;;
      esac
      [ -n "$srest" ] || break
    done
    return 0
  }

  if ! offload_validate_relpath "$rel" || [[ $rel == *$'\n'* || $rel == *$'\r'* ]]; then
    die_sync "invalid mirror path '$rel'"
  fi

  umask 077
  state_base="${XDG_STATE_HOME:-$HOME/.local/state}/onix-offload"
  manifest_dir="$state_base/manifests"
  mkdir -p "$manifest_dir" || die_sync "cannot create manifest directory $manifest_dir"
  chmod 0700 "$state_base" "$manifest_dir" || die_sync "cannot secure $manifest_dir"
  if [ -L "$state_base" ] || [ ! -d "$state_base" ] || [ ! -O "$state_base" ] ||
    [ -L "$manifest_dir" ] || [ ! -d "$manifest_dir" ] || [ ! -O "$manifest_dir" ]; then
    die_sync "manifest directory $manifest_dir is not an owner-only directory"
  fi

  safe_slug=$(printf '%s' "$rel" | tr -c 'A-Za-z0-9._-' '_' | cut -c1-48)
  rel_hash=$(printf '%s' "$rel" | sha256sum | cut -c1-16)
  manifest="$manifest_dir/${safe_slug}-${rel_hash}.manifest"
  if [ -e "$manifest" ] || [ -L "$manifest" ]; then
    if [ -L "$manifest" ] || [ ! -f "$manifest" ] || [ ! -O "$manifest" ]; then
      die_sync "manifest $manifest is not an owner-only regular file"
    fi
    chmod 0600 "$manifest" || die_sync "cannot secure manifest $manifest"
  fi

  git_base="$HOME/git"
  dir="$git_base/$rel"
  if [ -L "$git_base" ]; then
    die_sync "refusing to mirror beneath symlinked $git_base"
  fi
  prefix=""
  rest=$rel
  while :; do
    if [[ $rest == */* ]]; then
      seg=${rest%%/*}
      rest=${rest#*/}
    else
      seg=$rest
      rest=""
    fi
    prefix="${prefix:+$prefix/}$seg"
    if [ -L "$git_base/$prefix" ]; then
      die_sync "refusing to mirror through symlink $git_base/$prefix"
    fi
    [ -n "$rest" ] || break
  done

  if [ -e "$dir" ] && [ ! -d "$dir" ]; then
    die_sync "$dir exists and is not a directory"
  fi
  if [ -e "$dir/.git" ]; then
    printf 'onix-offload: %s:%s is a Git checkout; using it as it is\n' \
      "$(uname -n)" "$dir" >&2
    cat >/dev/null
    return 0
  fi
  if [ -e "$dir" ] && [ ! -f "$manifest" ]; then
    printf 'onix-offload: %s:%s exists and is not an offload mirror; using it as it is\n' \
      "$(uname -n)" "$dir" >&2
    cat >/dev/null
    return 0
  fi

  work=$(mktemp -d) || die_sync "cannot create staging directory"
  # shellcheck disable=SC2064 # expand $work now so EXIT cleans up this temp dir
  trap "rm -rf -- $(printf '%q' "$work")" EXIT

  # Read and validate the previous manifest BEFORE touching the mirror or
  # inspecting/extracting the incoming archive.
  : >"$work/prev.raw"
  if [ -f "$manifest" ]; then
    cp -- "$manifest" "$work/prev.orig" || die_sync "cannot read manifest $manifest"
    while IFS= read -r -d '' file; do
      offload_validate_relpath "$file" || die_sync "invalid entry in previous manifest: '$file'"
      printf '%s\0' "$file" >>"$work/prev.raw"
    done <"$work/prev.orig"
    if [ -n "$file" ]; then
      die_sync "unterminated entry in previous manifest"
    fi
  fi
  LC_ALL=C sort -z -u "$work/prev.raw" >"$work/prev.list" || die_sync "failed to sort previous manifest"

  cat >"$work/archive.tar" || die_sync "failed reading archive stream"
  if ! LC_ALL=C tar --numeric-owner --quoting-style=c -tvf "$work/archive.tar" >"$work/tar.tv"; then
    die_sync "invalid tar archive"
  fi

  # Validate EVERY archive member before extracting a single byte.
  : >"$work/new.raw"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    read -r perms _owner _size _date _time line_rest <<<"$line"
    [ -n "$line_rest" ] || die_sync "malformed tar listing line"
    mtype=${perms:0:1}
    case "$mtype" in
    - | d | l | h) ;;
    *) die_sync "unsupported tar entry type '$mtype'" ;;
    esac

    parse_c_quoted "$line_rest" || die_sync "malformed tar member name"
    member=$parsed_val
    line_rest=$parsed_rem
    if [ "$mtype" = d ]; then
      member=${member%/}
    fi
    offload_validate_relpath "$member" || die_sync "rejected unsafe tar member '$member'"

    link_target=""
    case "$mtype" in
    - | d)
      [ -z "$line_rest" ] || die_sync "unexpected trailing data in tar listing for '$member'"
      ;;
    l)
      [[ $line_rest == " -> "* ]] || die_sync "malformed symlink listing for '$member'"
      parse_c_quoted "${line_rest# -> }" || die_sync "malformed symlink target for '$member'"
      link_target=$parsed_val
      [ -z "$parsed_rem" ] || die_sync "unexpected trailing data in symlink listing for '$member'"
      validate_symlink_target "$member" "$link_target" ||
        die_sync "rejected symlink '$member' -> '$link_target' escaping mirror root"
      ;;
    h)
      [[ $line_rest == " link to "* ]] || die_sync "malformed hardlink listing for '$member'"
      parse_c_quoted "${line_rest# link to }" || die_sync "malformed hardlink target for '$member'"
      link_target=$parsed_val
      [ -z "$parsed_rem" ] || die_sync "unexpected trailing data in hardlink listing for '$member'"
      offload_validate_relpath "$link_target" ||
        die_sync "rejected hardlink '$member' -> '$link_target'"
      ;;
    esac

    # Reject any member that traverses a symlink in the archive or on disk.
    check_path=$member
    while [[ $check_path == */* ]]; do
      check_path=${check_path%/*}
      if [ -n "${seen_symlinks[$check_path]+x}" ]; then
        die_sync "tar member '$member' traverses symlink '$check_path'"
      fi
      if [ -d "$dir" ] && [ -L "$dir/$check_path" ]; then
        die_sync "tar member '$member' traverses existing symlink '$dir/$check_path'"
      fi
      seen_ancestors["$check_path"]=1
    done

    if [ "$mtype" = l ]; then
      if [ -n "${seen_ancestors[$member]+x}" ]; then
        die_sync "symlink '$member' collides with ancestor path in archive"
      fi
      seen_symlinks["$member"]=1
    fi

    if [ "$mtype" != d ]; then
      printf '%s\0' "$member" >>"$work/new.raw"
    fi
  done <"$work/tar.tv"

  LC_ALL=C sort -z -u "$work/new.raw" >"$work/new.list" || die_sync "failed to sort new manifest"

  mkdir -p "$dir" || die_sync "cannot create mirror directory $dir"
  if [ -L "$dir" ] || [ ! -d "$dir" ] || [ ! -O "$dir" ]; then
    die_sync "mirror root $dir is not an owned directory"
  fi
  real_dir=$(realpath -e -- "$dir") || die_sync "cannot resolve mirror root $dir"

  tar --no-same-owner --no-same-permissions --unlink-first -xf "$work/archive.tar" -C "$dir" ||
    die_sync "tar extraction failed"

  # Remove files present in the previous manifest but absent in the new one,
  # verifying containment under $real_dir without following symlinks.
  while IFS= read -r -d '' file; do
    offload_validate_relpath "$file" || die_sync "refusing to delete invalid path '$file'"
    check_path=$file
    while [[ $check_path == */* ]]; do
      check_path=${check_path%/*}
      if [ -L "$dir/$check_path" ]; then
        die_sync "refusing to delete through symlink '$dir/$check_path'"
      fi
    done
    target="$dir/$file"
    [ -e "$target" ] || [ -L "$target" ] || continue
    if [ -d "$target" ] && [ ! -L "$target" ]; then
      continue
    fi
    parent="${target%/*}"
    real_parent=$(realpath -e -- "$parent" 2>/dev/null || true)
    if [ "$real_parent" != "$real_dir" ] && [[ $real_parent != "$real_dir"/* ]]; then
      die_sync "refusing to delete path escaping mirror root: '$file'"
    fi
    rm -f -- "$target"
    while [ "$parent" != "$dir" ]; do
      [ ! -L "$parent" ] || break
      rmdir -- "$parent" 2>/dev/null || break
      parent="${parent%/*}"
    done
  done < <(LC_ALL=C comm -z -23 "$work/prev.list" "$work/new.list")

  # Atomically write the owner-only manifest outside the mirrored tree.
  local manifest_tmp
  manifest_tmp=$(mktemp "$manifest_dir/.tmp.XXXXXX") || die_sync "cannot create temp manifest"
  cp -- "$work/new.list" "$manifest_tmp" || {
    rm -f -- "$manifest_tmp"
    die_sync "cannot write temp manifest"
  }
  chmod 0600 "$manifest_tmp" || {
    rm -f -- "$manifest_tmp"
    die_sync "cannot chmod temp manifest"
  }
  mv -f -- "$manifest_tmp" "$manifest" || {
    rm -f -- "$manifest_tmp"
    die_sync "cannot install manifest $manifest"
  }

  count=$(tr -cd '\0' <"$manifest" | wc -c | tr -d ' ')
  printf 'onix-offload: mirrored %s files into %s:%s\n' "$count" "$(uname -n)" "$dir" >&2
}

# One remote word that bash, fish and sh all pass through unchanged: the
# function definitions and quoted call, base64-encoded.
remote_invocation() {
  local fn=$1 payload encoded
  shift
  payload="$(declare -f offload_validate_relpath "$fn"); $(printf '%q ' "$fn" "$@")"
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
probe_in_dry_run=0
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
  --probe) probe_in_dry_run=1 ;;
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
validate_host "$host"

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

# --- Decision ---------------------------------------------------------------

reachable=unknown
probe() {
  ssh -o BatchMode=yes -o ConnectTimeout="$probe_timeout" -- "$host" true </dev/null >/dev/null 2>&1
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
  if ((dry_run && probe_in_dry_run)); then
    if probe; then
      reachable=yes
    else
      reachable=no
    fi
  fi
  ;;
auto)
  if [ "$power" != battery ]; then
    decision=local
    reason="on $power power"
  elif ((dry_run)) && ((! probe_in_dry_run)); then
    reachable=unknown
    decision=remote
    reason="on battery (dry-run; host not probed)"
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

# Defer syncability validation until remote sync is actually selected.
if [ "$decision" = remote ] && ((sync)) && [ -z "$repo_rel" ]; then
  die "--sync needs a Git checkout under $git_root"
fi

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
      printf 'ssh:      ssh %s -- %s %s\n' "${ssh_opts[*]}" "$host" "$run_cmd"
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
        # Skip gitlink/submodule directories, nested repos, and reserved paths.
        if [ ! -L "$file" ] && [ -d "$file" ]; then
          continue
        fi
        if ! offload_validate_relpath "$file"; then
          continue
        fi
        if [ -f "$file" ] || [ -L "$file" ]; then
          printf '%s\0' "$file"
        fi
      done | tar --no-recursion --null -T - -cf -
    ) |
    ssh -T -o BatchMode=yes -o ConnectTimeout="$probe_timeout" -- "$host" "$sync_cmd" ||
    die "syncing $repo_top to $host failed"
elif [ -n "$repo_top" ] && [ -n "$(git -C "$repo_top" status --porcelain 2>/dev/null | head -n 1)" ]; then
  printf 'onix-offload: local changes stay on this machine; %s runs its own checkout (--sync mirrors them)\n' "$host" >&2
fi

printf 'onix-offload: %s → %s:%s\n' "$reason" "$host" "${remote_path:-(home)}" >&2
exec ssh "${ssh_opts[@]}" -- "$host" "$run_cmd"
