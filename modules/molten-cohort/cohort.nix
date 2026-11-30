# The deployed `molten.live-cohort.v1` document (Aspen
# src/reliability/service/recipe/cohort.rs), built at build time, not
# evaluation time, so no import-from-derivation is needed.
#
# The workload is the profile Aspen's config/live-reliability/campaign.ncl
# exports for the cohort's three public endpoints, under the identities
# nix/live-reliability/campaign.nix measures: the binding's executable as
# generator and adapter, the pinned register checker as model, and the fixed
# client outcome document. Every node refuses requests whose profile differs
# from this signed workload, so it selects which campaign plan can run.
{
  pkgs,
  lib,
  cohort,
  binding,
  checker,
  nickel,
  moltenSource,
}:
let
  inherit (cohort) policy;
  inputs = builtins.toJSON { inherit (cohort) endpoints; };
  members = builtins.toJSON cohort.cohortMembers;
in
pkgs.runCommand "molten-raft-cohort.json"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.b3sum
      nickel
    ];
    inherit inputs members;
    passAsFile = [
      "inputs"
      "members"
    ];
  }
  ''
    b3() { printf 'blake3:%s' "$(b3sum --no-names "$1")"; }
    cp "$inputsPath" inputs.json
    executable=$(jq -er .executable_ref ${binding}/binding.json)
    model=$(b3 ${checker}/bin/semantic-history-contract)
    outcome="blake3:$(printf '%s' 'onixos.live-client.v1 ok-fail-info-pending' | b3sum --no-names)"
    jq -n --arg executable "$executable" --arg model "$model" --arg outcome "$outcome" \
      '{generator_ref: $executable, adapter_ref: $executable, model_ref: $model, outcome_ref: $outcome}' \
      > identities.json
    cat > main.ncl <<EOF
    ((import "${moltenSource}/config/live-reliability/campaign.ncl")
      ((import "$PWD/inputs.json") & { identities = import "$PWD/identities.json" })).${policy.workload}
    EOF
    nickel export --format json main.ncl > workload.json
    jq -n \
      --arg run_id ${lib.escapeShellArg policy.runId} \
      --arg extension_id ${lib.escapeShellArg policy.extensionId} \
      --arg source_binding_ref "$(b3 ${binding}/binding.json)" \
      --slurpfile workload workload.json \
      --argjson tick_ms ${toString policy.tickMs} \
      --argjson grant_lifetime_ms ${toString policy.grantLifetimeMs} \
      --slurpfile members "$membersPath" \
      '{schema: "molten.live-cohort.v1", run_id: $run_id, extension_id: $extension_id,
        source_binding_ref: $source_binding_ref, workload: $workload[0], tick_ms: $tick_ms,
        grant_lifetime_ms: $grant_lifetime_ms, members: $members[0]}' > "$out"
  ''
