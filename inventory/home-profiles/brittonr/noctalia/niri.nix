{
  inputs,
  pkgs,
  lib,
  config,
  osConfig ? null,
  ...
}:
let
  # Access the current theme
  theme = config.theme.data;
  mon = config.monitors;
  hostName = if osConfig == null then "" else osConfig.networking.hostName or "";

  resolveTouchpadForHost =
    touchpad: host:
    let
      hostOverride = if host == "" then { } else touchpad.hostOverrides.${host} or { };
    in
    touchpad // hostOverride;

  effectiveTouchpad = resolveTouchpadForHost config.input.touchpad hostName;

  # Import niri keybindings from separate file
  niriBinds = import ./lib/niri-keybinds.nix {
    inherit
      inputs
      config
      pkgs
      ;
    brightnessTarget = if hostName == "aspen3" then "eDP-1" else "current";
    earwigPackage =
      if osConfig != null && (osConfig.services.earwig.enable or false) then
        osConfig.services.earwig.package
      else
        null;
  };

  niriPackage = inputs.niri.packages.${pkgs.stdenv.hostPlatform.system}.niri;

  # Deterministic Canario Spaces per-host accent palette derived from the
  # canonical Onix design tokens (shared with plugins/rex-fleet and Pixel
  # rex-android) so there is zero hardcoded duplication.
  activeTokens = config.onix.designTokens.active;
  rexSpacePalette = activeTokens.hostSpaces // {
    "instantfill" = activeTokens.hostSpaces."instantfill-vm";
  };

  localRexHex = rexSpacePalette.${hostName} or activeTokens.hostSpaces."instantfill-vm";

  rexHostColors = [
    {
      host = "local";
      hex = localRexHex;
    }
    {
      host = "britton-desktop";
      hex = rexSpacePalette."britton-desktop";
    }
    {
      host = "aspen3";
      hex = rexSpacePalette."aspen3";
    }
    {
      host = "aspen1";
      hex = rexSpacePalette."aspen1";
    }
    {
      host = "aspen2";
      hex = rexSpacePalette."aspen2";
    }
    {
      host = "britton-air";
      hex = rexSpacePalette."britton-air";
    }
    {
      host = "instantfill-vm";
      hex = rexSpacePalette."instantfill-vm";
    }
    {
      host = "instantfill";
      hex = rexSpacePalette."instantfill";
    }
    {
      host = "cproof-brittonr";
      hex = rexSpacePalette."cproof-brittonr";
    }
  ];

  # Append Quake quick-terminal hotkey directly inside the single Niri `binds { ... }` block.
  niriBindsWithExtras =
    let
      trimmed = lib.removeSuffix "\n" niriBinds;
      withoutClose = lib.removeSuffix "}" trimmed;
    in
    assert lib.hasSuffix "}" trimmed;
    ''
      ${withoutClose}
            // Persistent Quake / Quick-Terminal overlay (rex-quick-toggle)
            Mod+Grave { spawn "rex-quick-toggle"; }
        }
    '';

  renderRexRule =
    { prefix, hex }:
    ''
      window-rule {
          match app-id=r#"^rex\.${prefix}\."#
          focus-ring {
              active-color "${hex}"
          }
          border {
              active-color "${hex}"
              inactive-color "${hex}66"
          }
          tab-indicator {
              active-color "${hex}"
              inactive-color "${hex}66"
          }
      }'';

  rexPreviewRule = renderRexRule {
    prefix = "preview";
    hex = activeTokens.accent.secondary;
  };

  # Animated mathematical wallpaper (spirographs, attractors, 3D surfaces)
  inherit (inputs.wl-walls.packages.${pkgs.stdenv.hostPlatform.system}) wl-walls wl-walls-ctl;
  wl-walls-noctalia-plugin =
    inputs.wl-walls.packages.${pkgs.stdenv.hostPlatform.system}.noctalia-plugin;

  # greetd launches the Niri session on tty1 for these hosts. The user
  # systemd manager does not reliably keep VT/session variables from the
  # login shell, so pass the VT explicitly to the compositor service.
  niriSessionSeat = "seat0";
  niriSessionVtnr = "1";

  # ── Niri config content ────────────────────────────────────────────────
  # Generated at build time, copied to ~/.config/niri/config.kdl by the
  # activation script so it's mutable at runtime. Noctalia's template
  # processor writes noctalia.kdl alongside it; the include at the bottom
  # overrides the hardcoded colour defaults with the live palette.
  niriConfigContent = /* kdl */ ''
                              // Niri configuration with Noctalia Shell integration
                              // Noctalia provides: bar, notifications, launcher, OSD, wallpaper, lock screen

                              input {
                                  keyboard {
                                      xkb {
                                          layout "${config.input.keyboard.layout}"
                                          options "${config.input.keyboard.options}"
                                      }
                                  }

                                  touchpad {
                                      ${if effectiveTouchpad.tap then "tap" else ""}
                                      ${
                                        if effectiveTouchpad.naturalScroll then "natural-scroll" else ""
                                      }
                                      ${
                                        if effectiveTouchpad.disableWhileTyping then
                                          ''
                                            dwt  // disable while typing
                                            dwtp // disable while trackpointing''
                                        else
                                          ""
                                      }
                                      drag true
                                      drag-lock
                                      click-method "${effectiveTouchpad.clickMethod}"
                                      scroll-method "${effectiveTouchpad.scrollMethod}"
                                      scroll-factor ${toString effectiveTouchpad.scrollFactor}
                                      tap-button-map "${effectiveTouchpad.tapButtonMap}"
                                      accel-speed ${toString effectiveTouchpad.accelSpeed}
                                      accel-profile "${effectiveTouchpad.accelProfile}"
                                      ${
                                        if effectiveTouchpad.middleEmulation then "middle-emulation" else ""
                                      }
                                  }

                                  // Touchscreen settings for tablet/convertible hosts such as aspen3
                                  touch {
                                      map-to-output "${mon.builtin.name}"
                                  }

                                  // Tablet/stylus settings (if applicable)
                                  tablet {
                                      ${
                                        if config.input.tablet.mapToBuiltinOutput then ''map-to-output "${mon.builtin.name}"'' else ""
                                      }
                                      ${
                                        if config.input.tablet.mapToFocusedOutput then "map-to-focused-output" else ""
                                      }
                                      ${
                                        if config.input.tablet.mapToFocusedWindow then "map-to-focused-window" else ""
                                      }
                                      ${if config.input.tablet.leftHanded then "left-handed" else ""}
                                      ${
                                        if config.input.tablet.calibrationMatrix != [ ] then
                                          "calibration-matrix ${builtins.concatStringsSep " " (map toString config.input.tablet.calibrationMatrix)}"
                                        else
                                          ""
                                      }
                                  }

                                  ${
                                    if config.input.mouse.focusFollows then "focus-follows-mouse" else ""
                                  }
                                  ${
                                    if config.input.mouse.warpToFocus then "warp-mouse-to-focus" else ""
                                  }
                              }

                              // Gesture configuration for touchpad and touchscreen
                              gestures {
                                  // Scroll the view when dragging near monitor edges
                                  dnd-edge-view-scroll {
                                      trigger-width ${toString config.gestures.dndEdgeScroll.triggerWidth}
                                      delay-ms ${toString config.gestures.dndEdgeScroll.delayMs}
                                      max-speed ${toString config.gestures.dndEdgeScroll.maxSpeed}
                                  }

                                  // Switch workspaces when dragging near the top or bottom edge in overview
                                  dnd-edge-workspace-switch {
                                      trigger-height ${toString config.gestures.dndEdgeWorkspaceSwitch.triggerHeight}
                                      delay-ms ${toString config.gestures.dndEdgeWorkspaceSwitch.delayMs}
                                      max-speed ${toString config.gestures.dndEdgeWorkspaceSwitch.maxSpeed}
                                  }

                                  // Enable hot corner to toggle overview (top-left)
                                  hot-corners {
                                      top-left
                                  }
                              }

                              // Force the installed AMD iGPU as the render device for
                              // DisplayLink/evdi outputs without their own render node.
                              // AMD's amdgpu exports the linear dmabufs evdi requires.
                              debug {
                                  render-drm-device "/dev/dri/renderD128"
                              }

                              // Primary monitor (top) - LG ULTRAGEAR+
                              output "${mon.primary.name}" {
                                  ${
                                    if mon.primary.mode != "preferred" then ''mode "${mon.primary.mode}"'' else ""
                                  }
                                  scale ${toString mon.primary.scale}
                                  position x=${toString mon.primary.position.x} y=${toString mon.primary.position.y}
                                  ${if mon.primary.vrr then "variable-refresh-rate" else ""}
                              }

                              // Secondary monitor (below, centered) - Portable monitor via HDMI
                              output "${mon.secondary.name}" {
                                  ${
                                    if mon.secondary.mode != "preferred" then ''mode "${mon.secondary.mode}"'' else ""
                                  }
                                  scale ${toString mon.secondary.scale}
                                  position x=${toString mon.secondary.position.x} y=${toString mon.secondary.position.y}
                              }

                              // Elgato Prompter (DisplayLink/evdi via USB)
                              output "DVI-I-1" {
                                  mode "1024x600@60"
                                  scale 1
                              }


                              prefer-no-csd

                              layout {
                                  gaps ${toString config.layout.gaps}
                                  center-focused-column "never"
                                  preset-column-widths {
                                      ${builtins.concatStringsSep "\n                                  "
                                        (map (w: "proportion ${toString w}") config.layout.presetColumnWidths)
                                      }
                                  }

                                  focus-ring {
                                      active-color "${theme.accent.hex}"
                                      inactive-color "${theme.border.hex}"
                                      width ${toString config.layout.focusRingWidth}
                                  }

                                  border {
                                      width ${toString config.layout.borderWidth}
                                      active-color "${theme.accent.hex}"
                                      inactive-color "${theme.border.hex}"
                                  }
                              }

                              // Bind all workspaces to the primary output so it stays
                              // the main display regardless of hotplug order or focus.
                              ${builtins.concatStringsSep "\n                          " (
                                map (name: ''
                                  workspace "${name}" {
                                      open-on-output "${mon.primary.name}"
                                  }'') config.workspaces.names
                              )}

                              // Startup services and applications (from startup.ncl)
                              ${
                                let
                                  mkSpawn =
                                    entry:
                                    let
                                      args = builtins.concatStringsSep " " (map (a: ''"${a}"'') entry.args);
                                    in
                                    ''spawn-at-startup "${entry.command}"${if entry.args == [ ] then "" else " ${args}"}'';
                                  all = config.startup.services ++ config.startup.apps;
                                in
                                builtins.concatStringsSep "\n                          " (map mkSpawn all)
                              }

                              // Window rules: workspace assignments
                              ${builtins.concatStringsSep "\n                          " (
                                map (rule: ''
                                  window-rule {
                                      match app-id=r#"${rule.appId}$"#
                                      open-on-workspace "${rule.workspace}"
                                      ${if rule ? maximized && rule.maximized then "open-maximized true" else ""}
                                  }'') config.windowRules.assignments
                              )}

                              // Window rules: title-specific overrides
                              ${builtins.concatStringsSep "\n                          " (
                                map (rule: ''
                                  window-rule {
                                      match app-id=r#"${rule.appId}$"# title="${rule.title}"
                                      ${if rule ? workspace then ''open-on-workspace "${rule.workspace}"'' else ""}
                                      ${if rule ? maximized && rule.maximized then "open-maximized true" else ""}
                                      ${if rule ? floating && rule.floating then "open-floating true" else ""}
                                  }'') config.windowRules.titleOverrides
                              )}

                              window-rule {
                  match app-id=r#"${config.apps.terminal.appId}$"# title="^${config.apps.fileManager.name}$"
              }

              // Per-host Rex terminal tiles and paired preview tiles (placed before screencast override)
              ${builtins.concatStringsSep "\n              " (
                (map (
                  h:
                  renderRexRule {
                    prefix = h.host;
                    inherit (h) hex;
                  }
                ) rexHostColors)
                ++ [ rexPreviewRule ]
              )}

              // Indicate screencasted windows with red colors.
              window-rule {
                  match is-window-cast-target=true

                  focus-ring {
                      active-color "${config.theme.data.misc.screencast_active.hex}"
                      inactive-color "${config.theme.data.misc.screencast_inactive.hex}"
                  }

                  border {
                      inactive-color "${config.theme.data.misc.screencast_inactive.hex}"
                  }

                  shadow {
                      color "${config.theme.data.misc.screencast_inactive.hex}${config.opacity.hex.low}"
                  }

                  tab-indicator {
                      active-color "${config.theme.data.misc.screencast_active.hex}"
                      inactive-color "${config.theme.data.misc.screencast_inactive.hex}"
                  }
              }

              // Screensaver — fullscreen floating, no focus ring, dismiss on input
              window-rule {
                  match app-id="screensaver"
                  open-floating true
                  open-fullscreen true
                  focus-ring { off; }
                  border { off; }
                  shadow { off; }
              }

              // onix-deck (deck.nix): a floating triage window that closes at inbox zero
              window-rule {
                  match app-id="^onix-deck$"
                  open-floating true
                  open-focused true
                  default-column-width { proportion 0.5; }
                  default-window-height { proportion 0.6; }
              }

              // Persistent Quake / Quick-Terminal overlay (rex-niri.nix: rex-quick-toggle, Mod+Grave)
              window-rule {
                  match app-id=r#"^rex\.scratch$"#
                  open-floating true
                  open-focused true
                  default-column-width { proportion 0.82; }
                  default-window-height { proportion 0.65; }
                  focus-ring {
                      active-color "${localRexHex}"
                  }
                  border {
                      active-color "${localRexHex}"
                      inactive-color "${localRexHex}66"
                  }
              }

              xwayland-satellite {
                  // off
                  path "xwayland-satellite"
              }

    ${niriBindsWithExtras}

    // ── Noctalia live theme integration ──────────────────────────
    // noctalia.kdl is generated by the Noctalia template processor
    // whenever the colour scheme changes (wallpaper, dark/light
    // toggle, manual scheme pick). Its layout block merges with
    // the one above — later values win — so only colours are
    // overridden while gaps/widths/presets are preserved.
    include "./noctalia.kdl"

    // ── Onix unified design-token live theme override ────────────
    // Written atomically by `onix-theme apply` (pack palette, density
    // gaps, and per-host Rex Space border colors). Optional so Niri
    // remains valid even before the first activation or theme switch.
    include optional=true "./onix-theme.kdl"
  '';

  # Store the config as a derivation for the activation script to copy
  niriConfigFile = pkgs.writeText "niri-config.kdl" niriConfigContent;

  # Initial noctalia.kdl seeded from the Nix theme so niri never starts
  # with a missing include. Noctalia's template processor overwrites this
  # the first time it runs.
  initialNoctaliaKdl = pkgs.writeText "noctalia-initial.kdl" ''
    layout {
        focus-ring {
            active-color   "${theme.accent.hex}"
            inactive-color "${theme.border.hex}"
            urgent-color   "${theme.red.hex}"
        }
        border {
            active-color   "${theme.accent.hex}"
            inactive-color "${theme.border.hex}"
            urgent-color   "${theme.red.hex}"
        }
        shadow {
            color "${theme.bg_dark.hex}70"
        }
        tab-indicator {
            active-color   "${theme.accent.hex}"
            inactive-color "${theme.bg_highlight.hex}"
            urgent-color   "${theme.red.hex}"
        }
        insert-hint {
            color "${theme.accent.hex}80"
        }
    }

    recent-windows {
        highlight {
            active-color "${theme.accent.hex}"
            urgent-color "${theme.red.hex}"
        }
    }
  '';

  # Validate the config at build time alongside the compiled default pack's
  # niri-theme.kdl and a stub noctalia.kdl.
  defaultNiriThemeKdl = "${config.onix.designTokens.bundles.${config.onix.designTokens.defaultPack}}/niri-theme.kdl";
  niriConfigValidated = pkgs.runCommand "niri-config-validate" { } ''
    dir=$(mktemp -d)
    cp ${niriConfigFile} "$dir/config.kdl"
    touch "$dir/noctalia.kdl"
    cp ${defaultNiriThemeKdl} "$dir/onix-theme.kdl"
    ${lib.getExe niriPackage} validate -c "$dir/config.kdl"
    touch $out
  '';

  # ── Wrapped niri binary ────────────────────────────────────────────────
  # Points NIRI_CONFIG at the mutable XDG path instead of the nix store.
  # $HOME is expanded at runtime by the wrapper shell script.
  wrappedNiri =
    (inputs.wrappers.wrapperModules.niri.apply {
      inherit pkgs;
      package = lib.mkForce niriPackage;

      "config.kdl".path = "\${XDG_CONFIG_HOME:-$HOME/.config}/niri/config.kdl";
    }).wrapper;
in
{
  imports = [ ../../shared/desktop/opxy-braun-wallpaper.nix ];

  home = {
    packages = [
      pkgs.xwayland-satellite
      wrappedNiri
      wl-walls
      wl-walls-ctl
      # Portals for cross-desktop functionality (file pickers, screencasting, etc.)
      pkgs.xdg-desktop-portal-gtk
      pkgs.xdg-desktop-portal-gnome
      # Authentication agent, network, bluetooth (launched at startup)
      pkgs.polkit_gnome
      pkgs.networkmanagerapplet
      pkgs.blueman
      # File manager for portal file chooser
      pkgs.nautilus
      # Auto-rotation daemon for tablet/convertible devices
      pkgs.rot8
      # Wayland forwarding over SSH
      pkgs.waypipe
    ];

    # ── Mutable niri config ────────────────────────────────────────────
    # Copy the Nix-generated config.kdl to the XDG path as a real file
    # so Noctalia's template-apply.sh can add the include line and niri
    # can pick up runtime changes.  Seed noctalia.kdl with current theme
    # colours so the include never points at a missing file.
    activation = {
      installNiriConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        # Force the validation derivation to build
        : ${niriConfigValidated}

        niri_dir="''${XDG_CONFIG_HOME:-$HOME/.config}/niri"
        mkdir -p "$niri_dir"
        install -m 644 ${niriConfigFile} "$niri_dir/config.kdl"

        # Seed noctalia.kdl only if it doesn't exist yet — once
        # Noctalia's template processor runs, it owns this file.
        if [ ! -f "$niri_dir/noctalia.kdl" ]; then
          install -m 644 ${initialNoctaliaKdl} "$niri_dir/noctalia.kdl"
        fi
      '';

      # ── Install wl-walls Noctalia plugin ──────────────────────────────
      # Copy QML files and manifest from the nix store into the mutable
      # plugins dir so Noctalia discovers wl-walls at runtime.
      # settings.json is managed declaratively via pluginSettings and
      # made writable below — don't overwrite it here.
      installWlWallsPlugin = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        plugin_dir="''${XDG_CONFIG_HOME:-$HOME/.config}/noctalia/plugins"
        mkdir -p "$plugin_dir/wl-walls"

        # Remove old wl-harmonograph plugin (symlink or directory)
        rm -rf "$plugin_dir/wl-harmonograph"

        # Install QML + manifest (not settings.json — that's HM-managed)
        for f in Main.qml Settings.qml manifest.json; do
          cp ${wl-walls-noctalia-plugin}/share/noctalia/plugins/wl-walls/"$f" \
             "$plugin_dir/wl-walls/$f"
          chmod u+w "$plugin_dir/wl-walls/$f"
        done
      '';

      # ── Make Noctalia's config writable ────────────────────────────────
      # The Noctalia HM module writes config.toml as a nix-store symlink.
      # Noctalia mutates this file at runtime, so convert it to a writable
      # file after linkGeneration. Remove the retired legacy custom palettes
      # while preserving the compiled Onix design-token palettes.
      makeNoctaliaConfigMutable = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        noctalia_dir="''${XDG_CONFIG_HOME:-$HOME/.config}/noctalia"
        target="$noctalia_dir/config.toml"
        if [ -L "$target" ]; then
          content=$(cat "$target")
          rm "$target"
          printf '%s\n' "$content" > "$target"
        fi
        rm -f \
          "$noctalia_dir/palettes/Adwaita.json" \
          "$noctalia_dir/palettes/Adwaita.json.hm-bak" \
          "$noctalia_dir/palettes/Onix.json" \
          "$noctalia_dir/palettes/Onix.json.hm-bak"
      '';
    };

    # Configure rot8 for automatic screen rotation
    # GPD Pocket 4 rotations mapped to match device orientation (270 default)
    file.".local/bin/rot8-niri-hook" = {
      text = ''
        #!/bin/sh
        # Log to file for debugging
        LOG="''${XDG_STATE_HOME:-$HOME/.local/state}/rot8-debug.log"
        mkdir -p "$(dirname "$LOG")"
        echo "$(date '+%Y-%m-%d %H:%M:%S') - Orientation: $ORIENTATION (prev: $PREV_ORIENTATION)" >> "$LOG"

        case "$ORIENTATION" in
          "normal")
            echo "  -> Applying transform 270" >> "$LOG"
            ${wrappedNiri}/bin/niri msg output ${config.monitors.builtin.name} transform 270
            ;;
          "90")
            echo "  -> Applying transform 180" >> "$LOG"
            ${wrappedNiri}/bin/niri msg output ${config.monitors.builtin.name} transform normal
            ;;
          "inverted")
            echo "  -> Applying transform 90" >> "$LOG"
            ${wrappedNiri}/bin/niri msg output ${config.monitors.builtin.name} transform 90
            ;;
          "270")
            echo "  -> Applying transform normal" >> "$LOG"
            ${wrappedNiri}/bin/niri msg output ${config.monitors.builtin.name} transform 180
            ;;
        esac
      '';
      executable = true;
    };
  };

  # ── Niri systemd service + colour sync ─────────────────────────────────
  systemd.user = {
    # Override the niri service to use the wrapped binary
    services.niri = {
      Unit = {
        Description = "A scrollable-tiling Wayland compositor";
        BindsTo = "graphical-session.target";
        Before = "graphical-session.target";
        Wants = [
          "graphical-session-pre.target"
          "xdg-desktop-autostart.target"
        ];
        After = "graphical-session-pre.target";
        # Prevent restarting the service on configuration changes
        X-RestartIfChanged = false;
        X-StopIfChanged = false;
      };
      Service = {
        Slice = "session.slice";
        Type = "notify";
        Environment = [
          "XDG_SEAT=${niriSessionSeat}"
          "XDG_VTNR=${niriSessionVtnr}"
        ];
        ExecStart = "${wrappedNiri}/bin/niri --session";
      };
    };

    # Noctalia's template processor writes noctalia.kdl when colours
    # change. Niri watches config.kdl but NOT included files, so we
    # need a path unit to detect noctalia.kdl changes and trigger a
    # config reload.
    paths.noctalia-niri-sync = {
      Unit.Description = "Watch noctalia.kdl for colour changes";
      Path.PathChanged = "%h/.config/niri/noctalia.kdl";
      Install.WantedBy = [ "default.target" ];
    };

    services.noctalia-niri-sync = {
      Unit.Description = "Reload niri config after noctalia colour change";
      Service = {
        Type = "oneshot";
        ExecStart = "${wrappedNiri}/bin/niri msg action load-config-file";
      };
    };
  };

  # Enable gnome-keyring service
  services.gnome-keyring = {
    enable = true;
    components = [ "secrets" ];
  };

  # Enable portals for file pickers, screencasting, etc.
  xdg = {
    portal = {
      enable = true;
      extraPortals = [
        pkgs.xdg-desktop-portal-gtk
        pkgs.xdg-desktop-portal-gnome
      ];
      config = {
        common = {
          default = [ "gtk" ];
          "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
        };
        niri = {
          default = [
            "gnome"
            "gtk"
          ];
          "org.freedesktop.impl.portal.Screenshot" = [ "gnome" ];
          "org.freedesktop.impl.portal.ScreenCast" = [ "gnome" ];
        };
      };
    };
  };

  # Set GNOME preferences for portal UI settings
  dconf.settings = {
    "org/gnome/desktop/interface" = {
      color-scheme = lib.mkDefault "prefer-dark";
    };
  };
}
