# Native Zero-Nix OnixOS `systemd-host` Kanata System-Wide Keyboard Remapper.
#
# Parity target:
#   - inventory/tags/laptop-input.nix
#   - live aspen3 `kanata-default.service` + `/etc/kanata/default.kbd`
#
# Provides:
#   - `uinput` kernel module + `99-kanata-uinput.rules` udev rule (`0660`, group `uinput`)
#   - `input` (GID 174) and `uinput` (GID 978) system groups
#   - `/etc/kanata/<keyboard_name>.kbd` reproducing Britton's exact CapsLock
#     remap (tap = Esc, hold = vim-style Nav layer with hjkl/ud/wb/04), scoped
#     to internal keyboards (`AT Translated Set 2 keyboard`) so QMK keyboards
#     keep their own firmware layers
#   - Hardened `kanata-<keyboard_name>.service` (`DynamicUser=true`,
#     `SupplementaryGroups=input uinput`, `DevicePolicy=closed`, `Type=notify`)
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let is_safe_token = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.is_match "^[A-Za-z0-9._-]+$" v
    && !(std.string.contains ".." v)
  in
  let is_safe_arg = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match ".*[ \\t\\r\\n'\"`$\\\\].*" v)
  in
  let is_absolute_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[^\\n\\r\\t '\"]+$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let is_valid_gid = fun v =>
    std.is_number v && v % 1 == 0 && v >= 1 && v <= 65534
  in
  let is_safe_dev_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(std.string.is_match ".*[\\r\\n\"\\\\].*" v)
  in
  let SafeToken = std.contract.from_predicate is_safe_token in
  let SafeArg = std.contract.from_predicate is_safe_arg in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let ValidGid = std.contract.from_predicate is_valid_gid in
  let SafeDevName = std.contract.from_predicate is_safe_dev_name in

  let default_kbd_config = m%"
    (defsrc
      caps h j k l u d w b 0 4
    )

    (defvar
      tap-timeout 200
      hold-timeout 200
    )

    (defalias
      ;; CapsLock: tap = Esc, hold = Nav layer (inherits Ctrl behavior)
      cap (tap-hold-press $tap-timeout $hold-timeout esc (layer-while-held nav))
    )

    ;; Base layer - only CapsLock is remapped, everything else passes through
    (deflayer base
      @cap _ _ _ _ _ _ _ _ _ _
    )

    ;; Nav layer - vim-style navigation available system-wide
    ;; Hold CapsLock + hjkl for arrows, u/d for page up/down, etc.
    (deflayer nav
      @cap left down up rght pgup pgdn C-rght C-left home end
    )
  "% in

  let _validate_settings_impl = fun cfg =>
    if !(is_safe_token cfg.keyboard_name) then
      'Error { message = "kanata: keyboard_name must be a safe non-empty identifier without '..' or whitespace" }
    else if !(std.is_string cfg.config) || std.string.length (std.string.trim cfg.config) == 0 then
      'Error { message = "kanata: config must be a non-empty Kanata S-expression configuration" }
    else if !(std.array.all is_safe_dev_name cfg.dev_names_include) then
      'Error { message = "kanata: dev_names_include entries must be non-empty single-line strings without quotes or backslashes" }
    else if !(std.array.all is_absolute_path cfg.devices) then
      'Error { message = "kanata: devices entries must be clean absolute paths without '..'" }
    else if !(std.array.all is_safe_arg cfg.extra_args) then
      'Error { message = "kanata: extra_args entries must not contain whitespace or shell metacharacters" }
    else if !(is_valid_gid cfg.input_gid) || !(is_valid_gid cfg.uinput_gid) then
      'Error { message = "kanata: input_gid and uinput_gid must be integers in 1..=65534" }
    else if cfg.input_gid == cfg.uinput_gid then
      'Error { message = "kanata: input_gid and uinput_gid must be distinct" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/kanata",
        description = "Zero-Nix native OnixOS Kanata system-wide keyboard remapper: uinput kernel module + udev rule, input/uinput groups, /etc/kanata/<name>.kbd config, and hardened kanata-<name>.service.",
        categories = ["input", "desktop", "hardware"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host Kanata keyboard remapper unit, uinput kernel module, udev rule, input/uinput groups, and /etc/kanata/<name>.kbd config.",
          },
        ],
      },
      packages = ["kanata"],
      roles.host =
        {
          keyboard_name
            | doc "Kanata keyboard instance name (emits /etc/kanata/<name>.kbd and kanata-<name>.service)."
            | SafeToken
            | default
            = "default",
          process_unmapped_keys
            | doc "Whether to emit `process-unmapped-keys yes` in (defcfg ...)."
            | Bool
            | default
            = true,
          continue_if_no_devs_found
            | doc "Whether to emit `linux-continue-if-no-devs-found yes` in (defcfg ...) so kanata remains active if internal/detachable keyboards are absent."
            | Bool
            | default
            = true,
          dev_names_include
            | doc "Device names passed to `linux-dev-names-include (...)` in (defcfg ...); defaults to the internal laptop keyboard so QMK keyboards keep their firmware layers."
            | Array SafeDevName
            | default
            = ["AT Translated Set 2 keyboard"],
          devices
            | doc "Optional explicit Linux input device paths passed to `linux-dev (...)` (empty = all keyboards, filtered by dev_names_include)."
            | Array AbsolutePath
            | default
            = [],
          extra_defcfg
            | doc "Optional extra directives appended inside (defcfg ...)."
            | String
            | default
            = "",
          config
            | doc "Kanata S-expression keymap body (defsrc/defvar/defalias/deflayer)."
            | onix.NonEmptyString
            | default
            = default_kbd_config,
          extra_args
            | doc "Optional extra CLI arguments appended to ExecStart."
            | Array SafeArg
            | default
            = [],
          input_gid
            | doc "System group GID for `input` (matches greetd-niri.ncl and live aspen3)."
            | ValidGid
            | default
            = 174,
          uinput_gid
            | doc "System group GID for `uinput` (matches live aspen3)."
            | ValidGid
            | default
            = 978,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let defcfg_lines =
        (if cfg.process_unmapped_keys then ["  process-unmapped-keys yes"] else [])
        @ (
          if std.array.length cfg.devices > 0 then
            let quoted = cfg.devices |> std.array.map (fun d => "\"%{d}\"") |> std.string.join " " in
            ["  linux-dev (%{quoted})"]
          else
            []
        )
        @ (
          if std.array.length cfg.dev_names_include > 0 then
            let quoted = cfg.dev_names_include |> std.array.map (fun d => "\"%{d}\"") |> std.string.join " " in
            ["  linux-dev-names-include (%{quoted})"]
          else
            []
        )
        @ (if cfg.extra_defcfg != "" then ["  %{cfg.extra_defcfg}"] else [])
        @ (if cfg.continue_if_no_devs_found then ["  linux-continue-if-no-devs-found yes"] else [])
      in
      let defcfg_block = "(defcfg\n" ++ (std.string.join "\n" defcfg_lines) ++ "\n)" in
      let kbd_config = defcfg_block ++ "\n\n" ++ (std.string.trim cfg.config) ++ "\n" in
      let cfg_rel_path = "kanata/%{cfg.keyboard_name}.kbd" in
      let unit_name = "kanata-%{cfg.keyboard_name}.service" in
      let extra_args_str =
        if std.array.length cfg.extra_args > 0 then
          " " ++ (std.string.join " " cfg.extra_args)
        else
          ""
      in
      let exec_start =
        "%{p.kanata}/bin/kanata --cfg /etc/%{cfg_rel_path} --symlink-path ${RUNTIME_DIRECTORY}/%{cfg.keyboard_name}%{extra_args_str}"
      in

      {
        output.host = {
          packages = [p.kanata],
          kernel = {
            modules = ["uinput"],
          },
          groups = {
            input = { gid = cfg.input_gid },
            uinput = { gid = cfg.uinput_gid },
          },
          udev_rules = {
            "99-kanata-uinput.rules" = "SUBSYSTEM==\"misc\", KERNEL==\"uinput\", MODE=\"0660\", GROUP=\"uinput\", OPTIONS+=\"static_node=uinput\"\n",
          },
          files =
            std.record.from_array [
              {
                field = cfg_rel_path,
                value = {
                  text = kbd_config,
                  mode = "0644",
                },
              },
            ],
          units =
            std.record.from_array [
              {
                field = unit_name,
                value = {
                  sections = {
                    Unit = {
                      Description = "Kanata keyboard remapper (%{cfg.keyboard_name})",
                      After = "systemd-modules-load.service",
                    },
                    Service = {
                      Type = "notify",
                      DynamicUser = "true",
                      SupplementaryGroups = ["input", "uinput"],
                      RuntimeDirectory = "kanata-%{cfg.keyboard_name}",
                      ExecStart = exec_start,
                      Restart = "on-failure",
                      RestartSec = "2s",
                      CapabilityBoundingSet = "",
                      DeviceAllow = ["/dev/uinput rw", "char-input r"],
                      DevicePolicy = "closed",
                      IPAddressDeny = "any",
                      LockPersonality = "true",
                      MemoryDenyWriteExecute = "true",
                      PrivateNetwork = "true",
                      PrivateUsers = "true",
                      ProcSubset = "pid",
                      ProtectClock = "true",
                      ProtectControlGroups = "true",
                      ProtectHome = "true",
                      ProtectHostname = "true",
                      ProtectKernelLogs = "true",
                      ProtectKernelModules = "true",
                      ProtectKernelTunables = "true",
                      ProtectProc = "invisible",
                      RestrictAddressFamilies = "AF_UNIX",
                      RestrictNamespaces = "true",
                      RestrictRealtime = "true",
                      SystemCallArchitectures = "native",
                      SystemCallFilter = ["@system-service", "~@privileged", "~@resources"],
                      UMask = "0077",
                    },
                  },
                  wanted_by = ["multi-user.target"],
                },
              },
            ],
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        kanata = "/nix/store/00000000000000000000000000000000-kanata",
      }
      in
      let run_host = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "kanata",
              role_name = 'host,
              instance_name = "kanata",
              machine_name = "aspen3",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output
      in
      let default_out = run_host {} in
      let custom_out =
        run_host {
          keyboard_name | force = "internal",
          devices | force = ["/dev/input/by-path/platform-i8042-serio-0-event-kbd"],
          extra_args | force = ["--nodelay"],
        }
      in
      let host = default_out.host | onix.host.HostOutput in
      let custom = custom_out.host | onix.host.HostOutput in
      let svc = host.units."kanata-default.service".sections.Service in
      let kbd = host.files."kanata/default.kbd".text in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # JSON-serializable defaults, zero-Nix, zero-Clan-vars
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        credentials.assert_no_dangling_credentials default_out,
        credentials.assert_zero_clan_vars default_out,
        credentials.assert_zero_clan_vars custom_out,

        # Kernel module, udev rule, and input/uinput groups
        host.kernel.modules == ["uinput"],
        host.groups.input.gid == 174,
        host.groups.uinput.gid == 978,
        std.string.contains "KERNEL==\"uinput\"" host.udev_rules."99-kanata-uinput.rules",
        std.string.contains "GROUP=\"uinput\"" host.udev_rules."99-kanata-uinput.rules",

        # Exact Britton CapsLock -> Esc / Nav remap config
        std.string.contains "process-unmapped-keys yes" kbd,
        std.string.contains "linux-dev-names-include (\"AT Translated Set 2 keyboard\")" kbd,
        std.string.contains "linux-continue-if-no-devs-found yes" kbd,
        std.string.contains "(defsrc" kbd,
        std.string.contains "cap (tap-hold-press $tap-timeout $hold-timeout esc (layer-while-held nav))" kbd,
        std.string.contains "(deflayer base" kbd,
        std.string.contains "(deflayer nav" kbd,
        std.string.contains "@cap left down up rght pgup pgdn C-rght C-left home end" kbd,

        # Hardened kanata-default.service unit
        svc.Type == "notify",
        svc.DynamicUser == "true",
        svc.SupplementaryGroups == ["input", "uinput"],
        svc.DeviceAllow == ["/dev/uinput rw", "char-input r"],
        svc.DevicePolicy == "closed",
        svc.RuntimeDirectory == "kanata-default",
        svc.ExecStart == "/nix/store/00000000000000000000000000000000-kanata/bin/kanata --cfg /etc/kanata/default.kbd --symlink-path ${RUNTIME_DIRECTORY}/default",
        host.units."kanata-default.service".wanted_by == ["multi-user.target"],

        # Custom keyboard instance + explicit devices + extra_args
        std.record.has_field "kanata/internal.kbd" custom.files,
        std.record.has_field "kanata-internal.service" custom.units,
        std.string.contains "linux-dev (\"/dev/input/by-path/platform-i8042-serio-0-event-kbd\")" custom.files."kanata/internal.kbd".text,
        std.string.contains "--nodelay" custom.units."kanata-internal.service".sections.Service.ExecStart,

        # Negative contract tests
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { keyboard_name | force = "../evil" }))
          "keyboard_name",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { config | force = "   " }))
          "non-empty",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { devices | force = ["/dev/input/../uinput"] }))
          "devices",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { input_gid | force = 978, uinput_gid | force = 978 }))
          "distinct",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
