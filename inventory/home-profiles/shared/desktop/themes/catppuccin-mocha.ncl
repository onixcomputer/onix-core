# Catppuccin Mocha theme — soothing pastel dark palette
let mk_theme = import "./mk-theme.ncl" in

mk_theme {
  name = "Catppuccin Mocha",
  author = "Catppuccin",
  variant = "dark",

  # Surface colors (Base, Mantle, Surface0..Overlay0, Subtext1, Text, Rosewater)
  base00 = "#1e1e2e",
  base01 = "#181825",
  base02 = "#313244",
  base03 = "#45475a",
  base04 = "#6c7086",
  base05 = "#bac2de",
  base06 = "#cdd6f4",
  base07 = "#f5e0dc",

  # Semantic colors
  red = "#f38ba8",
  orange = "#fab387",
  yellow = "#f9e2af",
  green = "#a6e3a1",
  cyan = "#94e2d5",
  blue = "#89b4fa",
  purple = "#cba6f7",
  magenta = "#f5c2e7",

  # Terminal colors
  term_black = "#45475a",
  term_red = "#f38ba8",
  term_green = "#a6e3a1",
  term_yellow = "#f9e2af",
  term_blue = "#89b4fa",
  term_magenta = "#f5c2e7",
  term_cyan = "#94e2d5",
  term_white = "#bac2de",

  term_bright_black = "#585b70",
  term_bright_red = "#f38ba8",
  term_bright_green = "#a6e3a1",
  term_bright_yellow = "#f9e2af",
  term_bright_blue = "#89b4fa",
  term_bright_magenta = "#cba6f7",
  term_bright_cyan = "#89dceb",
  term_bright_white = "#cdd6f4",

  # Special UI colors
  bg = "#1e1e2e",
  bg_dark = "#11111b",
  bg_highlight = "#313244",
  fg = "#cdd6f4",
  fg_dim = "#a6adc8",
  border = "#45475a",
  accent = "#cba6f7",
  accent2 = "#89b4fa",
  comment = "#6c7086",
  term_bg = "#1e1e2e",
  term_fg = "#cdd6f4",
  term_selection = "#cba6f7",

  # Hyprland / compositor border geometry
  hypr = {
    active_border = "rgba(cba6f7ff) rgba(89b4faff) 45deg",
    inactive_border = "rgba(45475aaa)",
    border_size = 2,
    gaps_in = 6,
    gaps_out = 6,
    rounding = 10,
  },

  # GTK (names only — packages added in Nix)
  gtk = {
    theme_name = "catppuccin-mocha-mauve-standard",
    icon_theme_name = "Papirus-Dark",
    prefer_dark_theme = true,
  },

  # Wallpapers — wl-walls animated wallpaper via noctalia plugin
  wallpapers = {
    main = "wl-walls",
    collection = {},
  },

  # Sub-palettes
  btop = {
    main_fg = "#cdd6f4",
    hi_fg = "#cba6f7",
    selected_bg = "#313244",
    inactive_fg = "#6c7086",
  },
  bar_waybar = {
    bg = "#11111b",
    fg = "#cdd6f4",
    accent = "#cba6f7",
    tooltip_bg = "#181825",
    muted = "#313244",
    warning = "#f9e2af",
    critical = "#f38ba8",
    critical_bg = "#1e1e2e",
    charging = "#a6e3a1",
  },
}
