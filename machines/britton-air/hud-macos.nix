# britton-air's twin HUD: a calm sketchybar menu bar mirroring aspen3's
# Noctalia fleet cockpit, plus the palettes it opens.
#
#   fleet-cockpit-macos  bounded attention report (feeds the cockpit item)
#   onix-deck-pending-macos  the pending Decision Cards as onix-deck counts
#                        them (valid, unarchived, unsnoozed), shared by the
#                        cockpit, the Flow Shield and the palette
#   onix-jump-macos      choose/fzf palette over windows, sessions, repos,
#                        Kiln and Decision Cards
#   onix-deck-macos      the same palette limited to what is pending
#   onix-flow-macos      Flow Shield on/off/toggle/status
#   onix-hud-item        the sketchybar plugin behind every item
#   onix-doctor          the fleet health check (base profile's fleet-cli)
#
# Flow Shield and Decision Cards share aspen3's files under
# ~/.local/state/onix-flow and ~/.local/state/onix-deck. The scripts live in
# ./hud so shellcheck sees them as ordinary files; keymap-macos.nix binds
# onix-jump-macos (Alt+/) and onix-flow-macos toggle (Alt+Shift+F).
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
  aerospace = config.services.aerospace.package;
  sketchybar = config.services.sketchybar.package;
  onix-offload = config.onix.liquidCompute.package;
  rex = inputs.rex.packages.${system}.rex;
  barHeight = 32;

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
      aerospace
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
      aerospace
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
      sketchybar
    ];
    text = builtins.readFile ./hud/onix-flow-macos.sh;
  };

  onix-hud-item = pkgs.writeShellApplication {
    name = "onix-hud-item";
    runtimeInputs = [
      aerospace
      fleet-cockpit-macos
      onix-deck-macos
      onix-flow-macos
      onix-jump-macos
      onix-offload
      pkgs.coreutils
      pkgs.jq
      sketchybar
    ];
    text = builtins.readFile ./hud/onix-hud-item.sh;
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
        onix-hud-item
        onix-jump-macos
        ;
    };
    description = "HUD helper packages, shared with the AeroSpace key bindings.";
  };

  config = {
    services.sketchybar = {
      enable = true;
      config = ''
        #!${pkgs.bash}/bin/bash
        export ONIX_HUD_ITEM=${lib.getExe onix-hud-item}
        export ONIX_HUD_BAR_HEIGHT=${toString barHeight}
      ''
      + builtins.readFile ./hud/sketchybarrc.sh;
    };

    # sketchybar takes the menu bar's place; the native one slides in on hover.
    system.defaults.NSGlobalDomain._HIHideMenuBar = true;

    services.aerospace.settings = {
      # Tiled windows start below the bar.
      gaps.outer.top = barHeight;
      exec-on-workspace-change = [
        "/bin/bash"
        "-c"
        "${lib.getExe sketchybar} --trigger aerospace_workspace_change FOCUSED_WORKSPACE=$AEROSPACE_FOCUSED_WORKSPACE"
      ];
    };

    home-manager.users.brittonr = {
      # Ambient context (`onix-ctx`, `onix-ask`, `onix-taste`) and its
      # taste-distill workflow, as on every brittonr profile; the module's
      # systemd timer stays Linux-only.
      imports = [
        fleetCli
        ../../inventory/home-profiles/brittonr/base/ambient-context.nix
      ];
      home.packages = lib.attrValues config.onix.airHud.packages;
    };
  };
}
