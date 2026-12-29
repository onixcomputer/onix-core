# Onix Unified Design Tokens — Single Source of Truth.
#
# Defines the canonical 11 unified theme packs (6 hardware-grade OP/Braun/studio
# packs + 5 curated dark packs) shared across NixOS desktop (Noctalia, Niri,
# Rio, Fuzzel, Helix, btop, Fish, procedural 4K wallpapers) and Android
# (`rex-android`).
#
# Enforces WCAG 2.1 relative-luminance contrast contracts at evaluation time:
#   - ink.primary on surface.canvas >= 7.0 (AAA)
#   - ink.muted   on surface.canvas >= 4.5 (AA)
#   - accent.primary on surface.canvas >= 3.5
#   - every hostSpaces.* on surface.panel >= 3.0
#
# Consumed by: design-tokens.nix (exposes options.onix.designTokens)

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

let hex_byte = fun hi lo =>
  hex_chars."%{hi}" * 16 + hex_chars."%{lo}"
in

let linearize_channel = fun byte =>
  let c = byte / 255 in
  if c <= 0.04045 then
    c / 12.92
  else
    std.number.pow ((c + 0.055) / 1.055) 2.4
in

let relative_luminance = fun hex =>
  let r = hex_byte (std.string.substring 1 2 hex) (std.string.substring 2 3 hex) in
  let g = hex_byte (std.string.substring 3 4 hex) (std.string.substring 4 5 hex) in
  let b = hex_byte (std.string.substring 5 6 hex) (std.string.substring 6 7 hex) in
  0.2126 * linearize_channel r + 0.7152 * linearize_channel g + 0.0722 * linearize_channel b
in

let contrast_ratio = fun fg bg =>
  let lf = relative_luminance fg in
  let lb = relative_luminance bg in
  let hi = if lf >= lb then lf else lb in
  let lo = if lf >= lb then lb else lf in
  (hi + 0.05) / (lo + 0.05)
in

let HexColor =
  std.contract.from_validator (match {
    value if std.is_string value
      && std.string.is_match "^#[0-9a-fA-F]{6}$" value => 'Ok,
    value if std.is_string value =>
      'Error {
        message = "invalid hex color: \"%{value}\"",
        notes = ["Expected #RRGGBB hex color"],
      },
    _ => 'Error { message = "hex color must be a string" },
  }
  )
in

let NonEmpty =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.length value > 0 => 'Ok,
    _ => 'Error { message = "must be a non-empty string" },
  }
  )
in

let NonNeg =
  std.contract.from_validator (match {
    value if std.is_number value && value >= 0 => 'Ok,
    _ => 'Error { message = "must be a non-negative number" },
  }
  )
in

let Positive =
  std.contract.from_validator (match {
    value if std.is_number value && value > 0 => 'Ok,
    _ => 'Error { message = "must be a positive number" },
  }
  )
in

let UnitInterval =
  std.contract.from_validator (match {
    value if std.is_number value && value >= 0 && value <= 1 => 'Ok,
    _ => 'Error { message = "must be between 0 and 1" },
  }
  )
in

let Mode =
  std.contract.from_validator (match {
    "dark" => 'Ok,
    "light" => 'Ok,
    v if std.is_string v => 'Error { message = "mode must be \"dark\" or \"light\", got \"%{v}\"" },
    _ => 'Error { message = "mode must be a string" },
  }
  )
in

let WallpaperPattern =
  std.contract.from_validator (match {
    "braun-grille" => 'Ok,
    "etched-grid" => 'Ok,
    "micro-grid" => 'Ok,
    "paper-fiducials" => 'Ok,
    v if std.is_string v =>
      'Error {
        message = "unknown wallpaper pattern: \"%{v}\"",
        notes = ["Valid patterns: braun-grille, etched-grid, micro-grid, paper-fiducials"],
      },
    _ => 'Error { message = "wallpaper pattern must be a string" },
  }
  )
in

let pack_ids = [
  "op-xy",
  "op-1-field",
  "braun-tp1",
  "e-ink-focus",
  "kanagawa",
  "tokyo-night",
  "onix-obsidian",
  "catppuccin-mocha",
  "gruvbox-dark",
  "nord",
  "rose-pine",
]
in

let PackId =
  std.contract.from_validator (match {
    v if std.is_string v && std.array.elem v pack_ids => 'Ok,
    v if std.is_string v => 'Error { message = "unknown pack id: \"%{v}\"" },
    _ => 'Error { message = "pack id must be a string" },
  }
  )
in

let Surface = {
  canvas | HexColor,
  panel | HexColor,
  elevated | HexColor,
  hairline | HexColor,
  selection | HexColor,
  shadow | HexColor,
}
in

let Ink = {
  primary | HexColor,
  muted | HexColor,
  subtle | HexColor,
  inverse | HexColor,
}
in

let Accent = {
  primary | HexColor,
  secondary | HexColor,
  tertiary | HexColor,
  ok | HexColor,
  warn | HexColor,
  err | HexColor,
  hover | HexColor,
}
in

let HostSpaces = {
  "britton-desktop" | HexColor,
  "aspen3" | HexColor,
  "aspen1" | HexColor,
  "aspen2" | HexColor,
  "britton-air" | HexColor,
  "instantfill-vm" | HexColor,
  "cproof-brittonr" | HexColor,
}
in

let Ansi16 = {
  black | HexColor,
  red | HexColor,
  green | HexColor,
  yellow | HexColor,
  blue | HexColor,
  magenta | HexColor,
  cyan | HexColor,
  white | HexColor,
  lightBlack | HexColor,
  lightRed | HexColor,
  lightGreen | HexColor,
  lightYellow | HexColor,
  lightBlue | HexColor,
  lightMagenta | HexColor,
  lightCyan | HexColor,
  lightWhite | HexColor,
  cursor | HexColor,
  cursorText | HexColor,
}
in

let Geometry = {
  radius | NonNeg,
  gaps | NonNeg,
  borderWidth | Positive,
  barRadius | NonNeg,
  fontFamily | NonEmpty,
  fontSize | Positive,
}
in

let Wallpaper = {
  pattern | WallpaperPattern,
  baseColor | HexColor,
  dotColor | HexColor,
  dotAlpha | UnitInterval,
  accentColor | HexColor,
  vignetteOpacity | UnitInterval,
}
in

let check_min_contrast = fun pack_id label fg bg min_ratio =>
  let ratio = contrast_ratio fg bg in
  if ratio < min_ratio then
    [
      "%{pack_id}: %{label} (%{fg} on %{bg}) contrast %{std.to_string ratio} < %{std.to_string min_ratio}"
    ]
  else
    []
in

let pack_wcag_errors = fun pack =>
  let host_errors =
    std.record.to_array pack.hostSpaces
    |> std.array.flat_map (fun { field, value } =>
      check_min_contrast pack.id "hostSpaces.%{field} on surface.panel" value pack.surface.panel 3.0
    )
  in
  std.array.flatten [
    check_min_contrast pack.id "ink.primary on surface.canvas" pack.ink.primary pack.surface.canvas 7.0,
    check_min_contrast pack.id "ink.muted on surface.canvas" pack.ink.muted pack.surface.canvas 4.5,
    check_min_contrast pack.id "accent.primary on surface.canvas" pack.accent.primary pack.surface.canvas 3.5,
    host_errors,
  ]
in

let WcagContrast =
  std.contract.from_validator (fun packs =>
    let errors =
      std.record.to_array packs
      |> std.array.flat_map (fun { field = _, value } => pack_wcag_errors value)
    in
    if std.array.length errors > 0 then
      'Error {
        message = "WCAG contrast contract failed",
        notes = errors,
      }
    else
      'Ok
  )
in

let ThemePack = {
  id | PackId,
  label | NonEmpty,
  mode | Mode,
  pureBlackDark | Bool,
  pair | PackId,
  surface | Surface,
  ink | Ink,
  accent | Accent,
  hostSpaces | HostSpaces,
  ansi16 | Ansi16,
  geometry | Geometry,
  wallpaper | Wallpaper,
}
in

let PacksCatalog =
  std.contract.from_validator (fun packs =>
    let errors =
      std.record.to_array packs
      |> std.array.flat_map (fun { field, value } =>
        let id_err =
          if value.id != field then
            ["pack key \"%{field}\" does not match id \"%{value.id}\""]
          else
            []
        in
        let pair_err =
          if !std.record.has_field value.pair packs then
            ["%{field}: unknown pair \"%{value.pair}\""]
          else if packs."%{value.pair}".mode == value.mode then
            ["%{field}: pair \"%{value.pair}\" must have opposite mode (both are \"%{value.mode}\")"]
          else
            []
        in
        std.array.flatten [id_err, pair_err]
      )
    in
    if std.array.length errors > 0 then
      'Error {
        message = "theme pack catalog invariant failed",
        notes = errors,
      }
    else
      'Ok
  )
in

{
  version | Positive = 1,
  defaultPack | PackId = "op-xy",
  packOrder | Array PackId = pack_ids,
  packs | { _ : ThemePack } | PacksCatalog | WcagContrast = {
    "op-xy" = {
      id = "op-xy",
      label = "OP-XY",
      mode = "dark",
      pureBlackDark = true,
      pair = "op-1-field",
      surface = {
        canvas = "#000000",
        panel = "#0E0E0E",
        elevated = "#1A1A1A",
        hairline = "#262626",
        selection = "#242424",
        shadow = "#000000",
      },
      ink = {
        primary = "#F2F1ED",
        muted = "#A8A8A4",
        subtle = "#6B6B68",
        inverse = "#0A0A0A",
      },
      accent = {
        primary = "#FF4500",
        secondary = "#7890A8",
        tertiary = "#2EBD6E",
        ok = "#2EBD6E",
        warn = "#E5A93C",
        err = "#D9534F",
        hover = "#FF6A33",
      },
      hostSpaces = {
        "britton-desktop" = "#FF4500",
        "aspen3" = "#7890A8",
        "aspen1" = "#2EBD6E",
        "aspen2" = "#E5A93C",
        "britton-air" = "#A8A8A4",
        "instantfill-vm" = "#8E8E93",
        "cproof-brittonr" = "#9A86A4",
      },
      ansi16 = {
        black = "#141414",
        red = "#D9534F",
        green = "#4CAF78",
        yellow = "#E0A84B",
        blue = "#6F8FA8",
        magenta = "#B08498",
        cyan = "#6CA39E",
        white = "#D8D6D0",
        lightBlack = "#555553",
        lightRed = "#FF4500",
        lightGreen = "#2EBD6E",
        lightYellow = "#E5A93C",
        lightBlue = "#8BA9C2",
        lightMagenta = "#C49BB0",
        lightCyan = "#88BCB6",
        lightWhite = "#F2F1ED",
        cursor = "#FF4500",
        cursorText = "#000000",
      },
      geometry = {
        radius = 0,
        gaps = 4,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "braun-grille",
        baseColor = "#000000",
        dotColor = "#161616",
        dotAlpha = 1.0,
        accentColor = "#FF4500",
        vignetteOpacity = 0.80,
      },
    },

    "op-1-field" = {
      id = "op-1-field",
      label = "OP-1 Field",
      mode = "light",
      pureBlackDark = false,
      pair = "op-xy",
      surface = {
        canvas = "#ECEBE6",
        panel = "#E2E0D9",
        elevated = "#F6F5F1",
        hairline = "#C7C5BC",
        selection = "#D4D1C7",
        shadow = "#1A1A19",
      },
      ink = {
        primary = "#1A1A19",
        muted = "#54534F",
        subtle = "#6E6D68",
        inverse = "#F6F5F1",
      },
      accent = {
        primary = "#D93B00",
        secondary = "#3D5B78",
        tertiary = "#1B7D48",
        ok = "#1B7D48",
        warn = "#996600",
        err = "#B82D29",
        hover = "#B83200",
      },
      hostSpaces = {
        "britton-desktop" = "#C83700",
        "aspen3" = "#3B5975",
        "aspen1" = "#187542",
        "aspen2" = "#8F5D00",
        "britton-air" = "#52524E",
        "instantfill-vm" = "#5A5A60",
        "cproof-brittonr" = "#6B5278",
      },
      ansi16 = {
        black = "#1A1A19",
        red = "#B82D29",
        green = "#1B7D48",
        yellow = "#996600",
        blue = "#3D5B78",
        magenta = "#7A4C6B",
        cyan = "#246B66",
        white = "#54534F",
        lightBlack = "#6E6D68",
        lightRed = "#D93B00",
        lightGreen = "#1F9153",
        lightYellow = "#B07600",
        lightBlue = "#4B6E91",
        lightMagenta = "#915B80",
        lightCyan = "#2C827C",
        lightWhite = "#F6F5F1",
        cursor = "#D93B00",
        cursorText = "#F6F5F1",
      },
      geometry = {
        radius = 2,
        gaps = 4,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "etched-grid",
        baseColor = "#ECEBE6",
        dotColor = "#C7C5BC",
        dotAlpha = 0.72,
        accentColor = "#D93B00",
        vignetteOpacity = 0.14,
      },
    },

    "braun-tp1" = {
      id = "braun-tp1",
      label = "Braun TP1",
      mode = "dark",
      pureBlackDark = false,
      pair = "op-1-field",
      surface = {
        canvas = "#141413",
        panel = "#1C1C1A",
        elevated = "#262623",
        hairline = "#343430",
        selection = "#302E29",
        shadow = "#0A0A09",
      },
      ink = {
        primary = "#EFECE4",
        muted = "#ABA79D",
        subtle = "#757168",
        inverse = "#141413",
      },
      accent = {
        primary = "#E5A93C",
        secondary = "#8BA9C2",
        tertiary = "#4CAF78",
        ok = "#4CAF78",
        warn = "#E5A93C",
        err = "#D9534F",
        hover = "#F0BC5E",
      },
      hostSpaces = {
        "britton-desktop" = "#FF662E",
        "aspen3" = "#8BA9C2",
        "aspen1" = "#4CAF78",
        "aspen2" = "#E5A93C",
        "britton-air" = "#B8B4A8",
        "instantfill-vm" = "#949490",
        "cproof-brittonr" = "#B49CC0",
      },
      ansi16 = {
        black = "#1C1C1A",
        red = "#D9534F",
        green = "#4CAF78",
        yellow = "#D99B30",
        blue = "#7896B0",
        magenta = "#B49CC0",
        cyan = "#6CA39E",
        white = "#D6D2C7",
        lightBlack = "#5E5B53",
        lightRed = "#FF662E",
        lightGreen = "#5EC98E",
        lightYellow = "#E5A93C",
        lightBlue = "#8BA9C2",
        lightMagenta = "#C8B2D4",
        lightCyan = "#84BDB8",
        lightWhite = "#EFECE4",
        cursor = "#E5A93C",
        cursorText = "#141413",
      },
      geometry = {
        radius = 2,
        gaps = 4,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "micro-grid",
        baseColor = "#141413",
        dotColor = "#2E2E2A",
        dotAlpha = 0.85,
        accentColor = "#E5A93C",
        vignetteOpacity = 0.55,
      },
    },

    "e-ink-focus" = {
      id = "e-ink-focus",
      label = "E-Ink Focus",
      mode = "light",
      pureBlackDark = false,
      pair = "op-xy",
      surface = {
        canvas = "#F7F6F2",
        panel = "#ECEBE5",
        elevated = "#FFFFFF",
        hairline = "#CECDC5",
        selection = "#DCDAD1",
        shadow = "#111111",
      },
      ink = {
        primary = "#111111",
        muted = "#4A4A46",
        subtle = "#666660",
        inverse = "#F7F6F2",
      },
      accent = {
        primary = "#111111",
        secondary = "#3D3D3A",
        tertiary = "#2F5D46",
        ok = "#246A44",
        warn = "#8A5A00",
        err = "#A82420",
        hover = "#2E2E2B",
      },
      hostSpaces = {
        "britton-desktop" = "#A82E00",
        "aspen3" = "#354F68",
        "aspen1" = "#1E663E",
        "aspen2" = "#7D5200",
        "britton-air" = "#474744",
        "instantfill-vm" = "#525256",
        "cproof-brittonr" = "#5F496B",
      },
      ansi16 = {
        black = "#111111",
        red = "#A82420",
        green = "#246A44",
        yellow = "#8A5A00",
        blue = "#354F68",
        magenta = "#5F496B",
        cyan = "#265E5B",
        white = "#4A4A46",
        lightBlack = "#666660",
        lightRed = "#C4322B",
        lightGreen = "#2F8556",
        lightYellow = "#A36B00",
        lightBlue = "#456585",
        lightMagenta = "#765C85",
        lightCyan = "#337874",
        lightWhite = "#FFFFFF",
        cursor = "#111111",
        cursorText = "#F7F6F2",
      },
      geometry = {
        radius = 0,
        gaps = 4,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "paper-fiducials",
        baseColor = "#F7F6F2",
        dotColor = "#CECDC5",
        dotAlpha = 0.85,
        accentColor = "#111111",
        vignetteOpacity = 0.08,
      },
    },

    "kanagawa" = {
      id = "kanagawa",
      label = "Kanagawa",
      mode = "dark",
      pureBlackDark = false,
      pair = "op-1-field",
      surface = {
        canvas = "#1F1F28",
        panel = "#16161D",
        elevated = "#2A2A37",
        hairline = "#363646",
        selection = "#2D4F67",
        shadow = "#0D0D12",
      },
      ink = {
        primary = "#DCD7BA",
        muted = "#A6A69C",
        subtle = "#727169",
        inverse = "#16161D",
      },
      accent = {
        primary = "#7E9CD8",
        secondary = "#957FB8",
        tertiary = "#98BB6C",
        ok = "#98BB6C",
        warn = "#E6C384",
        err = "#E82424",
        hover = "#7FB4CA",
      },
      hostSpaces = {
        "britton-desktop" = "#FF5D62",
        "aspen3" = "#7E9CD8",
        "aspen1" = "#98BB6C",
        "aspen2" = "#E6C384",
        "britton-air" = "#C8C093",
        "instantfill-vm" = "#9CABCA",
        "cproof-brittonr" = "#957FB8",
      },
      ansi16 = {
        black = "#16161D",
        red = "#C34043",
        green = "#76946A",
        yellow = "#C0A36E",
        blue = "#7E9CD8",
        magenta = "#957FB8",
        cyan = "#6A9589",
        white = "#C8C093",
        lightBlack = "#727169",
        lightRed = "#E82424",
        lightGreen = "#98BB6C",
        lightYellow = "#E6C384",
        lightBlue = "#7FB4CA",
        lightMagenta = "#938AA9",
        lightCyan = "#7AA89F",
        lightWhite = "#DCD7BA",
        cursor = "#C8C093",
        cursorText = "#1F1F28",
      },
      geometry = {
        radius = 4,
        gaps = 6,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "micro-grid",
        baseColor = "#1F1F28",
        dotColor = "#363646",
        dotAlpha = 0.80,
        accentColor = "#7E9CD8",
        vignetteOpacity = 0.50,
      },
    },

    "tokyo-night" = {
      id = "tokyo-night",
      label = "Tokyo Night",
      mode = "dark",
      pureBlackDark = false,
      pair = "op-1-field",
      surface = {
        canvas = "#1A1B26",
        panel = "#16161E",
        elevated = "#24283B",
        hairline = "#3B4261",
        selection = "#33467C",
        shadow = "#101018",
      },
      ink = {
        primary = "#C0CAF5",
        muted = "#9AA5CE",
        subtle = "#565F89",
        inverse = "#16161E",
      },
      accent = {
        primary = "#7AA2F7",
        secondary = "#BB9AF7",
        tertiary = "#9ECE6A",
        ok = "#9ECE6A",
        warn = "#E0AF68",
        err = "#F7768E",
        hover = "#7DCFFF",
      },
      hostSpaces = {
        "britton-desktop" = "#FF9E64",
        "aspen3" = "#7AA2F7",
        "aspen1" = "#9ECE6A",
        "aspen2" = "#E0AF68",
        "britton-air" = "#A9B1D6",
        "instantfill-vm" = "#73DACA",
        "cproof-brittonr" = "#BB9AF7",
      },
      ansi16 = {
        black = "#15161E",
        red = "#F7768E",
        green = "#9ECE6A",
        yellow = "#E0AF68",
        blue = "#7AA2F7",
        magenta = "#BB9AF7",
        cyan = "#7DCFFF",
        white = "#A9B1D6",
        lightBlack = "#414868",
        lightRed = "#F7768E",
        lightGreen = "#9ECE6A",
        lightYellow = "#E0AF68",
        lightBlue = "#7AA2F7",
        lightMagenta = "#BB9AF7",
        lightCyan = "#7DCFFF",
        lightWhite = "#C0CAF5",
        cursor = "#7AA2F7",
        cursorText = "#1A1B26",
      },
      geometry = {
        radius = 4,
        gaps = 6,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "micro-grid",
        baseColor = "#1A1B26",
        dotColor = "#3B4261",
        dotAlpha = 0.75,
        accentColor = "#7AA2F7",
        vignetteOpacity = 0.50,
      },
    },

    "onix-obsidian" = {
      id = "onix-obsidian",
      label = "Onix Obsidian",
      mode = "dark",
      pureBlackDark = false,
      pair = "op-1-field",
      surface = {
        canvas = "#0A0A0C",
        panel = "#121318",
        elevated = "#1C1E26",
        hairline = "#2E313D",
        selection = "#282B36",
        shadow = "#050507",
      },
      ink = {
        primary = "#ECEBE4",
        muted = "#A6A9B4",
        subtle = "#5C6070",
        inverse = "#0A0A0C",
      },
      accent = {
        primary = "#FF5A1F",
        secondary = "#38BDF8",
        tertiary = "#34D399",
        ok = "#34D399",
        warn = "#F5A623",
        err = "#F43F5E",
        hover = "#FF7A47",
      },
      hostSpaces = {
        "britton-desktop" = "#FF5A1F",
        "aspen3" = "#38BDF8",
        "aspen1" = "#34D399",
        "aspen2" = "#F5A623",
        "britton-air" = "#A6A9B4",
        "instantfill-vm" = "#22D3EE",
        "cproof-brittonr" = "#A78BFA",
      },
      ansi16 = {
        black = "#121318",
        red = "#F43F5E",
        green = "#34D399",
        yellow = "#F5A623",
        blue = "#38BDF8",
        magenta = "#E879F9",
        cyan = "#22D3EE",
        white = "#A6A9B4",
        lightBlack = "#4A4E5E",
        lightRed = "#FB7185",
        lightGreen = "#6EE7B7",
        lightYellow = "#FBBF24",
        lightBlue = "#7DD3FC",
        lightMagenta = "#C4B5FD",
        lightCyan = "#67E8F9",
        lightWhite = "#ECEBE4",
        cursor = "#FF5A1F",
        cursorText = "#0A0A0C",
      },
      geometry = {
        radius = 0,
        gaps = 6,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "braun-grille",
        baseColor = "#0A0A0C",
        dotColor = "#1C1E26",
        dotAlpha = 0.90,
        accentColor = "#FF5A1F",
        vignetteOpacity = 0.75,
      },
    },

    "catppuccin-mocha" = {
      id = "catppuccin-mocha",
      label = "Catppuccin Mocha",
      mode = "dark",
      pureBlackDark = false,
      pair = "op-1-field",
      surface = {
        canvas = "#1E1E2E",
        panel = "#181825",
        elevated = "#313244",
        hairline = "#45475A",
        selection = "#45475A",
        shadow = "#11111B",
      },
      ink = {
        primary = "#CDD6F4",
        muted = "#A6ADC8",
        subtle = "#6C7086",
        inverse = "#11111B",
      },
      accent = {
        primary = "#CBA6F7",
        secondary = "#89B4FA",
        tertiary = "#A6E3A1",
        ok = "#A6E3A1",
        warn = "#F9E2AF",
        err = "#F38BA8",
        hover = "#B4BEFE",
      },
      hostSpaces = {
        "britton-desktop" = "#FAB387",
        "aspen3" = "#89B4FA",
        "aspen1" = "#A6E3A1",
        "aspen2" = "#F9E2AF",
        "britton-air" = "#BAC2DE",
        "instantfill-vm" = "#94E2D5",
        "cproof-brittonr" = "#CBA6F7",
      },
      ansi16 = {
        black = "#45475A",
        red = "#F38BA8",
        green = "#A6E3A1",
        yellow = "#F9E2AF",
        blue = "#89B4FA",
        magenta = "#F5C2E7",
        cyan = "#94E2D5",
        white = "#BAC2DE",
        lightBlack = "#585B70",
        lightRed = "#F38BA8",
        lightGreen = "#A6E3A1",
        lightYellow = "#F9E2AF",
        lightBlue = "#89B4FA",
        lightMagenta = "#CBA6F7",
        lightCyan = "#89DCEB",
        lightWhite = "#CDD6F4",
        cursor = "#CBA6F7",
        cursorText = "#1E1E2E",
      },
      geometry = {
        radius = 8,
        gaps = 6,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "micro-grid",
        baseColor = "#1E1E2E",
        dotColor = "#45475A",
        dotAlpha = 0.75,
        accentColor = "#CBA6F7",
        vignetteOpacity = 0.50,
      },
    },

    "gruvbox-dark" = {
      id = "gruvbox-dark",
      label = "Gruvbox Dark",
      mode = "dark",
      pureBlackDark = false,
      pair = "op-1-field",
      surface = {
        canvas = "#282828",
        panel = "#1D2021",
        elevated = "#3C3836",
        hairline = "#504945",
        selection = "#504945",
        shadow = "#141617",
      },
      ink = {
        primary = "#EBDBB2",
        muted = "#BDAE93",
        subtle = "#928374",
        inverse = "#1D2021",
      },
      accent = {
        primary = "#FE8019",
        secondary = "#83A598",
        tertiary = "#B8BB26",
        ok = "#B8BB26",
        warn = "#FABD2F",
        err = "#FB4934",
        hover = "#FABD2F",
      },
      hostSpaces = {
        "britton-desktop" = "#FE8019",
        "aspen3" = "#83A598",
        "aspen1" = "#B8BB26",
        "aspen2" = "#FABD2F",
        "britton-air" = "#D5C4A1",
        "instantfill-vm" = "#8EC07C",
        "cproof-brittonr" = "#D3869B",
      },
      ansi16 = {
        black = "#282828",
        red = "#CC241D",
        green = "#98971A",
        yellow = "#D79921",
        blue = "#458588",
        magenta = "#B16286",
        cyan = "#689D6A",
        white = "#A89984",
        lightBlack = "#928374",
        lightRed = "#FB4934",
        lightGreen = "#B8BB26",
        lightYellow = "#FABD2F",
        lightBlue = "#83A598",
        lightMagenta = "#D3869B",
        lightCyan = "#8EC07C",
        lightWhite = "#EBDBB2",
        cursor = "#FE8019",
        cursorText = "#282828",
      },
      geometry = {
        radius = 4,
        gaps = 6,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "micro-grid",
        baseColor = "#282828",
        dotColor = "#504945",
        dotAlpha = 0.80,
        accentColor = "#FE8019",
        vignetteOpacity = 0.50,
      },
    },

    "nord" = {
      id = "nord",
      label = "Nord",
      mode = "dark",
      pureBlackDark = false,
      pair = "op-1-field",
      surface = {
        canvas = "#2E3440",
        panel = "#242933",
        elevated = "#3B4252",
        hairline = "#4C566A",
        selection = "#434C5E",
        shadow = "#1B1F27",
      },
      ink = {
        primary = "#ECEFF4",
        muted = "#D8DEE9",
        subtle = "#616E88",
        inverse = "#242933",
      },
      accent = {
        primary = "#88C0D0",
        secondary = "#81A1C1",
        tertiary = "#A3BE8C",
        ok = "#A3BE8C",
        warn = "#EBCB8B",
        err = "#BF616A",
        hover = "#8FBCBB",
      },
      hostSpaces = {
        "britton-desktop" = "#D08770",
        "aspen3" = "#88C0D0",
        "aspen1" = "#A3BE8C",
        "aspen2" = "#EBCB8B",
        "britton-air" = "#D8DEE9",
        "instantfill-vm" = "#8FBCBB",
        "cproof-brittonr" = "#B48EAD",
      },
      ansi16 = {
        black = "#3B4252",
        red = "#BF616A",
        green = "#A3BE8C",
        yellow = "#EBCB8B",
        blue = "#81A1C1",
        magenta = "#B48EAD",
        cyan = "#88C0D0",
        white = "#E5E9F0",
        lightBlack = "#4C566A",
        lightRed = "#BF616A",
        lightGreen = "#A3BE8C",
        lightYellow = "#EBCB8B",
        lightBlue = "#81A1C1",
        lightMagenta = "#B48EAD",
        lightCyan = "#8FBCBB",
        lightWhite = "#ECEFF4",
        cursor = "#88C0D0",
        cursorText = "#2E3440",
      },
      geometry = {
        radius = 8,
        gaps = 6,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "micro-grid",
        baseColor = "#2E3440",
        dotColor = "#4C566A",
        dotAlpha = 0.75,
        accentColor = "#88C0D0",
        vignetteOpacity = 0.50,
      },
    },

    "rose-pine" = {
      id = "rose-pine",
      label = "Rose Pine",
      mode = "dark",
      pureBlackDark = false,
      pair = "op-1-field",
      surface = {
        canvas = "#191724",
        panel = "#13111C",
        elevated = "#26233A",
        hairline = "#403D52",
        selection = "#403D52",
        shadow = "#0D0B14",
      },
      ink = {
        primary = "#E0DEF4",
        muted = "#908CAA",
        subtle = "#6E6A86",
        inverse = "#191724",
      },
      accent = {
        primary = "#C4A7E7",
        secondary = "#9CCFD8",
        tertiary = "#31748F",
        ok = "#9CCFD8",
        warn = "#F6C177",
        err = "#EB6F92",
        hover = "#EBBCBA",
      },
      hostSpaces = {
        "britton-desktop" = "#EB6F92",
        "aspen3" = "#9CCFD8",
        "aspen1" = "#31748F",
        "aspen2" = "#F6C177",
        "britton-air" = "#E0DEF4",
        "instantfill-vm" = "#EBBCBA",
        "cproof-brittonr" = "#C4A7E7",
      },
      ansi16 = {
        black = "#26233A",
        red = "#EB6F92",
        green = "#31748F",
        yellow = "#F6C177",
        blue = "#9CCFD8",
        magenta = "#C4A7E7",
        cyan = "#EBBCBA",
        white = "#E0DEF4",
        lightBlack = "#6E6A86",
        lightRed = "#EB6F92",
        lightGreen = "#31748F",
        lightYellow = "#F6C177",
        lightBlue = "#9CCFD8",
        lightMagenta = "#C4A7E7",
        lightCyan = "#EBBCBA",
        lightWhite = "#E0DEF4",
        cursor = "#C4A7E7",
        cursorText = "#191724",
      },
      geometry = {
        radius = 8,
        gaps = 6,
        borderWidth = 2,
        barRadius = 0,
        fontFamily = "CaskaydiaMono Nerd Font",
        fontSize = 12,
      },
      wallpaper = {
        pattern = "micro-grid",
        baseColor = "#191724",
        dotColor = "#403D52",
        dotAlpha = 0.75,
        accentColor = "#C4A7E7",
        vignetteOpacity = 0.50,
      },
    },
  },
}
