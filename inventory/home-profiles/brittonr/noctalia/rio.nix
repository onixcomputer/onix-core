# Rio GPU-accelerated terminal client configured in Plain mode so Rex remains
# the sole multiplexer (no competing local Rio tabs or split chrome).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  theme = config.theme.data;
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

  # Declarative Rio configuration (Plain mode + GPU renderer + Noctalia theme
  # + fleet-aware hints + OSC 133 prompt navigation).
  xdg.configFile."rio/config.toml".text = ''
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

    [colors]
    background = "${theme.bg.hex}"
    foreground = "${theme.fg.hex}"
    cursor = "${theme.fg.hex}"
    vi-cursor = "${theme.accent.hex}"
    selection-background = "${theme.accent.hex}"
    selection-foreground = "${theme.bg.hex}"
    hint-background = "${theme.accent.hex}"
    hint-foreground = "${theme.bg.hex}"
    search-match-background = "${theme.bg_highlight.hex}"
    search-match-foreground = "${theme.fg.hex}"
    search-focused-match-background = "${theme.accent.hex}"
    search-focused-match-foreground = "${theme.bg.hex}"
    black = "${theme.term_black.hex}"
    red = "${theme.term_red.hex}"
    green = "${theme.term_green.hex}"
    yellow = "${theme.term_yellow.hex}"
    blue = "${theme.term_blue.hex}"
    magenta = "${theme.term_magenta.hex}"
    cyan = "${theme.term_cyan.hex}"
    white = "${theme.term_white.hex}"
    light-black = "${theme.term_bright_black.hex}"
    light-red = "${theme.term_bright_red.hex}"
    light-green = "${theme.term_bright_green.hex}"
    light-yellow = "${theme.term_bright_yellow.hex}"
    light-blue = "${theme.term_bright_blue.hex}"
    light-magenta = "${theme.term_bright_magenta.hex}"
    light-cyan = "${theme.term_bright_cyan.hex}"
    light-white = "${theme.term_bright_white.hex}"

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
}
