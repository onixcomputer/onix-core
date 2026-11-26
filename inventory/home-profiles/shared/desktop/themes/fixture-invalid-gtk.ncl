let mk_theme = import "./mk-theme.ncl" in
let input = import "./fixture-input.ncl" in
mk_theme (input & { gtk = { prefer_dark_theme = "yes" } })
