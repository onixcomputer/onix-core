# Declarative OnixOS service module for Single-Fabric Distributed DICE Remote
# Execution Workers (`mantle-dice-worker`).
#
# Publishes each host's exact architecture (`x86_64-linux` / `aarch64-linux`),
# hardware accelerators (`aurora`, `ane_t6021`, `rocm`, `none`), Ed25519 Iroh
# endpoint ID, Aspen CAS URL, and fail-closed `vein`/`octet`/`mneme` shift-left
# preflight enforcement policy into `/run/mantle-dice/worker-offer.v1.json`.
#
# Zero-SSH (`iroh_only = true`) and shift-left preflight enforcement are checked
# at Nickel compile time. Pure Nickel + pure Nushell (zero Python, zero POSIX/sh).
let fleet = import "../lib/fleet-contracts.ncl" in

fun onix =>
  let is_valid_arch = fun v =>
    std.is_string v && (v == "x86_64-linux" || v == "aarch64-linux")
  in
  let is_valid_accelerator = fun v =>
    std.is_string v
    && (v == "aurora" || v == "ane_t6021" || v == "rocm" || v == "none")
  in
  let is_dice_alpn = fun v =>
    std.is_string v && std.string.is_match "^/onix/dice-[a-z0-9-]+/[1-9][0-9]*$" v
  in
  let is_aspen_cas_url = fun v =>
    std.is_string v
    && std.string.length v > 8
    && std.string.length v <= 256
    && !(std.string.is_match "^ssh://" v)
    && !(std.string.contains " " v)
    && !(std.string.contains "\n" v)
    && !(std.string.contains "\t" v)
    && (
      std.string.is_match "^http://[A-Za-z0-9._:\\[\\]-]+(/[A-Za-z0-9._/-]*)?$" v
      || std.string.is_match "^https://[A-Za-z0-9._:\\[\\]-]+(/[A-Za-z0-9._/-]*)?$" v
      || std.string.is_match "^iroh://[A-Za-z0-9._-]+(/[A-Za-z0-9._/-]*)?$" v
    )
  in
  let is_runtime_offer_path = fun v =>
    std.is_string v
    && std.string.is_match "^/run/mantle-dice/[A-Za-z0-9._-]+\\.json$" v
    && !(std.string.contains ".." v)
  in
  let is_valid_concurrency = fun v =>
    std.is_number v && std.number.is_integer v && v >= 1 && v <= 256
  in
  let is_iroh_only_true = fun v => std.is_bool v && v == true in
  let _validate_settings_impl = fun cfg =>
    let bad_accels =
      cfg.accelerators
      |> std.array.filter (fun a => !(is_valid_accelerator a))
    in
    let has_none = std.array.elem "none" cfg.accelerators in
    let has_apple_accel =
      std.array.elem "aurora" cfg.accelerators
      || std.array.elem "ane_t6021" cfg.accelerators
    in
    let has_rocm = std.array.elem "rocm" cfg.accelerators in
    if !(is_iroh_only_true cfg.iroh_only) then
      'Error {
        message = "mantle-dice-worker: zero-SSH policy requires iroh_only = true at compile time",
      }
    else if !(is_valid_arch cfg.arch) then
      'Error {
        message = "mantle-dice-worker: arch '%{cfg.arch}' must be 'x86_64-linux' or 'aarch64-linux'",
      }
    else if std.array.length cfg.accelerators == 0 then
      'Error {
        message = "mantle-dice-worker: accelerators must be non-empty (use [\"none\"] for CPU-only workers)",
      }
    else if std.array.length bad_accels > 0 then
      'Error {
        message = "mantle-dice-worker: invalid accelerator '%{std.array.first bad_accels}' (allowed: aurora, ane_t6021, rocm, none)",
      }
    else if fleet.has_duplicates cfg.accelerators then
      'Error {
        message = "mantle-dice-worker: accelerators must not contain duplicates",
      }
    else if has_none && std.array.length cfg.accelerators > 1 then
      'Error {
        message = "mantle-dice-worker: accelerator 'none' cannot be combined with hardware accelerators",
      }
    else if has_apple_accel && cfg.arch != "aarch64-linux" then
      'Error {
        message = "mantle-dice-worker: Apple Silicon accelerators (aurora/ane_t6021) require arch 'aarch64-linux' (got '%{cfg.arch}')",
      }
    else if has_rocm && cfg.arch != "x86_64-linux" then
      'Error {
        message = "mantle-dice-worker: accelerator 'rocm' requires arch 'x86_64-linux' (got '%{cfg.arch}')",
      }
    else if !(fleet.is_lower_hex64 cfg.iroh_endpoint_id) then
      'Error {
        message = "mantle-dice-worker: iroh_endpoint_id '%{cfg.iroh_endpoint_id}' must be exact 64 lowercase hex chars",
      }
    else if !(is_dice_alpn cfg.alpn) then
      'Error {
        message = "mantle-dice-worker: alpn '%{cfg.alpn}' must match ^/onix/dice-[a-z0-9-]+/[1-9][0-9]*$",
      }
    else if !(is_aspen_cas_url cfg.aspen_cas_url) then
      'Error {
        message = "mantle-dice-worker: aspen_cas_url '%{cfg.aspen_cas_url}' must be a valid http://, https://, or iroh:// URL (ssh:// forbidden)",
      }
    else if !(is_runtime_offer_path cfg.offer_path) then
      'Error {
        message = "mantle-dice-worker: offer_path '%{cfg.offer_path}' must live directly under /run/mantle-dice/ and end in .json",
      }
    else if !(fleet.is_loopback_addr_port cfg.health_listen_addr) then
      'Error {
        message = "mantle-dice-worker: health_listen_addr '%{cfg.health_listen_addr}' must bind loopback only (127.0.0.1:<port> or [::1]:<port>)",
      }
    else if !(is_valid_concurrency cfg.max_concurrent_actions) then
      'Error {
        message = "mantle-dice-worker: max_concurrent_actions must be an integer in 1..=256",
      }
    else if !(cfg.preflight.require_vein && cfg.preflight.require_octet && cfg.preflight.require_mneme) then
      'Error {
        message = "mantle-dice-worker: fail-closed shift-left policy requires preflight.require_vein, require_octet, and require_mneme all true",
      }
    else
      'Ok
  in
  let DiceArch = std.contract.from_predicate is_valid_arch in
  let DiceAccelerator = std.contract.from_predicate is_valid_accelerator in
  let DiceAlpnId = std.contract.from_predicate is_dice_alpn in
  let AspenCasUrl = std.contract.from_predicate is_aspen_cas_url in
  let RuntimeOfferPath = std.contract.from_predicate is_runtime_offer_path in
  let ConcurrencyBound = std.contract.from_predicate is_valid_concurrency in
  let IrohOnlyEnforced = std.contract.from_predicate is_iroh_only_true in
  let PreflightPolicy = {
    require_vein | Bool | default = true,
    require_octet | Bool | default = true,
    require_mneme | Bool | default = true,
  }
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  let host_impl = fun args =>
    let cfg = args.settings | SettingsConsistent in
    let p = args.package_paths in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let config_rel = "mantle-dice/worker-config.json" in
    let config_abs = "/etc/%{config_rel}" in
    let script_rel = "mantle-dice/advertise-worker.nu" in
    let script_abs = "/etc/%{script_rel}" in
    let worker_config_doc = {
      schema = "mantle.dice.worker_config.v1",
      host = args.machine_name,
      arch = cfg.arch,
      accelerators = cfg.accelerators,
      iroh_endpoint_id = cfg.iroh_endpoint_id,
      iroh_only = cfg.iroh_only,
      alpn = cfg.alpn,
      aspen_cas_url = cfg.aspen_cas_url,
      offer_path = cfg.offer_path,
      health_listen_addr = cfg.health_listen_addr,
      max_concurrent_actions = cfg.max_concurrent_actions,
      preflight_policy = {
        require_vein = cfg.preflight.require_vein,
        require_octet = cfg.preflight.require_octet,
        require_mneme = cfg.preflight.require_mneme,
        fail_closed = true,
      },
    }
    in
    let worker_config_json = std.serialize 'Json worker_config_doc in
    let advertise_script = m%%"
#!%%{nu_bin}
# Pure-Nushell Single-Fabric DICE worker health probe & capability advertiser.
# Managed declaratively by OnixOS service `mantle-dice-worker` (zero Python/POSIX sh).

const CONFIG_PATH = "%%{config_abs}"
const OFFER_PATH = "%%{cfg.offer_path}"

def expected-uname-machine [arch: string]: nothing -> string {
  if $arch == "x86_64-linux" {
    "x86_64"
  } else if $arch == "aarch64-linux" {
    "aarch64"
  } else {
    ""
  }
}

def probe-tool [name: string]: nothing -> record {
  let on_path = (which $name | get -o 0.path | default "")
  let sw_path = $"/run/current-system/sw/bin/($name)"
  let mantle_hits = (try { glob $"/mantle/store/*-($name)-*/bin/($name)" | sort } catch { [] })
  let hit = if ($mantle_hits | is-not-empty) {
    $mantle_hits | last
  } else if ($on_path | is-not-empty) and ($on_path | path exists) {
    $on_path
  } else if ($sw_path | path exists) {
    $sw_path
  } else {
    ""
  }
  {
    tool: $name
    available: (($hit | is-not-empty) and ($hit | path exists))
    path: $hit
  }
}

def load-and-validate-config []: nothing -> record {
  if not ($CONFIG_PATH | path exists) {
    error make { msg: $"mantle-dice-worker: missing config at ($CONFIG_PATH)" }
  }
  let cfg = (open $CONFIG_PATH)
  if ($cfg.iroh_only != true) {
    error make { msg: "mantle-dice-worker: FATAL zero-SSH invariant violated (iroh_only != true)" }
  }
  if not ($cfg.preflight_policy.require_vein and $cfg.preflight_policy.require_octet and $cfg.preflight_policy.require_mneme) {
    error make { msg: "mantle-dice-worker: FATAL preflight enforcement policy must require vein, octet, and mneme" }
  }
  $cfg
}

def build-offer [cfg: record]: nothing -> record {
  let runtime_arch = (sys host | get name | default "Linux")
  let builtin_arch = ($nu.os-info.arch | default "" | str trim)
  let kernel_arch = if ($builtin_arch | is-not-empty) {
    $builtin_arch
  } else if ("/run/current-system/sw/bin/uname" | path exists) {
    try { ^/run/current-system/sw/bin/uname -m | str trim } catch { "unknown" }
  } else {
    try { ^uname -m | str trim } catch { "unknown" }
  }
  let expected_arch = (expected-uname-machine $cfg.arch)
  let arch_matches = ($kernel_arch == $expected_arch)

  let probes = {
    mantle: (probe-tool "mantle")
    vein: (probe-tool "vein")
    octet: (probe-tool "cargo-octet")
    mneme: (probe-tool "mneme")
  }

  let status = if $arch_matches { "healthy" } else { "degraded_arch_mismatch" }

  {
    schema: "mantle.dice.worker_offer.v1"
    host: $cfg.host
    arch: $cfg.arch
    accelerators: $cfg.accelerators
    iroh_endpoint_id: $cfg.iroh_endpoint_id
    iroh_only: true
    transport: "iroh-quic"
    alpn: $cfg.alpn
    aspen_cas_url: $cfg.aspen_cas_url
    health_listen_addr: $cfg.health_listen_addr
    max_concurrent_actions: $cfg.max_concurrent_actions
    preflight_policy: {
      require_vein: true
      require_octet: true
      require_mneme: true
      fail_closed: true
    }
    health: {
      status: $status
      os: $runtime_arch
      kernel_arch: $kernel_arch
      expected_kernel_arch: $expected_arch
      arch_matches: $arch_matches
      updated_at_utc: (date now | format date "%Y-%m-%dT%H:%M:%SZ")
      probes: $probes
    }
  }
}

def publish-offer []: nothing -> record {
  let cfg = (load-and-validate-config)
  let offer = (build-offer $cfg)
  let offer_dir = ($OFFER_PATH | path dirname)
  mkdir $offer_dir
  let tmp_path = $"($OFFER_PATH).tmp"
  $offer | to json --indent 2 | save -f $tmp_path
  mv -f $tmp_path $OFFER_PATH
  $offer
}

def main [
  --refresh # Refresh worker offer and print compact status JSON
  --status  # Read and print current published worker offer without rewriting
  --check   # Verify published offer exists, enforces iroh_only=true, and matches config
]: nothing -> nothing {
  if $status {
    if not ($OFFER_PATH | path exists) {
      error make { msg: $"mantle-dice-worker: offer not published yet at ($OFFER_PATH)" }
    }
    open --raw $OFFER_PATH | print
    return
  }

  if $check {
    let cfg = (load-and-validate-config)
    if not ($OFFER_PATH | path exists) {
      error make { msg: $"mantle-dice-worker: offer missing at ($OFFER_PATH)" }
    }
    let offer = (open $OFFER_PATH)
    if ($offer.iroh_only != true) or ($offer.arch != $cfg.arch) or ($offer.iroh_endpoint_id != $cfg.iroh_endpoint_id) {
      error make { msg: $"mantle-dice-worker: offer drift detected at ($OFFER_PATH)" }
    }
    print ($offer | to json --raw)
    return
  }

  let offer = (publish-offer)
  if $refresh {
    print ($offer | to json --raw)
  } else {
    print $"mantle-dice-worker: published ($OFFER_PATH) [host=($offer.host) arch=($offer.arch) iroh_only=true status=($offer.health.status)]"
  }
}
"%% in
    {
      output.host = {
        packages = [p.nushell],
        tmpfiles = [
          "d /run/mantle-dice 0755 root root -",
        ],
        files = {
          "%{config_rel}" = {
            text = worker_config_json,
            mode = "0644",
          },
          "%{script_rel}" = {
            text = advertise_script,
            mode = "0755",
          },
        },
        units = {
          "mantle-dice-worker.service" = {
            sections = {
              Unit = {
                Description = "Single-Fabric Mantle DICE remote execution worker capability advertiser (%{cfg.arch}, iroh-only)",
                After = ["local-fs.target", "network-online.target", "systemd-tmpfiles-setup.service"],
                Wants = ["network-online.target"],
              },
              Service = {
                Type = "oneshot",
                RemainAfterExit = "yes",
                RuntimeDirectory = "mantle-dice",
                RuntimeDirectoryMode = "0755",
                ExecStart = "%{nu_bin} --no-config-file %{script_abs}",
                ExecReload = "%{nu_bin} --no-config-file %{script_abs} --refresh",
                TimeoutStartSec = "30s",
                NoNewPrivileges = "true",
                PrivateTmp = "true",
                ProtectSystem = "strict",
                ProtectHome = "true",
                ProtectClock = "true",
                ProtectHostname = "true",
                ProtectKernelLogs = "true",
                ProtectKernelModules = "true",
                ProtectKernelTunables = "true",
                ProtectControlGroups = "true",
                LockPersonality = "true",
                RestrictSUIDSGID = "true",
                RestrictRealtime = "true",
                RestrictNamespaces = "true",
                RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6",
                SystemCallArchitectures = "native",
                ReadWritePaths = ["/run/mantle-dice"],
                UMask = "0022",
              },
            },
            wanted_by = ["multi-user.target"],
          },
          "mantle-dice-worker-refresh.timer" = {
            sections = {
              Unit = {
                Description = "Periodic health & capability refresh for Mantle DICE worker offer",
              },
              Timer = {
                OnBootSec = "30s",
                OnUnitActiveSec = "60s",
                Unit = "mantle-dice-worker.service",
              },
            },
            wanted_by = ["timers.target"],
          },
        },
      },
    }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/mantle-dice-worker",
        description = "Declarative zero-SSH Iroh-only Single-Fabric DICE remote execution worker status/health endpoint and capability advertiser with vein/octet/mneme preflight enforcement.",
        categories = ["build", "distributed", "dice", "iroh"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Publishes systemd-managed DICE worker offers into /run/mantle-dice/worker-offer.v1.json.",
          },
        ],
      },
      packages = ["nushell"],
      roles.host = {
        arch | DiceArch | default = "x86_64-linux",
        accelerators | Array DiceAccelerator | default = ["none"],
        iroh_endpoint_id | fleet.LowerHex64,
        iroh_only | IrohOnlyEnforced | default = true,
        alpn | DiceAlpnId | default = "/onix/dice-exec/1",
        aspen_cas_url | AspenCasUrl,
        offer_path | RuntimeOfferPath | default = "/run/mantle-dice/worker-offer.v1.json",
        health_listen_addr | fleet.LoopbackAddrPort | default = "127.0.0.1:9438",
        max_concurrent_actions | ConcurrencyBound | default = 8,
        preflight | PreflightPolicy | default = {
          require_vein = true,
          require_octet = true,
          require_mneme = true,
        },
      },
    },
    impl = host_impl,
    tests =
      let mock_pkgs = {
        nushell = "/nix/store/00000000000000000000000000000000-nushell-0.116.1",
      }
      in
      let mac_endpoint_id = "1111111111111111111111111111111111111111111111111111111111111111" in
      let aspen2_endpoint_id = "2222222222222222222222222222222222222222222222222222222222222222" in
      let aspen1_endpoint_id = "3333333333333333333333333333333333333333333333333333333333333333" in
      let base_settings = {
        arch | default = "x86_64-linux",
        accelerators | default = ["rocm"],
        iroh_endpoint_id | default = aspen2_endpoint_id,
        iroh_only | default = true,
        alpn | default = "/onix/dice-exec/1",
        aspen_cas_url | default = "http://192.168.1.130:9427",
        offer_path | default = "/run/mantle-dice/worker-offer.v1.json",
        health_listen_addr | default = "127.0.0.1:9438",
        max_concurrent_actions | default = 8,
        preflight | default = {
          require_vein = true,
          require_octet = true,
          require_mneme = true,
        },
      }
      in
      let out_mac =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-dice-worker",
              role_name = 'host,
              instance_name = "mantle-dice-worker",
              machine_name = "britton-mac-pro",
              settings = base_settings & {
                arch = "aarch64-linux",
                accelerators = ["aurora", "ane_t6021"],
                iroh_endpoint_id = mac_endpoint_id,
                aspen_cas_url = "http://192.168.1.52:9427",
                max_concurrent_actions = 12,
              },
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let out_aspen2 =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-dice-worker",
              role_name = 'host,
              instance_name = "mantle-dice-worker",
              machine_name = "aspen2",
              settings = base_settings,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let out_aspen1 =
        (
          host_impl (
            onix.testing.mock_args {
              service = "mantle-dice-worker",
              role_name = 'host,
              instance_name = "mantle-dice-worker",
              machine_name = "aspen1",
              settings = base_settings & {
                accelerators = ["none"],
                iroh_endpoint_id = aspen1_endpoint_id,
                aspen_cas_url = "iroh://aspen1-cas",
              },
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let mac_cfg = std.deserialize 'Json out_mac.host.files."mantle-dice/worker-config.json".text in
      let aspen2_cfg = std.deserialize 'Json out_aspen2.host.files."mantle-dice/worker-config.json".text in
      let aspen1_cfg = std.deserialize 'Json out_aspen1.host.files."mantle-dice/worker-config.json".text in
      let mac_svc = out_mac.host.units."mantle-dice-worker.service".sections.Service in
      let mac_script = out_mac.host.files."mantle-dice/advertise-worker.nu" in
      [
        # Positive checks across heterogeneous fleet profiles
        mac_cfg.host == "britton-mac-pro",
        mac_cfg.arch == "aarch64-linux",
        mac_cfg.accelerators == ["aurora", "ane_t6021"],
        mac_cfg.iroh_endpoint_id == mac_endpoint_id,
        mac_cfg.iroh_only == true,
        mac_cfg.aspen_cas_url == "http://192.168.1.52:9427",
        mac_cfg.offer_path == "/run/mantle-dice/worker-offer.v1.json",
        mac_cfg.preflight_policy.require_vein == true,
        mac_cfg.preflight_policy.require_octet == true,
        mac_cfg.preflight_policy.require_mneme == true,
        mac_cfg.preflight_policy.fail_closed == true,
        aspen2_cfg.arch == "x86_64-linux",
        aspen2_cfg.accelerators == ["rocm"],
        aspen1_cfg.accelerators == ["none"],
        aspen1_cfg.aspen_cas_url == "iroh://aspen1-cas",
        mac_svc.Type == "oneshot",
        mac_svc.RemainAfterExit == "yes",
        mac_svc.ProtectSystem == "strict",
        mac_svc.NoNewPrivileges == "true",
        std.string.contains "/etc/mantle-dice/advertise-worker.nu" mac_svc.ExecStart,
        mac_script.mode == "0755",
        std.string.contains "/run/mantle-dice/worker-offer.v1.json" mac_script.text,
        std.string.contains "mantle.dice.worker_offer.v1" mac_script.text,
        std.string.contains "--status" mac_script.text,
        std.string.contains "--check" mac_script.text,
        std.array.elem "d /run/mantle-dice 0755 root root -" out_mac.host.tmpfiles,
        std.record.has_field "mantle-dice-worker-refresh.timer" out_mac.host.units,
        # Negative compile-time contract checks
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { iroh_only = false }))
          "zero-SSH",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { arch = "mips64-linux" }))
          "x86_64-linux",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { accelerators = ["cuda"] }))
          "invalid accelerator",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { accelerators = ["rocm", "none"] }))
          "cannot be combined",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { arch = "x86_64-linux", accelerators = ["ane_t6021"] }))
          "aarch64-linux",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { arch = "aarch64-linux", accelerators = ["rocm"] }))
          "x86_64-linux",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { iroh_endpoint_id = "not-a-valid-hex64" }))
          "64 lowercase hex",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { aspen_cas_url = "ssh://aspen2/cas" }))
          "ssh:// forbidden",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { offer_path = "/etc/mantle-dice/worker-offer.v1.json" }))
          "/run/mantle-dice/",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & { health_listen_addr = "0.0.0.0:9438" }))
          "loopback only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (base_settings & {
            preflight = {
              require_vein = true,
              require_octet = false,
              require_mneme = true,
            },
          }))
          "require_vein, require_octet, and require_mneme",
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule