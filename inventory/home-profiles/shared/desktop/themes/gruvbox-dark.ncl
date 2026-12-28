# Gruvbox Dark theme by Pavel Pertsev (morhetz)
let mk_theme = import "./mk-theme.ncl" in

mk_theme {
  name = "Gruvbox Dark",
  author = "Pavel Pertsev (morhetz)",
  variant = "dark",

  # Surface colors (bg0..bg3, gray, fg2, fg1, fg0)
  base00 = "#282828",
  base01 = "#3c3836",
  base02 = "#504945",
  base03 = "#665c54",
  base04 = "#928374",
  base05 = "#d5c4a1",
  base06 = "#ebdbb2",
  base07 = "#fbf1c7",

  # Semantic colors
  red = "#fb4934",
  orange = "#fe8019",
  yellow = "#fabd2f",
  green = "#b8bb26",
  cyan = "#8ec07c",
  blue = "#83a598",
  purple = "#d3869b",
  magenta = "#d3869b",

  # Terminal colors
  term_black = "#282828",
  term_red = "#cc241d",
  term_green = "#98971a",
  term_yellow = "#d79921",
  term_blue = "#458588",
  term_magenta = "#b16286",
  term_cyan = "#689d6a",
  term_white = "#a89984",

  term_bright_black = "#928374",
  term_bright_red = "#fb4934",
  term_bright_green = "#b8bb26",
  term_bright_yellow = "#fabd2f",
  term_bright_blue = "#83a598",
  term_bright_magenta = "#d3869b",
  term_bright_cyan = "#8ec07c",
  term_bright_white = "#ebdbb2",

  # Special UI colors
  bg = "#282828",
  bg_dark = "#1d2021",
  bg_highlight = "#3c3836",
  fg = "#ebdbb2",
  fg_dim = "#bdae93",
  border = "#504945",
  accent = "#fe8019",
  accent2 = "#fabd2f",
  comment = "#928374",
  term_bg = "#282828",
  term_fg = "#ebdbb2",
  term_selection = "#fe8019",

  # Hyprland / compositor border geometry
  hypr = {
    active_border = "rgba(fe8019ff) rgba(fabd2fff) 45deg",
    inactive_border = "rgba(504945aa)",
    border_size = 2,
    gaps_in = 6,
    gaps_out = 6,
    rounding = 4,
  },

  # GTK (names only — packages added in Nix)
  gtk = {
    theme_name = "Gruvbox-Dark",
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
    main_fg = "#ebdbb2",
    hi_fg = "#fe8019",
    selected_bg = "#3c3836",
    inactive_fg = "#928374",
  },
  bar_waybar = {
    bg = "#1d2021",
    fg = "#ebdbb2",
    accent = "#fe8019",
    tooltip_bg = "#3c3836",
    muted = "#504945",
    warning = "#fabd2f",
    critical = "#fb4934",
    critical_bg = "#282828",
    charging = "#b8bb26",
  },
}
