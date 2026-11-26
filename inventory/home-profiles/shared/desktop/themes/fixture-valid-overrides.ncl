let mk_theme = import "./mk-theme.ncl" in
let input = import "./fixture-input.ncl" in
mk_theme (
  input
  & {
    accent = "#123456",
    accent2 = "#abcdef",
    bg_dark = "#050607",
    opacity = { terminal = "0.75" },
    waybar = { module_radius = "0" },
    editor = { black = "#123456" },
    gtk = { prefer_dark_theme = false },
    wallpapers = {
      main = "fixture.png",
      collection = {
        "fixture.png" = {
          url = "https://example.org/fixture.png",
          sha256 = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
        },
      },
    },
  }
)
