# Wallpaper settings for noctalia-shell (v5 schema)
config: {
  # -- Wallpaper --
  wallpaper = {
    enabled = true;
    # Preserve ~/git/wallpapers as the primary wallpaper directory while
    # surfacing the hermetic 4K OP-XY Braun grille in dark mode.
    directory = config.paths.wallpapersRepo;
    directory_dark = "${config.xdg.dataHome}/wallpapers";
    directory_light = "";
    per_monitor_directories = false;
    fill_mode = config.wallpaper.fillMode;
    fill_color = "#000000";
    edge_smoothness = 0.05;
    sync_transitions = true;
    transition_duration = config.wallpaper.transitionDuration;
    transition_on_startup = false;
    automation = {
      enabled = config.wallpaper.automationEnabled;
      interval_seconds = config.wallpaper.randomIntervalSec;
      order = config.wallpaper.changeMode;
      pause_on_fullscreen = false;
      recursive = false;
    };
  };
}
