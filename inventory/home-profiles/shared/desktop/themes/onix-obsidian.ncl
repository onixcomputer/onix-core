# Onix Obsidian theme — flagship OnixOS OLED-obsidian palette with ember accents
let mk_theme = import "./mk-theme.ncl" in

mk_theme {
  name = "Onix Obsidian",
  author = "Onix Computer",
  variant = "dark",

  # Surface colors (8 levels from obsidian void to crisp highlight)
  base00 = "#0a0a0c",
  base01 = "#121318",
  base02 = "#1c1e26",
  base03 = "#2e313d",
  base04 = "#5c6070",
  base05 = "#a6a9b4",
  base06 = "#ecebe4",
  base07 = "#ffffff",

  # Semantic colors
  red = "#f43f5e",
  orange = "#ff5a1f",
  yellow = "#f5a623",
  green = "#34d399",
  cyan = "#22d3ee",
  blue = "#38bdf8",
  purple = "#a78bfa",
  magenta = "#e879f9",

  # Terminal colors
  term_black = "#121318",
  term_red = "#f43f5e",
  term_green = "#34d399",
  term_yellow = "#f5a623",
  term_blue = "#38bdf8",
  term_magenta = "#e879f9",
  term_cyan = "#22d3ee",
  term_white = "#a6a9b4",

  term_bright_black = "#4a4e5e",
  term_bright_red = "#fb7185",
  term_bright_green = "#6ee7b7",
  term_bright_yellow = "#fbbf24",
  term_bright_blue = "#7dd3fc",
  term_bright_magenta = "#c4b5fd",
  term_bright_cyan = "#67e8f9",
  term_bright_white = "#ecebe4",

  # Special UI colors
  bg = "#0a0a0c",
  bg_dark = "#050507",
  bg_highlight = "#1c1e26",
  fg = "#ecebe4",
  fg_dim = "#a6a9b4",
  border = "#2e313d",
  accent = "#ff5a1f",
  accent2 = "#f5a623",
  comment = "#5c6070",
  term_bg = "#0a0a0c",
  term_fg = "#ecebe4",
  term_selection = "#ff5a1f",

  # Opacity — high-contrast obsidian surfaces
  opacity = {
    terminal = "1.0",
    popups = "0.96",
    notifications = "0.96",
  },

  # Hyprland / compositor border geometry
  hypr = {
    active_border = "rgba(ff5a1fff) rgba(f5a623ff) 45deg",
    inactive_border = "rgba(2e313daa)",
    border_size = 2,
    gaps_in = 6,
    gaps_out = 6,
    rounding = 0,
  },

  # Waybar overrides
  waybar = {
    module_radius = "0",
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
    main_fg = "#ecebe4",
    hi_fg = "#ff5a1f",
    selected_bg = "#1c1e26",
    inactive_fg = "#5c6070",
  },
  bar_waybar = {
    bg = "#050507",
    fg = "#ecebe4",
    accent = "#ff5a1f",
    tooltip_bg = "#121318",
    muted = "#1c1e26",
    warning = "#f5a623",
    critical = "#f43f5e",
    critical_bg = "#1c1e26",
    charging = "#34d399",
  },
}
