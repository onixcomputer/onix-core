# Liquid compute on britton-air: battery-aware offload to the headless fleet.
#
#   onix-offload  run a command on britton-desktop (x86_64-linux: cargo, omp
#                 swarms, nix evaluation) or britton-mac-pro (aarch64-linux,
#                 MLX) while on battery, locally on AC or when offline
#   offload       short name for onix-offload
#   ocargo        cargo through onix-offload, inside the repository's direnv
#   onx           nix through onix-offload
#   oomp          omp through onix-offload
#
# The targets are the tailnet SSH aliases from configuration.nix, so the
# remote runs reuse their multiplexed connection, keys and pinned host keys.
# The script lives in ./hud so shellcheck sees it as an ordinary file.
#
# r[impl onix.britton-air.liquid-offload]
{
  config,
  lib,
  pkgs,
  ...
}:
let
  hosts = {
    x86_64-linux = "britton-desktop";
    aarch64-linux = "britton-mac-pro";
  };
  # The Mac Pro's operator key is `restrict`ed: commands only, no PTY.
  noPtyHosts = [ hosts.aarch64-linux ];

  onix-offload = pkgs.writeShellApplication {
    name = "onix-offload";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.gnugrep
      pkgs.gnutar
      pkgs.jq
    ];
    text = ''
      export ONIX_OFFLOAD_X86_HOST="''${ONIX_OFFLOAD_X86_HOST:-${hosts.x86_64-linux}}"
      export ONIX_OFFLOAD_ARM_HOST="''${ONIX_OFFLOAD_ARM_HOST:-${hosts.aarch64-linux}}"
      export ONIX_OFFLOAD_NOPTY_HOSTS="''${ONIX_OFFLOAD_NOPTY_HOSTS:-${lib.concatStringsSep " " noPtyHosts}}"
    ''
    + builtins.readFile ./hud/onix-offload.sh;
  };

  wrapper =
    name: args:
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [ onix-offload ];
      text = ''exec onix-offload ${lib.escapeShellArgs args} "$@"'';
    };
in
{
  options.onix.liquidCompute.package = lib.mkOption {
    type = lib.types.package;
    internal = true;
    readOnly = true;
    default = onix-offload;
    description = "onix-offload, shared with the menu bar HUD's power item.";
  };

  config = {
    assertions = [
      {
        assertion = lib.all (host: config.home-manager.users.brittonr.programs.ssh.settings ? ${host}) (
          lib.attrValues hosts
        );
        message = "liquid-compute: every offload target needs a tailnet SSH alias in configuration.nix";
      }
    ];

    home-manager.users.brittonr.home.packages = [
      onix-offload
      (wrapper "offload" [ ])
      (wrapper "ocargo" [
        "--direnv"
        "--"
        "cargo"
      ])
      (wrapper "onx" [
        "--"
        "nix"
      ])
      (wrapper "oomp" [
        "--"
        "omp"
      ])
    ];
  };
}
