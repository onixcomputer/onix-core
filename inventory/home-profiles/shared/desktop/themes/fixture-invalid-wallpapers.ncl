let mk_theme = import "./mk-theme.ncl" in
let input = import "./fixture-input.ncl" in
mk_theme (
  input
  & {
    wallpapers = {
      collection = { "invalid.png" = { url = "https://example.org/invalid.png" } },
    },
  }
)
