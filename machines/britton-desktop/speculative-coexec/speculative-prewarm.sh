#!/usr/bin/env bash
# Pre-build one host's system closure in the background so an interactive
# `onix-deploy` finds it in the store and only copies and switches. Each built
# toplevel stays rooted under the GC-root directory until the next prewarm of
# that host replaces it, so the auto-GC cannot collect it before the deploy.
#
# Uses a pinned `git+file://<repo>?rev=<sha>` flake reference by default (never
# `path:`), so untracked/private files in the working tree are never copied into
# /nix/store and prewarm roots match the deployer's pinned Git source.
#
# NixOS hosts are built locally with remote builders disabled. A darwin host
# cannot build here, so its derivation is instantiated and rooted instead,
# which is the input the Mac's deploy copies over and builds.
#
# Prints one JSON result and exits 0 whatever the build outcome, so a fan-in
# can collect every host; `--summarize` reads the collected results (a Lattice
# collect-merge array or a plain array) and exits 1 when any host failed.
set -euo pipefail
umask 077

usage() {
  cat <<'EOF'
usage: speculative-prewarm --host NAME [--kind nixos|darwin] [--flake REF]
                           [--gcroot-dir DIR] [--timeout SECONDS]
       speculative-prewarm --summarize [--state-dir DIR]

Environment: SPECULATIVE_REPO (the flake defaults to git+file://$SPECULATIVE_REPO?rev=<HEAD>),
SPECULATIVE_STATE_DIR, SPECULATIVE_PREWARM_TIMEOUT.
EOF
}

state_root="${XDG_STATE_HOME:-$HOME/.local/state}"
repo="${SPECULATIVE_REPO:-$HOME/git/onix-core}"
state_dir="${SPECULATIVE_STATE_DIR:-$state_root/speculative-coexec}"
flake=""
host=""
kind=nixos
gcroot_dir=""
build_timeout="${SPECULATIVE_PREWARM_TIMEOUT:-7200}"
summarize=0
max_log_lines=30

while [ "$#" -gt 0 ]; do
  case "$1" in
    --host) host="$2"; shift 2 ;;
    --kind) kind="$2"; shift 2 ;;
    --flake) flake="$2"; shift 2 ;;
    --gcroot-dir) gcroot_dir="$2"; shift 2 ;;
    --timeout) build_timeout="$2"; shift 2 ;;
    --state-dir) state_dir="$2"; shift 2 ;;
    --summarize) summarize=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) echo "speculative-prewarm: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log() {
  echo "speculative-prewarm: $*" >&2
}

if [ "$summarize" -eq 1 ]; then
  mkdir -p "$state_dir/prewarm"
  chmod 0700 "$state_dir" "$state_dir/prewarm"
  summary="$(jq --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    [ .[] | if type == "object" and has("value")
            then (.value | if type == "string" then fromjson else . end)
            else . end ] as $results
    | {
        schema_version: 1,
        kind: "speculative-prewarm",
        finished_at: $at,
        results: $results,
        failed: [ $results[] | select(.status == "failed") | .host ]
      }')"
  tmp="$(mktemp "$state_dir/prewarm/.last.json.XXXXXX")"
  printf '%s\n' "$summary" >"$tmp"
  chmod 0600 "$tmp"
  mv -f "$tmp" "$state_dir/prewarm/last.json"
  printf '%s\n' "$summary"
  if [ "$(printf '%s' "$summary" | jq '.failed | length')" -gt 0 ]; then
    log "prewarm failed for: $(printf '%s' "$summary" | jq -r '.failed | join(", ")')"
    exit 1
  fi
  exit 0
fi

if [ -z "$host" ]; then
  usage >&2
  exit 2
fi
case "$host" in
  *[!A-Za-z0-9._-]*) log "refusing unexpected host name: $host"; exit 2 ;;
esac
case "$kind" in
  nixos | darwin) ;;
  *) log "unknown host kind: $kind"; exit 2 ;;
esac

gcroot_dir="${gcroot_dir:-$state_dir/gcroots}"
mkdir -p "$state_dir" "$gcroot_dir"
chmod 0700 "$state_dir" "$gcroot_dir"

# Keep the closure being built from tripping this host's min-free auto-GC.
NIX_CONFIG="${NIX_CONFIG:+$NIX_CONFIG
}min-free = 0"
export NIX_CONFIG

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
started="$(date +%s)"
status=0
low_priority=(nice -n 19 ionice -c 3)
base_rev=""

if [ "$kind" = nixos ]; then
  attr="nixosConfigurations.$host.config.system.build.toplevel"
  root="$gcroot_dir/$host"
  ok_status=built
  path_key=out_path
else
  attr="darwinConfigurations.$host.config.system.build.toplevel"
  root="$gcroot_dir/$host.drv"
  ok_status=instantiated
  path_key=drv_path
fi

if [ -z "$flake" ]; then
  if [ ! -d "$repo" ]; then
    echo "repository $repo is missing" >"$work/err"
    status=1
  elif ! repo_abs="$(cd "$repo" && pwd -P)" || ! base_rev="$(git -C "$repo_abs" rev-parse --verify HEAD 2>"$work/err")"; then
    [ -s "$work/err" ] || echo "unable to resolve HEAD in $repo" >"$work/err"
    status=1
  else
    flake="git+file://${repo_abs}?rev=${base_rev}"
  fi
else
  case "$flake" in
    *\"* | *$'\n'* | *$'\r'*)
      echo "refusing flake reference with quotes or newlines" >"$work/err"
      status=2
      ;;
  esac
fi

if [ "$status" -eq 0 ]; then
  if [ "$kind" = nixos ]; then
    "${low_priority[@]}" timeout "$build_timeout" \
      nix build --print-out-paths --out-link "$root" --option builders '' "$flake#$attr" \
      >"$work/out" 2>"$work/err" || status=$?
  else
    "${low_priority[@]}" timeout "$build_timeout" \
      nix-instantiate --add-root "$root" --indirect \
      --expr "(builtins.getFlake \"$flake\").$attr" \
      >"$work/out" 2>"$work/err" || status=$?
  fi
fi
seconds=$(($(date +%s) - started))

if [ "$status" -eq 0 ]; then
  jq -cn --arg host "$host" --arg kind "$kind" --arg attr "$attr" --arg status "$ok_status" \
    --arg key "$path_key" --arg path "$(tail -n 1 "$work/out")" --arg root "$root" \
    --arg flake "$flake" --arg base_rev "$base_rev" \
    --argjson seconds "$seconds" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{host: $host, kind: $kind, attr: $attr, status: $status, ($key): $path,
      flake: $flake, base_rev: (if $base_rev == "" then null else $base_rev end),
      gcroot: $root, seconds: $seconds, finished_at: $at}'
else
  log "$host: $attr failed with status $status"
  tail -n "$max_log_lines" "$work/err" >"$work/tail"
  jq -cn --arg host "$host" --arg kind "$kind" --arg attr "$attr" --argjson exit "$status" \
    --arg flake "$flake" --arg base_rev "$base_rev" \
    --argjson seconds "$seconds" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --rawfile log "$work/tail" \
    '{host: $host, kind: $kind, attr: $attr, status: "failed", exit: $exit,
      flake: (if $flake == "" then null else $flake end),
      base_rev: (if $base_rev == "" then null else $base_rev end),
      seconds: $seconds, finished_at: $at,
      log_tail: ($log | split("\n") | map(select(length > 0)))}'
fi
