# Clan vars generators on each cohort guest (docs/molten-raft-cohort.md):
#
#   molten-cohort-node      this guest's probe.key and transport.key (deployed
#                           to this guest) and their public entries
#   molten-cohort-operator  shared by every guest: the coordination
#                           operator.key (deployed) and its public entry
#
# Keys are raw 32-byte Ed25519 seeds stored as JSON byte arrays; public
# entries are `{"bytes": [...], "hex": "..."}` (ed25519-key.py).
cohort:
{ pkgs, ... }:
let
  keygen = import ./keygen.nix pkgs;
  public.secret = false;
in
{
  clan.core.vars.generators = {
    ${cohort.nodeGenerator} = {
      files = {
        "probe.key" = { };
        "transport.key" = { };
        "probe.entry.json" = public;
        "transport.entry.json" = public;
      };
      script = ''
        ${keygen} --secret "$out/probe.key" --entry "$out/probe.entry.json"
        ${keygen} --secret "$out/transport.key" --entry "$out/transport.entry.json"
      '';
    };
    ${cohort.operatorGenerator} = {
      share = true;
      files = {
        "operator.key" = { };
        "operator.entry.json" = public;
      };
      script = ''
        ${keygen} --secret "$out/operator.key" --entry "$out/operator.entry.json"
      '';
    };
  };
}
