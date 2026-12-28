# Rose Pine theme — all natural pine, faux fur and a bit of soho vibes
let mk_theme = import "./mk-theme.ncl" in

mk_theme {
  name = "Rose Pine",
  author = "Rose Pine",
  variant = "dark",

  # Surface colors (Base, Surface, Overlay, Highlight Med, Muted, Subtle, Text)
  base00 = "#191724",
  base01 = "#1f1d2e",
  base02 = "#26233a",
  base03 = "#403d52",
  base04 = "#6e6a86",
  base05 = "#908caa",
  base06 = "#e0def4",
  base07 = "#f4f2fc",

  # Semantic colors (Love, Rose, Gold, Pine, Foam, Iris)
  red = "#eb6f92",
  orange = "#ebbcba",
  yellow = "#f6c177",
  green = "#31748f",
  cyan = "#9ccfd8",
  blue = "#9ccfd8",
  purple = "#c4a7e7",
  magenta = "#eb6f92",

  # Terminal colors
  term_black = "#26233a",
  term_red = "#eb6f92",
  term_green = "#31748f",
  term_yellow = "#f6c177",
  term_blue = "#9ccfd8",
  term_magenta = "#c4a7e7",
  term_cyan = "#ebbcba",
  term_white = "#e0def4",

  term_bright_black = "#6e6a86",
  term_bright_red = "#eb6f92",
  term_bright_green = "#31748f",
  term_bright_yellow = "#f6c177",
  term_bright_blue = "#9ccfd8",
  term_bright_magenta = "#c4a7e7",
  term_bright_cyan = "#ebbcba",
  term_bright_white = "#e0def4",

  # Special UI colors
  bg = "#191724",
  bg_dark = "#13111c",
  bg_highlight = "#26233a",
  fg = "#e0def4",
  fg_dim = "#908caa",
  border = "#403d52",
  accent = "#c4a7e7",
  accent2 = "#ebbcba",
  comment = "#6e6a86",
  term_bg = "#191724",
  term_fg = "#e0def4",
  term_selection = "#c4a7e7",

  # Hyprland / compositor border geometry
  hypr = {
    active_border = "rgba(c4a7e7ff) rgba(ebbcbaff) 45deg",
    inactive_border = "rgba(403d52aa)",
    border_size = 2,
    gaps_in = 6,
    gaps_out = 6,
    rounding = 10,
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
    main_fg = "#e0def4",
    hi_fg = "#c4a7e7",
    selected_bg = "#26233a",
    inactive_fg = "#6e6a86",
  },
  bar_waybar = {
    bg = "#13111c",
    fg = "#e0def4",
    accent = "#c4a7e7",
    tooltip_bg = "#1f1d2e",
    muted = "#26233a",
    warning = "#f6c177",
    critical = "#eb6f92",
    critical_bg = "#191724",
    charging = "#9ccfd8",
  },
}
