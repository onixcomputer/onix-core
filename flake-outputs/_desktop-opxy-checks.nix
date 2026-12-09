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

      assertions = [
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
          condition =
            (noctaliaBarMain.margin_edge or 0) != 0
            || (noctaliaBarMain.radius or (-1)) == 0;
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
      ];
    in
    {
      inherit
        hostName
        assertions
        niriActivationFile
        rioConfigFile
        brittonrPluginDir
        braunWallpaperSource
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
            pkgs.gnugrep
            pkgs.gnused
            pkgs.jdk21_headless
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
          '') hostChecks}

          echo "Desktop OP-XY checks passed for: ${lib.concatStringsSep ", " targetHosts}" > "$out"
        '';
  };
}
