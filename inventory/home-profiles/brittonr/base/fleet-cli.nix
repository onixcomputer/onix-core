# Fleet CLI — `onix-doctor` and `fx`/`fleet-attach` for every brittonr host.
#
# Hosts, Tailscale addresses, and doctor thresholds come from fleet.ncl; the
# scripts live in ./fleet-cli/ and receive that data as a generated preamble.
{
  inputs,
  lib,
  pkgs,
  ...
}:
let
  wasm = import "${inputs.self}/lib/wasm.nix" {
    plugins = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.wasm-plugins;
  };
  fleet = wasm.evalNickelFile ./fleet.ncl;
  hostNames = lib.attrNames fleet.hosts;
  q = lib.escapeShellArg;

  onix-doctor = pkgs.writeShellApplication {
    name = "onix-doctor";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      gawk
      gnugrep
      jq
    ];
    text = ''
      FLEET_PEERS=(${
        lib.concatMapStringsSep " " (name: q "${name} ${fleet.hosts.${name}.tailscaleIp}") hostNames
      })
      UNDERCLASS_URL=${q fleet.doctor.underclassUrl}
      DISK_WARN_PERCENT=${toString fleet.doctor.diskWarnPercent}
      ZFS_FRAG_WARN_PERCENT=${toString fleet.doctor.zfsFragWarnPercent}
      SWAP_WARN_MIB=${toString fleet.doctor.swapWarnMiB}
      MEM_AVAILABLE_WARN_PERCENT=${toString fleet.doctor.memAvailableWarnPercent}

    ''
    + builtins.readFile ./fleet-cli/onix-doctor.sh;
  };

  fleet-attach = pkgs.writeShellApplication {
    name = "fleet-attach";
    runtimeInputs = with pkgs; [
      coreutils
      fzf
      gawk
      jq
    ];
    text = ''
      FLEET_HOSTS=(${lib.concatMapStringsSep " " q hostNames})
      declare -A FLEET_USER=(${
        lib.concatMapStringsSep " " (name: "[${q name}]=${q fleet.hosts.${name}.sessionUser}") hostNames
      })

    ''
    + builtins.readFile ./fleet-cli/fleet-attach.sh;
  };

  # `fx` is the short name; both share one script.
  fx = pkgs.runCommand "fx" { } ''
    mkdir -p "$out/bin"
    ln -s ${lib.getExe fleet-attach} "$out/bin/fx"
  '';
in
{
  home.packages = [
    onix-doctor
    fleet-attach
    fx
  ];
}
