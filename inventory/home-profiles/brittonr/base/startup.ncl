# Compositor startup applications — source of truth.
#
# Defines the services and apps spawned when the compositor launches.
# Each entry carries the logical name used by the Nix stub plus the
# command tokens passed to niri's `spawn-at-startup`.
#
# Consumed by: startup.nix (exposes as readOnly HM options)
# Validated at `ncl export` time.
#
# Workflow:
#   1. Edit this file
#   2. Run: ncl export inventory/home-profiles/brittonr/base/startup.ncl
#   3. Commit .ncl
let NonEmpty =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.length value > 0 => 'Ok,
    _ => 'Error { message = "must be a non-empty string" },
  }
  )
in

let StartupEntry = {
  name | doc "Logical name (for reference / comments)" | NonEmpty,
  command | doc "Executable path or name" | NonEmpty,
  args | doc "Command arguments" | Array String | default = [],
}
in

{
  # System services spawned at compositor startup.
  # Noctalia replaces waybar, swayosd, swww, and mako — so noctalia
  # is the first thing launched. wl-walls lifecycle is plugin-managed.
  # Noctalia's bar also owns the Network and Bluetooth widgets, so
  # nm-applet and blueman-applet are not spawned here.
  services | Array StartupEntry = [
    { name = "noctalia", command = "noctalia" },
    { name = "clipboard", command = "@wl-paste@", args = ["--watch", "@cliphist@", "store"] },
    { name = "clip-persist", command = "@wl-clip-persist@", args = ["--clipboard", "regular"] },
    { name = "polkit", command = "@polkit-gnome@" },
  ],

  # User applications spawned at startup. Empty on purpose: login stays
  # lean on battery hosts; chat clients, the system monitor, and the
  # journal open on demand (window-rules.ncl still places them).
  apps | Array StartupEntry = [],
}
