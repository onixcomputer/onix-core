# Native OnixOS service module for `onix-noble-qwen3-serve` — 100% Noble-compiled,
# Lean-4.35-admitted `.npkg` v3 + `NFAT` v3 SPIR-V 1.5 Qwen3-4B-4bit Borealis server
# (zero Python, zero MLX, zero llama.cpp) on Apple M2 Ultra (`britton-mac-pro`).
fun onix =>
  let host_impl = fun args =>
    let cfg = args.settings in
    let p = args.package_paths in
    let pkg_bin = "%{p."onix-noble-qwen3-serve"}/bin/onix-noble-qwen3-serve" in
    let nu_bin = "%{p.nushell}/bin/nu" in
    let unit_name = "%{args.instance_name}.service" in
    let exec_rel_path = "noble/exec-%{args.instance_name}.nu" in
    let exec_abs_path = "/etc/%{exec_rel_path}" in
    let exec_noble_nu =
      if cfg.require_mantle_store_exec then
        m%"
#!/run/noble-mantle/nu
# Pure-Nushell FAIL-CLOSED /mantle/store full-closure launcher for onix-noble-qwen3-serve.
# Refuses silent fallback to /nix/store when require_mantle_store_exec = true.
const SRC_BIN = "%{pkg_bin}"
const SRC_NU_DIR = "%{p.nushell}/bin"
const SRC_VK_ICD = "%{cfg.vulkan_icd_file}"
const SRC_DRIRC = "%{cfg.drirc_dir}"
const SRC_VK_LIB = "%{cfg.vulkan_loader_lib}"

def to-mantle [p: string]: nothing -> string {
  $p | str replace "/nix/store/" "/mantle/store/"
}

def --wrapped main [...rest: string] {
  let target = (to-mantle $SRC_BIN)
  let nu_dir = (to-mantle $SRC_NU_DIR)
  let vk_icd = (to-mantle $SRC_VK_ICD)
  let drirc = (to-mantle $SRC_DRIRC)
  let vk_lib = (to-mantle $SRC_VK_LIB)
  for req in [$target, $nu_dir, $vk_icd, $drirc, $vk_lib] {
    if (not ($req | str starts-with "/mantle/store/")) or ($req | str contains "..") or (not ($req | path exists)) {
      error make { msg: $"FAIL-CLOSED: required /mantle/store closure path missing at ($req) [silent /nix/store fallback forbidden]" }
    }
  }
  $env.PATH = [$nu_dir]
  $env.VK_DRIVER_FILES = $vk_icd
  $env.DRIRC_CONFIGDIR = $drirc
  $env.LD_LIBRARY_PATH = $vk_lib
  $env.VK_LOADER_LAYERS_DISABLE = "~all~"
  $env.NODEVICE_SELECT = "1"
  exec $target ...$rest
}
"%
      else
        m%"
#!%{nu_bin}
# Pure-Nushell /mantle/store preferred launcher for onix-noble-qwen3-serve.
def --wrapped main [fallback: string, ...rest: string] {
  let store_base = ($fallback | path dirname | path dirname | path basename)
  let relocated = $"/mantle/store/($store_base)/bin/onix-noble-qwen3-serve"
  if ($store_base | is-not-empty) and (not ($store_base | str contains "..")) and ($relocated | path exists) {
    exec $relocated ...$rest
  } else {
    exec $fallback ...$rest
  }
}
"%
    in
    let model_flag = if cfg.use_noble_model then "--noble-model %{cfg.model_id}" else "--model-dir %{cfg.model_dir}" in
    let draft_flag =
      if cfg.noble_draft_model != "" then
        " --noble-draft-model %{cfg.noble_draft_model}"
      else if cfg.draft_model_dir != "" then
        " --draft-model-dir %{cfg.draft_model_dir}"
      else
        ""
    in
    let spec_k_env =
      if cfg.spec_draft_k > 0 then
        ["NOBLE_SPEC_DRAFT_K=%{std.to_string cfg.spec_draft_k}"]
      else
        []
    in
    let unit_section =
      if cfg.require_mantle_store_exec then
        {
          Description = "Noble .npkg v3 + Native Noble Store + 81x3=243 Universal GPU NFAT v3 (SPIR-V/Metal 3.1/Blackwell PTX 8.8) Lean-4.35-admitted server (%{cfg.model_id})",
          After = ["local-fs.target", "systemd-tmpfiles-setup.service", "noble-mantle-relocate.service"],
          Requires = ["noble-mantle-relocate.service"],
          Before = ["mesh-llm-mesh-llm-private-inference.service"],
        }
      else
        {
          Description = "Noble .npkg v3 + Native Noble Store + 81x3=243 Universal GPU NFAT v3 (SPIR-V/Metal 3.1/Blackwell PTX 8.8) Lean-4.35-admitted server (%{cfg.model_id})",
          After = ["local-fs.target", "systemd-tmpfiles-setup.service"],
          Before = ["mesh-llm-mesh-llm-private-inference.service"],
        }
    in
    let service_env =
      (
        if cfg.require_mantle_store_exec then
          [
            "VK_LOADER_LAYERS_DISABLE=~all~",
            "NODEVICE_SELECT=1",
            "MESA_SHADER_CACHE_DIR=%{cfg.state_dir}/mesa-cache",
          ]
        else
          [
            "VK_DRIVER_FILES=%{cfg.vulkan_icd_file}",
            "DRIRC_CONFIGDIR=%{cfg.drirc_dir}",
            "LD_LIBRARY_PATH=%{cfg.vulkan_loader_lib}",
            "VK_LOADER_LAYERS_DISABLE=~all~",
            "NODEVICE_SELECT=1",
            "MESA_SHADER_CACHE_DIR=%{cfg.state_dir}/mesa-cache",
          ]
      )
      @ spec_k_env
    in
    let exec_start =
      if cfg.require_mantle_store_exec then
        "/run/noble-mantle/nu --no-config-file %{exec_abs_path} --noble-store-dir %{cfg.noble_store_dir} %{model_flag}%{draft_flag} --bind %{cfg.bind_addr} --model-id %{cfg.model_id} --max-seq %{std.to_string cfg.max_seq} --kv-quant %{cfg.kv_quant} --kv-cache-dir %{cfg.state_dir}/kv-cache/%{args.instance_name}"
      else
        "%{nu_bin} --no-config-file %{exec_abs_path} %{pkg_bin} --noble-store-dir %{cfg.noble_store_dir} %{model_flag}%{draft_flag} --bind %{cfg.bind_addr} --model-id %{cfg.model_id} --max-seq %{std.to_string cfg.max_seq} --kv-quant %{cfg.kv_quant} --kv-cache-dir %{cfg.state_dir}/kv-cache/%{args.instance_name}"
    in
    {
      output.host = {
        packages = [p."onix-noble-qwen3-serve", p.nushell],
        files."%{exec_rel_path}" = {
          text = exec_noble_nu,
          mode = "0755",
        },
        units."%{unit_name}" = {
          sections = {
            Unit = unit_section,
            Service = {
              Type = "simple",
              User = cfg.user,
              Group = cfg.group,
              SupplementaryGroups = ["render"],
              WorkingDirectory = cfg.state_dir,
              CPUAffinity = cfg.cpu_affinity,
              Environment = service_env,
              ReadWritePaths = [
                "%{cfg.state_dir}/mesa-cache",
                "%{cfg.state_dir}/kv-cache",
              ],
              ExecStart = exec_start,
              Restart = "on-failure",
              RestartSec = "5s",
              TimeoutStartSec = "300s",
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
            },
          },
          wanted_by = ["multi-user.target"],
        },
      },
    }
  in
  ({
    interface = {
      manifest = {
        name = "onix-core/noble-qwen3-serve",
        description = "100% Noble .npkg v3 + NFAT v3 Lean-4.35-admitted Qwen3-4B-4bit Borealis inference server.",
        categories = ["AI/ML", "Inference", "apple-silicon", "noble-lang"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Apple M2 Ultra Borealis Vulkan + AMX v2 Noble PCC inference service.",
          },
        ],
      },
      packages = ["onix-noble-qwen3-serve", "nushell"],
      roles.host = {
        user | onix.UnixName | default = "mlx-serve",
        group | onix.UnixName | default = "mlx-serve",
        state_dir | String | default = "/var/lib/noble-qwen3-serve",
        noble_store_dir | String | default = "/var/lib/noble-store",
        bundle_dir | String | default = "/var/lib/noble-qwen3-serve/bundle",
        use_noble_model | Bool | default = true,
        require_mantle_store_exec | Bool | default = true,
        model_dir | String | default = "",
        noble_draft_model | String | default = "",
        draft_model_dir | String | default = "",
        spec_draft_k | Number | default = 0,
        bind_addr | String | default = "127.0.0.1:13306",
        model_id | String | default = "noble/qwen3-4b-4bit",
        max_seq | Number | default = 4096,
        kv_quant | String | default = "q4",
        cpu_affinity | String | default = "4-11 16-23",
        gpu_render_node | String | default = "/dev/dri/renderD128",
        gpu_render_by_path | String | default = "/dev/dri/by-path/platform-406400000.gpu-render",
        vulkan_icd_file | String | default = "/nix/store/2kf2dg0gaaff8w22grikb8w49zdmsk3a-vulkan-aurora-borealis-icd-27.0.0-devel-d3ab9bb2a0/share/vulkan/icd.d/aurora_borealis_icd.aarch64.json",
        drirc_dir | String | default = "/nix/store/2kf2dg0gaaff8w22grikb8w49zdmsk3a-vulkan-aurora-borealis-icd-27.0.0-devel-d3ab9bb2a0/share/drirc.d",
        vulkan_loader_lib | String | default = "/nix/store/d9nn1xfbk0fvrmk5qbf0n4jq8s4x2f5c-vulkan-loader-1.4.363.0/lib",
      },
    },
    impl = host_impl,
    tests =
      let mock_pkgs = {
        "onix-noble-qwen3-serve" = "/nix/store/00000000000000000000000000000000-onix-noble-qwen3-serve",
        nushell = "/nix/store/00000000000000000000000000000000-nushell-0.116.1",
      }
      in
      let out =
        (
          host_impl (
            onix.testing.mock_args {
              service = "noble-qwen3-serve",
              role_name = 'host,
              instance_name = "noble-qwen3-serve",
              machine_name = "britton-mac-pro",
              settings = {
                user = "mlx-serve",
                group = "mlx-serve",
                state_dir = "/var/lib/noble-qwen3-serve",
                noble_store_dir = "/var/lib/noble-store",
                bundle_dir = "/var/lib/noble-qwen3-serve/bundle",
                use_noble_model = true,
                require_mantle_store_exec = true,
                model_dir = "",
                noble_draft_model = "",
                draft_model_dir = "",
                spec_draft_k = 0,
                bind_addr = "127.0.0.1:13306",
                model_id = "noble/qwen3-4b-4bit",
                max_seq = 4096,
                kv_quant = "q4",
                cpu_affinity = "4-11 16-23",
                gpu_render_node = "/dev/dri/renderD128",
                gpu_render_by_path = "/dev/dri/by-path/platform-406400000.gpu-render",
                vulkan_icd_file = "/nix/store/2kf2dg0gaaff8w22grikb8w49zdmsk3a-vulkan-aurora-borealis-icd-27.0.0-devel-d3ab9bb2a0/share/vulkan/icd.d/aurora_borealis_icd.aarch64.json",
                drirc_dir = "/nix/store/2kf2dg0gaaff8w22grikb8w49zdmsk3a-vulkan-aurora-borealis-icd-27.0.0-devel-d3ab9bb2a0/share/drirc.d",
                vulkan_loader_lib = "/nix/store/d9nn1xfbk0fvrmk5qbf0n4jq8s4x2f5c-vulkan-loader-1.4.363.0/lib",
              },
              packages = mock_pkgs,
            }
          )
        ).output
      in
      let svc = out.host.units."noble-qwen3-serve.service".sections.Service in
      let unit = out.host.units."noble-qwen3-serve.service".sections.Unit in
      let launcher = out.host.files."noble/exec-noble-qwen3-serve.nu" in
      let env_joined = std.string.join "\n" svc.Environment in
      [
        svc.User == "mlx-serve",
        svc.DevicePolicy == "closed",
        launcher.mode == "0755",
        std.string.contains "/mantle/store/" launcher.text,
        std.string.contains "FAIL-CLOSED" launcher.text,
        !(std.string.contains "(silent " launcher.text),
        !(std.string.contains "/nix/store/" svc.ExecStart),
        !(std.string.contains "/nix/store/" env_joined),
        std.string.contains "VK_LOADER_LAYERS_DISABLE=~all~" env_joined,
        std.string.contains "NODEVICE_SELECT=1" env_joined,
        std.array.elem "noble-mantle-relocate.service" unit.Requires,
        std.string.contains "/etc/noble/exec-noble-qwen3-serve.nu" svc.ExecStart,
        std.string.contains "--noble-model noble/qwen3-4b-4bit" svc.ExecStart,
        std.string.contains "--model-id noble/qwen3-4b-4bit" svc.ExecStart,
      ]
      |> std.test.assert_all,
  }) | onix.ServiceModule
