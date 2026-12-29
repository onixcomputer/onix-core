# OnixOS Desktop — Mantle-Native Zero-Nix Manifest & Colocated Checks.
#
# Single Source of Truth Pure-Nickel module (zero Nix expressions) that imports
# the canonical theme tokens, Cockpit palette manifest, and Niri keybindings
# directly via relative Nickel imports so NixOS Home Manager and zero-Nix
# Mantle activation can never drift.
#
# Validate and project with:
#   nickel typecheck modules/onix-desktop/onix-desktop.ncl
#   nickel export --format json modules/onix-desktop/onix-desktop.ncl
#   mantle eval modules/onix-desktop/onix-desktop.ncl --json
#   mantle workflow project-checks --file modules/onix-desktop/onix-desktop.ncl --json

let tokens = import "../../inventory/home-profiles/brittonr/base/design-tokens.ncl" in
let cockpit_manifest = import "../../inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl" in
let niri_keybinds = import "../../inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl" in

# --- Primitive validators ---
let NonEmpty =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.length value > 0 => 'Ok,
    _ => 'Error { message = "must be a non-empty string" },
  }
  )
in

let NonEmptyArray =
  std.contract.from_validator (match {
    arr if std.is_array arr && std.array.length arr > 0 => 'Ok,
    _ => 'Error { message = "must be a non-empty array" },
  }
  )
in

let PositiveInt =
  std.contract.from_validator (match {
    value if std.is_number value && value >= 1 && value % 1 == 0 => 'Ok,
    _ => 'Error { message = "must be a positive integer" },
  }
  )
in

let CheckTimeoutSecs =
  std.contract.from_validator (match {
    value if std.is_number value && value >= 1 && value <= 86400 && value % 1 == 0 => 'Ok,
    _ => 'Error { message = "timeout_secs must be an integer in 1..=86400" },
  }
  )
in

let TrueOnly =
  std.contract.from_validator (match {
    true => 'Ok,
    _ => 'Error { message = "zero_nix must be true for Mantle-native desktop manifests" },
  }
  )
in

let TaskId =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.is_match "^[a-zA-Z0-9][a-zA-Z0-9._:-]*$" value => 'Ok,
    value if std.is_string value =>
      'Error { message = "invalid check task id \"%{value}\"" },
    _ => 'Error { message = "check task id must be a string" },
  }
  )
in

# --- Section contracts ---
let DesktopMeta = {
  name | NonEmpty,
  compositor | NonEmpty,
  shell | NonEmpty,
  terminal | NonEmpty,
  launcher | NonEmpty,
}
in

let ThemesSummaryRecord = {
  source | NonEmpty,
  default_pack | NonEmpty,
  pack_names | Array NonEmpty | NonEmptyArray,
  pack_count | PositiveInt,
}
in

let ThemesSummaryInvariant =
  std.contract.from_validator (fun t =>
    if t.pack_count != std.array.length t.pack_names then
      'Error { message = "themes.pack_count does not match length of themes.pack_names" }
    else if !std.array.elem t.default_pack t.pack_names then
      'Error { message = "themes.default_pack \"%{t.default_pack}\" is not in themes.pack_names" }
    else
      'Ok
  )
in

let ThemesSummary = std.contract.Sequence [ThemesSummaryRecord, ThemesSummaryInvariant] in

let CockpitSummaryRecord = {
  source | NonEmpty,
  schema | NonEmpty,
  version | PositiveInt,
  mantle_ready | Bool,
  category_ids | Array NonEmpty | NonEmptyArray,
  category_count | PositiveInt,
  action_count | PositiveInt,
}
in

let CockpitSummaryInvariant =
  std.contract.from_validator (fun c =>
    if c.category_count != std.array.length c.category_ids then
      'Error { message = "cockpit.category_count does not match length of cockpit.category_ids" }
    else if !c.mantle_ready then
      'Error { message = "cockpit manifest must declare mantle_ready = true" }
    else
      'Ok
  )
in

let CockpitSummary = std.contract.Sequence [CockpitSummaryRecord, CockpitSummaryInvariant] in

let ChordSummary = {
  key | NonEmpty,
  spawn | Array NonEmpty | NonEmptyArray,
  comment | String,
}
in

let KeybindsSummaryRecord = {
  source | NonEmpty,
  groups | Array NonEmpty | NonEmptyArray,
  group_count | PositiveInt,
  binding_count | PositiveInt,
  cockpit_chords | Array ChordSummary | NonEmptyArray,
  theme_chords | Array ChordSummary | NonEmptyArray,
}
in

let KeybindsSummaryInvariant =
  std.contract.from_validator (fun kb =>
    if kb.group_count != std.array.length kb.groups then
      'Error { message = "keybinds.group_count does not match length of keybinds.groups" }
    else
      'Ok
  )
in

let KeybindsSummary = std.contract.Sequence [KeybindsSummaryRecord, KeybindsSummaryInvariant] in

let HostPackageProfile = {
  role | NonEmpty,
  extra | Array NonEmpty,
  effective | Array NonEmpty | NonEmptyArray,
}
in

let PackagesSpec = {
  base | Array NonEmpty | NonEmptyArray,
  profiles | {
    aspen3 | HostPackageProfile,
    "britton-desktop" | HostPackageProfile,
  },
}
in

# Strictly matches `mantle workflow project-checks` allowed check keys:
# command, depends_on, description, timeout_secs (fail-closed on unknown keys).
let ProjectCheckSpec = {
  command | Array NonEmpty | NonEmptyArray,
  depends_on | Array TaskId,
  description | NonEmpty,
  timeout_secs | CheckTimeoutSecs,
}
in

let ChecksDagInvariant =
  std.contract.from_validator (fun checks =>
    let task_names = std.record.fields checks in
    let errors =
      std.record.to_array checks
      |> std.array.flat_map (fun { field, value } =>
        std.array.flat_map
          (fun dep =>
            if dep == field then
              ["check \"%{field}\" cannot depend on itself"]
            else if !std.array.elem dep task_names then
              ["check \"%{field}\" depends_on unknown target \"%{dep}\""]
            else
              []
          )
          value.depends_on
      )
    in
    if std.array.length errors > 0 then
      'Error {
        message = "checks DAG invariant failed",
        notes = errors,
      }
    else
      'Ok
  )
in

let OnixDesktopManifest = {
  schema | doc "Versioned Mantle desktop manifest schema identifier" | NonEmpty,
  version | doc "Integer schema version" | PositiveInt,
  zero_nix | doc "Manifest contains zero Nix expressions and evaluates purely under Mantle/Nickel" | TrueOnly,
  description | doc "Human-readable manifest and projected checks description" | NonEmpty,
  meta | doc "Core desktop component stack identifiers" | DesktopMeta,
  themes | doc "Dynamic theme catalog summary derived from design-tokens.ncl" | ThemesSummary,
  cockpit | doc "Dynamic command palette summary derived from onix-cockpit.ncl" | CockpitSummary,
  keybinds | doc "Dynamic Niri keybind summary derived from niri-keybinds.ncl" | KeybindsSummary,
  packages | doc "Declarative package attrs and host profile overrides for zero-Nix Niri workstations" | PackagesSpec,
  checks | doc "Colocated Mantle checks projected by `mantle workflow project-checks`" | { _ : ProjectCheckSpec } | ChecksDagInvariant,
}
in

# --- Dynamic derivations from single-source-of-truth Nickel contracts ---
let theme_pack_names = tokens.packOrder in

let cockpit_category_ids = std.array.map (fun c => c.id) cockpit_manifest.categories in
let cockpit_action_count =
  std.array.fold_left
    (fun acc c => acc + std.array.length c.actions)
    0
    cockpit_manifest.categories
in

let keybind_groups = std.record.fields niri_keybinds in
let keybind_total_count =
  std.record.to_array niri_keybinds
  |> std.array.fold_left (fun acc entry => acc + std.array.length entry.value) 0
in

let summarize_spawn = fun binding => {
  key = binding.key,
  spawn = binding.spawn,
  comment = if std.record.has_field "comment" binding then binding.comment else "",
}
in

let derived_cockpit_chords = std.array.map summarize_spawn niri_keybinds.cockpit in

let derived_theme_chords =
  niri_keybinds.noctalia
  |> std.array.filter (fun b =>
    std.array.length b.spawn > 0 && std.array.at 0 b.spawn == "onix-theme"
  )
  |> std.array.map summarize_spawn
in

# --- Declarative zero-Nix workstation package sets ---
let base_packages = [
  "niri",
  "fuzzel",
  "rio",
  "nushell",
  "jq",
  "wl-clipboard",
  "libnotify",
  "dconf",
  "glib",
  "curl",
  "coreutils",
  "util-linux",
  "procps",
  "git",
  "bluetui",
  "ripgrep",
]
in

let aspen3_extra = [
  "power-profiles-daemon",
  "wtype",
  "wvkbd",
  "brightnessctl",
  "impala",
]
in

let britton_desktop_extra = [
  "wtype",
  "playerctl",
  "grim",
  "slurp",
  "satty",
]
in

# --- OnixOS Mantle-Native Desktop Manifest ---
{
  schema = "onix.desktop.mantle.v1",
  version = 1,
  zero_nix = true,
  description = "Mantle-native zero-Nix OnixOS desktop manifest (Niri, Noctalia, Rio, Fuzzel, Onix Cockpit) and colocated verification checks.",

  meta = {
    name = "onix-desktop",
    compositor = "niri",
    shell = "noctalia",
    terminal = "rio",
    launcher = "fuzzel",
  },

  themes = {
    source = "inventory/home-profiles/brittonr/base/design-tokens.ncl",
    default_pack = tokens.defaultPack,
    pack_names = theme_pack_names,
    pack_count = std.array.length theme_pack_names,
  },

  cockpit = {
    source = "inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl",
    schema = cockpit_manifest.schema,
    version = cockpit_manifest.version,
    mantle_ready = cockpit_manifest.mantle_ready,
    category_ids = cockpit_category_ids,
    category_count = std.array.length cockpit_category_ids,
    action_count = cockpit_action_count,
  },

  keybinds = {
    source = "inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl",
    groups = keybind_groups,
    group_count = std.array.length keybind_groups,
    binding_count = keybind_total_count,
    cockpit_chords = derived_cockpit_chords,
    theme_chords = derived_theme_chords,
  },

  packages = {
    base = base_packages,
    profiles = {
      aspen3 = {
        role = "convertible-tablet-workstation",
        extra = aspen3_extra,
        effective = base_packages @ aspen3_extra,
      },
      "britton-desktop" = {
        role = "primary-desktop-workstation",
        extra = britton_desktop_extra,
        effective = base_packages @ britton_desktop_extra,
      },
    },
  },

  checks = {
    "nickel-desktop-eval" = {
      command = ["mantle", "eval", "modules/onix-desktop/onix-desktop.ncl", "--json"],
      depends_on = [],
      description = "Evaluate the Mantle-native zero-Nix Onix desktop manifest contract",
      timeout_secs = 60,
    },
    "nickel-cockpit-eval" = {
      command = ["mantle", "eval", "inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl", "--json"],
      depends_on = [],
      description = "Evaluate the Onix Cockpit command palette Nickel contract",
      timeout_secs = 60,
    },
    "nu-syntax-menu" = {
      command = [
        "nu",
        "--no-config-file",
        "-c",
        "let f = 'inventory/home-profiles/brittonr/noctalia/cockpit/onix-menu.nu'; if not ($f | path exists) { print -e $'missing: ($f)'; exit 1 }; let r = (^nu --no-config-file --ide-check 10 $f | complete); if $r.exit_code != 0 { print -e $r.stderr; exit 1 }; let rows = ($r.stdout | lines | where { |l| ($l | str trim | is-not-empty) } | each { |l| $l | from json }); if ($rows | is-empty) { print -e $'empty ide-check output for ($f)'; exit 1 }; let d = ($rows | where type == 'diagnostic'); if ($d | length) > 0 { print -e ($d | to json); exit 1 }",
      ],
      depends_on = [],
      description = "Run fail-closed Nushell static syntax check on onix-menu.nu",
      timeout_secs = 60,
    },
    "nu-syntax-keys" = {
      command = [
        "nu",
        "--no-config-file",
        "-c",
        "let f = 'inventory/home-profiles/brittonr/noctalia/cockpit/onix-keys.nu'; if not ($f | path exists) { print -e $'missing: ($f)'; exit 1 }; let r = (^nu --no-config-file --ide-check 10 $f | complete); if $r.exit_code != 0 { print -e $r.stderr; exit 1 }; let rows = ($r.stdout | lines | where { |l| ($l | str trim | is-not-empty) } | each { |l| $l | from json }); if ($rows | is-empty) { print -e $'empty ide-check output for ($f)'; exit 1 }; let d = ($rows | where type == 'diagnostic'); if ($d | length) > 0 { print -e ($d | to json); exit 1 }",
      ],
      depends_on = [],
      description = "Run fail-closed Nushell static syntax check on onix-keys.nu",
      timeout_secs = 60,
    },
    "nu-syntax-theme" = {
      command = [
        "nu",
        "--no-config-file",
        "-c",
        "let f = 'inventory/home-profiles/brittonr/noctalia/onix-theme/onix-theme.nu'; if not ($f | path exists) { print -e $'missing: ($f)'; exit 1 }; let r = (^nu --no-config-file --ide-check 10 $f | complete); if $r.exit_code != 0 { print -e $r.stderr; exit 1 }; let rows = ($r.stdout | lines | where { |l| ($l | str trim | is-not-empty) } | each { |l| $l | from json }); if ($rows | is-empty) { print -e $'empty ide-check output for ($f)'; exit 1 }; let d = ($rows | where type == 'diagnostic'); if ($d | length) > 0 { print -e ($d | to json); exit 1 }",
      ],
      depends_on = [],
      description = "Run fail-closed Nushell static syntax check on onix-theme.nu",
      timeout_secs = 60,
    },
    "mantle-doctor" = {
      command = ["mantle", "doctor", "--json"],
      depends_on = [
        "nickel-desktop-eval",
        "nickel-cockpit-eval",
        "nu-syntax-menu",
        "nu-syntax-keys",
        "nu-syntax-theme",
      ],
      description = "Run Mantle operator preflight health check after desktop contract and Nushell checks",
      timeout_secs = 60,
    },
  },
} | OnixDesktopManifest
