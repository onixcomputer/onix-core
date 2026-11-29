# Color and theme contracts.
#
# Validates hex color format, provides derived-form computation,
# and defines the theme schema for the unified color system.
# Imported by mk-theme.ncl and individual theme files.

# --- Hex conversion lookup table ---
let hex_chars = {
  "0" = 0,
  "1" = 1,
  "2" = 2,
  "3" = 3,
  "4" = 4,
  "5" = 5,
  "6" = 6,
  "7" = 7,
  "8" = 8,
  "9" = 9,
  "a" = 10,
  "b" = 11,
  "c" = 12,
  "d" = 13,
  "e" = 14,
  "f" = 15,
  "A" = 10,
  "B" = 11,
  "C" = 12,
  "D" = 13,
  "E" = 14,
  "F" = 15,
}
in

let hex_byte_to_dec_ = fun hi lo =>
  hex_chars."%{hi}" * 16 + hex_chars."%{lo}"
in

let HexColor_ =
  std.contract.from_validator (match {
    value if std.is_string value
      && std.string.is_match "^#[0-9a-fA-F]{6}$" value => 'Ok,
    value if std.is_string value =>
      'Error {
        message = "invalid hex color: \"%{value}\"",
        notes = ["Expected format: #rrggbb (e.g. #ff6600)"],
      },
    _ => 'Error { message = "hex color must be a string" },
  }
  )
in

let mk_color_ = fun raw =>
  let hex | HexColor_ = raw in
  let lo = std.string.lowercase hex in
  let r = hex_byte_to_dec_ (std.string.substring 1 2 lo) (std.string.substring 2 3 lo) in
  let g = hex_byte_to_dec_ (std.string.substring 3 4 lo) (std.string.substring 4 5 lo) in
  let b = hex_byte_to_dec_ (std.string.substring 5 6 lo) (std.string.substring 6 7 lo) in
  let rs = std.to_string r in
  let gs = std.to_string g in
  let bs = std.to_string b in
  {
    hex = lo,
    no_hash = std.string.substring 1 7 lo,
    rgb = "%{rs}, %{gs}, %{bs}",
    ansi = "38;2;%{rs};%{gs};%{bs}",
  }
in

# Theme input fields are intentionally closed: unlike wallpaper filenames, these
# override names are part of the theme API and typos must not disappear.
let Opacity = {
  terminal | String | optional,
  popups | String | optional,
  notifications | String | optional,
}
in
let Waybar = {
  workspace_hover_opacity | String | optional,
  workspace_hover_border_opacity | String | optional,
  workspace_active_shadow_opacity | String | optional,
  workspace_active_hover_shadow_opacity | String | optional,
  module_bg_opacity | String | optional,
  module_radius | String | optional,
}
in
let Hypr = {
  active_border | String | optional,
  inactive_border | String | optional,
  border_size | Number | optional,
  gaps_in | Number | optional,
  gaps_out | Number | optional,
  rounding | Number | optional,
}
in
let Gtk = {
  theme_name | String | optional,
  icon_theme_name | String | optional,
  prefer_dark_theme | Bool | optional,
}
in
let Wallpaper = { url | String, sha256 | String } in
let Wallpapers = {
  main | String | optional,
  collection | { _ : Wallpaper } | optional,
}
in
let Editor = {
  black | HexColor_ | optional,
  selection_dark | HexColor_ | optional,
  selection_light | HexColor_ | optional,
  popup_dark | HexColor_ | optional,
  popup_light | HexColor_ | optional,
  surface_dark | HexColor_ | optional,
  surface_light | HexColor_ | optional,
  keyword_control | HexColor_ | optional,
  keyword_control_light | HexColor_ | optional,
  function_dark | HexColor_ | optional,
  function_builtin_dark | HexColor_ | optional,
  function_light | HexColor_ | optional,
  function_builtin_light | HexColor_ | optional,
  string_dark | HexColor_ | optional,
  string_regexp_dark | HexColor_ | optional,
  string_light | HexColor_ | optional,
  string_regexp_light | HexColor_ | optional,
  constant_dark | HexColor_ | optional,
  constant_light | HexColor_ | optional,
  type_dark | HexColor_ | optional,
  type_builtin_dark | HexColor_ | optional,
  type_light | HexColor_ | optional,
  type_builtin_light | HexColor_ | optional,
  variable_param_dark | HexColor_ | optional,
  variable_param_light | HexColor_ | optional,
  comment_dark | HexColor_ | optional,
  comment_light | HexColor_ | optional,
  bracket_dark | HexColor_ | optional,
  bracket_light | HexColor_ | optional,
  error_red | HexColor_ | optional,
  hint_color | HexColor_ | optional,
  statusline_select_dark | HexColor_ | optional,
  statusline_select_light | HexColor_ | optional,
}
in
let ZenDark = {
  bg | HexColor_ | optional,
  bg_elevated | HexColor_ | optional,
  bg_surface | HexColor_ | optional,
  fg | HexColor_ | optional,
  fg_muted | HexColor_ | optional,
  fg_inactive | HexColor_ | optional,
  fg_virtual | HexColor_ | optional,
  fg_linenr | HexColor_ | optional,
  fg_linenr_selected | HexColor_ | optional,
  fg_punctuation | HexColor_ | optional,
  cursor | HexColor_ | optional,
  cursor_primary | HexColor_ | optional,
  cursor_match | HexColor_ | optional,
  selection | HexColor_ | optional,
  selection_primary | HexColor_ | optional,
  statusline_insert_bg | HexColor_ | optional,
  statusline_select_bg | HexColor_ | optional,
  menu_selected_bg | HexColor_ | optional,
  menu_selected_fg | HexColor_ | optional,
  heading | HexColor_ | optional,
  heading1 | HexColor_ | optional,
  heading2 | HexColor_ | optional,
  heading3 | HexColor_ | optional,
  italic | HexColor_ | optional,
  link | HexColor_ | optional,
  link_url | HexColor_ | optional,
  quote | HexColor_ | optional,
  raw | HexColor_ | optional,
  list_checked | HexColor_ | optional,
  list_unchecked | HexColor_ | optional,
  keyword | HexColor_ | optional,
  comment | HexColor_ | optional,
  type | HexColor_ | optional,
  variable | HexColor_ | optional,
  constant | HexColor_ | optional,
  diag_hint | HexColor_ | optional,
  diag_info | HexColor_ | optional,
  diag_warning | HexColor_ | optional,
  diag_error | HexColor_ | optional,
  diff_plus | HexColor_ | optional,
  diff_minus | HexColor_ | optional,
  diff_delta | HexColor_ | optional,
}
in
let ZenLight = {
  bg | HexColor_ | optional,
  bg_elevated | HexColor_ | optional,
  bg_surface | HexColor_ | optional,
  fg | HexColor_ | optional,
  fg_muted | HexColor_ | optional,
  fg_inactive | HexColor_ | optional,
  fg_linenr | HexColor_ | optional,
  fg_linenr_selected | HexColor_ | optional,
  fg_virtual | HexColor_ | optional,
  fg_punctuation | HexColor_ | optional,
  cursor | HexColor_ | optional,
  cursor_primary | HexColor_ | optional,
  cursor_match | HexColor_ | optional,
  selection | HexColor_ | optional,
  selection_primary | HexColor_ | optional,
  statusline_insert_bg | HexColor_ | optional,
  statusline_select_bg | HexColor_ | optional,
  menu_selected_bg | HexColor_ | optional,
  menu_selected_fg | HexColor_ | optional,
  heading | HexColor_ | optional,
  heading1 | HexColor_ | optional,
  heading2 | HexColor_ | optional,
  heading3 | HexColor_ | optional,
  italic | HexColor_ | optional,
  link | HexColor_ | optional,
  link_url | HexColor_ | optional,
  quote | HexColor_ | optional,
  raw | HexColor_ | optional,
  keyword | HexColor_ | optional,
  comment | HexColor_ | optional,
  diag_hint | HexColor_ | optional,
  diag_warning | HexColor_ | optional,
  diag_error | HexColor_ | optional,
  diff_plus | HexColor_ | optional,
  diff_minus | HexColor_ | optional,
  diff_delta | HexColor_ | optional,
}
in
let Rainbow = {
  red | HexColor_ | optional,
  yellow | HexColor_ | optional,
  blue | HexColor_ | optional,
  orange | HexColor_ | optional,
  green | HexColor_ | optional,
  violet | HexColor_ | optional,
  cyan | HexColor_ | optional,
}
in
let Btop = {
  main_fg | HexColor_ | optional,
  hi_fg | HexColor_ | optional,
  selected_bg | HexColor_ | optional,
  inactive_fg | HexColor_ | optional,
}
in
let BarWaybar = {
  bg | HexColor_ | optional,
  fg | HexColor_ | optional,
  accent | HexColor_ | optional,
  tooltip_bg | HexColor_ | optional,
  muted | HexColor_ | optional,
  warning | HexColor_ | optional,
  critical | HexColor_ | optional,
  critical_bg | HexColor_ | optional,
  charging | HexColor_ | optional,
}
in
let Misc = {
  docker_accent | HexColor_ | optional,
  screencast_active | HexColor_ | optional,
  screencast_inactive | HexColor_ | optional,
}
in
let Grayscale = {
  white | HexColor_ | optional,
  light | HexColor_ | optional,
  medium | HexColor_ | optional,
  dim | HexColor_ | optional,
  dark | HexColor_ | optional,
  muted | HexColor_ | optional,
}
in
let ThemeInput_ = {
  name | String,
  author | String,
  variant | String,
  base00 | HexColor_,
  base01 | HexColor_,
  base02 | HexColor_,
  base03 | HexColor_,
  base04 | HexColor_,
  base05 | HexColor_,
  base06 | HexColor_,
  base07 | HexColor_,
  red | HexColor_,
  orange | HexColor_,
  yellow | HexColor_,
  green | HexColor_,
  cyan | HexColor_,
  blue | HexColor_,
  purple | HexColor_,
  magenta | HexColor_,
  bg | HexColor_ | optional,
  bg_dark | HexColor_ | optional,
  bg_highlight | HexColor_ | optional,
  fg | HexColor_ | optional,
  fg_dim | HexColor_ | optional,
  border | HexColor_ | optional,
  accent | HexColor_ | optional,
  accent2 | HexColor_ | optional,
  comment | HexColor_ | optional,
  term_bg | HexColor_ | optional,
  term_fg | HexColor_ | optional,
  term_selection | HexColor_ | optional,
  term_black | HexColor_ | optional,
  term_red | HexColor_ | optional,
  term_green | HexColor_ | optional,
  term_yellow | HexColor_ | optional,
  term_blue | HexColor_ | optional,
  term_magenta | HexColor_ | optional,
  term_cyan | HexColor_ | optional,
  term_white | HexColor_ | optional,
  term_bright_black | HexColor_ | optional,
  term_bright_red | HexColor_ | optional,
  term_bright_green | HexColor_ | optional,
  term_bright_yellow | HexColor_ | optional,
  term_bright_blue | HexColor_ | optional,
  term_bright_magenta | HexColor_ | optional,
  term_bright_cyan | HexColor_ | optional,
  term_bright_white | HexColor_ | optional,
  opacity | Opacity | optional,
  waybar | Waybar | optional,
  hypr | Hypr | optional,
  gtk | Gtk | optional,
  wallpapers | Wallpapers | optional,
  editor | Editor | optional,
  zen_dark | ZenDark | optional,
  zen_light | ZenLight | optional,
  rainbow | Rainbow | optional,
  btop | Btop | optional,
  bar_waybar | BarWaybar | optional,
  misc | Misc | optional,
  grayscale | Grayscale | optional,
}
in

# --- Exported contracts and utilities ---
{
  ThemeInput = ThemeInput_,

  HexColor = HexColor_,

  mk_color = mk_color_,

  # Apply mk_color to every field in a flat record of hex strings
  mk_colors = fun record =>
    std.record.map (fun _name hex => mk_color_ hex) record,
}
