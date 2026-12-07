#!/usr/bin/env bash
# Deploy britton-air (nix-darwin) from a host whose Nix has builtins.wasm.
#
# britton-air's own Nix cannot evaluate this flake (lib/wasm.nix needs the
# wasm-enabled fork, which shared-nix.nix keeps off Darwin), so
# `clan machines update britton-air` does not work. This script runs the
# AGENTS.md procedure end to end:
#
#   1. evaluate the system derivation here;
#   2. copy the derivation closure to the laptop (`nix copy --derivation`);
#   3. realise it on the laptop (`nix-store --realise`);
#   4. upload Clan secret vars, when the machine declares any;
#   5. `nix-env --set` the system profile and run `<system>/activate`.
#
# The laptop is reached over Tailscale by default, so it deploys from
# anywhere. Unless --no-claim is given, the whole run holds the Kiln claim
# `britton-air system` through `kiln-fleet hold`. If activation fails, the
# previous system profile is restored and re-activated.
#
# r[impl onix.britton-air.deploy-script]
set -euo pipefail

machine=britton-air
default_target=root@100.70.100.40
system_profile=/nix/var/nix/profiles/system
remote_bin=/run/current-system/sw/bin
claim_scope="${machine} system"
claim_lease_minutes=30

usage() {
  cat <<EOF
usage: $(basename "$0") [--target USER@HOST] [--flake DIR] [--dry-run] [--no-claim]

  --target USER@HOST  SSH destination (default: ${default_target}, the
                      laptop's tailnet address; LAN: root@192.168.1.60)
  --flake DIR         onix-core checkout to deploy (default: this script's)
  --dry-run           evaluate and print the plan; touch nothing remote
  --no-claim          skip the Kiln claim (only when Kiln is unreachable and
                      a fallback CLAIM is posted to bots.claims by hand)
EOF
}

target=$default_target
flake=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
dry_run=0
claim=1
original_args=("$@")
while (($#)); do
  case $1 in
  --target)
    target=${2:?--target needs USER@HOST}
    shift 2
    ;;
  --flake)
    flake=${2:?--flake needs a directory}
    shift 2
    ;;
  --dry-run)
    dry_run=1
    shift
    ;;
  --no-claim)
    claim=0
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    echo "unknown argument: $1" >&2
    usage >&2
    exit 2
    ;;
  esac
done

log() { printf '==> %s\n' "$*" >&2; }

# Hold the machine claim for the whole run; `kiln-fleet hold` renews it while
# this script runs and releases it when the script exits.
if ((claim && ! dry_run)) && [[ -z ${DEPLOY_BRITTON_AIR_CLAIMED:-} ]]; then
  if ! command -v kiln-fleet >/dev/null; then
    echo "kiln-fleet not found; claim '${claim_scope}' first or pass --no-claim" >&2
    exit 1
  fi
  log "claiming '${claim_scope}' for ${claim_lease_minutes}m"
  exec kiln-fleet hold \
    --scope "$claim_scope" \
    --tool deploy-britton-air \
    --session "deploy-britton-air on $(hostname), pid $$" \
    --purpose "deploy ${machine} from $(git -C "$flake" rev-parse --short HEAD 2>/dev/null || echo "$flake")" \
    --lease-minutes "$claim_lease_minutes" \
    -- env DEPLOY_BRITTON_AIR_CLAIMED=1 "${BASH_SOURCE[0]}" "${original_args[@]}"
fi

# Keep Clan generator scripts alive while this runs (AGENTS.md, Clan deploys).
export NIX_CONFIG="${NIX_CONFIG:+${NIX_CONFIG}
}min-free = 0
max-free = 0"

ssh_opts=(
  -o BatchMode=yes
  -o ConnectTimeout=10
  -o ServerAliveInterval=30
  -o ServerAliveCountMax=3
  -o StrictHostKeyChecking=accept-new
  -o ControlMaster=no
  -o ControlPath=none
)
export NIX_SSHOPTS="${ssh_opts[*]}"
# shellcheck disable=SC2029 # the command is quoted for the remote shell
remote() { ssh "${ssh_opts[@]}" "$target" "$@"; }
# Quote each argument for the remote shell.
remote_q() { remote "$(printf '%q ' "$@")"; }

config_attr="${flake}#darwinConfigurations.${machine}.config"

log "evaluating ${machine} in ${flake}"
# shellcheck disable=SC2016 # Nix expression, not shell
plan=$(nix eval --json "$config_attr" --apply '
  config:
  let
    generators = config.clan.core.vars.generators;
    deploysSecret = generator:
      !generator.share
      && builtins.any (file: file.secret && (file.deploy or true))
        (builtins.attrValues generator.files);
  in
  {
    drv = config.system.build.toplevel.drvPath;
    out = config.system.build.toplevel.outPath;
    secretGenerators = builtins.filter (name: deploysSecret generators.${name})
      (builtins.attrNames generators);
    secretUploadDirectory = config.clan.core.vars.sops.secretUploadDirectory;
  }')
drv=$(jq -r .drv <<<"$plan")
system=$(jq -r .out <<<"$plan")
secret_generators=$(jq -r '.secretGenerators | join(" ")' <<<"$plan")
upload_dir=$(jq -r .secretUploadDirectory <<<"$plan")

cat >&2 <<EOF
    target:            ${target}
    derivation:        ${drv}
    system:            ${system}
    secret generators: ${secret_generators:-none}
EOF

if ((dry_run)); then
  log "dry run: nothing copied or activated"
  exit 0
fi

store="ssh-ng://${target}?remote-program=${remote_bin}/nix-daemon"
log "copying the derivation closure to ${target}"
nix copy --derivation --to "$store" "$drv"

log "realising ${drv} on ${target}"
built=$(remote_q "${remote_bin}/nix-store" --realise "$drv" | tail -n 1)
if [[ $built != "$system" ]]; then
  echo "realised ${built:-nothing}, expected ${system}" >&2
  exit 1
fi

if [[ -n $secret_generators ]]; then
  command -v clan >/dev/null || {
    echo 'clan not found; run from `nix develop` to upload secret vars' >&2
    exit 1
  }
  log "uploading secret vars (${secret_generators}) to ${upload_dir}"
  # `clan vars upload` only dials the inventory deploy target, so populate the
  # vars locally and install them the way Clan does: root-owned, dirs 0700,
  # files 0400, replacing the previous upload.
  vars_dir=$(mktemp -d)
  trap 'rm -rf "$vars_dir"' EXIT
  (cd "$flake" && clan vars upload "$machine" --directory "$vars_dir")
  find "$vars_dir" -mindepth 1 -type d -exec chmod 0700 {} +
  find "$vars_dir" -type f -exec chmod 0400 {} +
  # shellcheck disable=SC2016 # expands in the remote bash
  tar -C "$vars_dir" --owner=0 --group=0 --numeric-owner -czf - . |
    remote_q bash -c 'install -d -m 0700 "$0" && find "$0" -mindepth 1 -delete && tar -C "$0" -xzf -' "$upload_dir"
else
  log "${machine} declares no secret vars; nothing to upload"
fi

previous=$(remote_q readlink -f "$system_profile")
log "switching ${system_profile}: ${previous} -> ${system}"
remote_q "${remote_bin}/nix-env" -p "$system_profile" --set "$system"
if ! remote_q "${system}/activate"; then
  log "activation failed; restoring ${previous}"
  remote_q "${remote_bin}/nix-env" -p "$system_profile" --set "$previous"
  remote_q "${previous}/activate"
  exit 1
fi

log "activated ${system}"
cat >&2 <<EOF
    roll back with:
      ssh ${target} '${remote_bin}/nix-env -p ${system_profile} --set ${previous} && ${previous}/activate'
EOF
