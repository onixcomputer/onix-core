# OnixOS Cockpit Command Palette — Mantle-ready Nickel contract & manifest.
#
# Pure Nickel (zero Nix expressions) so both NixOS (`onix-core`) and Mantle
# (zero-Nix OnixOS activation) consume the exact same JSON schema via:
#   nickel export --format json onix-cockpit.ncl
#   mantle eval onix-cockpit.ncl
#
# Consumed by:
#   cockpit/onix-menu.nu   (interactive fuzzel palette & CLI dispatcher)
#   cockpit.nix            (NixOS Home Manager packaging, optional)
#   Mantle activation      (zero-Nix desktop activation)

# --- Primitive validators ---
let NonEmpty =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.length value > 0 => 'Ok,
    _ => 'Error { message = "must be a non-empty string" },
  }
  )
in

let SlugId =
  std.contract.from_validator (match {
    value if std.is_string value && std.string.is_match "^[a-z0-9][a-z0-9-]*$" value => 'Ok,
    value if std.is_string value =>
      'Error { message = "invalid slug id \"%{value}\": must match ^[a-z0-9][a-z0-9-]*$" },
    _ => 'Error { message = "slug id must be a string" },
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

# --- Capability & execution contracts ---
let valid_capabilities = [
  "universal",
  "mantle",
  "fleet",
  "swarm",
  "system",
  "vm",
  "theme",
  "tablet",
  "power-profile",
  "egpu",
  "amd-npu",
  "sketch",
  "bluetooth",
  "wifi",
  "audio",
  "capture",
  "voice",
  "keybinds",
]
in

let CapabilityTag =
  std.contract.from_validator (match {
    value if std.is_string value && std.array.elem value valid_capabilities => 'Ok,
    value if std.is_string value =>
      'Error { message = "unknown capability tag: \"%{value}\"" },
    _ => 'Error { message = "capability tag must be a string" },
  }
  )
in

let valid_modes = [
  "exec",
  "terminal",
  "builtin",
]
in

let ExecutionMode =
  std.contract.from_validator (match {
    value if std.is_string value && std.array.elem value valid_modes => 'Ok,
    value if std.is_string value =>
      'Error { message = "unknown execution mode: \"%{value}\" (expected exec, terminal, or builtin)" },
    _ => 'Error { message = "execution mode must be a string" },
  }
  )
in

let valid_builtins = [
  "amd-npu-status",
  "audio-menu",
  "bluetooth-menu",
  "c0sd-status",
  "cairn-changes",
  "capture-hub",
  "cloud-hypervisor-status",
  "egpu-rescan",
  "egpu-status",
  "failed-units",
  "fleet-live-picker",
  "gammastep-toggle",
  "keybinds-cheatsheet",
  "kiln-machines",
  "mantle-search",
  "mantle-workflows",
  "onix-deploy-dry-run",
  "onix-deploy-smoke",
  "power-profile-picker",
  "project-worktree-launch",
  "screenshot-region",
  "session-lock",
  "swarm-news-feed",
  "system-generation",
  "tablet-mode-toggle",
  "theme-toggle",
  "wallpaper-cycle",
  "wifi-menu",
]
in

let BuiltinHandler =
  std.contract.from_validator (match {
    value if std.is_string value && std.array.elem value valid_builtins => 'Ok,
    value if std.is_string value =>
      'Error { message = "unknown builtin handler: \"%{value}\"" },
    _ => 'Error { message = "builtin handler must be a string" },
  }
  )
in

# --- Action, category, and manifest contracts ---
let MenuActionRecord = {
  id | doc "Stable unique action identifier" | SlugId,
  label | doc "Primary human-readable title shown in fuzzel" | NonEmpty,
  description | doc "Short explanation shown alongside the action" | NonEmpty,
  icon | doc "Nerd Font or Unicode glyph" | NonEmpty,
  capability | doc "Logical capability domain for grouping and auditing" | CapabilityTag,
  mode | doc "How onix-menu executes this action (exec, terminal, builtin)" | ExecutionMode,
  command | doc "Command argv vector for exec and terminal modes" | Array NonEmpty | default = [],
  builtin | doc "Pure-Nushell handler identifier for builtin mode" | BuiltinHandler | optional,
  hold | doc "Keep terminal open awaiting Enter after command completes" | Bool | default = false,
  confirm | doc "Prompt for explicit fuzzel confirmation before running" | Bool | default = false,
  requires_host | doc "If non-empty, only shown when hostname matches an entry" | Array NonEmpty | default = [],
  requires_bin | doc "All listed executables must exist in PATH" | Array NonEmpty | default = [],
  requires_any_bin | doc "At least one listed executable must exist in PATH" | Array NonEmpty | default = [],
  requires_path | doc "All listed filesystem paths must exist" | Array NonEmpty | default = [],
  requires_any_path | doc "At least one listed filesystem path must exist" | Array NonEmpty | default = [],
  requires_any_probe | doc "At least one listed binary name or absolute path (/...) must exist" | Array NonEmpty | default = [],
  keywords | doc "Additional search keywords for flat palette filtering" | Array NonEmpty | default = [],
}
in

let MenuActionInvariant =
  std.contract.from_validator (fun action =>
    if action.mode == "builtin" then
      if std.record.has_field "builtin" action then
        if std.array.length action.command == 0 then
          'Ok
        else
          'Error { message = "action \"%{action.id}\": builtin mode must not define command argv" }
      else
        'Error { message = "action \"%{action.id}\": builtin mode requires a builtin handler" }
    else if std.array.length action.command > 0 then
      if std.record.has_field "builtin" action then
        'Error { message = "action \"%{action.id}\": %{action.mode} mode must not define builtin" }
      else
        'Ok
    else
      'Error { message = "action \"%{action.id}\": %{action.mode} mode requires non-empty command argv" }
  )
in

let MenuAction = std.contract.Sequence [MenuActionRecord, MenuActionInvariant] in

let NonEmptyActions =
  std.contract.from_validator (match {
    arr if std.is_array arr && std.array.length arr > 0 => 'Ok,
    _ => 'Error { message = "category must contain at least one action" },
  }
  )
in

let MenuCategory = {
  id | doc "Stable unique category identifier" | SlugId,
  label | doc "Display name for top-level palette menu" | NonEmpty,
  description | doc "Category summary" | NonEmpty,
  icon | doc "Category Nerd Font or Unicode glyph" | NonEmpty,
  capability | doc "Primary capability domain" | CapabilityTag,
  actions | doc "Ordered actions belonging to this category" | Array MenuAction | NonEmptyActions,
}
in

let NonEmptyCategories =
  std.contract.from_validator (match {
    arr if std.is_array arr && std.array.length arr > 0 => 'Ok,
    _ => 'Error { message = "manifest must contain at least one category" },
  }
  )
in

let has_duplicates = fun xs =>
  let result =
    std.array.fold_left
      (fun acc x =>
        if acc.dup || std.array.elem x acc.seen then
          { dup = true, seen = acc.seen }
        else
          { dup = false, seen = acc.seen @ [x] }
      )
      { dup = false, seen = [] }
      xs
  in
  result.dup
in

let UniqueCategoryAndActionIds =
  std.contract.from_validator (fun categories =>
    let cat_ids = std.array.map (fun c => c.id) categories in
    let action_ids =
      std.array.flat_map (fun c => std.array.map (fun a => a.id) c.actions) categories
    in
    if has_duplicates cat_ids then
      'Error { message = "duplicate category id in CockpitManifest" }
    else if has_duplicates action_ids then
      'Error { message = "duplicate action id in CockpitManifest" }
    else
      'Ok
  )
in

let CockpitManifestRecord = {
  schema | doc "Versioned schema identifier" | NonEmpty,
  version | doc "Integer manifest schema version" | PositiveInt,
  title | doc "Palette window title" | NonEmpty,
  prompt | doc "Default fuzzel prompt string" | NonEmpty,
  mantle_ready | doc "Manifest contains zero Nix expressions and is Mantle-compatible" | Bool,
  categories | doc "Ordered command palette categories" | Array MenuCategory | NonEmptyCategories | UniqueCategoryAndActionIds,
}
in

let CockpitManifestUniqueness =
  std.contract.from_validator (fun manifest =>
    let cat_ids = std.array.map (fun c => c.id) manifest.categories in
    let action_ids =
      std.array.flat_map (fun c => std.array.map (fun a => a.id) c.actions) manifest.categories
    in
    if has_duplicates cat_ids then
      'Error { message = "duplicate category id in CockpitManifest" }
    else if has_duplicates action_ids then
      'Error { message = "duplicate action id in CockpitManifest" }
    else
      'Ok
  )
in

let CockpitManifest = std.contract.Sequence [CockpitManifestRecord, CockpitManifestUniqueness] in

# --- OnixOS Command Palette Manifest ---
{
  schema = "onix.cockpit.manifest.v1",
  version = 1,
  title = "OnixOS Cockpit",
  prompt = "onix › ",
  mantle_ready = true,

  categories = [
    # 1. Packages (Mantle)
    {
      id = "mantle",
      label = "Packages (Mantle)",
      description = "Zero-Nix hermetic package search, Lattice workflows, store inspection, and preflight doctor",
      icon = "󰏗",
      capability = "mantle",
      actions = [
        {
          id = "mantle-search",
          label = "Mantle Package Search",
          description = "Search packages and run, add to devShell, or verify provenance in terminal",
          icon = "󰍉",
          capability = "mantle",
          mode = "builtin",
          builtin = "mantle-search",
          requires_bin = ["mantle"],
          keywords = ["pkg", "package", "add", "run", "try", "verify", "provenance", "sbom", "nixpkgs", "mantlepkgs"],
        },
        {
          id = "mantle-workflows",
          label = "Mantle Workflows (Lattice DAGs)",
          description = "Discover repo workflows and run check, execute, or project-checks in terminal",
          icon = "󰙅",
          capability = "mantle",
          mode = "builtin",
          builtin = "mantle-workflows",
          requires_bin = ["mantle"],
          keywords = ["workflow", "workflows", "lattice", "dag", "check", "run", "project-checks", "evals"],
        },
        {
          id = "mantle-doctor",
          label = "Mantle Doctor",
          description = "Run Mantle operator preflight health checks",
          icon = "󰓙",
          capability = "mantle",
          mode = "terminal",
          command = ["mantle", "doctor"],
          hold = true,
          requires_bin = ["mantle"],
          keywords = ["health", "preflight", "diagnostics"],
        },
        {
          id = "mantle-store-stats",
          label = "Mantle Store Stats",
          description = "Inspect retained, reclaimable, and shared Mantle store usage",
          icon = "󰋊",
          capability = "mantle",
          mode = "terminal",
          command = ["mantle", "store", "usage"],
          hold = true,
          requires_bin = ["mantle"],
          keywords = ["disk", "usage", "gc", "pathinfo", "castore"],
        },
        {
          id = "mantle-status",
          label = "Mantle Live Dashboard",
          description = "One-screen overview of store usage, mounts, daemons, and zero-Nix mode",
          icon = "󰨇",
          capability = "mantle",
          mode = "terminal",
          command = ["mantle", "status"],
          hold = true,
          requires_bin = ["mantle"],
          keywords = ["dashboard", "mounts", "daemon", "status"],
        },
      ],
    },

    # 2. Fleet & Swarm HUD
    {
      id = "fleet",
      label = "Fleet & Swarm HUD",
      description = "Jump palette, decision deck, flow shield, Kiln, Lattice, Cairn, and Swarm",
      icon = "󰒍",
      capability = "fleet",
      actions = [
        {
          id = "fleet-onix-jump",
          label = "Onix Jump",
          description = "Fuzzy jump across Niri windows, Rex/Herdr sessions, repos, and Kiln",
          icon = "󰁔",
          capability = "fleet",
          mode = "exec",
          command = ["onix-jump"],
          requires_bin = ["onix-jump"],
          keywords = ["window", "session", "repo", "switcher"],
        },
        {
          id = "fleet-onix-deck",
          label = "Onix Decision Deck",
          description = "Keyboard-first triage of staged cards, Kiln decisions, and alerts",
          icon = "󰓡",
          capability = "fleet",
          mode = "exec",
          command = ["onix-deck", "--spawn"],
          requires_bin = ["onix-deck"],
          keywords = ["cards", "inbox", "triage", "decisions"],
        },
        {
          id = "fleet-onix-flow",
          label = "Toggle Flow Shield",
          description = "Toggle Do Not Disturb focus mode with Return Brief on exit",
          icon = "󰒘",
          capability = "fleet",
          mode = "exec",
          command = ["onix-flow", "toggle", "--deck"],
          requires_bin = ["onix-flow"],
          keywords = ["dnd", "focus", "shield", "notifications"],
        },
        {
          id = "fleet-live-picker",
          label = "Live Fleet / Kiln / Lattice Picker",
          description = "Unified live picker over Kiln claims, fleet machines, and Lattice runs",
          icon = "󰒍",
          capability = "fleet",
          mode = "builtin",
          builtin = "fleet-live-picker",
          requires_any_bin = ["kiln-fleet", "lattice"],
          keywords = ["kiln", "claims", "machines", "lattice", "runs", "herdr", "rex", "live", "fleet"],
        },
        {
          id = "project-worktree-launch",
          label = "Project & Worktree Launcher",
          description = "Pick a ~/git repo and worktree (or create via onix-worktree-gc) in terminal",
          icon = "󰘬",
          capability = "fleet",
          mode = "builtin",
          builtin = "project-worktree-launch",
          requires_bin = ["git"],
          keywords = ["project", "repo", "repository", "worktree", "git", "onix-worktree-gc", "mantle", "develop", "workspace"],
        },
        {
          id = "fleet-kiln-claims",
          label = "Kiln Active Claims",
          description = "List open repository and host coordination claims in Kiln",
          icon = "󰌾",
          capability = "fleet",
          mode = "terminal",
          command = ["kiln-fleet", "claims"],
          hold = true,
          requires_bin = ["kiln-fleet"],
          keywords = ["locks", "fences", "coordination"],
        },
        {
          id = "fleet-kiln-machines",
          label = "Kiln Fleet Machines",
          description = "Inspect Kiln machine status, rollout state, and active fleet snapshot",
          icon = "󰒋",
          capability = "fleet",
          mode = "builtin",
          builtin = "kiln-machines",
          hold = true,
          requires_bin = ["kiln-fleet"],
          keywords = ["hosts", "nodes", "cluster", "rollout", "snapshot"],
        },
        {
          id = "fleet-lattice-runs",
          label = "Lattice Workflow Runs",
          description = "Inspect persisted Lattice workflow run evidence",
          icon = "󰙅",
          capability = "fleet",
          mode = "terminal",
          command = ["lattice", "runs", "list"],
          hold = true,
          requires_bin = ["lattice"],
          keywords = ["dag", "workflows", "automation", "runs"],
        },
        {
          id = "fleet-lattice-status",
          label = "Lattice Status & Doctor",
          description = "Check Lattice local configuration and operator readiness",
          icon = "󰙆",
          capability = "fleet",
          mode = "terminal",
          command = ["lattice", "doctor"],
          hold = true,
          requires_bin = ["lattice"],
          keywords = ["dag", "readiness", "diagnostics"],
        },
        {
          id = "fleet-cairn-changes",
          label = "Cairn Active Changes",
          description = "Show active Cairn lifecycle changes and readiness summary",
          icon = "󰈙",
          capability = "fleet",
          mode = "builtin",
          builtin = "cairn-changes",
          hold = true,
          requires_bin = ["cairn"],
          keywords = ["changes", "specs", "lifecycle", "rfds"],
        },
        {
          id = "fleet-swarm-news",
          label = "Swarm News Feed",
          description = "Browse active swarm newsgroups and tail recent announcements",
          icon = "󰎕",
          capability = "swarm",
          mode = "builtin",
          builtin = "swarm-news-feed",
          hold = true,
          requires_bin = ["swarm-news"],
          keywords = ["iroh", "bots", "announce", "claims", "general"],
        },
        {
          id = "fleet-herdr-app",
          label = "Herdr Desktop App",
          description = "Launch the native Herdr agent workspace application",
          icon = "󰆍",
          capability = "fleet",
          mode = "exec",
          command = ["herdr-app"],
          requires_bin = ["herdr-app"],
          keywords = ["agents", "workspace", "terminal"],
        },
        {
          id = "fleet-rex-rune",
          label = "Rex Rune Client",
          description = "Launch the native Linux Rune client for the personal Rex server",
          icon = "󰘳",
          capability = "fleet",
          mode = "exec",
          command = ["rex-rune"],
          requires_bin = ["rex-rune"],
          keywords = ["rex", "remote", "sessions", "terminal"],
        },
        {
          id = "fleet-radicle-desktop",
          label = "Radicle Desktop",
          description = "Open the peer-to-peer Radicle code collaboration desktop app",
          icon = "󰊢",
          capability = "swarm",
          mode = "exec",
          command = ["radicle-desktop"],
          requires_bin = ["radicle-desktop"],
          keywords = ["git", "p2p", "patches", "cob"],
        },
        {
          id = "fleet-voice-capture",
          label = "Voice Capture (Earwig)",
          description = "Start/stop Earwig dictation and route note to clipboard, Mneme, or Swarm",
          icon = "󰍬",
          capability = "voice",
          mode = "exec",
          command = ["onix-voice-capture"],
          requires_bin = ["onix-voice-capture"],
          keywords = ["dictate", "speech", "earwig", "mneme", "note"],
        },
        {
          id = "fleet-typed-capture",
          label = "Typed Capture Note",
          description = "Type a quick note and route it to clipboard, Mneme, or Swarm",
          icon = "󰏫",
          capability = "voice",
          mode = "exec",
          command = ["onix-voice-capture", "--type"],
          requires_bin = ["onix-voice-capture"],
          keywords = ["note", "mneme", "inbox", "text"],
        },
      ],
    },

    # 3. System & Deploy
    {
      id = "system",
      label = "System & Deploy",
      description = "Single-trunk host deploys, generations, systemd health, journals, and power",
      icon = "󰒓",
      capability = "system",
      actions = [
        {
          id = "system-deploy-dry-run",
          label = "Onix Deploy Dry-Run",
          description = "Pick a host and preview single-trunk deploy steps without mutating",
          icon = "󰐊",
          capability = "system",
          mode = "builtin",
          builtin = "onix-deploy-dry-run",
          hold = true,
          requires_bin = ["onix-deploy"],
          keywords = ["deploy", "nixos", "preflight", "plan"],
        },
        {
          id = "system-deploy-smoke",
          label = "Onix Deploy Status / Smoke Gate",
          description = "Run read-only canary smoke verification on a target host",
          icon = "󰄬",
          capability = "system",
          mode = "builtin",
          builtin = "onix-deploy-smoke",
          hold = true,
          requires_bin = ["onix-deploy"],
          keywords = ["canary", "verify", "health", "status"],
        },
        {
          id = "system-generation",
          label = "Active NixOS / Mantle Generation",
          description = "Inspect current system profile link, kernel, and Mantle activation state",
          icon = "󰑓",
          capability = "system",
          mode = "builtin",
          builtin = "system-generation",
          hold = true,
          keywords = ["generation", "profile", "nixos", "mantle", "boot"],
        },
        {
          id = "system-failed-units",
          label = "Failed Systemd Units",
          description = "Inspect failed system and user systemd services",
          icon = "󰀪",
          capability = "system",
          mode = "builtin",
          builtin = "failed-units",
          hold = true,
          requires_bin = ["systemctl"],
          keywords = ["systemd", "services", "errors", "units"],
        },
        {
          id = "system-journal-errors",
          label = "Journal Error Tail",
          description = "Show the latest 80 error-level systemd journal entries",
          icon = "󰌱",
          capability = "system",
          mode = "terminal",
          command = ["journalctl", "-p", "err", "-n", "80", "--no-pager"],
          hold = true,
          requires_bin = ["journalctl"],
          keywords = ["logs", "dmesg", "errors", "journalctl"],
        },
        {
          id = "system-lock",
          label = "Lock Screen",
          description = "Lock the active Wayland session immediately",
          icon = "󰌾",
          capability = "system",
          mode = "builtin",
          builtin = "session-lock",
          requires_any_bin = ["noctalia", "loginctl"],
          keywords = ["lock", "screen", "session"],
        },
        {
          id = "system-suspend",
          label = "Suspend System",
          description = "Put this machine into sleep/s2idle suspend",
          icon = "󰤄",
          capability = "system",
          mode = "exec",
          command = ["systemctl", "suspend"],
          confirm = true,
          requires_bin = ["systemctl"],
          keywords = ["sleep", "s2idle", "power"],
        },
        {
          id = "system-reboot",
          label = "Reboot System",
          description = "Restart this machine cleanly",
          icon = "󰜉",
          capability = "system",
          mode = "exec",
          command = ["systemctl", "reboot"],
          confirm = true,
          requires_bin = ["systemctl"],
          keywords = ["restart", "power", "boot"],
        },
      ],
    },

    # 4. VMs & Sandboxes
    {
      id = "vms",
      label = "VMs & Sandboxes",
      description = "Cloud Hypervisor microVMs, Molten distributed runtime, and c0sd status",
      icon = "󰆧",
      capability = "vm",
      actions = [
        {
          id = "vm-cloud-hypervisor",
          label = "Cloud Hypervisor VMs",
          description = "Inspect running cloud-hypervisor guest units and API sockets",
          icon = "󰅟",
          capability = "vm",
          mode = "builtin",
          builtin = "cloud-hypervisor-status",
          hold = true,
          requires_any_bin = ["cloud-hypervisor", "ch-remote"],
          keywords = ["microvm", "kvm", "guest", "virtualization"],
        },
        {
          id = "vm-molten-top",
          label = "Molten Cluster Top",
          description = "Open read-only Molten cluster, Raft, workload, and vault observability TUI",
          icon = "󰈸",
          capability = "vm",
          mode = "terminal",
          command = ["molten", "top"],
          hold = false,
          requires_bin = ["molten"],
          keywords = ["aspen", "raft", "cluster", "sandbox"],
        },
        {
          id = "vm-molten-compute",
          label = "Molten Compute Capacity",
          description = "View live hardware compute offers, reservations, and capacity",
          icon = "󰘚",
          capability = "vm",
          mode = "terminal",
          command = ["molten", "compute"],
          hold = true,
          requires_bin = ["molten"],
          keywords = ["gpu", "npu", "offers", "capacity"],
        },
        {
          id = "vm-c0sd-status",
          label = "c0sd Sandbox & Controller",
          description = "Inspect c0sd daemon status, SD controller permissions, and launch state",
          icon = "󰟀",
          capability = "vm",
          mode = "builtin",
          builtin = "c0sd-status",
          hold = true,
          requires_any_probe = [
            "c0sd",
            "/run/c0sd",
            "/etc/systemd/system/c0sd.service",
            "/etc/systemd/system/c0sd-sysfs-perms.service",
          ],
          keywords = ["c0sd", "sdhci", "sandbox", "hardware"],
        },
      ],
    },

    # 5. Appearance & Theme
    {
      id = "appearance",
      label = "Appearance & Theme",
      description = "Live Nickel theme switching, dark/light toggle, night light, and wallpapers",
      icon = "󰏘",
      capability = "theme",
      actions = [
        {
          id = "appearance-theme-pick",
          label = "Pick Theme (onix-theme)",
          description = "Choose a curated OnixOS palette and broadcast live across desktop apps",
          icon = "󰉼",
          capability = "theme",
          mode = "exec",
          command = ["onix-theme", "pick"],
          requires_bin = ["onix-theme"],
          keywords = [
            "palette",
            "colors",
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
          ],
        },
        {
          id = "appearance-theme-toggle",
          label = "Toggle Dark / Light Mode",
          description = "Flip between active dark palette and light mode",
          icon = "󰔎",
          capability = "theme",
          mode = "builtin",
          builtin = "theme-toggle",
          requires_any_bin = ["onix-theme", "noctalia"],
          keywords = ["dark", "light", "scheme", "mode"],
        },
        {
          id = "appearance-gammastep-toggle",
          label = "Toggle Night Light (gammastep)",
          description = "Toggle blue-light color temperature filtering on or off",
          icon = "󰖔",
          capability = "theme",
          mode = "builtin",
          builtin = "gammastep-toggle",
          requires_any_bin = ["gammastep", "noctalia"],
          keywords = ["redshift", "warm", "color-temp", "nightlight"],
        },
        {
          id = "appearance-wallpaper-cycle",
          label = "Cycle Wallpaper",
          description = "Advance to the next wallpaper across active outputs",
          icon = "󰸉",
          capability = "theme",
          mode = "builtin",
          builtin = "wallpaper-cycle",
          requires_any_bin = ["noctalia", "wl-walls-ctl"],
          keywords = ["background", "wl-walls", "next"],
        },
      ],
    },

    # 6. Host Hardware (capability-gated for aspen3 + universal tools)
    {
      id = "hardware",
      label = "Host Hardware",
      description = "Host-aware tablet/eGPU/NPU/power controls plus Bluetooth, Wi-Fi, Audio, and Capture",
      icon = "󰍛",
      capability = "universal",
      actions = [
        # aspen3-capable entries (gated by host / binary / sysfs-dev capability)
        {
          id = "hw-tablet-osk",
          label = "Tablet Mode / On-Screen Keyboard",
          description = "Check detachable cover mode and toggle wvkbd on-screen keyboard (onix-osk)",
          icon = "󰌌",
          capability = "tablet",
          mode = "builtin",
          builtin = "tablet-mode-toggle",
          requires_bin = ["onix-osk"],
          keywords = ["tablet", "osk", "wvkbd", "keyboard", "touch", "aspen3"],
        },
        {
          id = "hw-power-profile",
          label = "Power Profile Picker",
          description = "Select power-saver, balanced, or performance via power-profiles-daemon",
          icon = "󱐋",
          capability = "power-profile",
          mode = "builtin",
          builtin = "power-profile-picker",
          requires_bin = ["powerprofilesctl"],
          keywords = ["battery", "ac", "performance", "balanced", "power-saver", "aspen3"],
        },
        {
          id = "hw-egpu-status",
          label = "eGPU & USB4 PCIe Status",
          description = "Inspect USB4/Thunderbolt dock authorization, PCI GPUs, and NVIDIA driver state",
          icon = "󰢮",
          capability = "egpu",
          mode = "builtin",
          builtin = "egpu-status",
          hold = true,
          requires_host = ["aspen3"],
          keywords = ["egpu", "rtx", "nvidia", "usb4", "thunderbolt", "deg2", "pci"],
        },
        {
          id = "hw-egpu-rescan",
          label = "eGPU PCI Bus Rescan",
          description = "Trigger bounded USB4/PCIe bus rescan (usb4-pci-rescan.service)",
          icon = "󰑐",
          capability = "egpu",
          mode = "builtin",
          builtin = "egpu-rescan",
          requires_host = ["aspen3"],
          keywords = ["egpu", "pci", "rescan", "usb4", "hotplug", "aspen3"],
        },
        {
          id = "hw-amd-npu",
          label = "AMD NPU (amdxdna) Status",
          description = "Inspect /dev/accel/accel0, amdxdna kernel driver, and XDNA runtime readiness",
          icon = "󰧑",
          capability = "amd-npu",
          mode = "builtin",
          builtin = "amd-npu-status",
          hold = true,
          requires_any_path = ["/dev/accel/accel0", "/sys/module/amdxdna"],
          keywords = ["npu", "xdna", "amdxdna", "accel", "strix-halo", "ai"],
        },
        {
          id = "hw-sketch-to-swarm",
          label = "Sketch to Swarm",
          description = "Capture a tablet sketch + voice intent into a Cairn change and Decision Card",
          icon = "󰏪",
          capability = "sketch",
          mode = "exec",
          command = ["onix-sketch-swarm", "--region", "--voice"],
          requires_bin = ["onix-sketch-swarm"],
          keywords = ["pen", "draw", "rnote", "xournal", "cairn", "tablet", "aspen3"],
        },
        # Universal hardware & capture entries
        {
          id = "hw-bluetooth",
          label = "Bluetooth (bluetui)",
          description = "Manage paired devices and audio codecs in terminal TUI",
          icon = "󰂯",
          capability = "bluetooth",
          mode = "builtin",
          builtin = "bluetooth-menu",
          requires_any_bin = ["bluetui", "bluetoothctl"],
          keywords = ["bt", "bluez", "headphones", "pair"],
        },
        {
          id = "hw-wifi",
          label = "Wi-Fi Network Manager",
          description = "Connect and inspect wireless networks (impala / nmtui / nmcli)",
          icon = "󰤨",
          capability = "wifi",
          mode = "builtin",
          builtin = "wifi-menu",
          requires_any_bin = ["impala", "nmtui", "nmcli"],
          keywords = ["wireless", "network", "iwd", "ssid"],
        },
        {
          id = "hw-audio",
          label = "Audio Mixer",
          description = "Open PipeWire volume & routing controls (pwvucontrol / pavucontrol / wpctl)",
          icon = "󰕾",
          capability = "audio",
          mode = "builtin",
          builtin = "audio-menu",
          requires_any_bin = ["pwvucontrol", "pavucontrol", "wpctl"],
          keywords = ["sound", "volume", "pipewire", "mic", "sink"],
        },
        {
          id = "capture-hub",
          label = "Capture Hub (Screenshot / Voice / Record)",
          description = "2-keystroke menu for region/screen capture, Sketch to Swarm, voice/typed note, and recording",
          icon = "󰄀",
          capability = "capture",
          mode = "builtin",
          builtin = "capture-hub",
          requires_any_bin = [
            "onix-screenshot",
            "screenshot-region",
            "screenshot-screen-edit",
            "onix-sketch-swarm",
            "sketch-to-swarm",
            "onix-voice-capture",
            "record-region",
            "record-stop",
          ],
          keywords = ["capture", "screenshot", "voice", "dictate", "note", "record", "sketch", "swarm", "hub"],
        },
        {
          id = "hw-screenshot-region",
          label = "Screenshot Region",
          description = "Capture a screen region and annotate with Satty",
          icon = "󰹑",
          capability = "capture",
          mode = "builtin",
          builtin = "screenshot-region",
          requires_any_bin = ["onix-screenshot", "screenshot-region"],
          keywords = ["capture", "grim", "slurp", "satty", "snip"],
        },
        {
          id = "hw-screenshot-screen",
          label = "Screenshot Full Screen (Annotate)",
          description = "Capture the full output and open in Satty editor",
          icon = "󰍹",
          capability = "capture",
          mode = "exec",
          command = ["screenshot-screen-edit"],
          requires_bin = ["screenshot-screen-edit"],
          keywords = ["capture", "fullscreen", "satty"],
        },
        {
          id = "hw-record-region",
          label = "Start Screen Recording (Region)",
          description = "Select a screen region and start recording video",
          icon = "󰑋",
          capability = "capture",
          mode = "exec",
          command = ["record-region"],
          requires_bin = ["record-region"],
          keywords = ["video", "screencast", "record"],
        },
        {
          id = "hw-record-stop",
          label = "Stop Screen Recording",
          description = "Stop an active screen recording and finalize the video file",
          icon = "󰓛",
          capability = "capture",
          mode = "exec",
          command = ["record-stop"],
          requires_bin = ["record-stop"],
          keywords = ["video", "screencast", "stop"],
        },
      ],
    },

    # 7. Keybinds Cheatsheet
    {
      id = "keybinds",
      label = "Keybinds Cheatsheet",
      description = "Dynamic searchable Niri keybindings rendered live from niri-keybinds.ncl",
      icon = "󰌌",
      capability = "keybinds",
      actions = [
        {
          id = "keybinds-cheatsheet",
          label = "Niri Keybinds Cheatsheet",
          description = "Search all active Niri shortcuts by category, chord, or action",
          icon = "󰌌",
          capability = "keybinds",
          mode = "builtin",
          builtin = "keybinds-cheatsheet",
          keywords = ["keys", "hotkeys", "shortcuts", "niri", "help"],
        },
      ],
    },
  ],
} | CockpitManifest
