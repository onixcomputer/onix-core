# Regression checks for unifying desktop Niri / Rio / Noctalia / Braun grille
# wallpaper with the Pixel OP-XY hardware design system on real fleet hosts
# (`britton-desktop`, `aspen3`).
{
  self,
  pkgs,
  lib,
  system,
  ...
}:
let
  targetHosts = [
    "britton-desktop"
    "aspen3"
  ];

  expectedThemePacks = [
    "op-xy"
    "op-1-field"
    "braun-tp1"
    "e-ink-focus"
    "kanagawa"
    "tokyo-night"
    "onix-obsidian"
    "catppuccin-mocha"
    "gruvbox-dark"
    "nord"
    "rose-pine"
  ];

  expectedRioShaderFiles = [
    "rio/shaders/subtle-grain.slangp"
    "rio/shaders/subtle-grain.slang"
    "rio/shaders/crt-lottes.slangp"
    "rio/shaders/crt-lottes.slang"
  ];

  coreOpxyHostHexes = [
    "#FF4500" # britton-desktop (TE Vermilion Orange)
    "#7890A8" # aspen3 (OP-1 Muted Steel Blue)
    "#2EBD6E" # aspen1 (Muted Hardware Mint)
    "#E5A93C" # aspen2 (OP-1 Warm Ochre)
    "#A8A8A4" # britton-air (Anodized Warm Silver)
    "#8E8E93" # instantfill / VM (Matte Neutral Slate)
  ];

  rioOpxyAnsiEntries = [
    ''black = "#141414"''
    ''red = "#D9534F"''
    ''green = "#4CAF78"''
    ''yellow = "#E0A84B"''
    ''blue = "#6F8FA8"''
    ''magenta = "#B08498"''
    ''cyan = "#6CA39E"''
    ''white = "#D8D6D0"''
    ''light-black = "#555553"''
    ''light-red = "#FF4500"''
    ''light-green = "#2EBD6E"''
    ''light-yellow = "#E5A93C"''
    ''light-blue = "#8BA9C2"''
    ''light-magenta = "#C49BB0"''
    ''light-cyan = "#88BCB6"''
    ''light-white = "#F2F1ED"''
  ];

  aspen3UiAuditScript = ../tests/desktop-ui/aspen3-ui-audit.sh;
  desktopVisualAuditJava = ../tests/desktop-ui/DesktopVisualAudit.java;
  onixThemeNuScript = ../inventory/home-profiles/brittonr/noctalia/onix-theme/onix-theme.nu;
  legacyOnixThemeShPresent = builtins.pathExists ../inventory/home-profiles/brittonr/noctalia/onix-theme/onix-theme.sh;
  mockFuzzel = pkgs.writers.writeNu "mock-fuzzel" ''
    def --wrapped main [...args: string] {
      if not ("--only-match" in $args) {
        print -e "mock fuzzel: missing --only-match"
        exit 9
      }
      let reply = ($env.MOCK_FUZZEL_REPLY? | default "")
      if ($reply | is-not-empty) {
        print $reply
      }
    }
  '';

  mkHostCheck =
    hostName:
    let
      hm = self.nixosConfigurations.${hostName}.config.home-manager.users.brittonr;
      niriActivationFile = pkgs.writeText "${hostName}-install-niri-config" (
        hm.home.activation.installNiriConfig.data or ""
      );
      rioConfigText = hm.xdg.configFile."rio/config.toml".text or "";
      rioConfigFile = pkgs.writeText "${hostName}-rio-config.toml" rioConfigText;

      pluginSources = hm.programs.noctalia.settings.plugins.source or [ ];
      brittonrPluginSources = builtins.filter (src: (src.name or "") == "brittonr") pluginSources;
      brittonrPluginDir =
        if brittonrPluginSources != [ ] then (builtins.head brittonrPluginSources).location else null;

      braunWallpaperEntry = hm.xdg.dataFile."wallpapers/opxy-braun-grille.png" or null;
      braunWallpaperSource = if braunWallpaperEntry != null then braunWallpaperEntry.source else null;
      braunWallpaperOption = hm.onix.opxy.braunWallpaper or null;
      noctaliaWallpaper = hm.programs.noctalia.settings.wallpaper or { };
      noctaliaBarMain = hm.programs.noctalia.settings.bar.main or { };
      noctaliaBarEnd = noctaliaBarMain.end or [ ];
      noctaliaWidget = hm.programs.noctalia.settings.widget or { };
      mediaMaxLength = (noctaliaWidget.media or { }).max_length or 999;
      activeWindowMaxLength = (noctaliaWidget.active_window or { }).max_length or 999;
      expectedTerminalName = if hostName == "aspen3" then "rio" else "kitty";
      terminalApp = hm.apps.terminal;
      sessionVars = hm.home.sessionVariables or { };
      noctaliaLauncher = hm.programs.noctalia.settings.appLauncher or { };
      windowRuleAssignments = hm.windowRules.assignments or [ ];
      terminalWindowRule = builtins.filter (
        rule: (rule.workspace or "") == "1" && (rule.appId or "") == terminalApp.appId
      ) windowRuleAssignments;

      onixThemePkg = lib.findFirst (p: (p.pname or (p.name or "")) == "onix-theme") null (
        hm.home.packages or [ ]
      );
      rexNiriPkg = hm.onix.rexNiri.packages.rex-niri;
      hasAllThemeBundles = lib.all (
        pack:
        (hm.xdg.dataFile ? "onix-themes/${pack}")
        && (hm.xdg.dataFile ? "wallpapers/onix-${pack}.png")
        && (hm.xdg.configFile ? "noctalia/palettes/${pack}.json")
        && (hm.xdg.configFile ? "rio/themes/${pack}.toml")
      ) expectedThemePacks;
      hasThemeCatalog = hm.xdg.dataFile ? "onix-themes/catalog.json";
      hasAllRioShaders = lib.all (shaderRel: hm.xdg.configFile ? "${shaderRel}") expectedRioShaderFiles;
      defaultNiriThemeKdl = "${
        hm.onix.designTokens.bundles.${hm.onix.designTokens.defaultPack}
      }/niri-theme.kdl";
      niriPkg = self.inputs.niri.packages.${system}.niri;

      assertions = [
        {
          name = "${hostName}: apps.terminal.name is ${expectedTerminalName}";
          condition =
            (terminalApp.name or "") == expectedTerminalName
            && lib.hasSuffix "/bin/${expectedTerminalName}" (terminalApp.command or "");
        }
        {
          name = "${hostName}: REX_NIRI_TERMINAL matches apps.terminal.command";
          condition = (sessionVars.REX_NIRI_TERMINAL or "") == terminalApp.command;
        }
        {
          name = "${hostName}: workspace 1 window rule tracks apps.terminal.appId";
          condition = terminalWindowRule != [ ];
        }
        {
          name = "${hostName}: aspen3 sets TERMINAL and Noctalia launcher terminalCommand to rio -e";
          condition =
            hostName != "aspen3"
            || (
              (sessionVars.TERMINAL or "") == terminalApp.command
              && (noctaliaLauncher.terminalCommand or "") == "${terminalApp.command} -e"
            );
        }
        {
          name = "${hostName}: rio config uses pure OLED #000000 background";
          condition = lib.hasInfix ''background = "#000000"'' rioConfigText;
        }
        {
          name = "${hostName}: rio config uses OP-XY #F2F1ED foreground";
          condition = lib.hasInfix ''foreground = "#F2F1ED"'' rioConfigText;
        }
        {
          name = "${hostName}: rio config uses TE Vermilion #FF4500 cursor";
          condition = lib.hasInfix ''cursor = "#FF4500"'' rioConfigText;
        }
        {
          name = "${hostName}: rio config uses OP-XY #242424 selection background";
          condition = lib.hasInfix ''selection-background = "#242424"'' rioConfigText;
        }
        {
          name = "${hostName}: rio config preserves Plain mode";
          condition = lib.hasInfix ''mode = "Plain"'' rioConfigText;
        }
        {
          name = "${hostName}: rio config preserves hints rules";
          condition = lib.hasInfix "[[hints.rules]]" rioConfigText;
        }
        {
          name = "${hostName}: rio config preserves OSC 133 prompt navigation";
          condition =
            lib.hasInfix ''action = "ScrollToPrevPrompt"'' rioConfigText
            && lib.hasInfix ''action = "ScrollToNextPrompt"'' rioConfigText;
        }
        {
          name = "${hostName}: noctalia brittonr plugin source exists";
          condition = brittonrPluginDir != null;
        }
        {
          name = "${hostName}: opxy-braun-grille.png xdg.dataFile entry exists";
          condition = braunWallpaperSource != null && braunWallpaperOption != null;
        }
        {
          name = "${hostName}: noctalia wallpaper uses #000000 fill_color and preserves wallpapersRepo";
          condition =
            (noctaliaWallpaper.fill_color or "") == "#000000"
            && (noctaliaWallpaper.directory or "") == hm.paths.wallpapersRepo
            && (noctaliaWallpaper.directory_dark or "") == "${hm.xdg.dataHome}/wallpapers";
        }
        {
          name = "${hostName}: flush top bar (margin_edge == 0) enforces radius == 0 to avoid corner ears";
          condition = (noctaliaBarMain.margin_edge or 0) != 0 || (noctaliaBarMain.radius or (-1)) == 0;
        }
        {
          name = "${hostName}: bar.main.end stays <= 12 widgets and drops cpu/ram/disk";
          condition =
            builtins.length noctaliaBarEnd <= 12
            && !(builtins.elem "cpu" noctaliaBarEnd)
            && !(builtins.elem "ram" noctaliaBarEnd)
            && !(builtins.elem "disk" noctaliaBarEnd);
        }
        {
          name = "${hostName}: widget.media.max_length <= 180 and widget.active_window.max_length <= 64";
          condition = mediaMaxLength <= 180 && activeWindowMaxLength <= 64;
        }
        {
          name = "${hostName}: onix-theme package is installed in home.packages";
          condition = onixThemePkg != null;
        }
        {
          name = "${hostName}: all 11 Onix design-token bundles, palettes, Rio themes, and wallpapers are wired";
          condition = hasAllThemeBundles && hasThemeCatalog;
        }
        {
          name = "${hostName}: legacy bash onix-theme.sh has been removed";
          condition = !legacyOnixThemeShPresent;
        }
        {
          name = "${hostName}: Rio WebGPU .slangp/.slang shader presets are installed";
          condition = hasAllRioShaders;
        }
      ];
    in
    {
      inherit
        hostName
        expectedTerminalName
        terminalApp
        assertions
        niriActivationFile
        rioConfigFile
        brittonrPluginDir
        braunWallpaperSource
        onixThemePkg
        rexNiriPkg
        defaultNiriThemeKdl
        niriPkg
        ;
    };

  hostChecks = map mkHostCheck targetHosts;
  failedAssertions = lib.concatMap (
    host: lib.filter (assertion: !assertion.condition) host.assertions
  ) hostChecks;
in
{
  checks = lib.optionalAttrs (system == "x86_64-linux") {
    desktop-opxy-generated =
      pkgs.runCommand "desktop-opxy-generated-checks"
        {
          nativeBuildInputs = [
            pkgs.bash
            pkgs.file
            pkgs.gnugrep
            pkgs.gnused
            pkgs.jdk21_headless
            pkgs.jq
            pkgs.nushell
            pkgs.python3
          ];
        }
        ''
          set -euo pipefail

          # 0. Verify aspen3 desktop UI audit script syntax & pure-JDK visual auditor compilation
          bash -n ${lib.escapeShellArg aspen3UiAuditScript}
          audit_tmp="$(mktemp -d)"
          cp ${lib.escapeShellArg desktopVisualAuditJava} "$audit_tmp/DesktopVisualAudit.java"
          javac -Xlint:all -Werror -d "$audit_tmp" "$audit_tmp/DesktopVisualAudit.java"
          rm -rf "$audit_tmp"

          # 0b. Verify pure Nushell onix-theme.nu passes `nu --no-config-file --ide-check 10` with 0 diagnostics
          nu_diags="$(nu --no-config-file --ide-check 10 ${lib.escapeShellArg onixThemeNuScript} | jq -sc '[.[] | select(.type == "diagnostic")] | length')"
          if [ "$nu_diags" != "0" ]; then
            echo "onix-theme.nu reported $nu_diags Nushell IDE diagnostics:" >&2
            nu --no-config-file --ide-check 10 ${lib.escapeShellArg onixThemeNuScript} | jq -c 'select(.type == "diagnostic")' >&2
            exit 1
          fi

          ${lib.optionalString (failedAssertions != [ ]) ''
            echo "Desktop OP-XY configuration checks failed:" >&2
            printf '  - %s\n' ${lib.escapeShellArgs (map (assertion: assertion.name) failedAssertions)} >&2
            exit 1
          ''}

          verify_png_3840x2160() {
            local host="$1"
            local path="$2"
            test -f "$path" || {
              echo "$host: missing opxy-braun-grille.png at $path" >&2
              exit 1
            }
            python3 - "$host" "$path" <<'PY'
          import struct, sys

          host, path = sys.argv[1], sys.argv[2]
          with open(path, "rb") as f:
              header = f.read(24)

          if len(header) < 24 or header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
              sys.stderr.write(f"{host}: {path} is not a valid PNG file\n")
              sys.exit(1)

          width, height = struct.unpack(">II", header[16:24])
          if (width, height) != (3840, 2160):
              sys.stderr.write(f"{host}: expected 3840x2160 PNG, got {width}x{height}\n")
              sys.exit(1)
          PY
          }

          ${lib.concatMapStringsSep "\n" (host: ''
            echo "Checking ${host.hostName}..."

            # 1. Niri config contains OP-XY host Space rules and retires neon cyan (#06b6d4)
            niri_config="$(sed -n 's|.*install .* \(/nix/store/[^ ]*-niri-config.kdl\) .*|\1|p' ${lib.escapeShellArg host.niriActivationFile})"
            if [ -z "$niri_config" ] || [ ! -f "$niri_config" ]; then
              echo "${host.hostName}: could not locate rendered niri-config.kdl from activation" >&2
              exit 1
            fi
            for hex in ${lib.escapeShellArgs coreOpxyHostHexes}; do
              grep -Fq "$hex" "$niri_config" || {
                echo "${host.hostName}: niri-config.kdl missing OP-XY host accent $hex" >&2
                exit 1
              }
            done
            if grep -Fqi "#06b6d4" "$niri_config"; then
              echo "${host.hostName}: niri-config.kdl still references retired neon cyan #06b6d4" >&2
              exit 1
            fi
            ${lib.optionalString (host.expectedTerminalName == "rio") ''
              # 1b. aspen3 renders Rio CLI flags (--working-dir and -e), never Kitty --directory
              grep -Eq '/bin/rio --working-dir \$\(' "$niri_config" || {
                echo "${host.hostName}: niri-config.kdl missing rio --working-dir binding" >&2
                exit 1
              }
              grep -Eq '/bin/rio --working-dir \$\([^)]+\) -e yazi' "$niri_config" || {
                echo "${host.hostName}: niri-config.kdl missing rio --working-dir ... -e yazi binding" >&2
                exit 1
              }
              for tui_cmd in btop impala bluetui; do
                grep -Eq "/bin/rio\" \"-e\" \"$tui_cmd\"" "$niri_config" || {
                  echo "${host.hostName}: niri-config.kdl missing rio -e $tui_cmd binding" >&2
                  exit 1
                }
              done
              if grep -Eq '/bin/rio --directory' "$niri_config"; then
                echo "${host.hostName}: niri-config.kdl still passes Kitty --directory flag to rio" >&2
                exit 1
              fi
            ''}
            ${lib.optionalString (host.expectedTerminalName == "kitty") ''
              # 1b. britton-desktop stays cleanly on Kitty bindings
              grep -Eq '/bin/kitty --directory \$\(' "$niri_config" || {
                echo "${host.hostName}: niri-config.kdl missing kitty --directory binding" >&2
                exit 1
              }
            ''}

            # 2. Rio config exists and contains OP-XY palette + all 16 ANSI hex tones
            rio_config=${lib.escapeShellArg host.rioConfigFile}
            test -f "$rio_config"
            grep -Fq 'background = "#000000"' "$rio_config"
            grep -Fq 'foreground = "#F2F1ED"' "$rio_config"
            grep -Fq 'cursor = "#FF4500"' "$rio_config"
            grep -Fq 'selection-background = "#242424"' "$rio_config"
            for ansi_entry in ${lib.escapeShellArgs rioOpxyAnsiEntries}; do
              grep -Fq "$ansi_entry" "$rio_config" || {
                echo "${host.hostName}: rio/config.toml missing OP-XY ANSI entry: $ansi_entry" >&2
                exit 1
              }
            done

            # 3. Noctalia rex-fleet/widget.luau contains OP-XY host accents & compact bar budget
            widget_luau="${host.brittonrPluginDir}/rex-fleet/widget.luau"
            test -f "$widget_luau" || {
              echo "${host.hostName}: missing rex-fleet/widget.luau at $widget_luau" >&2
              exit 1
            }
            for hex in ${lib.escapeShellArgs coreOpxyHostHexes}; do
              grep -Fq "$hex" "$widget_luau" || {
                echo "${host.hostName}: rex-fleet/widget.luau missing OP-XY host accent $hex" >&2
                exit 1
              }
            done
            if grep -Fqi "#06b6d4" "$widget_luau"; then
              echo "${host.hostName}: rex-fleet/widget.luau still references retired neon cyan #06b6d4" >&2
              exit 1
            fi
            grep -Fq "local maxBarPills = 2" "$widget_luau" || {
              echo "${host.hostName}: rex-fleet/widget.luau must cap maxBarPills = 2" >&2
              exit 1
            }
            if grep -Fq "portSuffix" "$widget_luau" || grep -Eq 'pillText.*:\{port\}' "$widget_luau"; then
              echo "${host.hostName}: rex-fleet/widget.luau must not append :port to bar pill labels" >&2
              exit 1
            fi
            for forbidden_btn in act-pour-desktop act-desk-save act-desk-restore act-port-mesh; do
              if grep -Fq "$forbidden_btn" "$widget_luau"; then
                echo "${host.hostName}: rex-fleet/widget.luau must not render top-bar button $forbidden_btn" >&2
                exit 1
              fi
            done
            for ipc_ev in desk-save desk-restore port-mesh cockpit pour-desktop; do
              grep -Fq "\"$ipc_ev\"" "$widget_luau" || {
                echo "${host.hostName}: rex-fleet/widget.luau missing IPC handler $ipc_ev" >&2
                exit 1
              }
            done

            # 4. Braun grille 4K PNG builds and has exact 3840x2160 PNG IHDR
            verify_png_3840x2160 "${host.hostName}" ${lib.escapeShellArg host.braunWallpaperSource}

            # 5. Rendered Niri config includes onix-theme.kdl, exposes theme binds, and passes `niri validate`
            grep -Fq 'include optional=true "./onix-theme.kdl"' "$niri_config" || {
              echo "${host.hostName}: niri-config.kdl missing optional onix-theme.kdl include" >&2
              exit 1
            }
            grep -Fq 'Mod+Shift+T { spawn "onix-theme" "pick"; }' "$niri_config" || {
              echo "${host.hostName}: niri-config.kdl missing Mod+Shift+T onix-theme pick bind" >&2
              exit 1
            }
            grep -Fq 'Mod+Alt+T { spawn "onix-theme" "toggle-mode"; }' "$niri_config" || {
              echo "${host.hostName}: niri-config.kdl missing Mod+Alt+T onix-theme toggle-mode bind" >&2
              exit 1
            }
            niri_val_dir="$(mktemp -d)"
            cp "$niri_config" "$niri_val_dir/config.kdl"
            touch "$niri_val_dir/noctalia.kdl"
            cp ${lib.escapeShellArg host.defaultNiriThemeKdl} "$niri_val_dir/onix-theme.kdl"
            ${lib.getExe host.niriPkg} validate -c "$niri_val_dir/config.kdl"
            rm -rf "$niri_val_dir"

            # 6. onix-theme CLI is a compiled ELF binary wrapper (writeNuBin, zero bash!) and passes full 11-pack CLI checks
            onix_theme_bin=${lib.escapeShellArg "${host.onixThemePkg}/bin/onix-theme"}
            onix_theme_wrapped=${lib.escapeShellArg "${host.onixThemePkg}/bin/.onix-theme-wrapped"}
            test -x "$onix_theme_bin"
            file -b "$onix_theme_bin" | grep -Fq "ELF" || {
              echo "${host.hostName}: onix-theme must be a compiled ELF binary wrapper (writeNuBin), got: $(file -b "$onix_theme_bin")" >&2
              exit 1
            }
            test -x "$onix_theme_wrapped" || {
              echo "${host.hostName}: missing writeNuBin wrapped target at $onix_theme_wrapped" >&2
              exit 1
            }
            head -n 1 "$onix_theme_wrapped" | grep -Eq 'bin/nu --no-config-file' || {
              echo "${host.hostName}: .onix-theme-wrapped must execute via nushell (zero bash), got: $(head -n 1 "$onix_theme_wrapped")" >&2
              exit 1
            }
            sandbox_dir="$(mktemp -d)"
            mkdir -p "$sandbox_dir/home" "$sandbox_dir/config/rio" "$sandbox_dir/data" "$sandbox_dir/state" "$sandbox_dir/mock-bin"
            cp "$rio_config" "$sandbox_dir/config/rio/config.toml"
            chmod 644 "$sandbox_dir/config/rio/config.toml"

            run_onix_theme() {
              HOME="$sandbox_dir/home" \
                XDG_CONFIG_HOME="$sandbox_dir/config" \
                XDG_DATA_HOME="$sandbox_dir/data" \
                XDG_STATE_HOME="$sandbox_dir/state" \
                "$onix_theme_bin" "$@"
            }

            # 6a. list (text + --json) reports all 11 unified theme packs
            list_text="$(run_onix_theme list)"
            for pack in ${lib.escapeShellArgs expectedThemePacks}; do
              printf '%s\n' "$list_text" | grep -Fq "$pack" || {
                echo "${host.hostName}: onix-theme list missing pack $pack" >&2
                exit 1
              }
            done
            run_onix_theme list --json | jq -e '
              type == "array"
              and length == 11
              and ([.[].id] == ["op-xy","op-1-field","braun-tp1","e-ink-focus","kanagawa","tokyo-night","onix-obsidian","catppuccin-mocha","gruvbox-dark","nord","rose-pine"])
            ' >/dev/null || {
              echo "${host.hostName}: onix-theme list --json failed 11-pack contract" >&2
              exit 1
            }

            # 6b. status --json matches canonical rex-niri / onix-flow schema with all 11 available_packs
            run_onix_theme status --json | jq -e '
              .pack == "op-xy"
              and .mode == "dark"
              and .density == "studio"
              and .shader == "none"
              and .source == "default"
              and .updated_at == 0
              and (.available_packs | length == 11)
              and (.available_packs | index("onix-obsidian") != null)
              and (.available_packs | index("rose-pine") != null)
            ' >/dev/null || {
              echo "${host.hostName}: onix-theme status --json schema mismatch" >&2
              exit 1
            }

            # 6c. seed + apply new curated pack + Rio shader + Niri KDL + 0600 state.json + toggle-mode + next
            run_onix_theme seed --quiet
            test -L "$sandbox_dir/config/onix-theme/current"
            test -f "$sandbox_dir/config/niri/onix-theme.kdl"
            test -L "$sandbox_dir/config/fuzzel/fuzzel.ini"

            apply_out="$(run_onix_theme apply --pack onix-obsidian --density compact --shader subtle-grain --source test --no-notify-daemon)"
            printf '%s\n' "$apply_out" | grep -Fq "applied pack=onix-obsidian mode=dark density=compact shader=subtle-grain source=test" || {
              echo "${host.hostName}: unexpected onix-theme apply output: $apply_out" >&2
              exit 1
            }
            state_mode="$(stat -c '%a' "$sandbox_dir/state/onix-theme/state.json")"
            [ "$state_mode" = "600" ] || {
              echo "${host.hostName}: expected state.json mode 600, got $state_mode" >&2
              exit 1
            }
            grep -Fq "gaps 4" "$sandbox_dir/config/niri/onix-theme.kdl"
            grep -Fq "#FF5A1F" "$sandbox_dir/config/niri/onix-theme.kdl"
            grep -Fq 'backend = "Webgpu"' "$sandbox_dir/config/rio/config.toml"
            grep -Fq 'subtle-grain.slangp' "$sandbox_dir/config/rio/config.toml"
            grep -Fq 'background = "#0A0A0C"' "$sandbox_dir/config/rio/config.toml"
            grep -Fq 'margin = [8]' "$sandbox_dir/config/rio/config.toml"
            grep -Fq 'size = 11' "$sandbox_dir/config/rio/config.toml"

            run_onix_theme toggle-mode --no-notify-daemon --quiet
            run_onix_theme status --json | jq -e '.pack == "op-1-field" and .mode == "light" and .density == "compact" and .shader == "subtle-grain"' >/dev/null
            run_onix_theme toggle --no-notify-daemon --quiet
            run_onix_theme status --json | jq -e '.pack == "op-xy" and .mode == "dark"' >/dev/null

            run_onix_theme shader none --no-notify-daemon --quiet
            grep -Fq 'backend = "Vulkan"' "$sandbox_dir/config/rio/config.toml"
            if grep -Eq '^[[:space:]]*filters[[:space:]]*=' "$sandbox_dir/config/rio/config.toml"; then
              echo "${host.hostName}: rio/config.toml still has filters after shader none" >&2
              exit 1
            fi

            run_onix_theme next --no-notify-daemon --quiet
            run_onix_theme status --json | jq -e '.pack == "op-1-field"' >/dev/null

            # 6d. pick uses fuzzel --only-match and never crashes on unmatched Enter ("zzz")
            ln -sf ${lib.escapeShellArg mockFuzzel} "$sandbox_dir/mock-bin/fuzzel"
            PATH="$sandbox_dir/mock-bin:$PATH" MOCK_FUZZEL_REPLY="zzz" run_onix_theme pick --quiet
            run_onix_theme status --json | jq -e '.pack == "op-1-field"' >/dev/null
            PATH="$sandbox_dir/mock-bin:$PATH" MOCK_FUZZEL_REPLY="8" run_onix_theme pick --quiet
            run_onix_theme status --json | jq -e '.pack == "catppuccin-mocha" and .mode == "dark"' >/dev/null

            # 6e. invalid pack fails closed with exit 2
            set +e
            run_onix_theme apply --pack invalid-pack --no-notify-daemon >/dev/null 2>&1
            bad_rc=$?
            set -e
            [ "$bad_rc" -eq 2 ] || {
              echo "${host.hostName}: expected exit 2 for invalid pack, got $bad_rc" >&2
              exit 1
            }
            rm -rf "$sandbox_dir"

            # 7. rex-niri wrapper defaults REX_NIRI_TERMINAL to the host's apps.terminal.command
            test -x ${lib.escapeShellArg "${host.rexNiriPkg}/bin/rex-niri"}
            test -x ${lib.escapeShellArg "${host.rexNiriPkg}/bin/rex-attach"}
            grep -Fq ${lib.escapeShellArg host.terminalApp.command} ${lib.escapeShellArg "${host.rexNiriPkg}/bin/rex-niri"} || {
              echo "${host.hostName}: rex-niri wrapper missing default terminal ${host.terminalApp.command}" >&2
              exit 1
            }
          '') hostChecks}

          echo "Desktop OP-XY checks passed for: ${lib.concatStringsSep ", " targetHosts}" > "$out"
        '';
  };
}
