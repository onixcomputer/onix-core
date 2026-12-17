# Native Zero-Nix OnixOS `systemd-host` Coding Agents & Desktop Suite module.
#
# Provisions the complete AI coding-agent and Antigravity desktop suite directly
# into `/run/current-system/sw` with ZERO `nix` or `nix-store` binaries:
#   - `antigravity-cli` (`agy`)
#   - `antigravity-hub` (`antigravity` desktop app + `.desktop` + `antigravity://` handler)
#   - `antigravity-second` and `agy-second` secondary-profile launchers
#   - `claude-code` (`claude`)
#   - `codex` (`codex`, `codex-code-mode-host`)
#   - `hermes-agent` (`hermes`)
#   - `opencode` (`opencode`)
#   - Rex OSC 7501 agent hooks (`agy-rex-osc7501-setup`, `claude-rex-osc7501-setup`,
#     `codex-rex-osc7501-setup`, `gemini-rex-osc7501-setup`, `rex-osc7501-hook`)
#
# Packages can be populated either from the pinned host package index or built
# natively via Mantle using `onixos/packages/llm-agents/*.ncl` and refreshed
# through the Lattice DAG `onixos/workflows/update-llm-agents.ncl`.
fun onix =>
  let _validate_settings_impl = fun cfg =>
    if
      !(
        cfg.install_antigravity_cli
        || cfg.install_antigravity_hub
        || cfg.install_antigravity_second
        || cfg.install_claude_code
        || cfg.install_codex
        || cfg.install_hermes
        || cfg.install_opencode
        || cfg.install_rex_osc7501_helpers
      )
    then
      'Error { message = "llm-agents: at least one agent package toggle must be enabled" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/llm-agents",
        description = "Native zero-Nix OnixOS coding agent suite (agy, Antigravity desktop app, Claude Code, Codex, Hermes, OpenCode, and Rex OSC 7501 hooks).",
        categories = ["ai", "agents", "desktop", "onixos"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Installs prebuilt or Mantle-built coding agent binaries and desktop entries into the OnixOS systemd-host system profile.",
          },
        ],
      },
      packages = [
        "agy-rex-osc7501-setup",
        "agy-second",
        "antigravity-cli",
        "antigravity-hub",
        "antigravity-second",
        "claude-code",
        "claude-rex-osc7501-setup",
        "codex",
        "codex-rex-osc7501-setup",
        "gemini-rex-osc7501-setup",
        "hermes-agent",
        "opencode",
        "rex-osc7501-hook",
      ],
      roles.host =
        {
          install_antigravity_cli
            | doc "Install Google Antigravity CLI (`agy`)."
            | Bool
            | default
            = true,
          install_antigravity_hub
            | doc "Install Google Antigravity desktop app (`antigravity`, `.desktop`, `antigravity://`)."
            | Bool
            | default
            = true,
          install_antigravity_second
            | doc "Install secondary-profile Antigravity wrappers (`antigravity-second`, `agy-second`)."
            | Bool
            | default
            = true,
          install_claude_code
            | doc "Install Anthropic Claude Code CLI (`claude`)."
            | Bool
            | default
            = true,
          install_codex
            | doc "Install OpenAI Codex CLI (`codex`, `codex-code-mode-host`)."
            | Bool
            | default
            = true,
          install_hermes
            | doc "Install Hermes agent CLI (`hermes`)."
            | Bool
            | default
            = true,
          install_opencode
            | doc "Install OpenCode CLI (`opencode`)."
            | Bool
            | default
            = true,
          install_rex_osc7501_helpers
            | doc "Install Rex OSC 7501 terminal integration hooks for coding agents."
            | Bool
            | default
            = true,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let pkgs =
        (if cfg.install_antigravity_cli then [p."antigravity-cli"] else [])
        @ (if cfg.install_antigravity_hub then [p."antigravity-hub"] else [])
        @ (if cfg.install_antigravity_second then [p."antigravity-second", p."agy-second"] else [])
        @ (if cfg.install_claude_code then [p."claude-code"] else [])
        @ (if cfg.install_codex then [p.codex] else [])
        @ (if cfg.install_hermes then [p."hermes-agent"] else [])
        @ (if cfg.install_opencode then [p.opencode] else [])
        @ (
          if cfg.install_rex_osc7501_helpers then
            [
              p."agy-rex-osc7501-setup",
              p."claude-rex-osc7501-setup",
              p."codex-rex-osc7501-setup",
              p."gemini-rex-osc7501-setup",
              p."rex-osc7501-hook",
            ]
          else
            []
        )
      in
      {
        output.host = {
          packages = pkgs,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages =
        interface.packages
        |> std.array.map (fun name => { field = name, value = "/nix/store/00000000000000000000000000000000-%{name}" })
        |> std.record.from_array
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "llm-agents",
              role_name = 'host,
              instance_name = "llm-agents",
              machine_name = "aspen3",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let cli_only =
        run {
          install_antigravity_hub | force = false,
          install_antigravity_second | force = false,
          install_hermes | force = false,
          install_opencode | force = false,
          install_rex_osc7501_helpers | force = false,
        }
      in
      let plain_cfg = {
        install_antigravity_cli = true,
        install_antigravity_hub = true,
        install_antigravity_second = true,
        install_claude_code = true,
        install_codex = true,
        install_hermes = true,
        install_opencode = true,
        install_rex_osc7501_helpers = true,
      }
      in
      let all_disabled = {
        install_antigravity_cli = false,
        install_antigravity_hub = false,
        install_antigravity_second = false,
        install_claude_code = false,
        install_codex = false,
        install_hermes = false,
        install_opencode = false,
        install_rex_osc7501_helpers = false,
      }
      in
      let has_nix_pkg = fun pkg_name =>
        pkg_name == "nix"
        || pkg_name == "nix-store"
        || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
      in
      [
        std.is_string (std.serialize 'Json plain_cfg),
        !(std.array.any has_nix_pkg interface.packages),
        std.array.length sample.packages == 13,
        std.array.elem mock_packages."antigravity-cli" sample.packages,
        std.array.elem mock_packages."antigravity-hub" sample.packages,
        std.array.elem mock_packages."claude-code" sample.packages,
        std.array.elem mock_packages.codex sample.packages,
        std.array.elem mock_packages."hermes-agent" sample.packages,
        std.array.elem mock_packages.opencode sample.packages,
        std.array.elem mock_packages."rex-osc7501-hook" sample.packages,
        std.array.length cli_only.packages == 3,
        !(std.array.elem mock_packages."antigravity-hub" cli_only.packages),
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains (_validate_settings_impl all_disabled) "at least one agent package toggle",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
