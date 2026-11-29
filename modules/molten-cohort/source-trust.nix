# `source-gate-trust.json` (`molten-node-source-trust-v1`) for the pinned
# Aspen binding, as Aspen's scripts/live-reliability-sign-binding.py writes
# it, but without generating a key: it names the committed public half of the
# molten-source-signer clan var. The operator signs the binding store path
# with the secret half once per pinned revision (docs/molten-raft-cohort.md),
# and Molten's startup source gate verifies that signature with `nix`.
# The file is public; it selects trust and grants no authority.
{
  pkgs,
  lib,
  binding,
  verifier,
  publicKey,
}:
pkgs.runCommand "molten-source-gate-trust.json"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.b3sum
    ];
  }
  ''
    b3() { printf 'blake3:%s' "$(b3sum --no-names "$1")"; }
    jq -cn \
      --arg nix ${verifier}/bin/nix \
      --arg output ${binding} \
      --arg public_key ${lib.escapeShellArg publicKey} \
      --arg binding_ref "$(b3 ${binding}/binding.json)" \
      --arg policy_ref "$(b3 ${binding}/policy)" \
      --arg profile_ref "$(b3 ${binding}/profile)" \
      '{schema: "molten-node-source-trust-v1", nix: $nix, output: $output, public_key: $public_key,
        selection: {binding_ref: $binding_ref, policy_ref: $policy_ref, profile_ref: $profile_ref}}' \
      > "$out"
  ''
