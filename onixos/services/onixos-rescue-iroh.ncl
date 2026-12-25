# GC-immune OnixOS Iroh rescue slot and Ed25519-authenticated rescue service.
#
# Provides an out-of-band, zero-Tailscale, zero-unauthenticated-HTTP emergency
# rescue path that survives `/nix/store` corruption or accidental store damage:
#   1. Disabled by default (`enable = false`) until a host explicitly supplies
#      a statically linked rescue binary (`rescue_source_bin`). When disabled,
#      only the GC-immune slot `tmpfiles` and policy JSON (`enabled = false`)
#      are emitted — zero units and zero firewall openings.
#   2. When `enable = true`:
#      - Provisions `/var/lib/onixos-rescue/{bin,etc,state}` outside `/nix/store`
#        GC reach via explicit systemd `tmpfiles`.
#      - Runs `onixos-rescue-sync.service` (pure Nushell `onixos-rescue-sync.nu`,
#        zero Python/bash) on boot/deploy to fail-closed verify that
#        `rescue_source_bin` is a static or static-PIE ELF64 binary (rejecting
#        `PT_INTERP`, `DT_NEEDED`/`DT_RPATH`/`DT_RUNPATH`, and scripts), verify
#        `/var/lib/onixos-rescue/{,bin,etc,state}` are real non-symlink
#        directories, strictly validate every peer in `/etc/kiln/iroh-fleet.json`,
#        and atomically stage the static rescue binary + Ed25519 allowlist
#        snapshot into `/var/lib/onixos-rescue/`.
#      - Runs `onixos-rescue-iroh.service` directly from the staged binary in
#        `/var/lib/onixos-rescue/bin/onixos-rescue` (zero `/nix/store` runtime
#        path in `ExecStart`, hardened with `ProtectSystem=strict` and
#        `ReadOnlyPaths` over `bin/` and `etc/`), strictly pinned to ALPN
#        `/onix/rescue/1`, `transport_policy = "iroh_only"`, and the host's
#        Ed25519 peer allowlist — never listening on `0.0.0.0` HTTP.
#      - Firewall opening (`open_firewall`) defaults to `false` and requires an
#        explicit physical `lan_interface` (never `tailscale0`, never all
#        interfaces, never TCP).
#
# Zero `nix`/`nix-store` packages, zero Clan vars, pure Nickel + Nushell.
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let fleet_contracts = import "../lib/fleet-contracts.ncl" in
  let is_valid_rescue_dir = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
    && !(v == "/tmp" || std.string.is_match "^/tmp/" v)
    && !(v == "/var/tmp" || std.string.is_match "^/var/tmp/" v)
    && !(v == "/run" || std.string.is_match "^/run/" v)
  in
  let is_valid_rescue_alpn = fun v =>
    std.is_string v && std.string.is_match "^/onix/rescue/[0-9]+$" v
  in
  let is_valid_store_bin = fun v =>
    std.is_string v
    && !(std.string.is_match "[\\s\\n\\r]" v)
    && !(disk_headroom.has_path_traversal v)
    && std.string.is_match "^/(nix|mantle)/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+/bin/[A-Za-z0-9._+-]+$" v
  in
  let is_valid_port = fun v =>
    std.is_number v && std.number.is_integer v && v >= 1 && v <= 65535
  in
  let is_valid_iface = fun v =>
    std.is_string v
    && std.string.length v > 0
    && v != "tailscale0"
    && std.string.is_match "^[A-Za-z0-9._-]+$" v
  in
  let RescueSlotDir =
    std.contract.custom (fun label value =>
      if is_valid_rescue_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid rescue_dir '%{std.to_string value}': must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run"
        |> std.contract.blame
    )
  in
  let RescueAlpn =
    std.contract.custom (fun label value =>
      if is_valid_rescue_alpn value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid alpn '%{std.to_string value}': expected /onix/rescue/<version> (e.g. /onix/rescue/1)"
        |> std.contract.blame
    )
  in
  let StoreBinaryPath =
    std.contract.custom (fun label value =>
      if is_valid_store_bin value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid rescue_source_bin '%{std.to_string value}': expected /nix/store/<32-char-hash>-<name>/bin/<binary>"
        |> std.contract.blame
    )
  in
  let _validate_settings_impl = fun cfg =>
    let has_source_bin = std.record.has_field "rescue_source_bin" cfg in
    let has_bind_addr = std.record.has_field "bind_addr" cfg in
    let has_lan_iface = std.record.has_field "lan_interface" cfg in
    let bad_eids =
      cfg.allowed_endpoint_ids
      |> std.array.filter (fun eid => !(fleet_contracts.is_lower_hex64 eid))
    in
    if !(is_valid_rescue_dir cfg.rescue_dir) then
      'Error { message = "onixos-rescue-iroh: rescue_dir must be a persistent non-root absolute path outside /nix/store, /tmp, /var/tmp, and /run" }
    else if cfg.enable && !has_source_bin then
      'Error { message = "onixos-rescue-iroh: enable=true requires an explicit static rescue_source_bin (/nix/store/<hash>-<name>/bin/<binary>)" }
    else if !(is_valid_rescue_alpn cfg.alpn) then
      'Error { message = "onixos-rescue-iroh: alpn must match /onix/rescue/<version> (default /onix/rescue/1)" }
    else if cfg.transport_policy != "iroh_only" then
      'Error { message = "onixos-rescue-iroh: transport_policy must be 'iroh_only' (unauthenticated HTTP listeners are forbidden)" }
    else if !(is_valid_port cfg.udp_port) then
      'Error { message = "onixos-rescue-iroh: udp_port must be an integer port in 1..=65535" }
    else if cfg.udp_port == 7782 then
      'Error { message = "onixos-rescue-iroh: forbids UDP port 7782 (reserved by p2p-builder-pool.service)" }
    else if !(disk_headroom.is_safe_absolute_path cfg.fleet_registry_path) then
      'Error { message = "onixos-rescue-iroh: fleet_registry_path must be a safe non-root absolute path without '..' or metacharacters" }
    else if !(disk_headroom.is_safe_absolute_path cfg.iroh_key_file) || disk_headroom.parent_dir cfg.iroh_key_file == "/" then
      'Error { message = "onixos-rescue-iroh: iroh_key_file must be a safe non-root absolute path inside a non-root parent directory" }
    else if std.string.is_match "^/nix/store(/|$)" cfg.iroh_key_file || std.string.is_match "^/run/secrets(/|$)" cfg.iroh_key_file then
      'Error { message = "onixos-rescue-iroh: iroh_key_file must live outside /nix/store and /run/secrets" }
    else if has_source_bin && disk_headroom.has_path_traversal cfg.rescue_source_bin then
      'Error { message = "onixos-rescue-iroh: rescue_source_bin rejects path traversal '..'" }
    else if has_source_bin && !(is_valid_store_bin cfg.rescue_source_bin) then
      'Error { message = "onixos-rescue-iroh: invalid rescue_source_bin (expected /nix/store/<32-char-hash>-<name>/bin/<binary>)" }
    else if has_bind_addr && !(fleet_contracts.is_direct_lan_ipv4 cfg.bind_addr) then
      'Error { message = "onixos-rescue-iroh: bind_addr must be a direct RFC1918 LAN IPv4 address (0.0.0.0 and Tailscale CGNAT 100.64.0.0/10 are forbidden)" }
    else if has_lan_iface && !(is_valid_iface cfg.lan_interface) then
      'Error { message = "onixos-rescue-iroh: lan_interface must be a valid physical interface name (tailscale0 is forbidden)" }
    else if cfg.open_firewall && !has_lan_iface then
      'Error { message = "onixos-rescue-iroh: open_firewall=true requires explicit lan_interface (refusing to open UDP port on all interfaces/WAN)" }
    else if std.array.length bad_eids > 0 then
      'Error { message = "onixos-rescue-iroh: allowed_endpoint_ids must contain only 64-character lowercase hex Ed25519 EndpointIds" }
    else if fleet_contracts.has_duplicates cfg.allowed_endpoint_ids then
      'Error { message = "onixos-rescue-iroh: allowed_endpoint_ids must not contain duplicates" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/onixos-rescue-iroh",
        description = "GC-immune /var/lib/onixos-rescue slot, static-ELF-verified atomic Nushell rescue sync helper, and Ed25519-allowlisted Iroh QUIC rescue service (/onix/rescue/1).",
        categories = ["onixos", "rescue", "iroh", "reliability"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits GC-immune /var/lib/onixos-rescue tmpfiles, atomic Nushell sync helper, hardened onixos-rescue-iroh.service, and LAN-scoped UDP firewall rule.",
          },
        ],
      },
      packages = [
        "coreutils",
        "nushell",
        "systemd",
      ],
      roles.host =
        {
          enable
            | doc "Enable onixos-rescue-sync.service and onixos-rescue-iroh.service (default false; requires explicit static rescue_source_bin when true)."
            | Bool
            | default
            = false,
          rescue_dir
            | doc "Persistent GC-immune rescue slot directory strictly outside /nix/store."
            | RescueSlotDir
            | default
            = "/var/lib/onixos-rescue",
          alpn
            | doc "Iroh QUIC ALPN identifier for authenticated rescue sessions."
            | RescueAlpn
            | default
            = "/onix/rescue/1",
          transport_policy
            | doc "Strictly 'iroh_only'; unauthenticated HTTP listeners are forbidden."
            | fleet_contracts.IrohOnlyPolicy
            | default
            = "iroh_only",
          udp_port
            | doc "Direct LAN UDP port for Iroh QUIC rescue transport (collision-free default 9429; 7782 forbidden)."
            | onix.Port
            | default
            = 9429,
          fleet_registry_path
            | doc "Source fleet Ed25519 registry JSON snapshotted into the GC-immune rescue slot."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/etc/kiln/iroh-fleet.json",
          iroh_key_file
            | doc "Persisted host Ed25519 Iroh secret key path inside the GC-immune rescue state directory (outside /nix/store)."
            | credentials.NonStoreSecretPath
            | default
            = "/var/lib/onixos-rescue/state/iroh-secret.key",
          rescue_source_bin
            | doc "Explicit static ELF64 /nix/store/<hash>-<name>/bin/<binary> staged into <rescue_dir>/bin/onixos-rescue (required when enable=true)."
            | StoreBinaryPath
            | optional,
          allowed_endpoint_ids
            | doc "Optional extra static 64-hex lowercase Ed25519 EndpointIds merged with fleet_registry_path peers."
            | Array fleet_contracts.LowerHex64
            | default
            = [],
          bind_addr
            | doc "Optional direct RFC1918 LAN IPv4 bind address for the Iroh QUIC socket (0.0.0.0 and Tailscale CGNAT are forbidden)."
            | fleet_contracts.DirectLanIpv4
            | optional,
          lan_interface
            | doc "Physical LAN interface name scoping the UDP firewall rule (required when open_firewall=true; tailscale0 is forbidden)."
            | onix.NonEmptyString
            | optional,
          open_firewall
            | doc "Open direct LAN UDP port for /onix/rescue/1 on lan_interface in nftables (default false; requires lan_interface; never opens TCP)."
            | Bool
            | default
            = false,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let host_name = args.machine_name in
      let rescue_bin_dir = "%{cfg.rescue_dir}/bin" in
      let rescue_etc_dir = "%{cfg.rescue_dir}/etc" in
      let rescue_state_dir = "%{cfg.rescue_dir}/state" in
      let staged_bin_path = "%{rescue_bin_dir}/onixos-rescue" in
      let staged_registry_path = "%{rescue_etc_dir}/iroh-fleet.json" in
      let staged_allowlist_path = "%{rescue_etc_dir}/allowlist.json" in
      let slot_tmpfiles = [
        "d %{cfg.rescue_dir} 0750 root root -",
        "d %{rescue_bin_dir} 0750 root root -",
        "d %{rescue_etc_dir} 0750 root root -",
        "d %{rescue_state_dir} 0700 root root -",
      ] in
      let has_source_bin = std.record.has_field "rescue_source_bin" cfg in
      let policy_base = {
        schema = "onix.rescue-iroh-policy.v1",
        enabled = cfg.enable,
        host = host_name,
        gc_immune_slot = true,
        static_elf_required = true,
        rescue_dir = cfg.rescue_dir,
        staged_binary = staged_bin_path,
        staged_fleet_registry = staged_registry_path,
        staged_allowlist = staged_allowlist_path,
        fleet_registry_path = cfg.fleet_registry_path,
        iroh_key_file = cfg.iroh_key_file,
        alpn = cfg.alpn,
        udp_port = cfg.udp_port,
        transport_policy = cfg.transport_policy,
        unauthenticated_http_forbidden = true,
        allowed_endpoint_ids = cfg.allowed_endpoint_ids,
      } in
      let policy_record =
        if has_source_bin then
          policy_base & { source_binary = cfg.rescue_source_bin }
        else
          policy_base
      in
      let policy_json = std.serialize 'Json policy_record ++ "\n" in
      if !cfg.enable then
        {
          output.host = {
            tmpfiles = slot_tmpfiles,
            files = {
              "onix/rescue-iroh-policy.json".text = policy_json,
            },
          },
        }
      else
        let source_bin_path = cfg.rescue_source_bin in
        let extra_eids_nu =
          cfg.allowed_endpoint_ids
          |> std.array.map disk_headroom.nu_quote
          |> std.string.join ", "
        in
        let bind_flag =
          if std.record.has_field "bind_addr" cfg then
            " --bind-addr %{cfg.bind_addr}"
          else
            ""
        in
        let key_parent_dir = disk_headroom.parent_dir cfg.iroh_key_file in
        let key_inside_state =
          key_parent_dir == rescue_state_dir
          || std.string.is_match "^%{rescue_state_dir}/" key_parent_dir
        in
        let rescue_ro_paths =
          fleet_contracts.dedup_strings (
            [rescue_bin_dir, rescue_etc_dir]
            @ (if key_inside_state then [] else [key_parent_dir])
          )
        in
        let rescue_sync_nu = m%"
          #!%{p.nushell}/bin/nu
          # Atomically stage GC-immune static ELF64 rescue binary and Ed25519 fleet
          # allowlist snapshot into %{cfg.rescue_dir} so rescue remains self-contained
          # even if /nix/store is damaged.
          let host_name = %{disk_headroom.nu_quote host_name}
          let rescue_dir = %{disk_headroom.nu_quote cfg.rescue_dir}
          let rescue_bin_dir = ($rescue_dir | path join "bin")
          let rescue_etc_dir = ($rescue_dir | path join "etc")
          let rescue_state_dir = ($rescue_dir | path join "state")
          let staged_bin = ($rescue_bin_dir | path join "onixos-rescue")
          let staged_registry = ($rescue_etc_dir | path join "iroh-fleet.json")
          let staged_allowlist = ($rescue_etc_dir | path join "allowlist.json")
          let source_bin = %{disk_headroom.nu_quote source_bin_path}
          let fleet_registry_path = %{disk_headroom.nu_quote cfg.fleet_registry_path}
          let alpn = %{disk_headroom.nu_quote cfg.alpn}
          let udp_port = %{std.to_string cfg.udp_port}
          let static_allowed_eids: list<string> = [%{extra_eids_nu}]

          def ensure_real_dir [dir_path: string, mode: string] {
            let link_res = (^%{p.coreutils}/bin/test -L $dir_path | complete)
            if $link_res.exit_code == 0 {
              error make { msg: $"refusing symlinked rescue slot directory: ($dir_path)" }
            }
            let exists_res = (^%{p.coreutils}/bin/test -e $dir_path | complete)
            if $exists_res.exit_code == 0 {
              let dir_res = (^%{p.coreutils}/bin/test -d $dir_path | complete)
              if $dir_res.exit_code != 0 {
                error make { msg: $"rescue slot path exists but is not a directory: ($dir_path)" }
              }
            } else {
              mkdir $dir_path
            }
            let link_after = (^%{p.coreutils}/bin/test -L $dir_path | complete)
            if $link_after.exit_code == 0 {
              error make { msg: $"refusing symlinked rescue slot directory: ($dir_path)" }
            }
            let canon_res = (^%{p.coreutils}/bin/readlink -f -- $dir_path | complete)
            if $canon_res.exit_code != 0 {
              error make { msg: $"failed to canonicalize rescue slot directory: ($dir_path)" }
            }
            let canon_dir = ($canon_res.stdout | str trim)
            if $canon_dir != $dir_path {
              error make { msg: $"rescue slot directory resolves through symlink \('($dir_path)' -> '($canon_dir)'\); refusing" }
            }
            let ch_res = (^%{p.coreutils}/bin/chmod $mode -- $dir_path | complete)
            if $ch_res.exit_code != 0 {
              error make { msg: $"chmod ($mode) failed for ($dir_path): ($ch_res.stderr | str trim)" }
            }
          }

          def assert_static_elf64 [bin_path: string] {
            let hdr_res = (^%{p.coreutils}/bin/head -c 64 -- $bin_path | complete)
            if $hdr_res.exit_code != 0 {
              print -e $"onixos-rescue-sync: failed to read ELF header of ($bin_path): ($hdr_res.stderr | str trim)"
              exit 1
            }
            let hdr = ($hdr_res.stdout | into binary)
            if ($hdr | bytes length) < 64 {
              print -e $"onixos-rescue-sync: source binary is too small to be an ELF64 executable: ($bin_path)"
              exit 1
            }
            if ($hdr | bytes at 0..<4) != 0x[7f 45 4c 46] {
              print -e $"onixos-rescue-sync: source binary is not an ELF executable \(scripts/wrappers are forbidden for GC-immune slot\): ($bin_path)"
              exit 1
            }
            if ($hdr | bytes at 4..<5) != 0x[02] {
              print -e $"onixos-rescue-sync: source binary is not 64-bit ELF64: ($bin_path)"
              exit 1
            }
            if ($hdr | bytes at 5..<6) != 0x[01] {
              print -e $"onixos-rescue-sync: source binary is not little-endian ELF64: ($bin_path)"
              exit 1
            }
            let e_phoff = ($hdr | bytes at 32..<40 | into int --endian little)
            let e_phentsize = ($hdr | bytes at 54..<56 | into int --endian little)
            let e_phnum = ($hdr | bytes at 56..<58 | into int --endian little)
            if ($e_phoff < 64) or ($e_phentsize < 56) or ($e_phnum < 1) or ($e_phnum > 1024) {
              print -e $"onixos-rescue-sync: invalid ELF64 program header table in ($bin_path) \(phoff=($e_phoff), phentsize=($e_phentsize), phnum=($e_phnum)\)"
              exit 1
            }
            let ph_end = $e_phoff + ($e_phnum * $e_phentsize)
            if $ph_end > 262144 {
              print -e $"onixos-rescue-sync: ELF64 program header region exceeds 256KiB cap in ($bin_path)"
              exit 1
            }
            let buf_res = (^%{p.coreutils}/bin/head -c $ph_end -- $bin_path | complete)
            if $buf_res.exit_code != 0 {
              print -e $"onixos-rescue-sync: failed to read ELF64 program headers of ($bin_path)"
              exit 1
            }
            let buf = ($buf_res.stdout | into binary)
            if ($buf | bytes length) < $ph_end {
              print -e $"onixos-rescue-sync: truncated ELF64 program headers in ($bin_path)"
              exit 1
            }
            mut saw_load = false
            mut dyn_segments: list<record<offset: int, filesz: int>> = []
            for idx in 0..<$e_phnum {
              let off = $e_phoff + ($idx * $e_phentsize)
              let p_type = ($buf | bytes at $off..<($off + 4) | into int --endian little)
              if $p_type == 3 {
                print -e $"onixos-rescue-sync: source binary has PT_INTERP dynamic linker \(not GC-immune\); static ELF64 binary required: ($bin_path)"
                exit 1
              }
              if $p_type == 2 {
                let p_offset = ($buf | bytes at ($off + 8)..<($off + 16) | into int --endian little)
                let p_filesz = ($buf | bytes at ($off + 32)..<($off + 40) | into int --endian little)
                $dyn_segments = ($dyn_segments | append { offset: $p_offset, filesz: $p_filesz })
              }
              if $p_type == 1 {
                $saw_load = true
              }
            }
            if not $saw_load {
              print -e $"onixos-rescue-sync: source binary has no PT_LOAD segment: ($bin_path)"
              exit 1
            }
            # Allow static-PIE binaries (Rust musl default) that carry PT_DYNAMIC
            # strictly for self-relocations ONLY when zero PT_INTERP is present AND
            # every Elf64_Dyn table has zero DT_NEEDED / DT_RPATH / DT_RUNPATH entries.
            for seg in $dyn_segments {
              if ($seg.offset < 64) or ($seg.filesz < 16) or (($seg.filesz mod 16) != 0) or ($seg.filesz > 1048576) {
                print -e $"onixos-rescue-sync: invalid PT_DYNAMIC segment bounds in ($bin_path) \(offset=($seg.offset), filesz=($seg.filesz)\)"
                exit 1
              }
              let dyn_res = (^%{p.coreutils}/bin/dd $"if=($bin_path)" iflag=skip_bytes,count_bytes $"skip=($seg.offset)" $"count=($seg.filesz)" status=none | complete)
              if $dyn_res.exit_code != 0 {
                print -e $"onixos-rescue-sync: failed to read PT_DYNAMIC segment of ($bin_path)"
                exit 1
              }
              let dyn_buf = ($dyn_res.stdout | into binary)
              if ($dyn_buf | bytes length) != $seg.filesz {
                print -e $"onixos-rescue-sync: truncated PT_DYNAMIC segment in ($bin_path)"
                exit 1
              }
              let entry_count = ($seg.filesz // 16)
              mut saw_dt_null = false
              for didx in 0..<$entry_count {
                let doff = $didx * 16
                let d_tag = ($dyn_buf | bytes at $doff..<($doff + 8) | into int --endian little)
                if $d_tag == 0 {
                  $saw_dt_null = true
                  break
                }
                if $d_tag == 1 {
                  print -e $"onixos-rescue-sync: PT_DYNAMIC contains DT_NEEDED shared library dependency \(not GC-immune\): ($bin_path)"
                  exit 1
                }
                if ($d_tag == 15) or ($d_tag == 29) {
                  print -e $"onixos-rescue-sync: PT_DYNAMIC contains DT_RPATH/DT_RUNPATH \(not GC-immune\): ($bin_path)"
                  exit 1
                }
              }
              if not $saw_dt_null {
                print -e $"onixos-rescue-sync: unterminated PT_DYNAMIC table \(missing DT_NULL\) in ($bin_path)"
                exit 1
              }
            }
          }

          def atomic_write_mode [target_path: string, content: string, mode: string] {
            let parent = ($target_path | path dirname)
            let tmp_path = $"($target_path).tmp.($nu.pid)"
            ^%{p.coreutils}/bin/rm -f -- $tmp_path | complete | ignore
            $content | save --force $tmp_path
            let ch_res = (^%{p.coreutils}/bin/chmod $mode -- $tmp_path | complete)
            if $ch_res.exit_code != 0 {
              ^%{p.coreutils}/bin/rm -f -- $tmp_path | complete | ignore
              error make { msg: $"chmod ($mode) failed for ($tmp_path): ($ch_res.stderr | str trim)" }
            }
            ^%{p.coreutils}/bin/sync $tmp_path | complete | ignore
            let mv_res = (^%{p.coreutils}/bin/mv -Tf -- $tmp_path $target_path | complete)
            if $mv_res.exit_code != 0 {
              ^%{p.coreutils}/bin/rm -f -- $tmp_path | complete | ignore
              error make { msg: $"atomic rename failed for ($target_path): ($mv_res.stderr | str trim)" }
            }
            ^%{p.coreutils}/bin/sync -f $parent | complete | ignore
          }

          def sha256_file [path: string] {
            let res = (^%{p.coreutils}/bin/sha256sum -- $path | complete)
            if $res.exit_code != 0 {
              error make { msg: $"sha256sum failed for ($path): ($res.stderr | str trim)" }
            }
            $res.stdout | str trim | split row " " | first
          }

          # 1. Fail-closed verification of static ELF64 source rescue binary
          let src_canon_res = (^%{p.coreutils}/bin/readlink -e -- $source_bin | complete)
          if $src_canon_res.exit_code != 0 {
            print -e $"onixos-rescue-sync: source binary missing or broken symlink: ($source_bin)"
            exit 1
          }
          let resolved_source_bin = ($src_canon_res.stdout | str trim)
          let ftest = (^%{p.coreutils}/bin/test -f $resolved_source_bin | complete)
          let xtest = (^%{p.coreutils}/bin/test -x $resolved_source_bin | complete)
          if ($ftest.exit_code != 0) or ($xtest.exit_code != 0) {
            print -e $"onixos-rescue-sync: source binary is not a regular executable file: ($resolved_source_bin)"
            exit 1
          }
          assert_static_elf64 $resolved_source_bin

          # 2. Fail-closed validation of Ed25519 fleet allowlist registry
          let reg_exists = (^%{p.coreutils}/bin/test -r $fleet_registry_path | complete)
          if $reg_exists.exit_code != 0 {
            print -e $"onixos-rescue-sync: fleet registry unreadable or missing: ($fleet_registry_path)"
            exit 1
          }
          let reg_size_res = (^%{p.coreutils}/bin/stat -L -c %s -- $fleet_registry_path | complete)
          if $reg_size_res.exit_code != 0 {
            print -e $"onixos-rescue-sync: failed to stat fleet registry: ($fleet_registry_path)"
            exit 1
          }
          let reg_size = ($reg_size_res.stdout | str trim | into int)
          if ($reg_size <= 0) or ($reg_size > 262144) {
            print -e $"onixos-rescue-sync: fleet registry size out of bounds \(($reg_size) bytes, max 262144\)"
            exit 1
          }
          let reg_raw = (open --raw $fleet_registry_path)
          let reg_doc = (try { $reg_raw | from json } catch { null })
          if ($reg_doc == null) or (not (($reg_doc | describe) | str starts-with "record")) {
            print -e $"onixos-rescue-sync: fleet registry is not valid JSON object: ($fleet_registry_path)"
            exit 1
          }
          let reg_schema = ($reg_doc | get -o schema | default "")
          if $reg_schema != "onix.iroh-fleet.v1" {
            print -e $"onixos-rescue-sync: unsupported fleet registry schema '($reg_schema)' \(expected 'onix.iroh-fleet.v1'\)"
            exit 1
          }
          let reg_underlay = ($reg_doc | get -o transport_underlay | default "")
          if $reg_underlay != "direct-lan-iroh" {
            print -e $"onixos-rescue-sync: unsupported transport_underlay '($reg_underlay)' \(expected 'direct-lan-iroh'\)"
            exit 1
          }
          let ts_req = ($reg_doc | get -o tailscale_required | default true)
          if $ts_req != false {
            print -e "onixos-rescue-sync: fleet registry must declare tailscale_required=false"
            exit 1
          }
          let peers = ($reg_doc | get -o peers | default null)
          let peers_type = if $peers == null { "nothing" } else { $peers | describe }
          if not (($peers_type | str starts-with "list") or ($peers_type | str starts-with "table")) {
            print -e $"onixos-rescue-sync: fleet registry 'peers' must be a JSON array \(got ($peers_type)\)"
            exit 1
          }
          mut allowlist: list<string> = []
          for eid in $static_allowed_eids {
            if not ($eid =~ '^[0-9a-f]{64}$') {
              print -e $"onixos-rescue-sync: invalid static Ed25519 EndpointId '($eid)'"
              exit 1
            }
            $allowlist = ($allowlist | append $eid)
          }
          mut peer_idx = 0
          for peer in $peers {
            if not (($peer | describe) | str starts-with "record") {
              print -e $"onixos-rescue-sync: peer[($peer_idx)] is not a JSON object"
              exit 1
            }
            let eid = ($peer | get -o endpoint_id | default ($peer | get -o kiln_endpoint_id | default ""))
            if (($eid | describe) != "string") or (not ($eid =~ '^[0-9a-f]{64}$')) {
              print -e $"onixos-rescue-sync: peer[($peer_idx)] has invalid Ed25519 EndpointId '($eid)'"
              exit 1
            }
            $allowlist = ($allowlist | append $eid)
            $peer_idx = $peer_idx + 1
          }
          let dedup_allowlist = ($allowlist | uniq | sort)
          if ($dedup_allowlist | is-empty) {
            print -e "onixos-rescue-sync: refusing to stage rescue slot with empty Ed25519 allowlist"
            exit 1
          }

          # 3. Verify & provision real non-symlink GC-immune slot directories
          ensure_real_dir $rescue_dir "0750"
          ensure_real_dir $rescue_bin_dir "0750"
          ensure_real_dir $rescue_etc_dir "0750"
          ensure_real_dir $rescue_state_dir "0700"

          # 4. Atomically copy verified static rescue binary outside /nix/store
          let bin_tmp = $"($staged_bin).tmp.($nu.pid)"
          ^%{p.coreutils}/bin/rm -f -- $bin_tmp | complete | ignore
          let cp_res = (^%{p.coreutils}/bin/cp --dereference -- $resolved_source_bin $bin_tmp | complete)
          if $cp_res.exit_code != 0 {
            ^%{p.coreutils}/bin/rm -f -- $bin_tmp | complete | ignore
            print -e $"onixos-rescue-sync: failed to copy rescue binary: ($cp_res.stderr | str trim)"
            exit 1
          }
          let ch_bin = (^%{p.coreutils}/bin/chmod 0755 -- $bin_tmp | complete)
          if $ch_bin.exit_code != 0 {
            ^%{p.coreutils}/bin/rm -f -- $bin_tmp | complete | ignore
            print -e $"onixos-rescue-sync: failed to chmod rescue binary: ($ch_bin.stderr | str trim)"
            exit 1
          }
          let bin_sha256 = (sha256_file $bin_tmp)
          ^%{p.coreutils}/bin/sync $bin_tmp | complete | ignore
          let mv_bin = (^%{p.coreutils}/bin/mv -Tf -- $bin_tmp $staged_bin | complete)
          if $mv_bin.exit_code != 0 {
            ^%{p.coreutils}/bin/rm -f -- $bin_tmp | complete | ignore
            print -e $"onixos-rescue-sync: atomic rename of rescue binary failed: ($mv_bin.stderr | str trim)"
            exit 1
          }

          # 5. Atomically snapshot fleet registry and extracted Ed25519 allowlist
          atomic_write_mode $staged_registry $reg_raw "0640"
          let reg_sha256 = (sha256_file $staged_registry)
          let synced_at = (^%{p.coreutils}/bin/date -u +%Y-%m-%dT%H:%M:%SZ | str trim)
          let allowlist_doc = {
            schema: "onix.rescue-allowlist.v1"
            host: $host_name
            alpn: $alpn
            udp_port: $udp_port
            transport_policy: "iroh_only"
            unauthenticated_http_forbidden: true
            allowed_endpoint_ids: $dedup_allowlist
            source_binary: $resolved_source_bin
            binary_sha256: $bin_sha256
            fleet_registry_sha256: $reg_sha256
            synced_at_utc: $synced_at
          }
          atomic_write_mode $staged_allowlist (($allowlist_doc | to json --indent 2) + "\n") "0640"
          ^%{p.coreutils}/bin/sync -f $rescue_dir | complete | ignore
          print $"onixos-rescue-sync: PASS staged=($staged_bin) peers=($dedup_allowlist | length) sha256=($bin_sha256)"
        "% in
        let firewall_out =
          if !cfg.open_firewall then
            {}
          else
            {
              interfaces."%{cfg.lan_interface}" = {
                allowed_tcp_ports = [],
                allowed_udp_ports = [cfg.udp_port],
              },
            }
        in
        {
          output.host = {
            tmpfiles = slot_tmpfiles,
            files = {
              "onix/rescue-iroh-policy.json".text = policy_json,
              "onix/bin/onixos-rescue-sync.nu" = {
                text = rescue_sync_nu,
                mode = "0755",
              },
            },
            firewall = firewall_out,
            units = {
              "onixos-rescue-sync.service" = {
                sections = {
                  Unit = {
                    Description = "Stage GC-immune static OnixOS rescue binary and Ed25519 fleet allowlist snapshot",
                    ConditionPathExists = "!/etc/initrd-release",
                    Before = ["onixos-rescue-iroh.service"],
                  },
                  Service = {
                    Type = "oneshot",
                    RemainAfterExit = "yes",
                    Environment = ["ONIXOS_RESCUE_SOURCE_BIN=%{cfg.rescue_source_bin}"],
                    ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/onix/bin/onixos-rescue-sync.nu",
                    TimeoutStartSec = "1min",
                    NoNewPrivileges = "true",
                    PrivateTmp = "true",
                    ProtectHome = "true",
                    ProtectKernelTunables = "true",
                    ProtectKernelModules = "true",
                    ProtectControlGroups = "true",
                    ProtectSystem = "strict",
                    ReadWritePaths = [cfg.rescue_dir],
                    RestrictSUIDSGID = "true",
                    LockPersonality = "true",
                  },
                },
                wanted_by = ["multi-user.target"],
              },
              "onixos-rescue-iroh.service" = {
                sections = {
                  Unit = {
                    Description = "GC-immune OnixOS Ed25519-authenticated Iroh QUIC rescue service (/onix/rescue/1)",
                    ConditionPathExists = [
                      "!/etc/initrd-release",
                      staged_allowlist_path,
                    ],
                    ConditionFileIsExecutable = staged_bin_path,
                    PartOf = ["onixos-rescue-sync.service"],
                    Wants = ["network-online.target", "onixos-rescue-sync.service"],
                    After = ["network-online.target", "onixos-rescue-sync.service"],
                    StartLimitBurst = "5",
                    StartLimitIntervalSec = "60s",
                  },
                  Service = {
                    Type = "simple",
                    ExecStart = "%{staged_bin_path} rescue-serve --alpn %{cfg.alpn} --udp-port %{std.to_string cfg.udp_port} --fleet-registry %{staged_registry_path} --allowlist %{staged_allowlist_path} --key-file %{cfg.iroh_key_file} --transport-policy %{cfg.transport_policy}%{bind_flag}",
                    TimeoutStartSec = "25s",
                    TimeoutStopSec = "30s",
                    Restart = "always",
                    RestartSec = "3s",
                    NoNewPrivileges = "true",
                    PrivateTmp = "true",
                    ProtectHome = "true",
                    ProtectKernelTunables = "true",
                    ProtectKernelModules = "true",
                    ProtectControlGroups = "true",
                    ProtectSystem = "strict",
                    ReadOnlyPaths = rescue_ro_paths,
                    ReadWritePaths = [rescue_state_dir],
                    RestrictSUIDSGID = "true",
                    LockPersonality = "true",
                  },
                },
                wanted_by = ["multi-user.target"],
              },
            },
          },
        },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        systemd = "/nix/store/00000000000000000000000000000000-systemd",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "onixos-rescue-iroh",
              role_name = 'host,
              instance_name = "onixos-rescue-iroh",
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let static_bin = "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-onixos-rescue-static-0.1.0/bin/onixos-rescue" in
      let sample_eid = "1dad48e5d69bc0c5b1ae2d6982719a231097fbb13d5e0f7411a89e3bbead39a5" in
      let disabled_default = run {} in
      let enabled_no_fw =
        run {
          enable | force = true,
          rescue_source_bin = static_bin,
        }
      in
      let scoped =
        run {
          enable | force = true,
          rescue_source_bin = static_bin,
          udp_port | force = 9430,
          bind_addr = "192.168.1.239",
          lan_interface = "enp191s0",
          open_firewall | force = true,
          allowed_endpoint_ids | force = [sample_eid],
        }
      in
      let disabled_policy = std.deserialize 'Json disabled_default.files."onix/rescue-iroh-policy.json".text in
      let policy = std.deserialize 'Json enabled_no_fw.files."onix/rescue-iroh-policy.json".text in
      let sync_script = enabled_no_fw.files."onix/bin/onixos-rescue-sync.nu".text in
      let rescue_unit = enabled_no_fw.units."onixos-rescue-iroh.service" in
      let scoped_rescue_unit = scoped.units."onixos-rescue-iroh.service" in
      let sync_unit = enabled_no_fw.units."onixos-rescue-sync.service" in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # Defaults JSON-serializable, strictly zero-Nix, and safe-disabled by default
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),
        disabled_policy.enabled == false,
        disabled_policy.static_elf_required == true,
        std.record.fields disabled_default.units == [],
        disabled_default.firewall.allowed_tcp_ports == [],
        disabled_default.firewall.allowed_udp_ports == [],
        std.array.elem "d /var/lib/onixos-rescue 0750 root root -" disabled_default.tmpfiles,

        # Enabled policy JSON schema & security invariants
        policy.schema == "onix.rescue-iroh-policy.v1",
        policy.enabled == true,
        policy.host == "aspen1",
        policy.gc_immune_slot == true,
        policy.static_elf_required == true,
        policy.rescue_dir == "/var/lib/onixos-rescue",
        policy.staged_binary == "/var/lib/onixos-rescue/bin/onixos-rescue",
        policy.staged_fleet_registry == "/var/lib/onixos-rescue/etc/iroh-fleet.json",
        policy.staged_allowlist == "/var/lib/onixos-rescue/etc/allowlist.json",
        policy.source_binary == static_bin,
        policy.fleet_registry_path == "/etc/kiln/iroh-fleet.json",
        policy.alpn == "/onix/rescue/1",
        policy.udp_port == 9429,
        policy.transport_policy == "iroh_only",
        policy.unauthenticated_http_forbidden == true,

        # GC-immune tmpfiles & ReadOnlyPaths hardening (outside /nix/store)
        std.array.elem "d /var/lib/onixos-rescue 0750 root root -" enabled_no_fw.tmpfiles,
        std.array.elem "d /var/lib/onixos-rescue/bin 0750 root root -" enabled_no_fw.tmpfiles,
        std.array.elem "d /var/lib/onixos-rescue/etc 0750 root root -" enabled_no_fw.tmpfiles,
        std.array.elem "d /var/lib/onixos-rescue/state 0700 root root -" enabled_no_fw.tmpfiles,
        rescue_unit.sections.Service.ProtectSystem == "strict",
        std.array.elem "/var/lib/onixos-rescue/bin" rescue_unit.sections.Service.ReadOnlyPaths,
        std.array.elem "/var/lib/onixos-rescue/etc" rescue_unit.sections.Service.ReadOnlyPaths,
        rescue_unit.sections.Service.ReadWritePaths == ["/var/lib/onixos-rescue/state"],
        # ExecStart runs strictly from /var/lib/onixos-rescue (zero /nix/store runtime path, zero 0.0.0.0 HTTP)
        std.string.is_match "^/var/lib/onixos-rescue/bin/onixos-rescue " rescue_unit.sections.Service.ExecStart,
        !(std.string.contains "/nix/store" rescue_unit.sections.Service.ExecStart),
        !(std.string.contains "0.0.0.0" rescue_unit.sections.Service.ExecStart),
        std.string.contains "--alpn /onix/rescue/1" rescue_unit.sections.Service.ExecStart,
        std.string.contains "--transport-policy iroh_only" rescue_unit.sections.Service.ExecStart,
        std.string.contains "--bind-addr 192.168.1.239" scoped_rescue_unit.sections.Service.ExecStart,
        rescue_unit.sections.Unit.ConditionFileIsExecutable == "/var/lib/onixos-rescue/bin/onixos-rescue",
        !(std.record.has_field "ConditionPathIsExecutable" rescue_unit.sections.Unit),
        rescue_unit.sections.Unit.PartOf == ["onixos-rescue-sync.service"],
        rescue_unit.wanted_by == ["multi-user.target"],

        # Sync unit & pure Nushell sync helper (zero Python/bash, static ELF64 check, symlink dir guard)
        sync_unit.sections.Service.Type == "oneshot",
        sync_unit.sections.Service.Environment == ["ONIXOS_RESCUE_SOURCE_BIN=%{static_bin}"],
        sync_unit.wanted_by == ["multi-user.target"],
        std.string.contains "/etc/onix/bin/onixos-rescue-sync.nu" sync_unit.sections.Service.ExecStart,
        enabled_no_fw.files."onix/bin/onixos-rescue-sync.nu".mode == "0755",
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" sync_script,
        !(std.string.contains "python3" sync_script),
        !(std.string.contains "/bin/bash" sync_script),
        std.string.contains "assert_static_elf64" sync_script,
        std.string.contains "PT_INTERP dynamic linker" sync_script,
        std.string.contains "DT_NEEDED shared library dependency" sync_script,
        std.string.contains "DT_RPATH/DT_RUNPATH" sync_script,
        std.string.contains "missing DT_NULL" sync_script,
        std.string.contains "refusing symlinked rescue slot directory" sync_script,
        std.string.contains "onix.iroh-fleet.v1" sync_script,
        std.string.contains "onix.rescue-allowlist.v1" sync_script,
        std.string.contains "refusing to stage rescue slot with empty Ed25519 allowlist" sync_script,
        std.string.contains static_bin sync_script,
        std.string.contains sample_eid scoped.files."onix/bin/onixos-rescue-sync.nu".text,

        # Firewall: disabled by default, strictly LAN-interface-scoped UDP only when enabled (zero TCP)
        enabled_no_fw.firewall.allowed_tcp_ports == [],
        enabled_no_fw.firewall.allowed_udp_ports == [],
        scoped.firewall.interfaces.enp191s0.allowed_tcp_ports == [],
        scoped.firewall.interfaces.enp191s0.allowed_udp_ports == [9430],

        # Positive & negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_defaults),
        onix.testing.assert_ok (
          _validate_settings_impl (
            plain_defaults & {
              enable | force = true,
              rescue_source_bin = static_bin,
              bind_addr = "192.168.1.239",
              lan_interface = "enp191s0",
              open_firewall | force = true,
              allowed_endpoint_ids | force = [sample_eid],
            }
          )
        ),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { enable | force = true }))
          "requires an explicit static rescue_source_bin",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { open_firewall | force = true }))
          "requires explicit lan_interface",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { rescue_dir | force = "/nix/store/rescue" }))
          "outside /nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { rescue_dir | force = "/tmp/rescue" }))
          "outside /nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { rescue_dir | force = "/var/lib/../etc" }))
          "rescue_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { alpn | force = "/onix/http/1" }))
          "/onix/rescue/",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { transport_policy | force = "http" }))
          "iroh_only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { udp_port | force = 7782 }))
          "7782",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { bind_addr = "0.0.0.0" }))
          "0.0.0.0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { bind_addr = "100.110.43.11" }))
          "100.64.0.0/10",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { lan_interface = "tailscale0" }))
          "tailscale0",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { iroh_key_file | force = "/nix/store/bad-key" }))
          "outside /nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { iroh_key_file | force = "/run/secrets/bad-key" }))
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { rescue_source_bin = "/nix/store/00000000000000000000000000000000-bad/../bin/sh" }))
          "path traversal",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { allowed_endpoint_ids | force = ["not-a-hex-key"] }))
          "64-character lowercase hex",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { allowed_endpoint_ids | force = [sample_eid, sample_eid] }))
          "duplicates",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
