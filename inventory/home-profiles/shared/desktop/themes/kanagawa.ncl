# Kanagawa Wave theme by Tommaso Laurenzi (rebelot)
let mk_theme = import "./mk-theme.ncl" in

mk_theme {
  name = "Kanagawa",
  author = "Tommaso Laurenzi (rebelot)",
  variant = "dark",

  # Surface colors (sumiInk3..sumiInk6, fujiGray, oldWhite, fujiWhite)
  base00 = "#1f1f28",
  base01 = "#2a2a37",
  base02 = "#363646",
  base03 = "#54546d",
  base04 = "#727169",
  base05 = "#c8c093",
  base06 = "#dcd7ba",
  base07 = "#e6e0c2",

  # Semantic colors
  red = "#c34043",
  orange = "#ffa066",
  yellow = "#c0a36e",
  green = "#76946a",
  cyan = "#6a9589",
  blue = "#7e9cd8",
  purple = "#957fb8",
  magenta = "#d27e99",

  # Terminal colors
  term_black = "#090618",
  term_red = "#c34043",
  term_green = "#76946a",
  term_yellow = "#c0a36e",
  term_blue = "#7e9cd8",
  term_magenta = "#957fb8",
  term_cyan = "#6a9589",
  term_white = "#c8c093",

  term_bright_black = "#727169",
  term_bright_red = "#e82424",
  term_bright_green = "#98bb6c",
  term_bright_yellow = "#e6c384",
  term_bright_blue = "#7fb4ca",
  term_bright_magenta = "#938aa9",
  term_bright_cyan = "#7aa89f",
  term_bright_white = "#dcd7ba",

  # Special UI colors
  bg = "#1f1f28",
  bg_dark = "#16161d",
  bg_highlight = "#2a2a37",
  fg = "#dcd7ba",
  fg_dim = "#c8c093",
  border = "#54546d",
  accent = "#7e9cd8",
  accent2 = "#957fb8",
  comment = "#727169",
  term_bg = "#1f1f28",
  term_fg = "#dcd7ba",
  term_selection = "#7e9cd8",

  # Hyprland / compositor border geometry
  hypr = {
    active_border = "rgba(7e9cd8ff) rgba(957fb8ff) 45deg",
    inactive_border = "rgba(54546daa)",
    border_size = 2,
    gaps_in = 6,
    gaps_out = 6,
    rounding = 6,
  },

  # GTK (names only — packages added in Nix)
  gtk = {
    theme_name = "Adwaita-dark",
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
    main_fg = "#dcd7ba",
    hi_fg = "#7e9cd8",
    selected_bg = "#363646",
    inactive_fg = "#727169",
  },
  bar_waybar = {
    bg = "#16161d",
    fg = "#dcd7ba",
    accent = "#7e9cd8",
    tooltip_bg = "#2a2a37",
    muted = "#363646",
    warning = "#e6c384",
    critical = "#c34043",
    critical_bg = "#1f1f28",
    charging = "#98bb6c",
  },
}
