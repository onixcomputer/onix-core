# Native OnixOS service module for Mac Pro MLX-Vulkan OpenAI-compatible
# inference server (`mac-pro-mlx-serve.service`).
#
# Parity target: `machines/britton-mac-pro/mlx-serve.nix` on live
# `britton-mac-pro` (Apple M2 Ultra J180d, Honeykrisp Vulkan ICD at
# `/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json`, static
# `mlx-serve` UID 992 / GID 989, supplementary group `render` GID 303,
# closed device policy scoped to `/dev/dri/renderD128` and
# `/dev/dri/by-path/platform-406400000.gpu-render`).
#
# Pure Nickel + Nushell only (zero `.sh`/`.py` or POSIX shell scripts).
fun onix =>
  let credentials = import "../lib/credentials.ncl" in
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_dev_path = fun v =>
    std.is_string v
    && std.string.is_match "^/dev/[A-Za-z0-9._/@:+-]+$" v
    && !(credentials.has_path_traversal v)
  in
  let is_abs_non_root_path = fun v =>
    std.is_string v
    && std.string.is_match "^/[A-Za-z0-9._/@:+-]+$" v
    && v != "/"
    && !(credentials.has_path_traversal v)
  in
  let is_safe_arg = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.is_match "^[A-Za-z0-9._:/=+-]+$" v
  in
  let _validate_settings_impl = fun cfg =>
    let env_check =
      if cfg.environment_file == null then
        'Ok
      else
        credentials.validate_non_store_secret_path "mac-pro-mlx-serve environment_file" cfg.environment_file
    in
    if !(std.is_number cfg.uid) || cfg.uid == 0 then
      'Error {
        message = "mac-pro-mlx-serve: uid must be an unprivileged non-zero UID",
      }
    else if !(std.is_number cfg.gid) || cfg.gid == 0 then
      'Error {
        message = "mac-pro-mlx-serve: gid must be an unprivileged non-zero GID",
      }
    else if !(std.is_number cfg.render_gid) || cfg.render_gid == 0 then
      'Error {
        message = "mac-pro-mlx-serve: render_gid must be a non-zero GID",
      }
    else if !(is_abs_non_root_path cfg.state_dir) || std.string.is_match "^/nix/store(/|$)" cfg.state_dir then
      'Error {
        message = "mac-pro-mlx-serve: state_dir must be a non-root, non-/nix/store absolute path without '..'",
      }
    else if !(is_dev_path cfg.gpu_render_node) then
      'Error {
        message = "mac-pro-mlx-serve: gpu_render_node must be an absolute /dev/... path without '..'",
      }
    else if !(is_dev_path cfg.gpu_render_by_path) then
      'Error {
        message = "mac-pro-mlx-serve: gpu_render_by_path must be an absolute /dev/... path without '..'",
      }
    else if !(is_abs_non_root_path cfg.vulkan_icd_path) then
      'Error {
        message = "mac-pro-mlx-serve: vulkan_icd_path must be a non-root absolute path without '..'",
      }
    else if env_check != 'Ok then
      env_check
    else if !(std.is_array cfg.extra_args) || !(std.array.all is_safe_arg cfg.extra_args) then
      'Error {
        message = "mac-pro-mlx-serve: extra_args entries must be non-empty shell-safe arguments",
      }
    else
      'Ok
  in
  let NullOrNonStoreSecretPath =
    std.contract.custom (fun label v =>
      if v == null then
        'Ok v
      else
        credentials.validate_non_store_secret_path "environment_file" v
        |> match {
          'Ok => 'Ok v,
          'Error e =>
            label
            |> std.contract.label.with_message e.message
            |> std.contract.blame,
        }
    )
  in
  let UnprivilegedId =
    std.contract.custom (fun label v =>
      if std.is_number v && v > 0 && std.number.is_integer v then
        'Ok v
      else
        label
        |> std.contract.label.with_message "expected a positive unprivileged numeric UID/GID"
        |> std.contract.blame
    )
  in
  let DevPath =
    std.contract.custom (fun label v =>
      if is_dev_path v then
        'Ok v
      else
        label
        |> std.contract.label.with_message "expected an absolute /dev/... path without '..'"
        |> std.contract.blame
    )
  in
  let SafeArg =
    std.contract.custom (fun label v =>
      if is_safe_arg v then
        'Ok v
      else
        label
        |> std.contract.label.with_message "expected a non-empty shell-safe argument"
        |> std.contract.blame
    )
  in
  let render_preflight_script = fun p cfg =>
    m%"
      #!%{p.nushell}/bin/nu
      # Preflight verification for Mac Pro MLX-Vulkan inference server.
      # Ensures the Asahi GPU render node and Honeykrisp Vulkan ICD are present
      # before launching mac-pro-mlx-serve.

      let render_node = %{nu_quote cfg.gpu_render_node}
      let render_by_path = %{nu_quote cfg.gpu_render_by_path}
      let vulkan_icd = %{nu_quote cfg.vulkan_icd_path}

      if not ($render_node | path exists) {
        error make { msg: $"mac-pro-mlx-serve: missing GPU render node ($render_node)" }
      }
      if not ($render_by_path | path exists) {
        error make { msg: $"mac-pro-mlx-serve: missing GPU platform render symlink ($render_by_path)" }
      }
      if not ($vulkan_icd | path exists) {
        error make { msg: $"mac-pro-mlx-serve: missing Honeykrisp Vulkan ICD ($vulkan_icd)" }
      }
    "%
  in
  let host_impl = fun args =>
    let cfg = args.settings in
    let _validated =
      _validate_settings_impl cfg
      |> match {
        'Ok => true,
        'Error e => std.fail_with e.message,
      }
    in
    let p = args.package_paths in
    let preflight_script = render_preflight_script p cfg in
    let extra_args_str =
      if cfg.extra_args == [] then
        ""
      else
        " " ++ (std.string.join " " cfg.extra_args)
    in
    let creds_mode =
      if std.record.has_field "credentials_mode" cfg then cfg.credentials_mode else 'artifact
    in
    let creds_socket =
      if std.record.has_field "credentials_socket" cfg then cfg.credentials_socket else credentials.default_socket_path
    in
    let is_socket_mode = creds_mode == 'socket in
    let env_file_section =
      if cfg.environment_file == null then
        {}
      else if is_socket_mode then
        {
          LoadCredential = [
            (credentials.bind_credential creds_mode creds_socket "override-env" cfg.environment_file).directive,
          ],
        }
      else
        let prefix = if cfg.environment_file_optional then "-" else "" in
        { EnvironmentFile = "%{prefix}%{cfg.environment_file}" }
    in
    let unit_wants_section =
      if is_socket_mode then
        { Wants = [credentials.socket_unit_name] }
      else
        {}
    in
    let credential_decls =
      if cfg.environment_file == null then
        {}
      else
        credentials.output_artifacts_for_mode creds_mode onix [{ path = cfg.environment_file, secret = true }]
    in
    let cpu_affinity_section =
      if std.record.has_field "cpu_affinity" cfg && cfg.cpu_affinity != null then
        { CPUAffinity = cfg.cpu_affinity }
      else
        {}
    in
    let residency_mode =
      if std.record.has_field "residency_mode" cfg then cfg.residency_mode else "on-demand"
    in
    let idle_eviction_seconds =
      if std.record.has_field "idle_eviction_seconds" cfg then cfg.idle_eviction_seconds else 900
    in
    let stage1_gpu_budget_gib =
      if std.record.has_field "stage1_gpu_budget_gib" cfg then cfg.stage1_gpu_budget_gib else 62
    in
    let stage2_uma_budget_gib =
      if std.record.has_field "stage2_uma_budget_gib" cfg then cfg.stage2_uma_budget_gib else 170
    in
    let amx_cpu_budget_gib =
      if std.record.has_field "amx_cpu_budget_gib" cfg then cfg.amx_cpu_budget_gib else 128
    in
    let max_context =
      if std.record.has_field "max_context" cfg then cfg.max_context else 131072
    in
    let max_tokens =
      if std.record.has_field "max_tokens" cfg then cfg.max_tokens else 16384
    in
    let residency_env_section = {
      Environment = [
        "MLX_SERVE_RESIDENCY_MODE=%{residency_mode}",
        "MLX_SERVE_IDLE_EVICT_SECONDS=%{std.to_string idle_eviction_seconds}",
        "MLX_SERVE_STAGE1_GPU_BUDGET_GIB=%{std.to_string stage1_gpu_budget_gib}",
        "MLX_SERVE_STAGE2_UMA_BUDGET_GIB=%{std.to_string stage2_uma_budget_gib}",
        "MLX_SERVE_AMX_CPU_BUDGET_GIB=%{std.to_string amx_cpu_budget_gib}",
        "MLX_SERVE_SYSTEM_RAM_GIB=192",
        "MLX_SERVE_MAX_CONTEXT=%{std.to_string max_context}",
        "MLX_SERVE_MAX_TOKENS=%{std.to_string max_tokens}",
      ],
    }
    in
    let state_dir_name =
      let parts = std.string.split "/" cfg.state_dir in
      std.array.last parts
    in
    {
      output =
        {
          host = {
            packages = [p."mac-pro-mlx-serve", p."graphics-drivers", p.nushell],
            groups = {
              "%{cfg.group}" = { gid = cfg.gid },
              render = { gid = cfg.render_gid },
            },
            users."%{cfg.user}" = {
              uid = cfg.uid,
              group = cfg.group,
              extra_groups = ["render"],
              description = "Mac Pro MLX-Vulkan inference server user",
              home = cfg.state_dir,
            },
            tmpfiles = [
              "L+ /run/opengl-driver - - - - %{p."graphics-drivers"}",
              "d %{cfg.state_dir} 0750 %{cfg.user} %{cfg.group} -",
            ],
            udev_rules."99-asahi-gpu.rules" = m%"
              # Apple Silicon Asahi DRM render node access for mlx-serve (render GID %{std.to_string cfg.render_gid}).
              SUBSYSTEM=="drm", KERNEL=="card[0-9]*", GROUP="video", MODE="0660"
              SUBSYSTEM=="drm", KERNEL=="renderD[0-9]*", GROUP="render", MODE="0666"
            "%,
            files."mac-pro-mlx-serve/preflight.nu" = {
              text = preflight_script,
              mode = "0755",
            },
            units."mac-pro-mlx-serve.service" = {
              sections = {
                Unit =
                  {
                    Description = "Mac Pro MLX-Vulkan OpenAI-compatible inference server",
                    After = credentials.append_unit_dep creds_mode ["local-fs.target", "systemd-tmpfiles-setup.service"],
                  }
                  & unit_wants_section,
                Service =
                  {
                    Type = "simple",
                    User = cfg.user,
                    Group = cfg.group,
                    SupplementaryGroups = ["render"],
                    StateDirectory = state_dir_name,
                    StateDirectoryMode = "0750",
                    WorkingDirectory = cfg.state_dir,
                    ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/mac-pro-mlx-serve/preflight.nu",
                    ExecStart = "%{p."mac-pro-mlx-serve"}/bin/mac-pro-mlx-serve%{extra_args_str}",
                    Restart = "on-failure",
                    RestartSec = "5s",
                    TimeoutStartSec = "180s",
                    TimeoutStopSec = "30s",
                    NoNewPrivileges = "true",
                    PrivateDevices = "false",
                    DevicePolicy = "closed",
                    DeviceAllow = [
                      "%{cfg.gpu_render_node} rw",
                      "%{cfg.gpu_render_by_path} rw",
                    ],
                    PrivateTmp = "true",
                    ProtectSystem = "strict",
                    ProtectHome = "true",
                    ProtectClock = "true",
                    ProtectHostname = "true",
                    ProtectKernelLogs = "true",
                    ProtectKernelModules = "true",
                    ProtectKernelTunables = "true",
                    ProtectControlGroups = "true",
                    RemoveIPC = "true",
                    RestrictAddressFamilies = ["AF_INET", "AF_UNIX"],
                    RestrictNamespaces = "true",
                    RestrictRealtime = "true",
                    RestrictSUIDSGID = "true",
                    CapabilityBoundingSet = "",
                    LockPersonality = "true",
                    SystemCallArchitectures = "native",
                    UMask = "0027",
                  }
                  & env_file_section
                  & cpu_affinity_section
                  & residency_env_section,
              },
              wanted_by = ["multi-user.target"],
            },
          },
        }
        & credential_decls,
    }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/mac-pro-mlx-serve",
        description = "Apple Silicon Mac Pro MLX-Vulkan OpenAI-compatible inference server with Honeykrisp Vulkan ICD and closed GPU device sandboxing.",
        categories = ["AI/ML", "Inference", "apple-silicon"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Native OnixOS systemd-host port of machines/britton-mac-pro/mlx-serve.nix.",
          },
        ],
      },
      packages = [
        "graphics-drivers",
        "mac-pro-mlx-serve",
        "nushell",
      ],
      roles.host = {
        user
          | doc "Unprivileged system user running mac-pro-mlx-serve."
          | onix.UnixName
          | default
          = "mlx-serve",
        group
          | doc "Primary group for mac-pro-mlx-serve."
          | onix.UnixName
          | default
          = "mlx-serve",
        uid
          | doc "Static UID matching live britton-mac-pro mlx-serve (992)."
          | UnprivilegedId
          | default
          = 992,
        gid
          | doc "Static GID matching live britton-mac-pro mlx-serve (989)."
          | UnprivilegedId
          | default
          = 989,
        render_gid
          | doc "Static GID of the render group owning /dev/dri/renderD128 (303)."
          | UnprivilegedId
          | default
          = 303,
        state_dir
          | doc "Persistent state directory for mac-pro-mlx-serve."
          | String
          | default
          = "/var/lib/mac-pro-mlx-serve",
        environment_file
          | doc "Optional runtime override environment file (rejects /nix/store, /run/secrets, and '..')."
          | NullOrNonStoreSecretPath
          | default
          = "/var/lib/mac-pro-mlx-serve/override.env",
        environment_file_optional
          | doc "Prefix EnvironmentFile with '-' so startup succeeds when override.env is absent."
          | Bool
          | default
          = true,
        gpu_render_node
          | doc "Primary DRM render device node allowed through DevicePolicy=closed."
          | DevPath
          | default
          = "/dev/dri/renderD128",
        gpu_render_by_path
          | doc "Platform by-path DRM render symlink for the Apple Silicon GPU."
          | DevPath
          | default
          = "/dev/dri/by-path/platform-406400000.gpu-render",
        vulkan_icd_path
          | doc "Honeykrisp Vulkan ICD JSON path verified during preflight."
          | String
          | default
          = "/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json",
        extra_args
          | doc "Optional extra CLI arguments passed to mac-pro-mlx-serve."
          | Array SafeArg
          | default
          = [],
        credentials_mode
          | doc "Credential delivery mode: 'artifact (Clan /run/artifacts/...) or 'socket (live onix-creds-agent AF_UNIX socket with zero Clan vars)."
          | credentials.CredentialsMode
          | default
          = 'artifact,
        credentials_socket
          | doc "AF_UNIX socket path for systemd LoadCredential= when credentials_mode == 'socket."
          | credentials.NonStoreSecretPath
          | default
          = "/run/onix-creds/socket",
        cpu_affinity
          | doc "Optional systemd CPUAffinity= list (e.g. '4-11 16-23' to pin inference to M2 Ultra Avalanche P-cores)."
          | default
          = null,
        residency_mode
          | doc "Dynamic model residency policy (on-demand unlocks multi-model registry beyond Qwen3-4B-4bit)."
          | onix.NonEmptyString
          | default
          = "on-demand",
        idle_eviction_seconds
          | doc "Idle timeout in seconds before reaping isolated on-demand MLX model workers."
          | onix.PositiveInteger
          | default
          = 900,
        stage1_gpu_budget_gib
          | doc "Stage 1 Honeykrisp G14D GPU memory budget in GiB."
          | onix.PositiveInteger
          | default
          = 62,
        stage2_uma_budget_gib
          | doc "Stage 2 Aurora Borealis G14D UMA memory budget in GiB (heap_memory_percent=90)."
          | onix.PositiveInteger
          | default
          = 170,
        amx_cpu_budget_gib
          | doc "Apple AMX / Avalanche P-core CPU spillover memory budget in GiB (out of 192 GiB RAM)."
          | onix.PositiveInteger
          | default
          = 128,
        max_context
          | doc "Default maximum context window for dynamic MLX models."
          | onix.PositiveInteger
          | default
          = 131072,
        max_tokens
          | doc "Default maximum generation tokens for dynamic MLX models."
          | onix.PositiveInteger
          | default
          = 16384,
      },
    },

    impl = host_impl,

    tests | not_exported =
      let mock_pkgs = {
        "graphics-drivers" = "/nix/store/00000000000000000000000000000000-graphics-drivers",
        "mac-pro-mlx-serve" = "/nix/store/00000000000000000000000000000000-mac-pro-mlx-serve",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let plain_cfg = {
        user = "mlx-serve",
        group = "mlx-serve",
        uid = 992,
        gid = 989,
        render_gid = 303,
        state_dir = "/var/lib/mac-pro-mlx-serve",
        environment_file = "/var/lib/mac-pro-mlx-serve/override.env",
        environment_file_optional = true,
        gpu_render_node = "/dev/dri/renderD128",
        gpu_render_by_path = "/dev/dri/by-path/platform-406400000.gpu-render",
        vulkan_icd_path = "/run/opengl-driver/share/vulkan/icd.d/asahi_icd.aarch64.json",
        extra_args = [],
      }
      in
      let run = fun overrides =>
        (
          host_impl (
            onix.testing.mock_args {
              service = "mac-pro-mlx-serve",
              role_name = 'host,
              instance_name = "mac-pro-mlx-serve",
              machine_name = "britton-mac-pro",
              settings = plain_cfg & overrides,
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let out = run {} in
      let host = out.host in
      let unit = host.units."mac-pro-mlx-serve.service" in
      let svc = unit.sections.Service in
      let pre_nu = host.files."mac-pro-mlx-serve/preflight.nu".text in
      let artifact_out = run { environment_file | force = "/run/artifacts/mlx-serve/override.env" } in
      let all_file_keys = std.record.fields host.files in
      [
        # Positive: credential audit & pure Nushell (zero .sh/.py or POSIX shell)
        credentials.assert_no_dangling_credentials out,
        credentials.assert_no_dangling_credentials artifact_out,
        artifact_out.artifacts."mlx-serve".files."override.env".secret == true,
        !(all_file_keys |> std.array.any (fun k => std.string.is_match "\\.(sh|py)$" k)),
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" pre_nu,
        !(std.string.contains "/bin/sh" pre_nu),
        !(std.string.contains "/bin/bash" pre_nu),

        # Positive: static live UID/GID parity (992/989/render=303) & opengl-driver tmpfiles
        host.users."mlx-serve".uid == 992,
        host.users."mlx-serve".group == "mlx-serve",
        host.users."mlx-serve".extra_groups == ["render"],
        host.groups."mlx-serve".gid == 989,
        host.groups.render.gid == 303,
        std.array.elem "L+ /run/opengl-driver - - - - /nix/store/00000000000000000000000000000000-graphics-drivers" host.tmpfiles,

        # Positive: service unit & GPU device sandboxing parity
        unit.wanted_by == ["multi-user.target"],
        svc.Type == "simple",
        svc.User == "mlx-serve",
        svc.Group == "mlx-serve",
        svc.SupplementaryGroups == ["render"],
        svc.StateDirectory == "mac-pro-mlx-serve",
        svc.StateDirectoryMode == "0750",
        svc.WorkingDirectory == "/var/lib/mac-pro-mlx-serve",
        svc.EnvironmentFile == "-/var/lib/mac-pro-mlx-serve/override.env",
        svc.ExecStartPre == "/nix/store/00000000000000000000000000000000-nushell/bin/nu --no-config-file /etc/mac-pro-mlx-serve/preflight.nu",
        svc.ExecStart == "/nix/store/00000000000000000000000000000000-mac-pro-mlx-serve/bin/mac-pro-mlx-serve",
        svc.DevicePolicy == "closed",
        svc.PrivateDevices == "false",
        svc.DeviceAllow == ["/dev/dri/renderD128 rw", "/dev/dri/by-path/platform-406400000.gpu-render rw"],
        svc.ProtectSystem == "strict",
        svc.NoNewPrivileges == "true",
        svc.CapabilityBoundingSet == "",
        svc.RestrictAddressFamilies == ["AF_INET", "AF_UNIX"],
        svc.UMask == "0027",
        std.array.elem "MLX_SERVE_RESIDENCY_MODE=on-demand" svc.Environment,
        std.array.elem "MLX_SERVE_STAGE1_GPU_BUDGET_GIB=62" svc.Environment,
        std.array.elem "MLX_SERVE_STAGE2_UMA_BUDGET_GIB=170" svc.Environment,
        std.array.elem "MLX_SERVE_AMX_CPU_BUDGET_GIB=128" svc.Environment,
        std.array.elem "MLX_SERVE_MAX_CONTEXT=131072" svc.Environment,

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { uid | force = 0 }))
          "unprivileged",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { gid | force = 0 }))
          "unprivileged",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { environment_file | force = "/nix/store/abc/override.env" }))
          "/nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { environment_file | force = "/run/secrets/mlx/override.env" }))
          "/run/secrets",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { environment_file | force = "/var/lib/../etc/shadow" }))
          "path traversal '..'",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { gpu_render_node | force = "/tmp/not-a-dev" }))
          "/dev/...",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
