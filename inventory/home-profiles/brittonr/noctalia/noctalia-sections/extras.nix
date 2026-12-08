# Templates, hooks, plugins, and desktop widgets for noctalia-shell
config:
let
  # Reload every running helix editor (hx and zen wrappers share the same
  # binary, so both appear as `hx`/`.hx-wrapped`). Helix 25.07 handles
  # SIGUSR1 by reloading its config and re-applying its theme from disk,
  # which is how Noctalia activates a live dark/light switch.
  #
  # The Noctalia built-in helix template writes the current scheme to
  # ~/.config/helix/themes/noctalia.toml before hooks run, and the helix
  # wrapper overlays that mutable directory over its immutable config, so
  # this signal refreshes in-memory editors with the new colors. Uses only
  # shell builtins; no external process tools are required.
  reloadHelix = ''
    for p in /proc/[0-9]*; do
      read -r n < "$p/comm" 2>/dev/null || continue
      case "$n" in
        hx|.hx-wrapped) kill -USR1 "''${p#/proc/}" 2>/dev/null || true ;;
      esac
    done
  '';

  niriReload = "niri msg action load-config-file";
  mkRexHook =
    args: "${config.onix.rexNiri.packages.rex-niri}/bin/rex-niri ${args} >/dev/null 2>&1 || true";
  rexDeskSave = mkRexHook "desk save";
  rexDisownIdle = mkRexHook "disown-all";
  rexDisownAll = mkRexHook "disown-all --handoff";
in
{
  theme = {
    # Noctalia is the runtime palette authority. Its built-in Kanagawa
    # palette feeds every enabled template, while the colors_changed hook
    # reloads applications after Noctalia writes their generated files.
    # Set `mode` to "auto" to enable time-of-day scheduling instead.
    mode = "dark";
    source = "builtin";
    builtin = "Kanagawa";
    templates = {
      enable_builtin_templates = true;
      builtin_ids = [
        "niri"
        "kitty"
        "btop"
        "helix"
        "wezterm"
      ];
      enable_community_templates = false;
      community_ids = [ ];
    };
  };

  # -- Hooks --
  # Templates handle the theming. Hooks only tell running apps to reload:
  # niri reloads its merged config and helix refreshes its theme. They run
  # AFTER template outputs are written, so the reload reads new colors.
  # `colors_changed` fires on every palette apply (startup, mode toggle,
  # wallpaper scheme, schedule) and is the single reliable trigger.
  hooks = {
    started = "";
    colors_changed = [
      niriReload
      reloadHelix
    ];
    theme_mode_changed = "";
    wallpaper_changed = "";
    session_locked = [
      rexDeskSave
      rexDisownAll
    ];
    session_unlocked = "";
  };

  # -- Idle --
  # Release desktop Rex PTY ownership after 90s idle so picking up Rhubarb or
  # Chompy on the Pixel Fold never fights an unlocked desktop tile's width.
  # Noctalia's lock/screen-off/suspend behaviors stay disabled because
  # swayidle (idle.nix) owns screensaver/dim/DPMS/suspend.
  idle = {
    behavior_order = [
      "rex-disown"
      "lock"
      "screen-off"
      "lock-and-suspend"
    ];
    behavior = {
      rex-disown = {
        action = "custom";
        command = rexDisownIdle;
        enabled = true;
        locked_timeout = 0.0;
        resume_command = "";
        timeout = 90.0;
      };
    };
  };

  # -- Desktop Widgets --
  desktopWidgets = {
    enabled = false;
    gridSnap = false;
    monitorWidgets = [ ];
  };
}
