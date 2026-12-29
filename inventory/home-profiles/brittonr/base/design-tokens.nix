# Onix Unified Design Tokens — Home Manager options & per-pack bundle generator.
#
# Evaluates `./design-tokens.ncl` via the Nickel WASM plugin (enforcing all
# schema and WCAG 2.1 contrast contracts at eval time) and exposes:
#   - `config.onix.designTokens.defaultPack`
#   - `config.onix.designTokens.packs`
#   - `config.onix.designTokens.packNames`
#   - `config.onix.designTokens.active`
#   - `config.onix.designTokens.bundles.<pack>`
#   - `config.onix.designTokens.catalogJson`
#
# Pure HM option declarations only — live XDG config wiring and the
# `onix-theme` switcher CLI live in the desktop switcher module.
{
  inputs,
  lib,
  pkgs,
  config,
  options,
  ...
}:
let
  # Use x86_64-linux wasm-plugins — WASM bytecode is arch-independent and
  # matches settings.nix / apps.nix / bar.nix in brittonr/base.
  plugins = inputs.self.packages.x86_64-linux.wasm-plugins;
  wasm = import "${inputs.self}/lib/wasm.nix" { inherit plugins; };

  catalog = wasm.evalNickelFile ./design-tokens.ncl;
  packs = catalog.packs;
  packNames = catalog.packOrder;

  noHash = hex: lib.removePrefix "#" hex;

  hostOrder = [
    "britton-desktop"
    "aspen3"
    "aspen1"
    "aspen2"
    "britton-air"
    "instantfill-vm"
    "cproof-brittonr"
  ];

  # Fallback procedural 4K wallpaper renderer used only on hosts that do not
  # import shared/desktop/opxy-braun-wallpaper.nix.
  fallbackMkProceduralWallpaper =
    pack:
    let
      wp = pack.wallpaper;
      shadowColor = pack.surface.shadow;
      svgContent =
        if wp.pattern == "braun-grille" then
          ''
            <svg xmlns="http://www.w3.org/2000/svg" width="3840" height="2160" viewBox="0 0 3840 2160">
              <defs>
                <pattern id="braun-grille" width="24" height="24" patternUnits="userSpaceOnUse">
                  <circle cx="12" cy="12" r="2.3" fill="${wp.dotColor}" fill-opacity="${toString wp.dotAlpha}"/>
                </pattern>
                <radialGradient id="oled-vignette" gradientUnits="userSpaceOnUse" cx="1920" cy="993.6" r="2312.5">
                  <stop offset="0%" stop-color="${wp.baseColor}" stop-opacity="0"/>
                  <stop offset="56%" stop-color="${wp.baseColor}" stop-opacity="${
                    toString (wp.vignetteOpacity * 0.1875)
                  }"/>
                  <stop offset="100%" stop-color="${wp.baseColor}" stop-opacity="${toString wp.vignetteOpacity}"/>
                </radialGradient>
              </defs>
              <rect width="3840" height="2160" fill="${wp.baseColor}"/>
              <rect width="3840" height="2160" fill="url(#braun-grille)"/>
              <rect width="3840" height="2160" fill="url(#oled-vignette)"/>
            </svg>
          ''
        else if wp.pattern == "etched-grid" then
          ''
            <svg xmlns="http://www.w3.org/2000/svg" width="3840" height="2160" viewBox="0 0 3840 2160">
              <defs>
                <pattern id="etched-minor" width="48" height="48" patternUnits="userSpaceOnUse">
                  <path d="M 48 0 L 0 0 0 48" fill="none" stroke="${wp.dotColor}" stroke-width="1" stroke-opacity="${toString (wp.dotAlpha * 0.45)}"/>
                </pattern>
                <pattern id="etched-major" width="192" height="192" patternUnits="userSpaceOnUse">
                  <path d="M 192 0 L 0 0 0 192" fill="none" stroke="${wp.dotColor}" stroke-width="1.25" stroke-opacity="${toString wp.dotAlpha}"/>
                  <path d="M -5 0 L 5 0 M 0 -5 L 0 5" fill="none" stroke="${wp.dotColor}" stroke-width="1.5" stroke-opacity="${toString wp.dotAlpha}"/>
                </pattern>
                <radialGradient id="etched-vignette" gradientUnits="userSpaceOnUse" cx="1920" cy="1080" r="2380">
                  <stop offset="0%" stop-color="${shadowColor}" stop-opacity="0"/>
                  <stop offset="68%" stop-color="${shadowColor}" stop-opacity="${
                    toString (wp.vignetteOpacity * 0.25)
                  }"/>
                  <stop offset="100%" stop-color="${shadowColor}" stop-opacity="${toString wp.vignetteOpacity}"/>
                </radialGradient>
              </defs>
              <rect width="3840" height="2160" fill="${wp.baseColor}"/>
              <rect width="3840" height="2160" fill="url(#etched-minor)"/>
              <rect width="3840" height="2160" fill="url(#etched-major)"/>
              <g fill="none" stroke="${wp.accentColor}" stroke-width="1.5" stroke-opacity="0.28">
                <path d="M 96 124 L 96 96 L 124 96"/>
                <path d="M 3744 124 L 3744 96 L 3716 96"/>
                <path d="M 96 2036 L 96 2064 L 124 2064"/>
                <path d="M 3744 2036 L 3744 2064 L 3716 2064"/>
              </g>
              <rect width="3840" height="2160" fill="url(#etched-vignette)"/>
            </svg>
          ''
        else if wp.pattern == "micro-grid" then
          ''
            <svg xmlns="http://www.w3.org/2000/svg" width="3840" height="2160" viewBox="0 0 3840 2160">
              <defs>
                <pattern id="micro-dots" width="32" height="32" patternUnits="userSpaceOnUse">
                  <circle cx="16" cy="16" r="1.5" fill="${wp.dotColor}" fill-opacity="${toString wp.dotAlpha}"/>
                </pattern>
                <pattern id="major-dots" width="160" height="160" patternUnits="userSpaceOnUse">
                  <circle cx="16" cy="16" r="2.2" fill="${wp.dotColor}" fill-opacity="${toString wp.dotAlpha}"/>
                </pattern>
                <radialGradient id="micro-vignette" gradientUnits="userSpaceOnUse" cx="1920" cy="993.6" r="2312.5">
                  <stop offset="0%" stop-color="${shadowColor}" stop-opacity="0"/>
                  <stop offset="58%" stop-color="${shadowColor}" stop-opacity="${
                    toString (wp.vignetteOpacity * 0.25)
                  }"/>
                  <stop offset="100%" stop-color="${shadowColor}" stop-opacity="${toString wp.vignetteOpacity}"/>
                </radialGradient>
              </defs>
              <rect width="3840" height="2160" fill="${wp.baseColor}"/>
              <rect width="3840" height="2160" fill="url(#micro-dots)"/>
              <rect width="3840" height="2160" fill="url(#major-dots)"/>
              <rect width="3840" height="2160" fill="url(#micro-vignette)"/>
            </svg>
          ''
        else if wp.pattern == "paper-fiducials" then
          ''
            <svg xmlns="http://www.w3.org/2000/svg" width="3840" height="2160" viewBox="0 0 3840 2160">
              <defs>
                <pattern id="paper-dots" width="64" height="64" patternUnits="userSpaceOnUse">
                  <circle cx="32" cy="32" r="1.15" fill="${wp.dotColor}" fill-opacity="${toString wp.dotAlpha}"/>
                </pattern>
                <radialGradient id="paper-vignette" gradientUnits="userSpaceOnUse" cx="1920" cy="1080" r="2420">
                  <stop offset="0%" stop-color="${shadowColor}" stop-opacity="0"/>
                  <stop offset="72%" stop-color="${shadowColor}" stop-opacity="${
                    toString (wp.vignetteOpacity * 0.25)
                  }"/>
                  <stop offset="100%" stop-color="${shadowColor}" stop-opacity="${toString wp.vignetteOpacity}"/>
                </radialGradient>
              </defs>
              <rect width="3840" height="2160" fill="${wp.baseColor}"/>
              <rect width="3840" height="2160" fill="url(#paper-dots)"/>
              <g fill="none" stroke="${wp.accentColor}" stroke-width="1.5" stroke-opacity="0.22">
                <path d="M 96 128 L 96 96 L 128 96"/>
                <path d="M 3744 128 L 3744 96 L 3712 96"/>
                <path d="M 96 2032 L 96 2064 L 128 2064"/>
                <path d="M 3744 2032 L 3744 2064 L 3712 2064"/>
                <path d="M 1906 96 L 1934 96 M 1920 82 L 1920 110"/>
                <path d="M 1906 2064 L 1934 2064 M 1920 2050 L 1920 2078"/>
              </g>
              <rect width="3840" height="2160" fill="url(#paper-vignette)"/>
            </svg>
          ''
        else
          throw "design-tokens: unknown wallpaper pattern '${wp.pattern}'";
      svgFile = pkgs.writeText "onix-wallpaper-${pack.id}.svg" svgContent;
    in
    pkgs.runCommand "onix-wallpaper-${pack.id}.png"
      {
        nativeBuildInputs = [ pkgs.librsvg ];
      }
      ''
        rsvg-convert \
          --width=3840 \
          --height=2160 \
          --format=png \
          --output="$out" \
          ${svgFile}
      '';

  mkWallpaper =
    if (options.onix ? opxy) && (options.onix.opxy ? mkProceduralWallpaper) then
      config.onix.opxy.mkProceduralWallpaper
    else
      fallbackMkProceduralWallpaper;

  # Noctalia v5 palette variant (Material 3 surface/ink/accent + terminal ANSI16).
  mkNoctaliaVariant = p: {
    mPrimary = p.accent.primary;
    mOnPrimary = p.ink.inverse;
    mSecondary = p.accent.secondary;
    mOnSecondary = p.ink.inverse;
    mTertiary = p.accent.tertiary;
    mOnTertiary = p.ink.inverse;
    mError = p.accent.err;
    mOnError = p.ink.inverse;
    mSurface = p.surface.canvas;
    mOnSurface = p.ink.primary;
    mSurfaceVariant = p.surface.elevated;
    mOnSurfaceVariant = p.ink.muted;
    mOutline = p.surface.hairline;
    mShadow = p.surface.shadow;
    mHover = p.accent.hover;
    mOnHover = p.ink.inverse;
    terminal = {
      normal = {
        black = p.ansi16.black;
        red = p.ansi16.red;
        green = p.ansi16.green;
        yellow = p.ansi16.yellow;
        blue = p.ansi16.blue;
        magenta = p.ansi16.magenta;
        cyan = p.ansi16.cyan;
        white = p.ansi16.white;
      };
      bright = {
        black = p.ansi16.lightBlack;
        red = p.ansi16.lightRed;
        green = p.ansi16.lightGreen;
        yellow = p.ansi16.lightYellow;
        blue = p.ansi16.lightBlue;
        magenta = p.ansi16.lightMagenta;
        cyan = p.ansi16.lightCyan;
        white = p.ansi16.lightWhite;
      };
      foreground = p.ink.primary;
      background = p.surface.canvas;
      selectionFg = p.ink.primary;
      selectionBg = p.surface.selection;
      cursorText = p.ansi16.cursorText;
      cursor = p.ansi16.cursor;
    };
  };

  mkNoctaliaPalette =
    p:
    let
      paired = packs.${p.pair};
      darkPack = if p.mode == "dark" then p else paired;
      lightPack = if p.mode == "light" then p else paired;
    in
    {
      dark = mkNoctaliaVariant darkPack;
      light = mkNoctaliaVariant lightPack;
    };

  mkRioThemeToml = p: ''
    # Onix Design Tokens — ${p.label} (${p.id})
    [colors]
    background = "${p.surface.canvas}"
    foreground = "${p.ink.primary}"
    cursor = "${p.ansi16.cursor}"
    vi-cursor = "${p.ansi16.cursor}"
    selection-background = "${p.surface.selection}"
    selection-foreground = "${p.ink.primary}"
    hint-background = "${p.accent.primary}"
    hint-foreground = "${p.ansi16.cursorText}"
    search-match-background = "${p.surface.selection}"
    search-match-foreground = "${p.ink.primary}"
    search-focused-match-background = "${p.accent.primary}"
    search-focused-match-foreground = "${p.ansi16.cursorText}"
    black = "${p.ansi16.black}"
    red = "${p.ansi16.red}"
    green = "${p.ansi16.green}"
    yellow = "${p.ansi16.yellow}"
    blue = "${p.ansi16.blue}"
    magenta = "${p.ansi16.magenta}"
    cyan = "${p.ansi16.cyan}"
    white = "${p.ansi16.white}"
    light-black = "${p.ansi16.lightBlack}"
    light-red = "${p.ansi16.lightRed}"
    light-green = "${p.ansi16.lightGreen}"
    light-yellow = "${p.ansi16.lightYellow}"
    light-blue = "${p.ansi16.lightBlue}"
    light-magenta = "${p.ansi16.lightMagenta}"
    light-cyan = "${p.ansi16.lightCyan}"
    light-white = "${p.ansi16.lightWhite}"
  '';

  renderNiriRexRule = prefix: hex: ''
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
    }
  '';

  mkNiriThemeKdl =
    p:
    let
      hostRules = map (h: renderNiriRexRule h p.hostSpaces.${h}) hostOrder;
      aliasRules = [
        (renderNiriRexRule "instantfill" p.hostSpaces."instantfill-vm")
        (renderNiriRexRule "preview" p.accent.secondary)
      ];
    in
    ''
      // Onix Design Tokens — ${p.label} (${p.id})
      layout {
          gaps ${toString p.geometry.gaps}

          focus-ring {
              active-color "${p.accent.primary}"
              inactive-color "${p.surface.hairline}"
              urgent-color "${p.accent.err}"
          }

          border {
              width ${toString p.geometry.borderWidth}
              active-color "${p.accent.primary}"
              inactive-color "${p.surface.hairline}"
              urgent-color "${p.accent.err}"
          }

          shadow {
              color "${p.surface.shadow}70"
          }

          tab-indicator {
              active-color "${p.accent.primary}"
              inactive-color "${p.surface.selection}"
              urgent-color "${p.accent.err}"
          }

          insert-hint {
              color "${p.accent.primary}80"
          }
      }

      recent-windows {
          highlight {
              active-color "${p.accent.primary}"
              urgent-color "${p.accent.err}"
          }
      }

      // Per-host Rex terminal Space borders
      ${lib.concatStringsSep "\n" (hostRules ++ aliasRules)}
    '';

  mkFuzzelIni = p: ''
    # Onix Design Tokens — ${p.label} (${p.id})
    [main]
    font=${p.geometry.fontFamily}:size=${toString p.geometry.fontSize}

    [colors]
    background=${noHash p.surface.panel}f2
    text=${noHash p.ink.primary}ff
    prompt=${noHash p.accent.primary}ff
    placeholder=${noHash p.ink.subtle}ff
    input=${noHash p.ink.primary}ff
    match=${noHash p.accent.primary}ff
    selection=${noHash p.surface.selection}ff
    selection-text=${noHash p.ink.primary}ff
    selection-match=${noHash p.accent.primary}ff
    counter=${noHash p.ink.muted}ff
    border=${noHash p.surface.hairline}ff

    [border]
    width=${toString p.geometry.borderWidth}
    radius=${toString p.geometry.radius}
  '';

  mkHelixToml = p: ''
    # Onix Design Tokens — ${p.label} (${p.id})
    "ui.background" = { bg = "${p.surface.canvas}" }
    "ui.text" = { fg = "${p.ink.primary}" }
    "ui.text.focus" = { fg = "${p.ink.primary}", modifiers = ["bold"] }
    "ui.text.inactive" = { fg = "${p.ink.muted}" }
    "ui.statusline" = { fg = "${p.ink.primary}", bg = "${p.surface.panel}" }
    "ui.statusline.inactive" = { fg = "${p.ink.muted}", bg = "${p.surface.panel}" }
    "ui.statusline.normal" = { fg = "${p.ink.inverse}", bg = "${p.accent.primary}", modifiers = ["bold"] }
    "ui.statusline.insert" = { fg = "${p.ink.inverse}", bg = "${p.accent.tertiary}", modifiers = ["bold"] }
    "ui.statusline.select" = { fg = "${p.ink.inverse}", bg = "${p.accent.secondary}", modifiers = ["bold"] }
    "ui.cursor" = { fg = "${p.ansi16.cursorText}", bg = "${p.ansi16.cursor}" }
    "ui.cursor.primary" = { fg = "${p.ansi16.cursorText}", bg = "${p.ansi16.cursor}" }
    "ui.cursor.match" = { fg = "${p.accent.primary}", bg = "${p.surface.selection}", modifiers = ["bold"] }
    "ui.selection" = { bg = "${p.surface.selection}" }
    "ui.selection.primary" = { bg = "${p.surface.selection}" }
    "ui.menu" = { fg = "${p.ink.primary}", bg = "${p.surface.elevated}" }
    "ui.menu.selected" = { fg = "${p.ink.inverse}", bg = "${p.accent.primary}", modifiers = ["bold"] }
    "ui.popup" = { fg = "${p.ink.primary}", bg = "${p.surface.elevated}" }
    "ui.window" = { fg = "${p.surface.hairline}" }
    "ui.help" = { fg = "${p.ink.primary}", bg = "${p.surface.elevated}" }
    "ui.linenr" = { fg = "${p.ink.subtle}" }
    "ui.linenr.selected" = { fg = "${p.accent.primary}", modifiers = ["bold"] }
    "ui.virtual.whitespace" = { fg = "${p.surface.hairline}" }
    "ui.virtual.ruler" = { bg = "${p.surface.panel}" }
    "ui.virtual.indent-guide" = { fg = "${p.surface.hairline}" }

    "keyword" = { fg = "${p.accent.primary}", modifiers = ["bold"] }
    "keyword.control" = { fg = "${p.accent.primary}", modifiers = ["bold"] }
    "function" = { fg = "${p.accent.secondary}" }
    "function.builtin" = { fg = "${p.accent.secondary}", modifiers = ["bold"] }
    "type" = { fg = "${p.ansi16.cyan}" }
    "type.builtin" = { fg = "${p.ansi16.cyan}", modifiers = ["bold"] }
    "string" = { fg = "${p.accent.tertiary}" }
    "string.regexp" = { fg = "${p.ansi16.lightGreen}", modifiers = ["italic"] }
    "comment" = { fg = "${p.ink.subtle}", modifiers = ["italic"] }
    "variable" = { fg = "${p.ink.primary}" }
    "variable.parameter" = { fg = "${p.ink.muted}" }
    "constant" = { fg = "${p.accent.warn}", modifiers = ["bold"] }
    "constant.numeric" = { fg = "${p.accent.warn}" }
    "operator" = { fg = "${p.accent.primary}" }
    "punctuation" = { fg = "${p.ink.muted}" }
    "punctuation.bracket" = { fg = "${p.ink.muted}" }
    "tag" = { fg = "${p.accent.secondary}", modifiers = ["bold"] }
    "attribute" = { fg = "${p.accent.primary}" }
    "namespace" = { fg = "${p.ansi16.magenta}" }

    "diagnostic.error" = { underline = { color = "${p.accent.err}", style = "curl" } }
    "diagnostic.warning" = { underline = { color = "${p.accent.warn}", style = "curl" } }
    "diagnostic.info" = { underline = { color = "${p.accent.secondary}", style = "curl" } }
    "diagnostic.hint" = { underline = { color = "${p.ink.muted}", style = "curl" } }
    "error" = { fg = "${p.accent.err}", modifiers = ["bold"] }
    "warning" = { fg = "${p.accent.warn}", modifiers = ["bold"] }
    "info" = { fg = "${p.accent.secondary}" }
    "hint" = { fg = "${p.ink.muted}" }

    "diff.plus" = { fg = "${p.accent.ok}" }
    "diff.minus" = { fg = "${p.accent.err}" }
    "diff.delta" = { fg = "${p.accent.warn}" }

    rainbow = [
      "${p.accent.primary}",
      "${p.accent.secondary}",
      "${p.accent.tertiary}",
      "${p.accent.warn}",
      "${p.ansi16.magenta}",
      "${p.ansi16.cyan}",
    ]
  '';

  mkBtopTheme = p: ''
    # Onix Design Tokens — ${p.label} (${p.id})
    theme[main_bg]="${p.surface.canvas}"
    theme[main_fg]="${p.ink.primary}"
    theme[title]="${p.ink.primary}"
    theme[hi_fg]="${p.accent.primary}"
    theme[selected_bg]="${p.surface.selection}"
    theme[selected_fg]="${p.ink.primary}"
    theme[inactive_fg]="${p.ink.muted}"
    theme[proc_misc]="${p.accent.secondary}"
    theme[cpu_box]="${p.surface.hairline}"
    theme[mem_box]="${p.surface.hairline}"
    theme[net_box]="${p.surface.hairline}"
    theme[proc_box]="${p.surface.hairline}"
    theme[div_line]="${p.surface.hairline}"
    theme[temp_start]="${p.accent.ok}"
    theme[temp_mid]="${p.accent.warn}"
    theme[temp_end]="${p.accent.err}"
    theme[cpu_start]="${p.accent.ok}"
    theme[cpu_mid]="${p.accent.warn}"
    theme[cpu_end]="${p.accent.err}"
    theme[free_start]="${p.accent.ok}"
    theme[free_mid]="${p.accent.warn}"
    theme[free_end]="${p.accent.err}"
    theme[cached_start]="${p.accent.secondary}"
    theme[cached_mid]="${p.accent.warn}"
    theme[cached_end]="${p.accent.err}"
    theme[available_start]="${p.accent.ok}"
    theme[available_mid]="${p.accent.warn}"
    theme[available_end]="${p.accent.err}"
    theme[used_start]="${p.accent.ok}"
    theme[used_mid]="${p.accent.warn}"
    theme[used_end]="${p.accent.err}"
    theme[download_start]="${p.accent.secondary}"
    theme[download_mid]="${p.accent.ok}"
    theme[download_end]="${p.accent.primary}"
    theme[upload_start]="${p.accent.ok}"
    theme[upload_mid]="${p.accent.warn}"
    theme[upload_end]="${p.accent.primary}"
  '';

  mkFishColors = p: ''
    # Onix Design Tokens — ${p.label} (${p.id})
    set -g fish_color_normal ${noHash p.ink.primary}
    set -g fish_color_autosuggestion ${noHash p.ink.subtle}
    set -g fish_color_command ${noHash p.accent.tertiary}
    set -g fish_color_error ${noHash p.accent.err} --bold
    set -g fish_color_param ${noHash p.accent.secondary}
    set -g fish_color_quote ${noHash p.accent.warn}
    set -g fish_color_redirection ${noHash p.accent.primary}
    set -g fish_color_end ${noHash p.ansi16.cyan}
    set -g fish_color_comment ${noHash p.ink.subtle} --italics
    set -g fish_color_operator ${noHash p.accent.primary}
    set -g fish_color_escape ${noHash p.ansi16.cyan}
    set -g fish_color_cwd ${noHash p.accent.secondary}
    set -g fish_color_cwd_root ${noHash p.accent.err}
    set -g fish_color_user ${noHash p.accent.primary}
    set -g fish_color_host ${noHash p.accent.ok}
    set -g fish_color_host_remote ${noHash p.accent.warn}
    set -g fish_color_cancel -r
    set -g fish_color_search_match --background=${noHash p.surface.selection}
    set -g fish_color_selection --background=${noHash p.surface.selection}
    set -g fish_color_status ${noHash p.accent.err}
    set -g fish_color_valid_path --underline
    set -g fish_color_history_current --bold

    # Pager colors
    set -g fish_pager_color_completion ${noHash p.ink.primary}
    set -g fish_pager_color_description ${noHash p.ink.muted} --italics
    set -g fish_pager_color_prefix ${noHash p.accent.primary} --bold --underline
    set -g fish_pager_color_progress ${noHash p.ink.primary} --background=${noHash p.surface.selection}
    set -g fish_pager_color_selected_background --background=${noHash p.surface.selection}
  '';

  mkBundle =
    packName:
    let
      p = packs.${packName};
      wallpaperPng = mkWallpaper p;
    in
    pkgs.runCommand "onix-theme-bundle-${packName}"
      {
        nativeBuildInputs = [ pkgs.jq ];
        passAsFile = [
          "tokensRaw"
          "noctaliaRaw"
          "rioTheme"
          "niriTheme"
          "fuzzelIni"
          "helixToml"
          "btopTheme"
          "fishColors"
        ];
        tokensRaw = builtins.toJSON p;
        noctaliaRaw = builtins.toJSON (mkNoctaliaPalette p);
        rioTheme = mkRioThemeToml p;
        niriTheme = mkNiriThemeKdl p;
        fuzzelIni = mkFuzzelIni p;
        helixToml = mkHelixToml p;
        btopTheme = mkBtopTheme p;
        fishColors = mkFishColors p;
      }
      ''
        mkdir -p "$out"
        jq '.' "$tokensRawPath" > "$out/tokens.json"
        jq '.' "$noctaliaRawPath" > "$out/noctalia-palette.json"
        cp "$rioThemePath" "$out/rio-theme.toml"
        cp "$niriThemePath" "$out/niri-theme.kdl"
        cp "$fuzzelIniPath" "$out/fuzzel.ini"
        cp "$helixTomlPath" "$out/helix.toml"
        cp "$btopThemePath" "$out/btop.theme"
        cp "$fishColorsPath" "$out/fish-colors.fish"
        cp ${wallpaperPng} "$out/wallpaper.png"
      '';

  catalogJsonFile = pkgs.writeText "onix-design-tokens-catalog.json" (builtins.toJSON catalog);
in
{
  options.onix.designTokens = {
    defaultPack = lib.mkOption {
      type = lib.types.enum packNames;
      default = catalog.defaultPack;
      description = "Default Onix hardware design-token pack ID.";
    };

    packs = lib.mkOption {
      type = lib.types.attrsOf lib.types.attrs;
      readOnly = true;
      default = packs;
      description = "All validated Onix design-token packs evaluated from design-tokens.ncl.";
    };

    packNames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      readOnly = true;
      default = packNames;
      description = "Ordered list of available Onix design-token pack IDs.";
    };

    active = lib.mkOption {
      type = lib.types.attrs;
      readOnly = true;
      default = packs.${config.onix.designTokens.defaultPack};
      description = "Token record for the currently selected defaultPack.";
    };

    bundles = lib.mkOption {
      type = lib.types.attrsOf lib.types.package;
      readOnly = true;
      default = lib.genAttrs packNames mkBundle;
      description = "Per-pack Nix derivations containing tokens.json, noctalia-palette.json, rio-theme.toml, niri-theme.kdl, fuzzel.ini, helix.toml, btop.theme, fish-colors.fish, and 4K wallpaper.png.";
    };

    catalogJson = lib.mkOption {
      type = lib.types.path;
      readOnly = true;
      default = catalogJsonFile;
      description = "Store path to the full canonical JSON catalog of all 11 unified design-token packs.";
    };
  };
}
