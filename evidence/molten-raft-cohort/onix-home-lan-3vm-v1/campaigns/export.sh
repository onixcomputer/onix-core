#!/usr/bin/env bash
# Export every `molten.live-cohort-campaign.v1` selection of `deployment.ncl` to
# `selections/<name>.json`, after recomputing each deployed digest the record states from its
# store path. Needs nickel, jq and b3sum, and resolves Aspen's Nickel sources from the `molten`
# input this repository's flake.lock pins:
#
#   nix shell nixpkgs#nickel nixpkgs#jq nixpkgs#b3sum -c evidence/molten-raft-cohort/onix-home-lan-3vm-v1/campaigns/export.sh
#
# Then admit each selection without contacting any host:
#
#   molten reliability campaign --config selections/<name>.json --out <empty dir> --dry-run
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(git -C "$here" rev-parse --show-toplevel)
rev=$(jq -er .nodes.molten.locked.rev "$repo/flake.lock")
aspen=$(nix flake prefetch --json "git+ssh://git@github.com/brittonr/aspen.git?rev=$rev" | jq -er .storePath)
nickel() { command nickel "$@" -I "$aspen"; }
binding=/nix/store/8qkwsls0q17lbbchbq9hhvfrb7bla81j-molten-node-source-binding-v2
cohort=/nix/store/g3sqdvrqmy2g40brzs1c7788nnfyrrfv-molten-raft-cohort.json
checker=/nix/store/h1bfdpnhhz4cvr728qnc2mq1hfw5yxba-semantic-history-contract-0.1.0-ec8aa799/bin/semantic-history-contract
# onix-core `inputs.molten-checker.outPath` (OnixOS 05fe8ac801bfdb9c852f075376fec9afe9877fa2).
onixos=/nix/store/6wc87zic44l9qgfx4rzsqcd7ycssljfc-source

b3() { printf 'blake3:%s' "$(b3sum --no-names "$1")"; }
b3_stdin() { printf 'blake3:%s' "$(b3sum --no-names -)"; }

deployment=$(nickel export --format json "$here/deployment.ncl" --field no_fault)
field() { jq -er "$1" <<<"$deployment"; }
expect() {
  if [ "$2" != "$3" ]; then
    echo "deployment.ncl $1 is $2, the deployed value is $3" >&2
    exit 1
  fi
}

# The per-member coordination settings, in nix/live-reliability/campaign.nix's shape (builtins.toJSON).
settings() {
  jq -jcS '.workload.group as $g | .members as $m | [$m[] | . as $s | {key: .name, value: {group_id: $g,
    peers: [$m[] | select(.name != $s.name) | {node_id, address: .peer_addr}], client_bind_addr,
    public_endpoint: .endpoint}}] | from_entries' "$cohort"
}

expect source_binding_ref "$(field .source_binding_ref)" "$(b3 "$binding/binding.json")"
expect source_binding_ref "$(field .source_binding_ref)" "$(jq -er .source_binding_ref "$cohort")"
expect product_executable "$(field .product_executable)" "$(b3 "$binding/bin/molten")"
expect product_executable "$(field .product_executable)" "$(jq -er .executable_ref "$binding/binding.json")"
expect checker.executable_blake3 "$(field .checker.executable_blake3)" "$(b3 "$checker")"
expect cohort_run_id "$(field .cohort_run_id)" "$(jq -er .run_id "$cohort")"
expect identities.molten-build "$(field '.identities["molten-build"]')" "$(b3 "$binding/binding.json")"
expect identities.deployment "$(field .identities.deployment)" "$(b3 "$cohort")"
expect identities.onixos-native-service "$(field '.identities["onixos-native-service"]')" "$(b3 "$onixos/modules/molten-node.ncl")"
expect identities.service-profile "$(field '.identities["service-profile"]')" "$(settings | b3_stdin)"
expect identities.artifact "$(field .identities.artifact)" "$(b3 "$binding/bin/molten")"
expect profile "$(jq -cS .profile <<<"$deployment")" "$(jq -cS .workload "$cohort")"
expect endpoints "$(jq -c '[.hosts[].endpoint]' <<<"$deployment")" "$(jq -c '[.members[].endpoint]' "$cohort")"
expect nodes "$(jq -c '[.hosts[].node]' <<<"$deployment")" "$(jq -c '[.members[].node_id]' "$cohort")"

mkdir -p "$here/selections"
all=$(nickel export --format json "$here/deployment.ncl")
for key in $(jq -r 'keys[]' <<<"$all"); do
  name=${key//_/-}
  selection=$(jq --arg key "$key" '.[$key]' <<<"$all")
  # Only the snapshot catch-up selection names another workload (see deployment.ncl).
  if [ "$key" != snapshot_catch_up ]; then
    expect "$key.profile" "$(jq -cS .profile <<<"$selection")" "$(jq -cS .workload "$cohort")"
  fi
  printf '%s\n' "$selection" > "$here/selections/$name.json"
  echo "selections/$name.json"
done
