# Native Zero-Nix OnixOS `systemd-host` Swarm Worker Toolchain module.
#
# Provisions a complete Rust + C/C++ + Onix swarm worker toolchain directly on
# native OnixOS hosts (`aspen1`, `aspen2`, etc.) into `/run/current-system/sw/bin`
# with ZERO `nix` or `nix-store` binaries:
#   - `rust-minimal` (`rustc`, `cargo`, `rustfmt`, `clippy`, `rust-std`)
#   - `gcc` (`gcc`, `cc`, `g++`, `ld`)
#   - `mold` (fast linker)
#   - `pkg-config`
#   - `cairn`
#   - `lattice`
#   - `iroh-news`
#   - `herdr-core`
#
# Exports `CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER`, `CC`, and `PKG_CONFIG`
# via `output.host.environment` (`/etc/profile`) and a Fish conf.d drop-in so
# interactive and non-interactive swarm worker shells compile Rust crates out of
# the box without `nix develop`.
fun onix =>
  let is_safe_tool_value = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.is_match "^[A-Za-z0-9._/+:-]+$" v
    && !(std.string.is_match "(^|/)\\.\\.(/|$)" v)
  in
  let SafeToolValue =
    std.contract.from_predicate is_safe_tool_value
  in
  let shell_arg = fun word =>
    if std.string.is_match "^[A-Za-z0-9,._+:@%/-]+$" word then
      word
    else
      let escaped = std.string.replace "'" "'\\''" word in
      "'%{escaped}'"
  in
  let is_nix_tool = fun v =>
    std.is_string v
    && (
      v == "nix"
      || v == "nix-store"
      || std.string.is_match "(^|/)nix(-store)?$" v
    )
  in
  let _validate_settings_impl = fun cfg =>
    if !(is_safe_tool_value cfg.cargo_linker) then
      'Error { message = "swarm-worker-toolchain cargo_linker must be a non-empty safe executable name or path without '..'" }
    else if is_nix_tool cfg.cargo_linker then
      'Error { message = "swarm-worker-toolchain cargo_linker forbids nix/nix-store binaries" }
    else if !(is_safe_tool_value cfg.cc) then
      'Error { message = "swarm-worker-toolchain cc must be a non-empty safe executable name or path without '..'" }
    else if is_nix_tool cfg.cc then
      'Error { message = "swarm-worker-toolchain cc forbids nix/nix-store binaries" }
    else if !(is_safe_tool_value cfg.pkg_config) then
      'Error { message = "swarm-worker-toolchain pkg_config must be a non-empty safe executable name or path without '..'" }
    else if is_nix_tool cfg.pkg_config then
      'Error { message = "swarm-worker-toolchain pkg_config forbids nix/nix-store binaries" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/swarm-worker-toolchain",
        description = "Zero-Nix native OnixOS swarm worker toolchain: installs rust-minimal, gcc, mold, pkg-config, cairn, lattice, iroh-news, and herdr-core on PATH and exports Rust/C linker environment variables.",
        categories = ["build", "onixos", "toolchain", "swarm"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd-host toolchain packages and shell environment exports for autonomous swarm workers.",
          },
        ],
      },
      packages = [
        "cairn",
        "gcc",
        "herdr-core",
        "iroh-news",
        "lattice",
        "mold",
        "pkg-config",
        "rust-minimal",
      ],
      roles.host =
        {
          cargo_linker
            | doc "Linker executable exported via CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER."
            | SafeToolValue
            | default
            = "gcc",
          cc
            | doc "C compiler executable exported via CC."
            | SafeToolValue
            | default
            = "gcc",
          pkg_config
            | doc "pkg-config executable exported via PKG_CONFIG."
            | SafeToolValue
            | default
            = "pkg-config",
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let env_vars = {
        CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER = cfg.cargo_linker,
        CC = cfg.cc,
        PKG_CONFIG = cfg.pkg_config,
      }
      in
      let fish_env_lines =
        env_vars
        |> std.record.to_array
        |> std.array.map (fun entry => "set -gx %{entry.field} %{shell_arg entry.value}")
        |> std.string.join "\n"
      in
      {
        output.host = {
          packages = [
            p."rust-minimal",
            p.gcc,
            p.mold,
            p."pkg-config",
            p.cairn,
            p.lattice,
            p."iroh-news",
            p."herdr-core",
          ],
          environment = env_vars,
          files = {
            "fish/conf.d/swarm-worker-toolchain.fish".text =
              "# Fish does not read /etc/profile; export zero-Nix swarm worker toolchain settings.\n"
              ++ fish_env_lines
              ++ "\n",
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        cairn = "/nix/store/00000000000000000000000000000000-cairn",
        gcc = "/nix/store/00000000000000000000000000000000-gcc",
        "herdr-core" = "/nix/store/00000000000000000000000000000000-herdr-core",
        "iroh-news" = "/nix/store/00000000000000000000000000000000-iroh-news",
        lattice = "/nix/store/00000000000000000000000000000000-lattice",
        mold = "/nix/store/00000000000000000000000000000000-mold",
        "pkg-config" = "/nix/store/00000000000000000000000000000000-pkg-config",
        "rust-minimal" = "/nix/store/00000000000000000000000000000000-rust-minimal",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "swarm-worker-toolchain",
              role_name = 'host,
              instance_name = "swarm-worker-toolchain",
              machine_name = "aspen2",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let custom =
        run {
          cargo_linker | force = "mold",
          cc | force = "/run/current-system/sw/bin/gcc",
          pkg_config | force = "/run/current-system/sw/bin/pkg-config",
        }
      in
      let fish_conf = sample.files."fish/conf.d/swarm-worker-toolchain.fish".text in
      let plain_cfg = {
        cargo_linker = "gcc",
        cc = "gcc",
        pkg_config = "pkg-config",
      }
      in
      let has_forbidden_nix_pkg = fun pkg_name =>
        pkg_name == "nix"
        || pkg_name == "nix-store"
        || pkg_name == "onix-core-nix"
        || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
      in
      let has_forbidden_nix_store_pkg = fun store_path =>
        std.string.is_match "^/nix/store/[^-]+-nix($|[-_])" store_path
      in
      [
        # Positive: JSON-serializable defaults, declared packages, and PATH installation
        std.is_string (std.serialize 'Json plain_cfg),
        interface.packages
        == [
          "cairn",
          "gcc",
          "herdr-core",
          "iroh-news",
          "lattice",
          "mold",
          "pkg-config",
          "rust-minimal",
        ],
        sample.packages
        == [
          mock_packages."rust-minimal",
          mock_packages.gcc,
          mock_packages.mold,
          mock_packages."pkg-config",
          mock_packages.cairn,
          mock_packages.lattice,
          mock_packages."iroh-news",
          mock_packages."herdr-core",
        ],

        # Positive: strict zero-Nix invariant (no nix or nix-store package referenced)
        !(std.array.any has_forbidden_nix_pkg interface.packages),
        !(std.array.any has_forbidden_nix_store_pkg sample.packages),

        # Positive: Rust/C toolchain environment exports
        sample.environment.CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER == "gcc",
        sample.environment.CC == "gcc",
        sample.environment.PKG_CONFIG == "pkg-config",
        custom.environment.CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER == "mold",
        custom.environment.CC == "/run/current-system/sw/bin/gcc",
        custom.environment.PKG_CONFIG == "/run/current-system/sw/bin/pkg-config",

        # Positive: Fish conf.d exports and zero POSIX shell / nix references
        std.string.contains "set -gx CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER gcc" fish_conf,
        std.string.contains "set -gx CC gcc" fish_conf,
        std.string.contains "set -gx PKG_CONFIG pkg-config" fish_conf,
        !(std.string.contains "/bin/sh" fish_conf),
        !(std.string.contains "/bin/bash" fish_conf),
        !(std.string.contains "nix-store" fish_conf),

        # Positive & negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cargo_linker | force = "" }))
          "cargo_linker must be a non-empty safe executable",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cargo_linker | force = "gcc; rm -rf /" }))
          "cargo_linker must be a non-empty safe executable",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cargo_linker | force = "/usr/../bin/gcc" }))
          "cargo_linker must be a non-empty safe executable",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cargo_linker | force = "nix-store" }))
          "forbids nix/nix-store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { cc | force = "/run/current-system/sw/bin/nix" }))
          "forbids nix/nix-store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { pkg_config | force = "" }))
          "pkg_config must be a non-empty safe executable",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
