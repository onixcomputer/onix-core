# OmniWM v0.9.0 Niri-style scrolling WM on britton-air — thin stub over
# omniwm-keybinds.ncl.
#
# Replaces AeroSpace + SketchyBar with OmniWM (native Apple Silicon, macOS 26+,
# Niri scrolling columns, built-in workspace bar, Luau settings/init, and
# omniwmctl IPC). Layout geometry, focus-follows-mouse, warp-to-focus, preset
# column widths, Onix #ff6600 focus border, Niri trackpad gestures, and all
# chords are projected from the shared base Nickel modules so britton-air feels
# like aspen3's Niri.
#
# OmniWM needs the Accessibility permission, granted once in System
# Settings → Privacy & Security → Accessibility for /Applications/Nix Apps/OmniWM.app.
#
# r[impl onix.britton-air.omniwm-keymap]
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # britton-air's own Nix has no builtins.wasm, so this flake is evaluated on
  # britton-desktop (AGENTS.md); use the evaluator's plugins, as
  # niri-keybinds.nix does.
  wasm = import "${inputs.self}/lib/wasm.nix" {
    plugins = inputs.self.packages.x86_64-linux.wasm-plugins;
  };
  data = wasm.evalNickelFile ./omniwm-keybinds.ncl;

  # Bump pinned nixpkgs omniwm (0.7.6) to v0.9.0 for Luau settings/init.luau,
  # Niri layout undo/redo, and IPC protocol 23. Unpacked with bsdtar via
  # nixpkgs' derivation so Apple notarization and Developer ID signing stay intact.
  omniwm = pkgs.omniwm.overrideAttrs (_: {
    version = "0.9.0";
    src = pkgs.fetchurl {
      url = "https://github.com/OmniNull/OmniWM/releases/download/v0.9.0/OmniWM-v0.9.0.zip";
      hash = "sha256-yASw8mAXBvRs58Ue3xcy1Kjh4R0INDnNnsOZqyqCkVc=";
    };
  });

  terminalBundles = {
    kitty = "${pkgs.kitty}/Applications/kitty.app";
  };
  browserBundles = {
    librewolf = "LibreWolf";
  };
  appFor =
    kind: table:
    table.${data.apps.${kind}}
      or (throw "keymap-macos: no macOS ${kind} mapping for apps.ncl's ${data.apps.${kind}}");

  hud = config.onix.airHud.packages;
  subs = {
    "@terminal@" = appFor "terminal" terminalBundles;
    "@browser@" = "/usr/bin/open -na ${appFor "browser" browserBundles} || /usr/bin/open -na Safari";
    "@sysmon@" = lib.getExe pkgs.${data.apps.sysmon};
    "@onix-jump@" = lib.getExe hud.onix-jump-macos;
    "@onix-deck@" = lib.getExe hud.onix-deck-macos;
    "@onix-flow@" = lib.getExe hud.onix-flow-macos;
    "@rex-niri@" = lib.getExe' hud.rex-niri "rex-niri";
  };
  resolve = lib.replaceStrings (builtins.attrNames subs) (builtins.attrValues subs);

  keys = map (binding: binding.key) data.bindings;
  luaBindings = lib.concatMapStringsSep "\n" (
    binding: "wm.keymap.set(${builtins.toJSON binding.key}, ${resolve binding.action})"
  ) data.bindings;

  luauBool = b: if b then "true" else "false";
  presetsLuau = lib.concatMapStringsSep ", " toString data.layout.presetColumnWidths;
  gap = toString data.layout.gaps;

  # Deterministic workspace UUIDs matching OmniWM BuiltInSettingsDefaults for
  # workspaces 1..9 plus a stable UUID for workspace 10, all in Niri layout.
  workspaceIds = [
    "AD36F001-C57E-41A5-AC1D-DF5249D007F0"
    "454CECD4-5E9D-4ED1-95D7-979D48817F5F"
    "BEB842B5-E894-4791-9FD1-397C3CDD3538"
    "248AA883-2261-4D45-943C-79C0E46A232B"
    "8B8C45D6-CE9E-41D9-BD50-BE4989D5E3DE"
    "5953F2BF-A378-4266-91B2-287174C4FA4D"
    "A7D5E104-6985-4516-8ED5-07F144F2A33D"
    "0E18F6B0-345A-4078-8B21-33641F07A861"
    "8D4D711C-2B2F-4FEC-86BF-FA952037738A"
    "C4F29A10-7D3B-4E81-9A05-6B8E1D4C3A10"
  ];

  workspaceEntries = lib.concatImapStringsSep ",\n" (i: id: ''
    {
      id = ${builtins.toJSON id},
      name = "${toString i}",
      layoutType = "niri",
      monitorAssignment = { type = "main" },
    }'') workspaceIds;

  # Explicitly unassign OmniWM's built-in hotkeys so init.luau is the sole
  # shortcut owner (zero ConfigScriptShortcutConflicts popup / override
  # warnings and no stray Option+* defaults). Setting `hotkeys` clears every
  # static default (except undo/redo and presentation-local palette/overview
  # keys); listing switchWorkspace.0..8 and moveToWorkspace.0..8 prevents
  # reconcilingWorkspaceNumberBindings from re-adding Option+1..9 / Shift+1..9.
  unassignedWorkspaceHotkeys = lib.concatMapStringsSep ",\n" (i: ''
    { id = "switchWorkspace.${toString i}", binding = "Unassigned" },
    { id = "moveToWorkspace.${toString i}", binding = "Unassigned" }'') (lib.range 0 8);

  # Onix accent (#ff6600) matching aspen3's Niri focus-ring and border.
  onixAccentLuau = "{ red = 1.0, green = 0.4, blue = 0.0, alpha = 1.0 }";

  settingsLuau = ''
    -- Managed by onix-core (machines/britton-air/keymap-macos.nix)
    -- Tuned for 1:1 feel with aspen3's Niri (settings.ncl + input.ncl + theme).
    return {
      general = {
        defaultLayoutType = "niri",
        hotkeysEnabled = true,
        ipcEnabled = true,
        preventSleepEnabled = false,
        updateChecksEnabled = false,
        animationsEnabled = true,
        workspaceSwitchWrapAround = false,
      },
      focus = {
        followsMouse = ${luauBool data.mouse.focusFollows},
        moveMouseToFocusedWindow = ${luauBool data.mouse.warpToFocus},
        followsWindowToMonitor = true,
        crossesMonitorAtEdge = true,
        moveCrossesMonitorAtEdge = true,
      },
      gaps = {
        size = ${gap},
        outer = {
          top = ${gap},
          right = ${gap},
          bottom = ${gap},
          left = ${gap},
        },
      },
      borders = {
        enabled = true,
        width = ${toString data.layout.borderWidth},
        color = ${onixAccentLuau},
        darkColor = ${onixAccentLuau},
      },
      hotkeys = {
    ${unassignedWorkspaceHotkeys},
      },
      niri = {
        containerPrimarySpanPresets = { ${presetsLuau} },
        defaultContainerPrimarySpan = 0.5,
        resizeStepPercent = ${toString data.layout.resizeStepPercent},
        centerFocusedColumn = "never",
        alwaysCenterSingleColumn = false,
        edgeGaps = true,
        infiniteLoop = false,
      },
      gestures = {
        scrollEnabled = true,
        fingerCount = 3,
        trackpadScrollStyle = "momentum",
        workspaceSwipeEnabled = true,
        workspaceSwipeFingerCount = 3,
        workspaceSwipeAxis = "vertical",
        overviewGestureEnabled = true,
        overviewGestureFingerCount = 4,
      },
      overview = {
        enabled = true,
        matchFocusBorder = true,
      },
      clipboard = {
        historyEnabled = true,
      },
      workspaceBar = {
        enabled = true,
        position = "belowMenuBar",
        fullWidth = false,
        height = 28,
        showLabels = true,
        hideEmptyWorkspaces = true,
        reserveLayoutSpace = true,
        showAccentHighlights = true,
        accentColor = ${onixAccentLuau},
      },
      statusBar = {
        enabled = true,
        showWorkspaceName = true,
        showLayout = true,
      },
      workspaces = {
    ${workspaceEntries}
      },
    }
  '';

  initLuau = ''
    --!strict
    -- Managed by onix-core (machines/britton-air/omniwm-keybinds.ncl)
    local wm = omniwm

    ${luaBindings}
  '';

  settingsLuauFile = pkgs.writeText "omniwm-settings.luau" settingsLuau;
  initLuauFile = pkgs.writeText "omniwm-init.luau" initLuau;
in
{
  options.onix.omniwm.package = lib.mkOption {
    type = lib.types.package;
    internal = true;
    readOnly = true;
    default = omniwm;
    description = "Pinned OmniWM v0.9.0 package shared with britton-air HUD scripts.";
  };

  config = {
    assertions = [
      {
        assertion = lib.length keys == lib.length (lib.unique keys);
        message = "keymap-macos: duplicate OmniWM chords: ${
          toString (lib.filter (key: lib.count (k: k == key) keys > 1) (lib.unique keys))
        }";
      }
      {
        assertion = !(lib.elem data.herdrPrefix keys);
        message = "keymap-macos: ${data.herdrPrefix} is Herdr's terminal prefix and must stay unbound";
      }
    ];

    environment.systemPackages = [ omniwm ];

    # Launch via the stable /Applications/Nix Apps bundle path so macOS
    # Accessibility permissions persist across Nix generation upgrades.
    launchd.user.agents.omniwm = {
      serviceConfig = {
        Label = "org.nixos.omniwm";
        ProgramArguments = [
          "/Applications/Nix Apps/OmniWM.app/Contents/MacOS/OmniWM"
        ];
        RunAtLoad = true;
        KeepAlive = true;
        ProcessType = "Interactive";
        StandardErrorPath = "/tmp/omniwm.err.log";
        StandardOutPath = "/tmp/omniwm.out.log";
      };
    };

    # Install settings.luau and init.luau as writable 0644 files (like
    # niri.nix's config.kdl) rather than read-only /nix/store symlinks so
    # OmniWM Settings UI toggles do not trip persistenceWriteBlocked errors.
    home-manager.users.brittonr =
      { lib, ... }:
      {
        home.activation.installOmniwmConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
          omni_dir="''${XDG_CONFIG_HOME:-$HOME/.config}/omniwm"
          mkdir -p "$omni_dir"
          rm -f "$omni_dir/settings.luau" "$omni_dir/init.luau"
          install -m 644 ${settingsLuauFile} "$omni_dir/settings.luau"
          install -m 644 ${initLuauFile} "$omni_dir/init.luau"
        '';
      };
  };
}
