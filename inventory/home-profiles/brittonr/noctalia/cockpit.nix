# Fleet & attention cockpit helpers.
#
#   fleet-cockpit-status  bounded attention report (feeds the bar plugin),
#                         including the onix-deck queue and flow shield state
#   onix-jump             one palette over windows, sessions, repos and Kiln
#   onix-voice-capture    dictate or type a note, then route it to the
#                         clipboard, Mneme or the swarm
#
# The scripts live in ./cockpit so shellcheck sees them as ordinary files;
# plugins.nix wires fleet-cockpit-status, onix-jump and onix-deck (deck.nix)
# into the bar plugin, and lib/niri-keybinds.ncl binds onix-jump,
# onix-voice-capture, onix-deck and onix-flow.
{
  config,
  lib,
  pkgs,
  osConfig ? null,
  ...
}:
let
  earwigPackage =
    if osConfig != null && (osConfig.services.earwig.enable or false) then
      osConfig.services.earwig.package
    else
      null;

  fleet-cockpit-status = pkgs.writeShellApplication {
    name = "fleet-cockpit-status";
    runtimeInputs = [
      config.onix.deck.packages.onix-deck
      pkgs.coreutils
      pkgs.gawk
      pkgs.jq
      pkgs.systemd
    ];
    text = builtins.readFile ./cockpit/fleet-cockpit-status.sh;
  };

  onix-jump = pkgs.writeShellApplication {
    name = "onix-jump";
    runtimeInputs = [
      config.onix.rexNiri.packages.rex-niri
      pkgs.coreutils
      pkgs.findutils
      pkgs.fuzzel
      pkgs.gawk
      pkgs.jq
      pkgs.libnotify
      pkgs.util-linux
      pkgs.xdg-utils
    ];
    text = ''
      export ONIX_JUMP_TERMINAL="''${ONIX_JUMP_TERMINAL:-${config.apps.terminal.command}}"
    ''
    + builtins.readFile ./cockpit/onix-jump.sh;
  };

  onix-voice-capture = pkgs.writeShellApplication {
    name = "onix-voice-capture";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.fuzzel
      pkgs.gnused
      pkgs.libnotify
      pkgs.pipewire
      pkgs.util-linux
      pkgs.wl-clipboard
    ]
    ++ lib.optional (earwigPackage != null) earwigPackage;
    text = builtins.readFile ./cockpit/onix-voice-capture.sh;
  };
in
{
  options.onix.cockpit.packages = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    internal = true;
    readOnly = true;
    default = {
      inherit fleet-cockpit-status onix-jump onix-voice-capture;
    };
    description = "Cockpit helper packages, shared with the Noctalia plugin wiring.";
  };

  config.home.packages = [
    fleet-cockpit-status
    onix-jump
    onix-voice-capture
  ];
}
