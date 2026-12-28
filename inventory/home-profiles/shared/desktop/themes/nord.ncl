# Nord theme by Arctic Ice Studio — arctic, north-bluish palette
let mk_theme = import "./mk-theme.ncl" in

mk_theme {
  name = "Nord",
  author = "Arctic Ice Studio",
  variant = "dark",

  # Surface colors (Polar Night nord0..nord3 -> Snow Storm nord4..nord6)
  base00 = "#2e3440",
  base01 = "#3b4252",
  base02 = "#434c5e",
  base03 = "#4c566a",
  base04 = "#616e88",
  base05 = "#d8dee9",
  base06 = "#e5e9f0",
  base07 = "#eceff4",

  # Semantic colors (Aurora & Frost)
  red = "#bf616a",
  orange = "#d08770",
  yellow = "#ebcb8b",
  green = "#a3be8c",
  cyan = "#88c0d0",
  blue = "#81a1c1",
  purple = "#b48ead",
  magenta = "#b48ead",

  # Terminal colors
  term_black = "#3b4252",
  term_red = "#bf616a",
  term_green = "#a3be8c",
  term_yellow = "#ebcb8b",
  term_blue = "#81a1c1",
  term_magenta = "#b48ead",
  term_cyan = "#88c0d0",
  term_white = "#e5e9f0",

  term_bright_black = "#4c566a",
  term_bright_red = "#bf616a",
  term_bright_green = "#a3be8c",
  term_bright_yellow = "#ebcb8b",
  term_bright_blue = "#81a1c1",
  term_bright_magenta = "#b48ead",
  term_bright_cyan = "#8fbcbb",
  term_bright_white = "#eceff4",

  # Special UI colors
  bg = "#2e3440",
  bg_dark = "#242933",
  bg_highlight = "#3b4252",
  fg = "#eceff4",
  fg_dim = "#d8dee9",
  border = "#4c566a",
  accent = "#88c0d0",
  accent2 = "#81a1c1",
  comment = "#616e88",
  term_bg = "#2e3440",
  term_fg = "#eceff4",
  term_selection = "#88c0d0",

  # Hyprland / compositor border geometry
  hypr = {
    active_border = "rgba(88c0d0ff) rgba(81a1c1ff) 45deg",
    inactive_border = "rgba(4c566aaa)",
    border_size = 2,
    gaps_in = 6,
    gaps_out = 6,
    rounding = 8,
  },

  # GTK (names only — packages added in Nix)
  gtk = {
    theme_name = "Nordic",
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
    main_fg = "#eceff4",
    hi_fg = "#88c0d0",
    selected_bg = "#434c5e",
    inactive_fg = "#616e88",
  },
  bar_waybar = {
    bg = "#242933",
    fg = "#eceff4",
    accent = "#88c0d0",
    tooltip_bg = "#3b4252",
    muted = "#434c5e",
    warning = "#ebcb8b",
    critical = "#bf616a",
    critical_bg = "#2e3440",
    charging = "#a3be8c",
  },
}
