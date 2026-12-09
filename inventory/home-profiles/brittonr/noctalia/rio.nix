# Rio GPU-accelerated terminal client configured in Plain mode so Rex remains
# the sole multiplexer (no competing local Rio tabs or split chrome).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  k = config.keymap;
  ta = k.terminalActions;

  # Rio [bindings.keys] requires "control" (not "ctrl") in `with`.
  rioMods = lib.concatStringsSep " | " (
    map (
      mod:
      let
        lower = lib.toLower mod;
      in
      if lower == "ctrl" then "control" else lower
    ) (lib.splitString "+" k.modifiers.terminal)
  );

  # Map unified keymap key names to Rio key names.
  rioKey =
    key:
    let
      mapping = {
        "equal" = "=";
        "minus" = "-";
        "page_up" = "pageup";
        "page_down" = "pagedown";
        "enter" = "return";
      };
    in
    mapping.${key} or key;

  cursorBlinkMs = builtins.floor (
    builtins.mul (builtins.fromJSON config.terminal.cursorBlinkInterval) 1000
  );

  # Route localhost URLs clicked/hinted inside local or remote Rex sessions
  # through Port Mesh (`rex-niri`) when attached to a remote host, or directly
  # via xdg-open when local.
  rexOpenMesh = pkgs.writeShellApplication {
    name = "rex-open-mesh";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.xdg-utils
    ];
    text = ''
      url="''${1:-}"
      # Trim surrounding whitespace and common trailing punctuation.
      url="''${url#"''${url%%[![:space:]]*}"}"
      url="''${url%"''${url##*[![:space:]]}"}"
      while [[ "$url" == *[.,\;:\)\]\>\"\'] ]]; do
        url="''${url%?}"
      done

      if [[ -z "$url" ]]; then
        exit 0
      fi

      if [[ ! "$url" =~ ^https?://(localhost|127\.0\.0\.1|\[::1\]):([0-9]+)(.*)$ ]]; then
        exec xdg-open "$url"
      fi

      port="''${BASH_REMATCH[2]}"
      rest="''${BASH_REMATCH[3]}"
      if (( port < 1 || port > 65535 )); then
        exec xdg-open "$url"
      fi

      host="''${REX_NIRI_HOST:-''${REX_HOST:-}}"
      if [[ -z "$host" ]] && command -v niri >/dev/null 2>&1; then
        app_id="$(niri msg --json focused-window 2>/dev/null | jq -r '.app_id // empty' || true)"
        if [[ "$app_id" =~ ^rex\.([^.]+)\. ]]; then
          host="''${BASH_REMATCH[1]}"
        fi
      fi
      host="''${host:-local}"

      local_host=""
      if [[ -r /proc/sys/kernel/hostname ]]; then
        local_host="$(cat /proc/sys/kernel/hostname 2>/dev/null || true)"
        local_host="''${local_host%%.*}"
      fi

      if [[ "$host" == "local" || ( -n "$local_host" && "$host" == "$local_host" ) ]]; then
        exec xdg-open "$url"
      fi

      # Normalize host slug to match rex-niri Port Mesh DNS labels.
      host_slug="$(printf '%s' "$host" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9-' '-')"
      host_slug="''${host_slug#-}"
      host_slug="''${host_slug%-}"
      host_slug="''${host_slug:-local}"

      mesh_port="''${REX_NIRI_PORT_MESH_PORT:-18080}"
      if [[ "$mesh_port" =~ ^[0-9]+$ ]] && (( mesh_port > 0 && mesh_port <= 65535 )); then
        if (exec 3<>/dev/tcp/127.0.0.1/"$mesh_port") 2>/dev/null; then
          exec 3>&-
          exec xdg-open "http://''${port}.''${host_slug}.localhost:''${mesh_port}''${rest}"
        fi
      fi

      if command -v rex-niri >/dev/null 2>&1; then
        exec rex-niri preview "$host" "$port"
      fi

      exec xdg-open "$url"
    '';
  };

  # Launch Rio directly as a Rex client frontend (`rex-rio [--app-id ID] [--title-placeholder TITLE] [rex-attach args...]`).
  rexRio = pkgs.writeShellApplication {
    name = "rex-rio";
    runtimeInputs = [ pkgs.rio ];
    text = ''
      title_placeholder="Rex"
      app_id=""
      attach_args=()

      while [[ $# -gt 0 ]]; do
        case "$1" in
          --title-placeholder)
            if [[ $# -lt 2 ]]; then
              echo "rex-rio: --title-placeholder requires a value" >&2
              exit 2
            fi
            title_placeholder="$2"
            shift 2
            ;;
          --app-id)
            if [[ $# -lt 2 ]]; then
              echo "rex-rio: --app-id requires a value" >&2
              exit 2
            fi
            app_id="$2"
            attach_args+=("$1" "$2")
            shift 2
            ;;
          --)
            shift
            attach_args+=("$@")
            break
            ;;
          *)
            attach_args+=("$1")
            shift
            ;;
        esac
      done

      rio_args=(--title-placeholder "$title_placeholder")
      if [[ -n "$app_id" ]]; then
        rio_args+=(--app-id "$app_id")
      fi

      exec ${lib.getExe pkgs.rio} "''${rio_args[@]}" -e rex-attach "''${attach_args[@]}"
    '';
  };
  # Compiled Onix design-token themes for Rio (~/.config/rio/themes/<pack>.toml).
  dt = config.onix.designTokens;
  rioThemeFiles = lib.listToAttrs (
    map (
      pack:
      lib.nameValuePair "rio/themes/${pack}.toml" {
        source = "${dt.bundles.${pack}}/rio-theme.toml";
      }
    ) dt.packNames
  );

  # RetroArch .slangp / .slang GPU shader presets for Rio WebGPU backend.
  subtleGrainSlangp = ''
    shaders = "1"
    shader0 = "subtle-grain.slang"
    filter_linear0 = "false"
    wrap_mode0 = "clamp_to_border"
    scale_type0 = "viewport"
  '';

  subtleGrainSlang = ''
    #version 450

    layout(push_constant) uniform Push
    {
        vec4 SourceSize;
        vec4 OriginalSize;
        vec4 OutputSize;
        uint FrameCount;
    } params;

    layout(std140, set = 0, binding = 0) uniform UBO
    {
        mat4 MVP;
    } global;

    #pragma stage vertex
    layout(location = 0) in vec4 Position;
    layout(location = 1) in vec2 TexCoord;
    layout(location = 0) out vec2 vTexCoord;

    void main()
    {
        gl_Position = global.MVP * Position;
        vTexCoord = TexCoord;
    }

    #pragma stage fragment
    layout(location = 0) in vec2 vTexCoord;
    layout(location = 0) out vec4 FragColor;
    layout(set = 0, binding = 2) uniform sampler2D Source;

    float hash12(vec2 p)
    {
        vec3 p3 = fract(vec3(p.xyx) * 0.1031);
        p3 += dot(p3, p3.yzx + 33.33);
        return fract((p3.x + p3.y) * p3.z);
    }

    void main()
    {
        vec4 color = texture(Source, vTexCoord);
        float luma = dot(color.rgb, vec3(0.2126, 0.7152, 0.0722));
        // Preserve pure OLED #000000 black while applying ultra-subtle analog grain to lit pixels.
        float mask = smoothstep(0.005, 0.08, luma);
        vec2 px = floor(vTexCoord * params.OutputSize.xy);
        float n = (hash12(px) - 0.5) * 0.022;
        vec2 centered = vTexCoord - 0.5;
        float vignette = 1.0 - dot(centered, centered) * 0.08;
        vec3 outRgb = clamp(color.rgb * vignette + vec3(n * mask), 0.0, 1.0);
        FragColor = vec4(outRgb, color.a);
    }
  '';

  crtLottesSlangp = ''
    shaders = "1"
    shader0 = "crt-lottes.slang"
    filter_linear0 = "true"
    wrap_mode0 = "clamp_to_border"
    scale_type0 = "viewport"
  '';

  crtLottesSlang = ''
    #version 450

    layout(push_constant) uniform Push
    {
        vec4 SourceSize;
        vec4 OriginalSize;
        vec4 OutputSize;
        uint FrameCount;
    } params;

    layout(std140, set = 0, binding = 0) uniform UBO
    {
        mat4 MVP;
    } global;

    #pragma stage vertex
    layout(location = 0) in vec4 Position;
    layout(location = 1) in vec2 TexCoord;
    layout(location = 0) out vec2 vTexCoord;

    void main()
    {
        gl_Position = global.MVP * Position;
        vTexCoord = TexCoord;
    }

    #pragma stage fragment
    layout(location = 0) in vec2 vTexCoord;
    layout(location = 0) out vec4 FragColor;
    layout(set = 0, binding = 2) uniform sampler2D Source;

    void main()
    {
        vec4 base = texture(Source, vTexCoord);
        // Subtle horizontal phosphor glow
        vec2 dx = vec2(params.SourceSize.z, 0.0);
        vec3 glow = 0.25 * texture(Source, vTexCoord - dx).rgb
                  + 0.50 * base.rgb
                  + 0.25 * texture(Source, vTexCoord + dx).rgb;
        vec3 color = mix(base.rgb, glow, 0.16);

        // Gentle Lottes-style scanlines (readable at 12pt monospace)
        float scanPhase = sin(vTexCoord.y * params.OutputSize.y * 3.14159265);
        float scan = mix(0.91, 1.03, scanPhase * scanPhase);

        // Subtle aperture-grille triad modulation
        float triad = mod(floor(vTexCoord.x * params.OutputSize.x), 3.0);
        vec3 mask = vec3(0.97);
        if (triad < 0.5) {
            mask.r = 1.03;
        } else if (triad < 1.5) {
            mask.g = 1.03;
        } else {
            mask.b = 1.03;
        }

        // Preserve pure OLED black background
        float luma = dot(base.rgb, vec3(0.2126, 0.7152, 0.0722));
        float active = smoothstep(0.004, 0.06, luma);
        vec3 crt = color * scan * mask;
        FragColor = vec4(clamp(mix(base.rgb, crt, active), 0.0, 1.0), base.a);
    }
  '';
in
{
  programs.rio = {
    enable = true;
    package = pkgs.rio;
  };

  home.packages = [
    rexOpenMesh
    rexRio
  ];

  # Convert ~/.config/rio/config.toml from a nix-store symlink into a writable
  # file after linkGeneration so `onix-theme` can hot-reload colors, density,
  # and WebGPU shader presets live without rebuilding.
  home.activation.makeRioConfigMutable = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    rio_cfg="''${XDG_CONFIG_HOME:-$HOME/.config}/rio/config.toml"
    if [ -L "$rio_cfg" ]; then
      content="$(cat "$rio_cfg")"
      rm "$rio_cfg"
      printf '%s\n' "$content" > "$rio_cfg"
      chmod 644 "$rio_cfg"
    fi
  '';

  # Declarative Rio configuration (Plain mode + GPU renderer + OP-XY default
  # palette + compiled theme packs + WebGPU shader presets + OSC 133 nav).
  xdg.configFile = rioThemeFiles // {
    "rio/shaders/subtle-grain.slangp".text = subtleGrainSlangp;
    "rio/shaders/subtle-grain.slang".text = subtleGrainSlang;
    "rio/shaders/crt-lottes.slangp".text = crtLottesSlangp;
    "rio/shaders/crt-lottes.slang".text = crtLottesSlang;

    "rio/config.toml" = {
      force = true;
      text = ''
    confirm-before-quit = false
    copy-on-select = false
    hide-mouse-cursor-when-typing = true
    scrollback-history-limit = ${toString config.terminal.scrollbackLines}
    enable-scroll-bar = true
    shell-integration = true
    line-height = 1.0
    margin = [${toString config.layout.terminal.padding}]

    [navigation]
    # Keep Rex as the sole multiplexer: disable Rio tabs and split chrome.
    mode = "Plain"
    use-split = false
    clickable = false
    hide-if-single = true

    [renderer]
    performance = "High"
    backend = "Vulkan"
    strategy = "Events"
    disable-unfocused-render = false
    # Optional RetroArch (.slangp) GPU shader hook (switch backend to "Webgpu"):
    # backend = "Webgpu"
    # filters = [
    #   "~/.config/rio/shaders/crt-lottes.slangp",
    # ]

    [window]
    mode = "Windowed"
    opacity = 1.0
    decorations = "Enabled"

    [fonts]
    family = "${config.font.mono}"
    size = ${toString config.font.size.terminal}
    hinting = true
    use-drawable-chars = true

    [cursor]
    shape = "block"
    blinking = true
    blinking-interval = ${toString cursorBlinkMs}

    [effects]
    trail-cursor = ${if config.terminal.cursorTrail > 0 then "true" else "false"}

    [bell]
    audio = false

    [keyboard]
    disable-ctlseqs-alt = false
    ime-cursor-positioning = true
    use-kitty-keyboard-protocol = true

    # OP-XY / Dieter Rams monochrome + TE Vermilion palette (matches Pixel GhosttyTerminalView)
    [colors]
    background = "#000000"
    foreground = "#F2F1ED"
    cursor = "#FF4500"
    vi-cursor = "#FF4500"
    selection-background = "#242424"
    selection-foreground = "#F2F1ED"
    hint-background = "#FF4500"
    hint-foreground = "#000000"
    search-match-background = "#242424"
    search-match-foreground = "#F2F1ED"
    search-focused-match-background = "#FF4500"
    search-focused-match-foreground = "#000000"
    black = "#141414"
    red = "#D9534F"
    green = "#4CAF78"
    yellow = "#E0A84B"
    blue = "#6F8FA8"
    magenta = "#B08498"
    cyan = "#6CA39E"
    white = "#D8D6D0"
    light-black = "#555553"
    light-red = "#FF4500"
    light-green = "#2EBD6E"
    light-yellow = "#E5A93C"
    light-blue = "#8BA9C2"
    light-magenta = "#C49BB0"
    light-cyan = "#88BCB6"
    light-white = "#F2F1ED"

    [hints]
    alphabet = "${k.hintChars}"

    # Localhost URLs routed through Rex Port Mesh (checked before generic URLs).
    [[hints.rules]]
    regex = 'https?://(localhost|127\.0\.0\.1|\[::1\]):[0-9]+[^\s]*'
    hyperlinks = false
    post-processing = true
    persist = false
    command = "rex-open-mesh"

    [hints.rules.mouse]
    enabled = true
    mods = ["Control"]

    [hints.rules.binding]
    key = "M"
    mods = ["Control", "Shift"]

    # Fleet entity UUIDs (conversations, Rex sessions/blocks, Kiln IDs) -> copy.
    [[hints.rules]]
    regex = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
    hyperlinks = false
    post-processing = false
    persist = false
    action = "Copy"

    [hints.rules.mouse]
    enabled = true
    mods = ["Alt"]

    [hints.rules.binding]
    key = "Y"
    mods = ["Control", "Shift"]

    # file:line(:col) diagnostics and stack frames -> copy.
    [[hints.rules]]
    regex = '(?:(?:\.\.?/|~/|/)?[A-Za-z0-9_.\-]+(?:/[A-Za-z0-9_.\-]+)*\.[A-Za-z0-9_+\-]+):[0-9]+(?::[0-9]+)?'
    hyperlinks = false
    post-processing = false
    persist = false
    action = "Copy"

    [hints.rules.mouse]
    enabled = true
    mods = ["Alt"]

    [hints.rules.binding]
    key = "E"
    mods = ["Control", "Shift"]

    # OSC 8 hyperlinks and general URLs -> platform default handler.
    [[hints.rules]]
    regex = 'https?://[^\s<>"]+'
    hyperlinks = true
    post-processing = true
    persist = false
    action = "Open"

    [hints.rules.mouse]
    enabled = true
    mods = ["Control"]

    [hints.rules.binding]
    key = "O"
    mods = ["Control", "Shift"]

    [bindings]
    keys = [
      # Font size controls
      { key = "${rioKey ta.fontUp}", with = "${rioMods}", action = "IncreaseFontSize" },
      { key = "${rioKey ta.fontDown}", with = "${rioMods}", action = "DecreaseFontSize" },
      { key = "${rioKey ta.fontReset}", with = "${rioMods}", action = "ResetFontSize" },

      # Copy / paste
      { key = "${rioKey ta.copy}", with = "${rioMods}", action = "Copy" },
      { key = "${rioKey ta.paste}", with = "${rioMods}", action = "Paste" },

      # Scrolling & clear scrollback
      { key = "${rioKey ta.scrollPageUp}", with = "${rioMods}", action = "ScrollPageUp" },
      { key = "${rioKey ta.scrollPageDown}", with = "${rioMods}", action = "ScrollPageDown" },
      { key = "${rioKey ta.scrollHome}", with = "${rioMods}", action = "ScrollToTop" },
      { key = "${rioKey ta.scrollEnd}", with = "${rioMods}", action = "ScrollToBottom" },
      { key = "backspace", with = "${rioMods}", action = "ClearHistory" },

      # OSC 133 semantic prompt navigation (matches Kitty/WezTerm + z/x aliases)
      { key = "${rioKey ta.promptPrev}", with = "${rioMods}", action = "ScrollToPrevPrompt" },
      { key = "${rioKey ta.promptNext}", with = "${rioMods}", action = "ScrollToNextPrompt" },
      { key = "z", with = "${rioMods}", action = "ScrollToPrevPrompt" },
      { key = "x", with = "${rioMods}", action = "ScrollToNextPrompt" },
    ]
  '';
    };
  };
}
