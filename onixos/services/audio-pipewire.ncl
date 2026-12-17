# Native Zero-Nix OnixOS `systemd-host` PipeWire + WirePlumber + RTKit Audio module.
#
# Matches `inventory/tags/audio.nix` and `machines/aspen3/configuration.nix`:
#   - `rtkit-daemon.service` (RealtimeKit D-Bus daemon + `rtkit` user/group)
#   - User PipeWire + PipeWire-Pulse sockets/services and WirePlumber session manager
#   - `/etc/pipewire/pipewire.conf.d/10-clock.conf` and `pipewire-pulse.conf.d/`
#   - `/etc/wireplumber/wireplumber.conf.d/10-bluez-audio-quality.conf`
#     (`ldac`, `lc3`, `aac`, `sbc_xq`, `sbc`, native HFP/HSP, full A2DP/BAP/HFP/HSP roles)
#   - `/etc/wireplumber/wireplumber.conf.d/11-bluez-ldac-quality.conf` (LDAC HQ)
#   - Optional `audio-off.service` (mutes audio before suspend via `sleep.target`)
#   - Realtime scheduling limits in `/etc/security/limits.d/20-pipewire-rt.conf`
#     (avoids conflicting with `host-common.ncl`'s `/etc/security/limits.conf`)
#
# Zero Nix packages and zero POSIX shell scripts.
fun onix =>
  let valid_codecs = ["ldac", "lc3", "aac", "sbc_xq", "sbc", "aptx", "aptx_hd", "opus_05"] in
  let valid_roles = [
    "a2dp_sink",
    "a2dp_source",
    "bap_sink",
    "bap_source",
    "hsp_hs",
    "hsp_ag",
    "hfp_hf",
    "hfp_ag",
  ]
  in
  let valid_ldac_qualities = ["hq", "sq", "mq", "auto"] in
  let valid_hfphsp_backends = ["native", "ofono", "none"] in
  let valid_clock_rates = [44100, 48000, 88200, 96000, 192000] in

  let is_unix_name = fun v =>
    std.is_string v && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  in
  let is_valid_codec = fun v => std.is_string v && std.array.elem v valid_codecs in
  let is_valid_role = fun v => std.is_string v && std.array.elem v valid_roles in
  let is_valid_ldac_quality = fun v => std.is_string v && std.array.elem v valid_ldac_qualities in
  let is_valid_hfphsp_backend = fun v => std.is_string v && std.array.elem v valid_hfphsp_backends in
  let is_valid_clock_rate = fun v => std.is_number v && std.array.elem v valid_clock_rates in
  let is_valid_quantum = fun v =>
    std.is_number v && v % 1 == 0 && v >= 32 && v <= 8192
  in
  let is_valid_uid = fun v =>
    std.is_number v && v % 1 == 0 && v >= 1 && v <= 65534
  in

  let Codec = std.contract.from_predicate is_valid_codec in
  let BluetoothRole = std.contract.from_predicate is_valid_role in
  let LdacQuality = std.contract.from_predicate is_valid_ldac_quality in
  let HfphspBackend = std.contract.from_predicate is_valid_hfphsp_backend in
  let ClockRate = std.contract.from_predicate is_valid_clock_rate in
  let ClockQuantum = std.contract.from_predicate is_valid_quantum in
  let UserUid = std.contract.from_predicate is_valid_uid in

  let _validate_settings_impl = fun cfg =>
    if !(std.is_array cfg.bluetooth_codecs) || std.array.length cfg.bluetooth_codecs == 0 || !(std.array.all is_valid_codec cfg.bluetooth_codecs) then
      'Error { message = "audio-pipewire: bluetooth_codecs must be a non-empty list of valid BlueZ5 codecs" }
    else if !(std.is_array cfg.bluetooth_roles) || std.array.length cfg.bluetooth_roles == 0 || !(std.array.all is_valid_role cfg.bluetooth_roles) then
      'Error { message = "audio-pipewire: bluetooth_roles must be a non-empty list of valid BlueZ5 roles" }
    else if !(is_valid_ldac_quality cfg.ldac_quality) then
      'Error { message = "audio-pipewire: ldac_quality must be one of hq, sq, mq, auto" }
    else if !(is_valid_hfphsp_backend cfg.hfphsp_backend) then
      'Error { message = "audio-pipewire: hfphsp_backend must be one of native, ofono, none" }
    else if !(is_valid_clock_rate cfg.default_clock_rate) then
      'Error { message = "audio-pipewire: default_clock_rate must be one of 44100, 48000, 88200, 96000, 192000" }
    else if !(is_valid_quantum cfg.default_clock_quantum) then
      'Error { message = "audio-pipewire: default_clock_quantum must be an integer in 32..=8192" }
    else if !(is_unix_name cfg.mute_user) then
      'Error { message = "audio-pipewire: mute_user must be a valid Unix account name" }
    else if !(is_valid_uid cfg.mute_user_uid) then
      'Error { message = "audio-pipewire: mute_user_uid must be an integer in 1..=65534" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/audio-pipewire",
        description = "Native zero-Nix OnixOS PipeWire, WirePlumber, and RTKit audio stack with high-quality Bluetooth codec/LDAC-HQ configuration and sleep mute hook.",
        categories = ["audio", "desktop", "onixos"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS rtkit-daemon.service, user PipeWire/WirePlumber units, /etc/pipewire and /etc/wireplumber configs, and realtime PAM limits.",
          },
        ],
      },
      packages = [
        "alsa-utils",
        "pamixer",
        "pipewire",
        "rtkit",
        "wireplumber",
      ],
      roles.host =
        {
          bluetooth_codecs
            | doc "Ordered BlueZ5 audio codecs enabled in WirePlumber."
            | Array Codec
            | default
            = ["ldac", "lc3", "aac", "sbc_xq", "sbc"],
          bluetooth_roles
            | doc "Enabled BlueZ5 profile roles in WirePlumber (A2DP, BAP/LE-Audio, HSP, HFP)."
            | Array BluetoothRole
            | default
            = [
              "a2dp_sink",
              "a2dp_source",
              "bap_sink",
              "bap_source",
              "hsp_hs",
              "hsp_ag",
              "hfp_hf",
              "hfp_ag",
            ],
          enable_sbc_xq
            | doc "Enable high-bitrate SBC-XQ encoding in WirePlumber."
            | Bool
            | default
            = true,
          hfphsp_backend
            | doc "WirePlumber HFP/HSP backend (native | ofono | none)."
            | HfphspBackend
            | default
            = "native",
          ldac_quality
            | doc "LDAC encoding quality preset applied to bluez_card.* devices (hq | sq | mq | auto)."
            | LdacQuality
            | default
            = "hq",
          default_clock_rate
            | doc "Default PipeWire graph sample rate in Hz."
            | ClockRate
            | default
            = 48000,
          default_clock_quantum
            | doc "Default PipeWire graph quantum in samples (32..=8192)."
            | ClockQuantum
            | default
            = 1024,
          mute_on_suspend
            | doc "Install audio-off.service on sleep.target to mute output before suspend."
            | Bool
            | default
            = true,
          mute_user
            | doc "Account whose PipeWire session is muted before suspend."
            | onix.UnixName
            | default
            = "brittonr",
          mute_user_uid
            | doc "Numeric UID of mute_user (used for XDG_RUNTIME_DIR=/run/user/<uid>)."
            | UserUid
            | default
            = 1555,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let bluez_quality_json =
        std.serialize
          'Json
          {
            "monitor.bluez.properties" = {
              "bluez5.roles" = cfg.bluetooth_roles,
              "bluez5.codecs" = cfg.bluetooth_codecs,
              "bluez5.enable-sbc-xq" = cfg.enable_sbc_xq,
              "bluez5.hfphsp-backend" = cfg.hfphsp_backend,
            },
          }
      in
      let bluez_ldac_json =
        std.serialize
          'Json
          {
            "monitor.bluez.rules" = [
              {
                matches = [
                  {
                    "device.name" = "~bluez_card.*",
                  },
                ],
                actions = {
                  "update-props" = {
                    "bluez5.a2dp.ldac.quality" = cfg.ldac_quality,
                  },
                },
              },
            ],
          }
      in
      let pipewire_clock_json =
        std.serialize
          'Json
          {
            "context.properties" = {
              "default.clock.rate" = cfg.default_clock_rate,
              "default.clock.quantum" = cfg.default_clock_quantum,
            },
          }
      in
      let pipewire_pulse_json =
        std.serialize
          'Json
          {
            "pulse.properties" = {
              "pulse.min.req" = "128/48000",
              "pulse.default.req" = "960/48000",
              "pulse.min.quantum" = "128/48000",
            },
          }
      in
      let system_units =
        {
          "rtkit-daemon.service" = {
            sections = {
              Unit = {
                Description = "RealtimeKit Scheduling Policy Service",
              },
              Service = {
                Type = "dbus",
                BusName = "org.freedesktop.RealtimeKit1",
                ExecStart = "%{p.rtkit}/libexec/rtkit-daemon",
                NotifyAccess = "main",
                CapabilityBoundingSet = [
                  "CAP_SYS_NICE",
                  "CAP_DAC_READ_SEARCH",
                  "CAP_SYS_PTRACE",
                  "CAP_SYS_CHROOT",
                  "CAP_SETGID",
                  "CAP_SETUID",
                ],
                PrivateTmp = "yes",
                PrivateNetwork = "yes",
                ProtectSystem = "full",
                ProtectHome = "yes",
                Restart = "on-failure",
              },
            },
            wanted_by = ["multi-user.target"],
          },
        }
        & (
          if cfg.mute_on_suspend then
            {
              "audio-off.service" = {
                sections = {
                  Unit = {
                    Description = "Mute audio before suspend",
                  },
                  Service = {
                    Type = "oneshot",
                    User = cfg.mute_user,
                    Environment = "XDG_RUNTIME_DIR=/run/user/%{std.to_string cfg.mute_user_uid}",
                    RemainAfterExit = "yes",
                    ExecStart = "%{p.pamixer}/bin/pamixer --mute",
                  },
                },
                wanted_by = ["sleep.target"],
              },
            }
          else
            {}
        )
      in
      {
        output.host = {
          packages = [
            p.pipewire,
            p.wireplumber,
            p.rtkit,
            p.pamixer,
            p."alsa-utils",
          ],
          dbus_packages = [p.rtkit],
          groups = {
            rtkit = {},
            audio = { gid = 17 },
          },
          users = {
            rtkit = {
              group = "rtkit",
              description = "RealtimeKit daemon user",
              home = "/proc",
            },
          },
          files = {
            # rtkit installs its D-Bus policy under etc/dbus-1/system.d rather than share/dbus-1/system.d,
            # so dbus_packages alone omits it; emit the upstream RealtimeKit1 policy explicitly.
            "dbus-1/system.d/org.freedesktop.RealtimeKit1.conf".text = m%"
              <?xml version="1.0" encoding="UTF-8"?>
              <!DOCTYPE busconfig PUBLIC
                "-//freedesktop//DTD D-BUS Bus Configuration 1.0//EN"
                "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
              <busconfig>
                <policy user="rtkit">
                  <allow own="org.freedesktop.RealtimeKit1"/>
                </policy>

                <policy user="root">
                  <allow own="org.freedesktop.RealtimeKit1"/>
                </policy>

                <policy context="default">
                  <allow send_destination="org.freedesktop.RealtimeKit1"/>
                  <allow receive_sender="org.freedesktop.RealtimeKit1"/>

                  <deny send_destination="org.freedesktop.RealtimeKit1"
                        send_interface="org.freedesktop.RealtimeKit1" send_member="Exit"/>
                  <deny send_destination="org.freedesktop.RealtimeKit1"
                        send_interface="org.freedesktop.RealtimeKit1" send_member="ResetKnown"/>
                  <deny send_destination="org.freedesktop.RealtimeKit1"
                        send_interface="org.freedesktop.RealtimeKit1" send_member="ResetAll"/>
                  <deny send_destination="org.freedesktop.RealtimeKit1"
                        send_interface="org.freedesktop.RealtimeKit1" send_member="Suspend"/>
                  <deny send_destination="org.freedesktop.RealtimeKit1"
                        send_interface="org.freedesktop.RealtimeKit1" send_member="Resume"/>
                </policy>

                <policy user="root">
                  <allow send_destination="org.freedesktop.RealtimeKit1"/>
                  <allow receive_sender="org.freedesktop.RealtimeKit1"/>
                </policy>
              </busconfig>
            "%,
            "pipewire/pipewire.conf.d/10-clock.conf".text = pipewire_clock_json ++ "\n",
            "pipewire/pipewire-pulse.conf.d/10-pulse-compat.conf".text = pipewire_pulse_json ++ "\n",
            "wireplumber/wireplumber.conf.d/10-bluez-audio-quality.conf".text = bluez_quality_json ++ "\n",
            "wireplumber/wireplumber.conf.d/11-bluez-ldac-quality.conf".text = bluez_ldac_json ++ "\n",
            "alsa/conf.d/49-pipewire-modules.conf".text = m%"
              pcm_type.pipewire {
                libs.native = %{p.pipewire}/lib/alsa-lib/libasound_module_pcm_pipewire.so ;
              }
              ctl_type.pipewire {
                libs.native = %{p.pipewire}/lib/alsa-lib/libasound_module_ctl_pipewire.so ;
              }
            "%,
            "alsa/conf.d/50-pipewire.conf".link = "%{p.pipewire}/share/alsa/alsa.conf.d/50-pipewire.conf",
            "alsa/conf.d/99-pipewire-default.conf".link = "%{p.pipewire}/share/alsa/alsa.conf.d/99-pipewire-default.conf",
            "security/limits.d/20-pipewire-rt.conf".text = m%"
              # Realtime scheduling priority for PipeWire audio sessions.
              @audio - rtprio 95
              @audio - memlock unlimited
            "%,
          },
          units = system_units,
          user_units = {
            "pipewire.socket" = {
              sections = {
                Unit = {
                  Description = "PipeWire Multimedia System Sockets",
                },
                Socket = {
                  Priority = "6",
                  Backlog = "5",
                  ListenStream = "%t/pipewire-0",
                  SocketMode = "0660",
                },
              },
              wanted_by = ["sockets.target"],
            },
            "pipewire.service" = {
              sections = {
                Unit = {
                  Description = "PipeWire Multimedia Service",
                  Requires = "pipewire.socket",
                  After = "pipewire.socket",
                },
                Service = {
                  Type = "simple",
                  ExecStart = "%{p.pipewire}/bin/pipewire",
                  Restart = "on-failure",
                  Slice = "session.slice",
                },
              },
              wanted_by = ["default.target"],
            },
            "pipewire-pulse.socket" = {
              sections = {
                Unit = {
                  Description = "PipeWire PulseAudio Socket",
                },
                Socket = {
                  Priority = "6",
                  Backlog = "5",
                  ListenStream = "%t/pulse/native",
                  SocketMode = "0660",
                },
              },
              wanted_by = ["sockets.target"],
            },
            "pipewire-pulse.service" = {
              sections = {
                Unit = {
                  Description = "PipeWire PulseAudio Compatibility Daemon",
                  Requires = "pipewire-pulse.socket",
                  After = ["pipewire.service", "pipewire-pulse.socket"],
                },
                Service = {
                  Type = "simple",
                  ExecStart = "%{p.pipewire}/bin/pipewire-pulse",
                  Restart = "on-failure",
                  Slice = "session.slice",
                },
              },
              wanted_by = ["default.target"],
            },
            "wireplumber.service" = {
              sections = {
                Unit = {
                  Description = "Multimedia Service Session Manager (WirePlumber)",
                  BindsTo = "pipewire.service",
                  After = "pipewire.service",
                },
                Service = {
                  Type = "simple",
                  ExecStart = "%{p.wireplumber}/bin/wireplumber",
                  Restart = "on-failure",
                  Slice = "session.slice",
                },
              },
              wanted_by = ["pipewire.service"],
            },
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        "alsa-utils" = "/nix/store/00000000000000000000000000000000-alsa-utils",
        pamixer = "/nix/store/00000000000000000000000000000000-pamixer",
        pipewire = "/nix/store/00000000000000000000000000000000-pipewire",
        rtkit = "/nix/store/00000000000000000000000000000000-rtkit",
        wireplumber = "/nix/store/00000000000000000000000000000000-wireplumber",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "audio-pipewire",
              role_name = 'host,
              instance_name = "audio-pipewire",
              machine_name = "aspen3",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let no_mute =
        run {
          mute_on_suspend | force = false,
          default_clock_rate | force = 96000,
          ldac_quality | force = "sq",
        }
      in
      let plain_cfg = {
        bluetooth_codecs = ["ldac", "lc3", "aac", "sbc_xq", "sbc"],
        bluetooth_roles = [
          "a2dp_sink",
          "a2dp_source",
          "bap_sink",
          "bap_source",
          "hsp_hs",
          "hsp_ag",
          "hfp_hf",
          "hfp_ag",
        ],
        enable_sbc_xq = true,
        hfphsp_backend = "native",
        ldac_quality = "hq",
        default_clock_rate = 48000,
        default_clock_quantum = 1024,
        mute_on_suspend = true,
        mute_user = "brittonr",
        mute_user_uid = 1555,
      }
      in
      let bluez_conf = sample.files."wireplumber/wireplumber.conf.d/10-bluez-audio-quality.conf".text in
      let ldac_conf = sample.files."wireplumber/wireplumber.conf.d/11-bluez-ldac-quality.conf".text in
      let bluez_parsed = std.deserialize 'Json bluez_conf in
      let ldac_parsed = std.deserialize 'Json ldac_conf in
      let has_nix_pkg = fun pkg_name =>
        pkg_name == "nix"
        || pkg_name == "nix-store"
        || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
      in
      [
        # Positive: JSON-serializable defaults and zero Nix packages
        std.is_string (std.serialize 'Json plain_cfg),
        !(std.array.any has_nix_pkg interface.packages),
        std.array.elem mock_packages.pipewire sample.packages,
        std.array.elem mock_packages.wireplumber sample.packages,
        std.array.elem mock_packages.rtkit sample.packages,
        sample.dbus_packages == [mock_packages.rtkit],

        # Positive: rtkit-daemon.service, D-Bus policy, and audio-off.service
        sample.units."rtkit-daemon.service".sections.Service.BusName == "org.freedesktop.RealtimeKit1",
        sample.units."rtkit-daemon.service".sections.Service.ExecStart == "%{mock_packages.rtkit}/libexec/rtkit-daemon",
        sample.units."rtkit-daemon.service".wanted_by == ["multi-user.target"],
        std.string.contains "<allow own=\"org.freedesktop.RealtimeKit1\"/>" sample.files."dbus-1/system.d/org.freedesktop.RealtimeKit1.conf".text,
        std.string.contains "<policy user=\"rtkit\">" sample.files."dbus-1/system.d/org.freedesktop.RealtimeKit1.conf".text,
        std.string.contains "<allow send_destination=\"org.freedesktop.RealtimeKit1\"/>" sample.files."dbus-1/system.d/org.freedesktop.RealtimeKit1.conf".text,
        std.string.contains "%{mock_packages.pipewire}/lib/alsa-lib/libasound_module_pcm_pipewire.so" sample.files."alsa/conf.d/49-pipewire-modules.conf".text,
        sample.files."alsa/conf.d/50-pipewire.conf".link == "%{mock_packages.pipewire}/share/alsa/alsa.conf.d/50-pipewire.conf",
        sample.files."alsa/conf.d/99-pipewire-default.conf".link == "%{mock_packages.pipewire}/share/alsa/alsa.conf.d/99-pipewire-default.conf",
        sample.units."audio-off.service".wanted_by == ["sleep.target"],
        sample.units."audio-off.service".sections.Service.Environment == "XDG_RUNTIME_DIR=/run/user/1555",
        !(std.record.has_field "audio-off.service" no_mute.units),

        # Positive: user PipeWire / WirePlumber units
        sample.user_units."pipewire.service".sections.Service.ExecStart == "%{mock_packages.pipewire}/bin/pipewire",
        sample.user_units."pipewire-pulse.service".sections.Service.ExecStart == "%{mock_packages.pipewire}/bin/pipewire-pulse",
        sample.user_units."wireplumber.service".sections.Service.ExecStart == "%{mock_packages.wireplumber}/bin/wireplumber",
        sample.user_units."wireplumber.service".wanted_by == ["pipewire.service"],

        # Positive: valid JSON WirePlumber BlueZ5 codec & LDAC HQ configs + PipeWire clock
        bluez_parsed."monitor.bluez.properties"."bluez5.codecs" == ["ldac", "lc3", "aac", "sbc_xq", "sbc"],
        bluez_parsed."monitor.bluez.properties"."bluez5.enable-sbc-xq" == true,
        bluez_parsed."monitor.bluez.properties"."bluez5.hfphsp-backend" == "native",
        (std.array.first ldac_parsed."monitor.bluez.rules").actions."update-props"."bluez5.a2dp.ldac.quality" == "hq",
        (std.deserialize 'Json no_mute.files."pipewire/pipewire.conf.d/10-clock.conf".text)."context.properties"."default.clock.rate" == 96000,
        std.string.contains "@audio - rtprio 95" sample.files."security/limits.d/20-pipewire-rt.conf".text,

        # Negative: fail-closed contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bluetooth_codecs | force = [] }))
          "bluetooth_codecs",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bluetooth_codecs | force = ["invalid_codec"] }))
          "bluetooth_codecs",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { bluetooth_roles | force = ["bad_role"] }))
          "bluetooth_roles",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { ldac_quality | force = "ultra" }))
          "ldac_quality",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { hfphsp_backend | force = "pulse" }))
          "hfphsp_backend",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { default_clock_rate | force = 12345 }))
          "default_clock_rate",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { default_clock_quantum | force = 16 }))
          "default_clock_quantum",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { mute_user_uid | force = 0 }))
          "mute_user_uid",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
