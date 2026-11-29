let mk_theme = import "./mk-theme.ncl" in
let input = import "./fixture-input.ncl" in
mk_theme (input & { editor = { blak = "#000000" } })
