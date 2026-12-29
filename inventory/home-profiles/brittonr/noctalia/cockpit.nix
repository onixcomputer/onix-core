# Fleet & attention cockpit helpers.
#
#   fleet-cockpit-status  bounded attention report (feeds the bar plugin),
#                         including the onix-deck queue and flow shield state
#   onix-jump             one palette over windows, sessions, repos and Kiln
#   onix-voice-capture    dictate or type a note, then route it to the
#                         clipboard, Mneme or the swarm
#   onix-menu             unified OnixOS command palette driven by
#                         cockpit/onix-cockpit.ncl (pure Nushell)
#   onix-keys             dynamic searchable & actionable Niri keybind cheatsheet
#                         driven by lib/niri-keybinds.ncl (pure Nushell)
#
# The scripts live in ./cockpit so linters see them as ordinary files;
# plugins.nix wires fleet-cockpit-status, onix-jump, onix-menu, onix-keys,
# onix-theme (onix-theme.nix), and onix-deck (deck.nix) into the bar plugin,
# and lib/niri-keybinds.ncl binds the cockpit chords.
{
  config,
  inputs,
  lib,
  pkgs,
  osConfig ? null,
  ...
}:
let
  plugins = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.wasm-plugins;
  wasm = import "${inputs.self}/lib/wasm.nix" { inherit plugins; };

  hostName = if osConfig == null then "" else osConfig.networking.hostName or "";
  brightnessTarget = if hostName == "aspen3" then "eDP-1" else "current";

  earwigPackage =
    if osConfig != null && (osConfig.services.earwig.enable or false) then
      osConfig.services.earwig.package
    else
      null;

  niriPkg =
    if (inputs ? niri) && (inputs.niri.packages ? ${pkgs.stdenv.hostPlatform.system}) then
      inputs.niri.packages.${pkgs.stdenv.hostPlatform.system}.niri
    else
      null;

  cockpitManifestData = wasm.evalNickelFile ./cockpit/onix-cockpit.ncl;
  cockpitManifestJson = pkgs.writeText "onix-cockpit-manifest.json" (
    builtins.toJSON cockpitManifestData
  );

  niriKeybindsJson = pkgs.writeText "onix-niri-keybinds.json" (
    import ./lib/niri-keybinds.nix {
      inherit
        inputs
        config
        pkgs
        brightnessTarget
        earwigPackage
        ;
      format = "json";
    }
  );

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

  onix-keys = pkgs.writers.writeNuBin "onix-keys" {
    makeWrapperArgs = [
      "--set-default"
      "ONIX_KEYS_SELF"
      "${builtins.placeholder "out"}/bin/onix-keys"
      "--set-default"
      "ONIX_NIRI_KEYBINDS_JSON"
      "${niriKeybindsJson}"
      "--set-default"
      "ONIX_KEYBIND_TERMINAL"
      "${config.apps.terminal.name}"
      "--set-default"
      "ONIX_KEYBIND_BROWSER"
      "${config.apps.browser.name}"
      "--set-default"
      "ONIX_KEYBIND_FILE_MANAGER"
      "${config.apps.fileManager.name}"
      "--set-default"
      "ONIX_KEYBIND_SYSMON"
      "${config.apps.sysmon.name}"
      "--set-default"
      "ONIX_KEYBIND_BRIGHTNESS_TARGET"
      "${brightnessTarget}"
      "--suffix"
      "PATH"
      ":"
      (lib.makeBinPath (
        [
          pkgs.coreutils
          pkgs.fuzzel
          pkgs.libnotify
          pkgs.systemd
          pkgs.util-linux
          pkgs.wl-clipboard
        ]
        ++ lib.optional (niriPkg != null) niriPkg
      ))
    ];
  } ./cockpit/onix-keys.nu;

  onix-menu = pkgs.writers.writeNuBin "onix-menu" {
    makeWrapperArgs = [
      "--set-default"
      "ONIX_MENU_SELF"
      "${builtins.placeholder "out"}/bin/onix-menu"
      "--set-default"
      "ONIX_COCKPIT_MANIFEST"
      "${cockpitManifestJson}"
      "--set-default"
      "ONIX_NIRI_KEYBINDS_JSON"
      "${niriKeybindsJson}"
      "--set-default"
      "ONIX_MENU_TERMINAL"
      "${config.apps.terminal.command}"
      "--suffix"
      "PATH"
      ":"
      (lib.makeBinPath (
        [
          pkgs.coreutils
          pkgs.fuzzel
          pkgs.git
          pkgs.jq
          pkgs.libnotify
          pkgs.procps
          pkgs.systemd
          pkgs.util-linux
          pkgs.wl-clipboard
          config.onix.theme.package
          onix-keys
          onix-jump
          onix-voice-capture
          config.onix.deck.packages.onix-deck
          config.onix.deck.packages.onix-flow
        ]
        ++ lib.optional (niriPkg != null) niriPkg
      ))
    ];
  } ./cockpit/onix-menu.nu;
in
{
  options.onix.cockpit.packages = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    internal = true;
    readOnly = true;
    default = {
      inherit
        fleet-cockpit-status
        onix-jump
        onix-voice-capture
        onix-menu
        onix-keys
        ;
    };
    description = "Cockpit helper packages, shared with the Noctalia plugin wiring.";
  };

  config = {
    home.packages = [
      fleet-cockpit-status
      onix-jump
      onix-voice-capture
      onix-menu
      onix-keys
    ];

    xdg.configFile = {
      "onix/cockpit-manifest.json".source = cockpitManifestJson;
      "onix/niri-keybinds.json".source = niriKeybindsJson;
    };
  };
}
