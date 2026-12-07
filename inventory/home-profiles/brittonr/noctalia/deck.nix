# Ephemeral decision deck and flow-state shield.
#
#   onix-deck  keyboard-first triage of decision cards (staged local cards,
#              Kiln decisions, swarm gate events, onix-doctor alerts); the TUI
#              exits at inbox zero so its window vanishes
#   onix-flow  flow shield: Do Not Disturb, a calm cockpit glyph, and a
#              three-bullet Return Brief when the shield drops
#
# The programs live in ./deck so py_compile, flake8 and shellcheck see them
# as ordinary files. cockpit.nix feeds the deck count and flow state into
# fleet-cockpit-status, plugins.nix points the bar plugin's click at the deck,
# and lib/niri-keybinds.ncl binds Mod+D (deck) and Mod+Shift+F (flow shield).
#
# Shared state (other tools read and write the same files):
#   ~/.local/state/onix-deck/cards/*.json            staged decision cards
#   ~/.local/state/onix-flow/state.json              flow shield state
#   ~/.local/state/onix-mneme/taste-events.jsonl     approve/reject/override log
{
  config,
  lib,
  pkgs,
  ...
}:
let
  onix-deck-unwrapped = pkgs.writers.writePython3Bin "onix-deck" {
    # Long argv and message lines read better unwrapped.
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./deck/onix-deck.py);

  onix-deck = pkgs.writeShellApplication {
    name = "onix-deck";
    # Kiln, swarm-news, onix-doctor, Earwig, tuicr and Rex/Herdr come from the
    # user profile; each source and action degrades when its tool is absent.
    runtimeInputs = [
      pkgs.bat
      pkgs.less
      pkgs.libnotify
      pkgs.pipewire
      pkgs.xdg-utils
    ];
    text = ''
      export ONIX_DECK_TERMINAL="''${ONIX_DECK_TERMINAL:-${config.apps.terminal.command}}"
      export ONIX_DECK_SELF="''${ONIX_DECK_SELF:-$0}"
      exec ${lib.getExe onix-deck-unwrapped} "$@"
    '';
  };

  onix-flow = pkgs.writeShellApplication {
    name = "onix-flow";
    runtimeInputs = [
      onix-deck
      pkgs.coreutils
      pkgs.curl
      pkgs.gawk
      pkgs.gnugrep
      pkgs.jq
      pkgs.libnotify
      pkgs.systemd
    ];
    text = builtins.readFile ./deck/onix-flow.sh;
  };
in
{
  options.onix.deck.packages = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    internal = true;
    readOnly = true;
    default = {
      inherit onix-deck onix-flow;
    };
    description = "Decision deck and flow shield packages, shared with the cockpit wiring.";
  };

  config.home.packages = [
    onix-deck
    onix-flow
  ];
}
