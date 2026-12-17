# Native Zero-Nix OnixOS `systemd-host` Wayland Desktop Greeter + Niri module.
#
# Provisions the declarative Wayland login and compositor stack for interactive
# OnixOS workstations (e.g. `aspen3`):
#   - `greetd.service` launching `tuigreet` -> `niri-session` on the configured VT
#   - `/etc/greetd/config.toml` and `/etc/xdg-desktop-portal/portals.conf`
#   - `greetd`, `tuigreet`, `niri`, `xdg-desktop-portal`, `xdg-desktop-portal-gtk`,
#     `polkit`, and `xdg-utils` on `/run/current-system/sw/bin`
#   - `seat`, `video` (26), `render` (303), `input` (174), and greeter groups/users
#   - PAM `greetd` session stack (`pam_unix` + `pam_loginuid` + `pam_systemd` +
#     `pam_limits`) and tmpfiles directories (`/var/cache/tuigreet`, `/run/greetd`)
#   - Optional standalone `polkit.service` (disabled by default to avoid
#     colliding with `host-extra.ncl`, which owns `polkit.service` on full hosts)
#
# Zero Nix packages and zero POSIX shell scripts.
fun onix =>
  let is_unix_name = fun v =>
    std.is_string v && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  in
  let is_vt_number = fun v =>
    std.is_number v && v % 1 == 0 && v >= 1 && v <= 12
  in
  let is_safe_arg = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.is_match "^[A-Za-z0-9._:/=+-]+$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let is_safe_xkb_layout = fun v =>
    std.is_string v && std.string.is_match "^[a-z][a-z0-9,_+-]*$" v
  in
  let is_safe_xkb_options = fun v =>
    std.is_string v && (v == "" || std.string.is_match "^[A-Za-z0-9_:,+-]+$" v)
  in
  let is_safe_portal = fun v =>
    std.is_string v && (v == "*" || std.string.is_match "^[a-z0-9._-]+(;[a-z0-9._-]+)*$" v)
  in
  let is_safe_unit_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 256
    && !(std.string.is_match "^[.-]" v)
    && !(std.string.contains ".." v)
    && std.string.is_match "^[A-Za-z0-9:_@.-]+\\.(service|socket|target|mount|automount|path|timer|device)$" v
  in
  let VtNumber = std.contract.from_predicate is_vt_number in
  let SafeArg = std.contract.from_predicate is_safe_arg in
  let SafeXkbLayout = std.contract.from_predicate is_safe_xkb_layout in
  let SafeXkbOptions = std.contract.from_predicate is_safe_xkb_options in
  let SafePortal = std.contract.from_predicate is_safe_portal in
  let SafeUnitName = std.contract.from_predicate is_safe_unit_name in

  let toml_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/=-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let pam_rule = fun pam_facility pam_control pam_package pam_name pam_options =>
    {
      facility = pam_facility,
      control = pam_control,
      module = { package = pam_package, name = pam_name },
      options = pam_options,
    }
  in
  let pam_linux = fun facility control name options =>
    pam_rule facility control 'linux_pam name options
  in
  let pam_systemd = fun facility control name options =>
    pam_rule facility control 'systemd name options
  in

  let _validate_settings_impl = fun cfg =>
    if !(is_unix_name cfg.greeter_user) then
      'Error { message = "greetd-niri: greeter_user must be a valid Unix account name" }
    else if !(is_unix_name cfg.session_user) then
      'Error { message = "greetd-niri: session_user must be a valid Unix account name" }
    else if cfg.greeter_user == "root" then
      'Error { message = "greetd-niri: greeter_user must be an unprivileged account (root forbidden)" }
    else if cfg.greeter_user == cfg.session_user then
      'Error { message = "greetd-niri: greeter_user must be distinct from session_user" }
    else if !(is_vt_number cfg.vt) then
      'Error { message = "greetd-niri: vt must be an integer in 1..=12" }
    else if !(std.is_array cfg.extra_tuigreet_args) || !(std.array.all is_safe_arg cfg.extra_tuigreet_args) then
      'Error { message = "greetd-niri: extra_tuigreet_args entries must be non-empty safe arguments without '..'" }
    else if !(is_safe_xkb_layout cfg.xkb_layout) then
      'Error { message = "greetd-niri: xkb_layout must be a valid XKB layout identifier" }
    else if !(is_safe_xkb_options cfg.xkb_options) then
      'Error { message = "greetd-niri: xkb_options must contain only valid XKB option tokens" }
    else if !(is_safe_portal cfg.portal_default) then
      'Error { message = "greetd-niri: portal_default must be '*' or semicolon-separated portal backend names" }
    else if std.record.has_field "after_units" cfg && (!(std.is_array cfg.after_units) || !(std.array.all is_safe_unit_name cfg.after_units)) then
      'Error { message = "greetd-niri: after_units entries must be valid systemd unit names" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/greetd-niri",
        description = "Native zero-Nix OnixOS Wayland greeter and compositor stack: greetd + tuigreet launching niri-session, XDG desktop portals, polkit, seat/video/render/input groups, and PAM session wiring.",
        categories = ["desktop", "wayland", "greeter", "onixos"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host greetd.service, /etc/greetd/config.toml, XDG portal config, PAM greetd stack, and Wayland device groups.",
          },
        ],
      },
      packages = [
        "fontconfig",
        "fontconfig-data=fontconfig.out",
        "greetd",
        "niri",
        "polkit",
        "tuigreet",
        "xdg-desktop-portal",
        "xdg-desktop-portal-gtk",
        "xdg-utils",
        "xwayland-satellite",
      ],
      roles.host =
        {
          greeter_user
            | doc "Unprivileged system account running tuigreet inside greetd."
            | onix.UnixName
            | default
            = "greeter",
          session_user
            | doc "Primary interactive workstation user granted seat group membership."
            | onix.UnixName
            | default
            = "brittonr",
          vt
            | doc "Virtual terminal number owned by greetd (1..=12)."
            | VtNumber
            | default
            = 1,
          show_time
            | doc "Pass --time to tuigreet to display the current clock on the login screen."
            | Bool
            | default
            = true,
          remember_session
            | doc "Pass --remember to tuigreet to remember the last logged-in user."
            | Bool
            | default
            = true,
          extra_tuigreet_args
            | doc "Additional safe CLI arguments passed to tuigreet before --cmd."
            | Array SafeArg
            | default
            = [],
          xkb_layout
            | doc "Default XKB keyboard layout exported to Wayland sessions."
            | SafeXkbLayout
            | default
            = "us",
          xkb_options
            | doc "Default XKB keyboard options exported to Wayland sessions (e.g. caps:escape)."
            | SafeXkbOptions
            | default
            = "caps:escape",
          portal_default
            | doc "Default backend value written to /etc/xdg/xdg-desktop-portal/portals.conf."
            | SafePortal
            | default
            = "*",
          manage_polkit_unit
            | doc "Emit polkit.service and polkituser here (leave false when host-extra.ncl already owns polkit.service)."
            | Bool
            | default
            = false,
          manage_fontconfig
            | doc "Emit /etc/fonts/fonts.conf and /etc/fonts/local.conf (set false when berkeley-mono-font owns /etc/fonts)."
            | Bool
            | default
            = true,
          link_home_manager_profile
            | doc "Link /etc/profiles/per-user/<session_user> to ~/.local/state/home-manager/gcroots/current-home/home-path via tmpfiles."
            | Bool
            | default
            = true,
          after_units
            | doc "Additional systemd units that greetd.service orders After (e.g. user-password-<user>.service)."
            | Array SafeUnitName
            | default
            = [],
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let vt_str = std.to_string cfg.vt in
      let tty_unit = "getty@tty%{vt_str}.service" in
      let tuigreet_cmd =
        (
          ["%{p.tuigreet}/bin/tuigreet"]
          @ (if cfg.show_time then ["--time"] else [])
          @ (if cfg.remember_session then ["--remember"] else [])
          @ cfg.extra_tuigreet_args
          @ ["--cmd", "%{p.niri}/bin/niri-session"]
        )
        |> std.string.join " "
      in
      let greetd_config_toml = m%"
        [terminal]
        vt = %{vt_str}

        [default_session]
        command = %{toml_quote tuigreet_cmd}
        user = %{toml_quote cfg.greeter_user}
      "%
      in
      let env_vars =
        {
          XKB_DEFAULT_LAYOUT = cfg.xkb_layout,
          MOZ_ENABLE_WAYLAND = "1",
          ELECTRON_OZONE_PLATFORM_HINT = "auto",
          XDG_CURRENT_DESKTOP = "niri",
        }
        & (if cfg.xkb_options != "" then { XKB_DEFAULT_OPTIONS = cfg.xkb_options } else {})
      in
      let fish_env_lines =
        env_vars
        |> std.record.to_array
        |> std.array.map (fun entry => "set -gx %{entry.field} %{shell_arg entry.value}")
        |> std.string.join "\n"
      in
      let greetd_pam_stack = [
        pam_linux 'account "required" "pam_unix.so" [],
        pam_linux 'auth "sufficient" "pam_unix.so" ["likeauth", "try_first_pass"],
        pam_linux 'auth "required" "pam_deny.so" [],
        pam_linux 'password "sufficient" "pam_unix.so" ["nullok"],
        pam_linux 'session "required" "pam_env.so" ["conffile=/etc/pam/environment", "readenv=0"],
        pam_linux 'session "required" "pam_unix.so" [],
        pam_linux 'session "required" "pam_loginuid.so" [],
        pam_systemd 'session "optional" "pam_systemd.so" [],
        pam_linux 'session "required" "pam_limits.so" ["conf=/etc/security/limits.conf"],
      ]
      in
      let base_groups = {
        "%{cfg.greeter_user}" = {},
        seat = { members = [cfg.session_user, cfg.greeter_user] },
        video = { gid = 26 },
        render = { gid = 303 },
        input = { gid = 174 },
      }
      in
      let base_users = {
        "%{cfg.greeter_user}" = {
          group = cfg.greeter_user,
          extra_groups = ["video", "render", "input", "seat"],
          description = "greetd Wayland greeter user",
          home = "/var/cache/tuigreet",
        },
      }
      in
      let base_units = {
        "greetd.service" = {
          sections = {
            Unit = {
              Description = "Greeter daemon (greetd + tuigreet + niri)",
              After = ["systemd-user-sessions.service", "plymouth-quit-wait.service", tty_unit] @ cfg.after_units,
              Conflicts = tty_unit,
            },
            Service = {
              Type = "idle",
              ExecStart = "%{p.greetd}/bin/greetd --config /etc/greetd/config.toml",
              Restart = "always",
              RestartSec = "1s",
              IgnoreSIGPIPE = "no",
              SendSIGHUP = "yes",
              TimeoutStopSec = "30s",
              KeyringMode = "shared",
              StandardInput = "tty",
              StandardOutput = "tty",
              StandardError = "journal",
              TTYPath = "/dev/tty%{vt_str}",
              TTYReset = "yes",
              TTYVHangup = "yes",
              TTYVTDisallocate = "yes",
              Environment = [
                "PATH=%{p.niri}/bin:%{p.tuigreet}/bin:%{p."xdg-desktop-portal"}/libexec:/run/current-system/sw/bin",
              ],
            },
          },
          wanted_by = ["graphical.target", "multi-user.target"],
        },
      }
      in
      let polkit_units =
        if cfg.manage_polkit_unit then
          {
            "polkit.service" = {
              sections = {
                Unit = {
                  Description = "Authorization Manager",
                  Documentation = "man:polkit(8)",
                },
                Service = {
                  Type = "notify",
                  BusName = "org.freedesktop.PolicyKit1",
                  CapabilityBoundingSet = ["CAP_SETUID", "CAP_SETGID"],
                  DeviceAllow = "/dev/null rw",
                  DevicePolicy = "strict",
                  ExecStart = "%{p.polkit}/lib/polkit-1/polkitd --no-debug --log-level=notice",
                  User = "polkituser",
                  LimitMEMLOCK = "0",
                  LockPersonality = "yes",
                  MemoryDenyWriteExecute = "yes",
                  NoNewPrivileges = "yes",
                  PrivateDevices = "yes",
                  PrivateNetwork = "yes",
                  PrivateTmp = "yes",
                  ProtectControlGroups = "yes",
                  ProtectHome = "yes",
                  ProtectKernelModules = "yes",
                  ProtectKernelLogs = "yes",
                  ProtectKernelTunables = "yes",
                  ProtectSystem = "strict",
                  ProtectClock = "yes",
                  ProtectHostname = "yes",
                  RemoveIPC = "yes",
                  RestrictAddressFamilies = ["AF_UNIX"],
                  RestrictNamespaces = "yes",
                  RestrictRealtime = "yes",
                  RestrictSUIDSGID = "yes",
                  SystemCallArchitectures = "native",
                  SystemCallFilter = "@system-service",
                  UMask = "0077",
                  MemoryMax = "32M",
                  MemorySwapMax = "32M",
                  OOMPolicy = "stop",
                  Restart = "on-failure",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let polkit_groups = if cfg.manage_polkit_unit then { polkituser = { gid = 990 } } else {} in
      let polkit_users =
        if cfg.manage_polkit_unit then
          {
            polkituser = {
              uid = 990,
              group = "polkituser",
              description = "Polkit daemon user",
            },
          }
        else
          {}
      in
      let font_files =
        if cfg.manage_fontconfig then
          {
            "fonts/fonts.conf".link = "%{p."fontconfig-data"}/etc/fonts/fonts.conf",
            "fonts/local.conf".text = m%"
              <?xml version="1.0"?>
              <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
              <fontconfig>
                <include>%{p."fontconfig-data"}/etc/fonts/conf.d</include>
                <dir>/run/current-system/sw/share/fonts</dir>
                <dir>/etc/profiles/per-user/%{cfg.session_user}/share/fonts</dir>
                <dir prefix="xdg">fonts</dir>
              </fontconfig>
            "%,
          }
        else
          {}
      in
      let profile_tmpfiles =
        if cfg.link_home_manager_profile then
          [
            "d /etc/profiles/per-user 0755 root root -",
            "L+ /etc/profiles/per-user/%{cfg.session_user} - - - - /home/%{cfg.session_user}/.local/state/home-manager/gcroots/current-home/home-path",
          ]
        else
          []
      in
      {
        output.host = {
          packages = [
            p.fontconfig,
            p."fontconfig-data",
            p.greetd,
            p.tuigreet,
            p.niri,
            p."xdg-desktop-portal",
            p."xdg-desktop-portal-gtk",
            p.polkit,
            p."xdg-utils",
            p."xwayland-satellite",
          ],
          dbus_packages = [
            p.polkit,
            p."xdg-desktop-portal",
          ],
          upstream_user_units = [
            "graphical-session-pre.target",
            "graphical-session.target",
            "xdg-desktop-autostart.target",
          ],
          package_user_units = [
            {
              package = p.niri,
              dir = "share/systemd/user",
              units = [
                "niri.service",
                "niri-shutdown.target",
              ],
            },
            {
              package = p."xdg-desktop-portal",
              dir = "share/systemd/user",
              units = [
                "xdg-desktop-portal.service",
                "xdg-desktop-portal-rewrite-launchers.service",
                "xdg-document-portal.service",
                "xdg-permission-store.service",
              ],
            },
            {
              package = p."xdg-desktop-portal-gtk",
              dir = "share/systemd/user",
              units = [
                "xdg-desktop-portal-gtk.service",
              ],
            },
          ],
          groups = base_groups & polkit_groups,
          users = base_users & polkit_users,
          tmpfiles =
            [
              "d /var/cache/tuigreet 0750 %{cfg.greeter_user} %{cfg.greeter_user} -",
              "d /run/greetd 0755 root root -",
            ]
            @ profile_tmpfiles,
          environment = env_vars,
          pam_services = {
            greetd = { stack = greetd_pam_stack },
          },
          files =
            {
              "greetd/config.toml".text = greetd_config_toml,
              "xdg/xdg-desktop-portal/portals.conf".text = m%"
                [preferred]
                default=%{cfg.portal_default}
              "%,
              "fish/conf.d/greetd-niri.fish".text =
                "# Wayland desktop session defaults for Niri.\n"
                ++ fish_env_lines
                ++ "\n",
            }
            & font_files,
          units = base_units & polkit_units,
          unit_aliases = {
            "display-manager.service" = "greetd.service",
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        fontconfig = "/nix/store/00000000000000000000000000000000-fontconfig",
        "fontconfig-data" = "/nix/store/00000000000000000000000000000000-fontconfig-data",
        greetd = "/nix/store/00000000000000000000000000000000-greetd",
        niri = "/nix/store/00000000000000000000000000000000-niri",
        polkit = "/nix/store/00000000000000000000000000000000-polkit",
        tuigreet = "/nix/store/00000000000000000000000000000000-tuigreet",
        "xdg-desktop-portal" = "/nix/store/00000000000000000000000000000000-xdg-desktop-portal",
        "xdg-desktop-portal-gtk" = "/nix/store/00000000000000000000000000000000-xdg-desktop-portal-gtk",
        "xdg-utils" = "/nix/store/00000000000000000000000000000000-xdg-utils",
        "xwayland-satellite" = "/nix/store/00000000000000000000000000000000-xwayland-satellite",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "greetd-niri",
              role_name = 'host,
              instance_name = "greetd-niri",
              machine_name = "aspen3",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let standalone =
        run {
          vt | force = 2,
          show_time | force = false,
          remember_session | force = false,
          extra_tuigreet_args | force = ["--asterisks"],
          manage_polkit_unit | force = true,
          after_units | force = ["user-password-brittonr.service"],
        }
      in
      let plain_cfg = {
        greeter_user = "greeter",
        session_user = "brittonr",
        vt = 1,
        show_time = true,
        remember_session = true,
        extra_tuigreet_args = [],
        xkb_layout = "us",
        xkb_options = "caps:escape",
        portal_default = "*",
        manage_polkit_unit = false,
        manage_fontconfig = true,
        link_home_manager_profile = true,
        after_units = [],
      }
      in
      let greetd_cfg = sample.files."greetd/config.toml".text in
      let greetd_svc = sample.units."greetd.service" in
      let fish_conf = sample.files."fish/conf.d/greetd-niri.fish".text in
      let has_nix_pkg = fun pkg_name =>
        pkg_name == "nix"
        || pkg_name == "nix-store"
        || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
      in
      [
        # Positive: JSON-serializable defaults and zero Nix packages
        std.is_string (std.serialize 'Json plain_cfg),
        !(std.array.any has_nix_pkg interface.packages),
        std.array.elem mock_packages.niri sample.packages,
        std.array.elem mock_packages."xwayland-satellite" sample.packages,
        std.array.elem mock_packages.fontconfig sample.packages,
        std.array.elem mock_packages."xdg-desktop-portal" sample.packages,
        std.array.elem mock_packages.polkit sample.packages,
        std.array.elem mock_packages.polkit sample.dbus_packages,

        # Positive: graphical user targets and niri/portal package user units
        std.array.elem "graphical-session.target" sample.upstream_user_units,
        std.array.elem "graphical-session-pre.target" sample.upstream_user_units,
        std.array.elem "xdg-desktop-autostart.target" sample.upstream_user_units,
        std.array.any (fun p => p.package == mock_packages.niri && std.array.elem "niri.service" p.units) sample.package_user_units,
        std.array.any (fun p => p.package == mock_packages."xdg-desktop-portal" && std.array.elem "xdg-desktop-portal.service" p.units) sample.package_user_units,

        # Positive: greetd.service and /etc/greetd/config.toml
        greetd_svc.wanted_by == ["graphical.target", "multi-user.target"],
        greetd_svc.sections.Unit.Conflicts == "getty@tty1.service",
        greetd_svc.sections.Service.TTYPath == "/dev/tty1",
        greetd_svc.sections.Service.ExecStart == "%{mock_packages.greetd}/bin/greetd --config /etc/greetd/config.toml",
        sample.unit_aliases."display-manager.service" == "greetd.service",
        std.string.contains "vt = 1" greetd_cfg,
        std.string.contains "--time --remember --cmd %{mock_packages.niri}/bin/niri-session" greetd_cfg,
        std.string.contains "user = \"greeter\"" greetd_cfg,

        # Positive: seat/video/render/input groups, PAM greetd stack, portals, fonts, and tmpfiles
        sample.groups.video.gid == 26,
        sample.groups.render.gid == 303,
        sample.groups.input.gid == 174,
        sample.groups.seat.members == ["brittonr", "greeter"],
        sample.users.greeter.extra_groups == ["video", "render", "input", "seat"],
        std.array.any (fun r => r.module.name == "pam_systemd.so") sample.pam_services.greetd.stack,
        std.string.contains "default=*" sample.files."xdg/xdg-desktop-portal/portals.conf".text,
        sample.files."fonts/fonts.conf".link == "%{mock_packages."fontconfig-data"}/etc/fonts/fonts.conf",
        std.string.contains "<fontconfig>" sample.files."fonts/local.conf".text,
        std.array.elem "d /var/cache/tuigreet 0750 greeter greeter -" sample.tmpfiles,
        std.array.elem "L+ /etc/profiles/per-user/brittonr - - - - /home/brittonr/.local/state/home-manager/gcroots/current-home/home-path" sample.tmpfiles,
        std.string.contains "set -gx XKB_DEFAULT_OPTIONS caps:escape" fish_conf,
        !(std.string.contains "/bin/sh" fish_conf),
        !(std.string.contains "/bin/bash" fish_conf),

        # Positive: polkit opt-in avoids collision with host-extra by default, after_units appends cleanly
        !(std.record.has_field "polkit.service" sample.units),
        std.record.has_field "polkit.service" standalone.units,
        standalone.units."greetd.service".sections.Service.TTYPath == "/dev/tty2",
        std.array.elem "user-password-brittonr.service" standalone.units."greetd.service".sections.Unit.After,
        !(std.array.elem "user-password-brittonr.service" greetd_svc.sections.Unit.After),
        std.string.contains "--asterisks --cmd %{mock_packages.niri}/bin/niri-session" standalone.files."greetd/config.toml".text,

        # Negative: fail-closed contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { greeter_user | force = "root" }))
          "unprivileged account",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { greeter_user | force = "brittonr" }))
          "distinct from session_user",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vt | force = 0 }))
          "vt must be an integer in 1..=12",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vt | force = 13 }))
          "vt must be an integer in 1..=12",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { extra_tuigreet_args | force = ["--cmd; rm -rf /"] }))
          "extra_tuigreet_args",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { xkb_layout | force = "US;bad" }))
          "xkb_layout",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { portal_default | force = "../evil" }))
          "portal_default",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { after_units | force = ["../evil.service"] }))
          "after_units",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
