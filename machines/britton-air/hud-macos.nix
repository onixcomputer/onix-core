# britton-air's HUD helpers and palettes (paired with OmniWM's built-in
# workspace bar and native macOS menu bar):
#
#   fleet-cockpit-macos      bounded attention report (queries omniwmctl)
#   onix-deck-pending-macos  the pending Decision Cards as onix-deck counts
#                            them (valid, unarchived, unsnoozed), shared by the
#                            cockpit, the Flow Shield and the palette
#   onix-jump-macos          choose/fzf palette over OmniWM windows, sessions,
#                            repos, Kiln and Decision Cards
#   onix-deck-macos          the same palette limited to what is pending
#   onix-flow-macos          Flow Shield on/off/toggle/status
#   onix-doctor              the fleet health check (base profile's fleet-cli)
#
# Flow Shield and Decision Cards share aspen3's files under
# ~/.local/state/onix-flow and ~/.local/state/onix-deck. keymap-macos.nix binds
# onix-jump-macos (Option+/) and onix-flow-macos toggle (Option+Shift+F).
#
# r[impl onix.britton-air.twin-hud]
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  kiln = import ../../modules/kiln-fleet/lib.nix {
    inherit lib;
    inherit (inputs) self;
  };
  omniwm = config.onix.omniwm.package;
  onix-offload = config.onix.liquidCompute.package;
  rex = inputs.rex.packages.${system}.rex;
  rexNiri = pkgs.callPackage ../../pkgs/rex-niri { };
  trustedRemoteOpenHosts = "aspen3,britton-desktop,aspen1,aspen2,cproof-brittonr";
  portMeshPort = "18080";
  userHome = "/Users/brittonr";
  daemonPath = lib.concatStringsSep ":" [
    (lib.makeBinPath [
      omniwm
      pkgs.choose-gui
      pkgs.herdr
      pkgs.kitty
      rex
      rexNiri
    ])
    # Keep system /usr/bin/ssh ahead of any Nix store openssh so macOS Local
    # Network privacy permits LaunchAgent SSH tunnels to .local hosts.
    "/usr/bin"
    "/bin"
    "/usr/sbin"
    "/sbin"
    "/etc/profiles/per-user/brittonr/bin"
    "/run/current-system/sw/bin"
  ];

  # Rex servers and Kiln's Herdr sessions on the fleet, by tailnet SSH alias.
  # The Mac Pro runs the shared `rex` server behind its root-only key.
  fleetRex = {
    britton-desktop = "ssh://brittonr@britton-desktop";
    aspen3 = "ssh://brittonr@aspen3";
    aspen1 = "ssh://brittonr@aspen1";
    britton-mac-pro = "ssh://root@britton-mac-pro/run/rex/server.sock";
  };
  # Kiln's `kiln` Herdr session runs on every agent host that has slots.
  fleetHerdr = lib.genAttrs (lib.filter (host: kiln.agents.${host} != [ ]) kiln.agentHosts) (
    host: "brittonr@${host}"
  );
  pairs =
    attrs: lib.concatStringsSep " " (lib.mapAttrsToList (name: value: "${name}=${value}") attrs);

  onix-deck-pending-macos = pkgs.writeShellApplication {
    name = "onix-deck-pending-macos";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = builtins.readFile ./hud/onix-deck-pending-macos.sh;
  };

  fleet-cockpit-macos = pkgs.writeShellApplication {
    name = "fleet-cockpit-macos";
    runtimeInputs = [
      omniwm
      onix-offload
      pkgs.coreutils
      pkgs.curl
      pkgs.findutils
      pkgs.jq
      onix-deck-pending-macos
    ];
    text = ''
      export KILN_FLEET_SERVER="''${KILN_FLEET_SERVER:-${kiln.serverUrl}}"
    ''
    + builtins.readFile ./hud/fleet-cockpit-macos.sh;
  };

  onix-jump-macos = pkgs.writeShellApplication {
    name = "onix-jump-macos";
    runtimeInputs = [
      omniwm
      pkgs.choose-gui
      pkgs.coreutils
      pkgs.curl
      pkgs.findutils
      pkgs.fzf
      pkgs.gawk
      pkgs.herdr
      pkgs.jq
      onix-deck-pending-macos
      rex
      rexNiri
    ];
    text = ''
      export ONIX_JUMP_KITTY_APP="''${ONIX_JUMP_KITTY_APP:-${pkgs.kitty}/Applications/kitty.app}"
      export ONIX_FLEET_REX="''${ONIX_FLEET_REX:-${pairs fleetRex}}"
      export ONIX_FLEET_HERDR="''${ONIX_FLEET_HERDR:-${pairs fleetHerdr}}"
      export KILN_FLEET_SERVER="''${KILN_FLEET_SERVER:-${kiln.serverUrl}}"
      export KILN_CONSOLE_URL="''${KILN_CONSOLE_URL:-${kiln.consoleUrl}}"
    ''
    + builtins.readFile ./hud/onix-jump-macos.sh;
  };

  onix-deck-macos = pkgs.writeShellApplication {
    name = "onix-deck-macos";
    runtimeInputs = [ onix-jump-macos ];
    text = ''exec onix-jump-macos --deck "$@"'';
  };

  onix-flow-macos = pkgs.writeShellApplication {
    name = "onix-flow-macos";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      onix-deck-pending-macos
    ];
    text = builtins.readFile ./hud/onix-flow-macos.sh;
  };

  # fleet-cli.nix evaluates fleet.ncl with the host's own wasm plugins, which
  # the laptop's Nix cannot run; britton-air is always evaluated on
  # britton-desktop (AGENTS.md), so hand it the evaluator's plugins as
  # keymap-macos.nix does.
  fleetCli =
    {
      inputs,
      lib,
      pkgs,
      ...
    }:
    import ../../inventory/home-profiles/brittonr/base/fleet-cli.nix {
      inherit lib pkgs;
      inputs = inputs // {
        self = inputs.self // {
          packages = inputs.self.packages // {
            ${system} = inputs.self.packages.${system} // {
              inherit (inputs.self.packages.x86_64-linux) wasm-plugins;
            };
          };
        };
      };
    };
in
{
  options.onix.airHud.packages = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    internal = true;
    readOnly = true;
    default = {
      inherit
        fleet-cockpit-macos
        onix-deck-macos
        onix-deck-pending-macos
        onix-flow-macos
        onix-jump-macos
        ;
      rex-niri = rexNiri;
    };
    description = "HUD helper packages, shared with the OmniWM key bindings.";
  };

  config = {
    # Restore the native macOS menu bar now that SketchyBar is retired in favor
    # of OmniWM's built-in workspace bar positioned below the menu bar.
    system.defaults.NSGlobalDomain._HIHideMenuBar = false;

    home-manager.users.brittonr = {
      # Ambient context (`onix-ctx`, `onix-ask`, `onix-taste`) and its
      # taste-distill workflow, as on every brittonr profile; the module's
      # systemd timer stays Linux-only.
      imports = [
        fleetCli
        ../../inventory/home-profiles/brittonr/base/ambient-context.nix
      ];
      home.packages = lib.attrValues config.onix.airHud.packages;

      home.sessionVariables = {
        REX_NIRI_TERMINAL = "${pkgs.kitty}/bin/kitty";
        REX_NIRI_ALLOW_REMOTE_OPEN = trustedRemoteOpenHosts;
        REX_NIRI_PORT_MESH_PORT = portMeshPort;
      };

      launchd.agents.rex-fleet-tunnels = {
        enable = true;
        config = {
          ProgramArguments = [
            (lib.getExe' rexNiri "rex-niri")
            "tunnels"
          ];
          RunAtLoad = true;
          KeepAlive = true;
          ThrottleInterval = 5;
          WorkingDirectory = userHome;
          EnvironmentVariables = {
            HOME = userHome;
            PATH = daemonPath;
          };
          StandardOutPath = "${userHome}/Library/Logs/rex-fleet-tunnels.log";
          StandardErrorPath = "${userHome}/Library/Logs/rex-fleet-tunnels.err.log";
        };
      };

      launchd.agents.rex-niri-daemon = {
        enable = true;
        config = {
          ProgramArguments = [
            (lib.getExe' rexNiri "rex-niri")
            "daemon"
          ];
          RunAtLoad = true;
          KeepAlive = true;
          ThrottleInterval = 3;
          WorkingDirectory = userHome;
          EnvironmentVariables = {
            HOME = userHome;
            PATH = daemonPath;
            REX_NIRI_TERMINAL = "${pkgs.kitty}/bin/kitty";
            REX_NIRI_ALLOW_REMOTE_OPEN = trustedRemoteOpenHosts;
            REX_NIRI_PORT_MESH_PORT = portMeshPort;
          };
          StandardOutPath = "${userHome}/Library/Logs/rex-niri-daemon.log";
          StandardErrorPath = "${userHome}/Library/Logs/rex-niri-daemon.err.log";
        };
      };
    };
  };
}
