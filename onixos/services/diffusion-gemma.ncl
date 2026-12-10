# Native OnixOS Docker container units for Aspen1's ROCm vLLM DiffusionGemma
# stack (`docker-diffusion-gemma.service`) and structured output proxy
# (`docker-diffusion-gemma-structured.service`).
#
# Emits:
# - `/etc/diffusion-gemma/runtime.json` (pinned image ID, archive SHA-256,
#   model revision, vLLM revision)
# - Pure Nushell lifecycle scripts (`prepare-image.nu`, `run-vllm.nu`,
#   `stop-vllm.nu`, `run-structured.nu`, `stop-structured.nu`) — zero POSIX
#   shell or host Python scripts
# - `docker-diffusion-gemma.service` (`After = ["docker.service"]`, `/dev/kfd`
#   + `/dev/dri` GPU device pass-through, offline HuggingFace mount, loopback-only
#   `127.0.0.1:8000`, conflicts with retired Qwen unit)
# - Optional `docker-diffusion-gemma-structured.service` (loopback-only
#   `127.0.0.1:8001` targeting `http://127.0.0.1:8000`)
# - Zero firewall openings (loopback-only inference endpoints)
#
# Parity target: machines/aspen1/diffusion-gemma.nix +
# machines/aspen1/diffusion-gemma/runtime.json.
fun onix =>
  let nu_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let is_absolute_path = fun v =>
    std.is_string v && std.string.is_match "^/[^\\n\\r]*$" v
  in
  let is_sha256_digest = fun v =>
    std.is_string v && std.string.is_match "^sha256:[0-9a-f]{64}$" v
  in
  let is_lower_hex64 = fun v =>
    std.is_string v && std.string.is_match "^[0-9a-f]{64}$" v
  in
  let is_git_sha40 = fun v =>
    std.is_string v && std.string.is_match "^[0-9a-f]{40}$" v
  in
  let is_loopback_only = fun v =>
    v == "127.0.0.1"
  in
  let AbsolutePath = std.contract.from_predicate is_absolute_path in
  let Sha256Digest = std.contract.from_predicate is_sha256_digest in
  let LowerHex64 = std.contract.from_predicate is_lower_hex64 in
  let GitSha40 = std.contract.from_predicate is_git_sha40 in
  let LoopbackOnly = std.contract.from_predicate is_loopback_only in
  let forbidden_secret_fields = [
    "hf_token",
    "hugging_face_token",
    "api_key",
    "secret_key",
    "private_key",
  ]
  in
  let _validate_settings_impl = fun cfg _machine_name =>
    let present_forbidden =
      forbidden_secret_fields
      |> std.array.filter (fun f => std.record.has_field f cfg)
    in
    let bad_devices =
      cfg.gpu_devices
      |> std.array.filter (fun d => !(is_absolute_path d))
    in
    if std.array.length present_forbidden > 0 then
      'Error { message = "diffusion-gemma rejects inline secret fields: %{std.string.join ", " present_forbidden}" }
    else if !(is_loopback_only cfg.vllm_host) then
      'Error { message = "diffusion-gemma vllm_host must remain loopback-only (127.0.0.1)" }
    else if !(is_loopback_only cfg.structured_host) then
      'Error { message = "diffusion-gemma structured_host must remain loopback-only (127.0.0.1)" }
    else if cfg.enable_structured_proxy && cfg.vllm_port == cfg.structured_port then
      'Error { message = "diffusion-gemma vllm_port and structured_port must be distinct" }
    else if !(is_absolute_path cfg.state_dir) then
      'Error { message = "diffusion-gemma state_dir must be an absolute path" }
    else if !(is_sha256_digest cfg.image_id) then
      'Error { message = "diffusion-gemma image_id must be pinned as sha256:<64-hex>" }
    else if !(is_lower_hex64 cfg.image_archive_sha256) then
      'Error { message = "diffusion-gemma image_archive_sha256 must be a 64-hex SHA-256 digest" }
    else if !(is_git_sha40 cfg.model_revision) then
      'Error { message = "diffusion-gemma model_revision must be a 40-hex commit SHA" }
    else if !(is_git_sha40 cfg.vllm_revision) then
      'Error { message = "diffusion-gemma vllm_revision must be a 40-hex commit SHA" }
    else if std.array.length cfg.gpu_devices == 0 || std.array.length bad_devices > 0 then
      'Error { message = "diffusion-gemma gpu_devices must be a non-empty list of absolute device paths" }
    else if !(std.array.elem "/dev/kfd" cfg.gpu_devices) || !(std.array.elem "/dev/dri" cfg.gpu_devices) then
      'Error { message = "diffusion-gemma gpu_devices must include both /dev/kfd and /dev/dri for ROCm compute" }
    else
      'Ok
  in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/diffusion-gemma",
        description = "Native OnixOS Docker container units for Aspen1's offline ROCm vLLM DiffusionGemma server (127.0.0.1:8000) and structured proxy (127.0.0.1:8001) using pure-Nushell lifecycle scripts.",
        categories = ["ai", "llm", "containers", "rocm"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "NixOS hosts use machines/aspen1/diffusion-gemma.nix; this module emits native OnixOS systemd-host Docker container units and pure-Nushell image preparation and launcher scripts.",
          },
        ],
      },
      packages = [
        "coreutils",
        "docker",
        "nushell",
      ],
      roles.host = {
        state_dir
          | doc "Durable host state directory containing runtime-image.tar, cache/, huggingface/, and docker-config/."
          | AbsolutePath
          | default
          = "/var/lib/diffusion-gemma",
        image_id
          | doc "Pinned OCI image ID verified via docker image inspect (pull=never)."
          | Sha256Digest
          | default
          = "sha256:d8f2be55de6fb93123f1bb6495c42f37f0ee750c423086702fc728da44d852b7",
        image_archive_sha256
          | doc "Pinned SHA-256 checksum of runtime-image.tar verified before docker load."
          | LowerHex64
          | default
          = "a293f98f2cf1619776458bd79afeef27299ea41b63db4221efebe7ecb35d9b46",
        model_repository
          | doc "HuggingFace model repository identifier stored offline under huggingface/hub/."
          | onix.NonEmptyString
          | default
          = "google/diffusiongemma-26B-A4B-it",
        model_revision
          | doc "Pinned 40-hex snapshot revision of the local HuggingFace model."
          | GitSha40
          | default
          = "f7f5b7f5fa82ffc52addd066915886d497f5517b",
        vllm_revision
          | doc "Pinned 40-hex vLLM revision baked into the runtime image."
          | GitSha40
          | default
          = "58eacf242207c9b9b54abff57e684fc1a7d74548",
        served_model_name
          | doc "Served model alias exposed by the OpenAI-compatible vLLM endpoint."
          | onix.NonEmptyString
          | default
          = "diffusiongemma",
        vllm_host
          | doc "Loopback-only host address for vLLM (strictly 127.0.0.1)."
          | LoopbackOnly
          | default
          = "127.0.0.1",
        vllm_port
          | doc "Loopback TCP port for vLLM."
          | onix.Port
          | default
          = 8000,
        enable_structured_proxy
          | doc "Emit docker-diffusion-gemma-structured.service alongside the vLLM container."
          | Bool
          | default
          = true,
        structured_host
          | doc "Loopback-only host address for the structured proxy (strictly 127.0.0.1)."
          | LoopbackOnly
          | default
          = "127.0.0.1",
        structured_port
          | doc "Loopback TCP port for the structured output proxy."
          | onix.Port
          | default
          = 8001,
        canvas_length
          | doc "Diffusion canvas length passed to both vLLM and the structured proxy."
          | onix.PositiveInteger
          | default
          = 256,
        max_model_len
          | doc "vLLM --max-model-len context window."
          | onix.PositiveInteger
          | default
          = 4096,
        max_num_seqs
          | doc "vLLM --max-num-seqs concurrency limit."
          | onix.PositiveInteger
          | default
          = 1,
        gpu_memory_utilization
          | doc "vLLM --gpu-memory-utilization fraction as a decimal string."
          | onix.NonEmptyString
          | default
          = "0.70",
        kv_cache_memory_bytes
          | doc "vLLM --kv-cache-memory-bytes explicit KV cache budget."
          | onix.PositiveInteger
          | default
          = 2147483648,
        vllm_memory_limit
          | doc "Docker --memory and --memory-swap limit for the vLLM container."
          | onix.NonEmptyString
          | default
          = "88g",
        vllm_shm_size
          | doc "Docker --shm-size for the vLLM container."
          | onix.NonEmptyString
          | default
          = "2g",
        structured_memory_limit
          | doc "Docker --memory and --memory-swap limit for the structured proxy container."
          | onix.NonEmptyString
          | default
          = "4g",
        hip_visible_devices
          | doc "HIP_VISIBLE_DEVICES value passed to the ROCm vLLM container."
          | onix.NonEmptyString
          | default
          = "0",
        omp_num_threads
          | doc "OMP_NUM_THREADS value passed to the ROCm vLLM container."
          | onix.PositiveInteger
          | default
          = 8,
        gpu_devices
          | doc "Host GPU device nodes passed through to the ROCm vLLM container."
          | Array AbsolutePath
          | default
          = ["/dev/kfd", "/dev/dri"],
        conflicts
          | doc "Systemd units that conflict with GPU ownership while DiffusionGemma runs."
          | Array onix.NonEmptyString
          | default
          = ["llamacpp-server-qwen38-flash-next-aspen1.service"],
      },
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings in
      let _validated =
        _validate_settings_impl cfg args.machine_name
        |> match {
          'Ok => true,
          'Error e => std.fail_with e.message,
        }
      in
      let model_dir_slug = std.string.replace "/" "--" cfg.model_repository in
      let model_path = "/huggingface/hub/models--%{model_dir_slug}/snapshots/%{cfg.model_revision}" in
      let image_archive = "%{cfg.state_dir}/runtime-image.tar" in
      let docker_config_dir = "%{cfg.state_dir}/docker-config" in
      let runtime_json =
        std.serialize 'Json {
          imageId = cfg.image_id,
          imageArchiveSha256 = cfg.image_archive_sha256,
          modelRepository = cfg.model_repository,
          modelRevision = cfg.model_revision,
          vllmRevision = cfg.vllm_revision,
        }
        ++ "\n"
      in
      let prepare_image_nu =
        m%"
          #!%{p.nushell}/bin/nu
          # Prepare state directories and lazily load the verified offline OCI archive.
          let state_dir = %{nu_quote cfg.state_dir}
          let cache_dir = ($state_dir | path join "cache")
          let hf_dir = ($state_dir | path join "huggingface")
          let docker_cfg = %{nu_quote docker_config_dir}
          let image_id = %{nu_quote cfg.image_id}
          let archive_path = %{nu_quote image_archive}
          let expected_sha = %{nu_quote cfg.image_archive_sha256}

          ^%{p.coreutils}/bin/install -d -m 0750 $state_dir $cache_dir $hf_dir
          ^%{p.coreutils}/bin/install -d -m 0700 $docker_cfg

          let inspect = (^%{p.docker}/bin/docker image inspect $image_id | complete)
          if $inspect.exit_code != 0 {
            if not ($archive_path | path exists) {
              print -e $"diffusion-gemma: missing offline image archive at ($archive_path)"
              exit 1
            }
            let check_line = $"($expected_sha)  ($archive_path)\n"
            let verify = ($check_line | ^%{p.coreutils}/bin/sha256sum --check - | complete)
            if $verify.exit_code != 0 {
              if ($verify.stderr | is-not-empty) { print -e $verify.stderr }
              exit $verify.exit_code
            }
            ^%{p.docker}/bin/docker load --input $archive_path
          }
        "%
      in
      let device_args_nu =
        cfg.gpu_devices
        |> std.array.map (fun d => "\"--device=%{d}\"")
        |> std.string.join "\n              "
      in
      let diffusion_cfg_json = std.serialize 'Json { canvas_length = cfg.canvas_length } in
      let gen_cfg_json = std.serialize 'Json { max_new_tokens = null } in
      let run_vllm_nu =
        m%"
          #!%{p.nushell}/bin/nu
          # Launch the offline ROCm vLLM DiffusionGemma container on loopback 127.0.0.1:%{std.to_string cfg.vllm_port}.
          let container_name = "diffusion-gemma"
          ^%{p.docker}/bin/docker rm -f $container_name | complete | ignore

          let args = [
            "run"
            "--rm"
            "--name" $container_name
            "--pull=never"
            "--network=host"
            "--cap-drop=ALL"
            "--read-only"
            "--security-opt=no-new-privileges:true"
            "--memory=%{cfg.vllm_memory_limit}"
            "--memory-swap=%{cfg.vllm_memory_limit}"
            "--shm-size=%{cfg.vllm_shm_size}"
            "--tmpfs=/tmp:rw,nosuid,nodev,size=4g"
            %{device_args_nu}
            "-e" "HOME=/cache"
            "-e" "HF_HOME=/huggingface"
            "-e" "HF_HUB_OFFLINE=1"
            "-e" "TRANSFORMERS_OFFLINE=1"
            "-e" "PYTHONUNBUFFERED=1"
            "-e" "HIP_VISIBLE_DEVICES=%{cfg.hip_visible_devices}"
            "-e" "VLLM_ROCM_USE_AITER=0"
            "-e" "VLLM_USE_V2_MODEL_RUNNER=1"
            "-e" "VLLM_CACHE_ROOT=/cache/vllm"
            "-e" "TRITON_CACHE_DIR=/cache/triton"
            "-e" "TORCHINDUCTOR_CACHE_DIR=/cache/inductor"
            "-e" "OMP_NUM_THREADS=%{std.to_string cfg.omp_num_threads}"
            "-v" "%{cfg.state_dir}/huggingface:/huggingface:ro"
            "-v" "%{cfg.state_dir}/cache:/cache"
            %{nu_quote cfg.image_id}
            "python3" "-m" "vllm.entrypoints.cli.main" "serve"
            %{nu_quote model_path}
            "--served-model-name" %{nu_quote cfg.served_model_name}
            "--host" %{nu_quote cfg.vllm_host}
            "--port" %{nu_quote (std.to_string cfg.vllm_port)}
            "--dtype" "bfloat16"
            "--max-model-len" %{nu_quote (std.to_string cfg.max_model_len)}
            "--max-num-seqs" %{nu_quote (std.to_string cfg.max_num_seqs)}
            "--max-num-batched-tokens" %{nu_quote (std.to_string cfg.max_model_len)}
            "--gpu-memory-utilization" %{nu_quote cfg.gpu_memory_utilization}
            "--kv-cache-memory-bytes" %{nu_quote (std.to_string cfg.kv_cache_memory_bytes)}
            "--attention-backend" "TRITON_ATTN"
            "--enforce-eager"
            "--enable-prefix-caching"
            "--async-scheduling"
            "--max-logprobs" "128"
            "--diffusion-config" %{nu_quote diffusion_cfg_json}
            "--override-generation-config" %{nu_quote gen_cfg_json}
            "--reasoning-parser" "gemma4"
            "--enable-auto-tool-choice"
            "--tool-call-parser" "gemma4"
          ]
          exec %{p.docker}/bin/docker ...$args
        "%
      in
      let stop_vllm_nu =
        m%"
          #!%{p.nushell}/bin/nu
          # Gracefully stop and clean up the diffusion-gemma container.
          ^%{p.docker}/bin/docker stop --time 20 diffusion-gemma | complete | ignore
          ^%{p.docker}/bin/docker rm -f diffusion-gemma | complete | ignore
        "%
      in
      let run_structured_nu =
        m%"
          #!%{p.nushell}/bin/nu
          # Launch the DiffusionGemma structured output proxy on loopback 127.0.0.1:%{std.to_string cfg.structured_port}.
          let container_name = "diffusion-gemma-structured"
          ^%{p.docker}/bin/docker rm -f $container_name | complete | ignore

          let args = [
            "run"
            "--rm"
            "--name" $container_name
            "--pull=never"
            "--network=host"
            "--cap-drop=ALL"
            "--read-only"
            "--security-opt=no-new-privileges:true"
            "--memory=%{cfg.structured_memory_limit}"
            "--memory-swap=%{cfg.structured_memory_limit}"
            "--tmpfs=/tmp:rw,nosuid,nodev,size=256m"
            "-e" "HOME=/tmp"
            "-e" "HF_HOME=/huggingface"
            "-e" "HF_HUB_OFFLINE=1"
            "-e" "TRANSFORMERS_OFFLINE=1"
            "-e" "PYTHONUNBUFFERED=1"
            "-v" "%{cfg.state_dir}/huggingface:/huggingface:ro"
            %{nu_quote cfg.image_id}
            "python3" "/opt/diffusion-reads/structured_server.py"
            "--upstream" "http://%{cfg.vllm_host}:%{std.to_string cfg.vllm_port}"
            "--model" %{nu_quote cfg.served_model_name}
            "--tokenizer" %{nu_quote model_path}
            "--canvas" %{nu_quote (std.to_string cfg.canvas_length)}
            "--host" %{nu_quote cfg.structured_host}
            "--port" %{nu_quote (std.to_string cfg.structured_port)}
          ]
          exec %{p.docker}/bin/docker ...$args
        "%
      in
      let stop_structured_nu =
        m%"
          #!%{p.nushell}/bin/nu
          # Gracefully stop and clean up the diffusion-gemma-structured container.
          ^%{p.docker}/bin/docker stop --time 15 diffusion-gemma-structured | complete | ignore
          ^%{p.docker}/bin/docker rm -f diffusion-gemma-structured | complete | ignore
        "%
      in
      let vllm_wants =
        ["network-online.target"]
        @ (if cfg.enable_structured_proxy then ["docker-diffusion-gemma-structured.service"] else [])
      in
      let vllm_unit = {
        "docker-diffusion-gemma.service" = {
          sections = {
            Unit = {
              Description = "DiffusionGemma ROCm vLLM container (%{cfg.served_model_name})",
              After = ["docker.service", "network-online.target"],
              Requires = ["docker.service"],
              Wants = vllm_wants,
              Conflicts = cfg.conflicts,
              StartLimitIntervalSec = "300",
              StartLimitBurst = "3",
            },
            Service = {
              Type = "simple",
              StateDirectory = "diffusion-gemma",
              StateDirectoryMode = "0750",
              Environment = ["DOCKER_CONFIG=%{docker_config_dir}"],
              ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/diffusion-gemma/prepare-image.nu",
              ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/diffusion-gemma/run-vllm.nu",
              ExecStop = "%{p.nushell}/bin/nu --no-config-file /etc/diffusion-gemma/stop-vllm.nu",
              Restart = "always",
              RestartSec = "10",
              TimeoutStopSec = "30",
            },
          },
          wanted_by = ["multi-user.target"],
        },
      }
      in
      let structured_unit =
        if cfg.enable_structured_proxy then
          {
            "docker-diffusion-gemma-structured.service" = {
              sections = {
                Unit = {
                  Description = "DiffusionGemma structured output proxy container",
                  After = ["docker.service", "docker-diffusion-gemma.service"],
                  Requires = ["docker.service", "docker-diffusion-gemma.service"],
                  PartOf = ["docker-diffusion-gemma.service"],
                  StartLimitIntervalSec = "300",
                  StartLimitBurst = "3",
                },
                Service = {
                  Type = "simple",
                  StateDirectory = "diffusion-gemma",
                  StateDirectoryMode = "0750",
                  Environment = ["DOCKER_CONFIG=%{docker_config_dir}"],
                  ExecStartPre = "%{p.nushell}/bin/nu --no-config-file /etc/diffusion-gemma/prepare-image.nu",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/diffusion-gemma/run-structured.nu",
                  ExecStop = "%{p.nushell}/bin/nu --no-config-file /etc/diffusion-gemma/stop-structured.nu",
                  Restart = "always",
                  RestartSec = "10",
                  TimeoutStopSec = "25",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          }
        else
          {}
      in
      let structured_files =
        if cfg.enable_structured_proxy then
          {
            "diffusion-gemma/run-structured.nu" = {
              text = run_structured_nu,
              mode = "0755",
            },
            "diffusion-gemma/stop-structured.nu" = {
              text = stop_structured_nu,
              mode = "0755",
            },
          }
        else
          {}
      in
      {
        output.host = {
          packages = [p.docker, p.nushell],
          tmpfiles = [
            "d %{cfg.state_dir} 0750 root root -",
            "d %{cfg.state_dir}/cache 0750 root root -",
            "d %{cfg.state_dir}/huggingface 0750 root root -",
            "d %{docker_config_dir} 0700 root root -",
          ],
          files =
            {
              "diffusion-gemma/runtime.json".text = runtime_json,
              "diffusion-gemma/prepare-image.nu" = {
                text = prepare_image_nu,
                mode = "0755",
              },
              "diffusion-gemma/run-vllm.nu" = {
                text = run_vllm_nu,
                mode = "0755",
              },
              "diffusion-gemma/stop-vllm.nu" = {
                text = stop_vllm_nu,
                mode = "0755",
              },
            }
            & structured_files,
          units = vllm_unit & structured_unit,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        docker = "/nix/store/00000000000000000000000000000000-docker",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "diffusion-gemma",
              role_name = 'host,
              instance_name = "diffusion-gemma",
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_pkgs,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let aspen1 = run {} in
      let no_proxy = run { enable_structured_proxy | force = false } in
      let vllm_unit = aspen1.units."docker-diffusion-gemma.service" in
      let struct_unit = aspen1.units."docker-diffusion-gemma-structured.service" in
      let prep_nu = aspen1.files."diffusion-gemma/prepare-image.nu".text in
      let vllm_nu = aspen1.files."diffusion-gemma/run-vllm.nu".text in
      let struct_nu = aspen1.files."diffusion-gemma/run-structured.nu".text in
      let rt = std.deserialize 'Json aspen1.files."diffusion-gemma/runtime.json".text in
      let plain_cfg = {
        state_dir = "/var/lib/diffusion-gemma",
        image_id = "sha256:d8f2be55de6fb93123f1bb6495c42f37f0ee750c423086702fc728da44d852b7",
        image_archive_sha256 = "a293f98f2cf1619776458bd79afeef27299ea41b63db4221efebe7ecb35d9b46",
        model_repository = "google/diffusiongemma-26B-A4B-it",
        model_revision = "f7f5b7f5fa82ffc52addd066915886d497f5517b",
        vllm_revision = "58eacf242207c9b9b54abff57e684fc1a7d74548",
        served_model_name = "diffusiongemma",
        vllm_host = "127.0.0.1",
        vllm_port = 8000,
        enable_structured_proxy = true,
        structured_host = "127.0.0.1",
        structured_port = 8001,
        canvas_length = 256,
        max_model_len = 4096,
        max_num_seqs = 1,
        gpu_memory_utilization = "0.70",
        kv_cache_memory_bytes = 2147483648,
        vllm_memory_limit = "88g",
        vllm_shm_size = "2g",
        structured_memory_limit = "4g",
        hip_visible_devices = "0",
        omp_num_threads = 8,
        gpu_devices = ["/dev/kfd", "/dev/dri"],
        conflicts = ["llamacpp-server-qwen38-flash-next-aspen1.service"],
      }
      in
      [
        # Positive: units, Docker dependency, GPU conflict, pure Nushell scripts
        vllm_unit.wanted_by == ["multi-user.target"],
        std.array.elem "docker.service" vllm_unit.sections.Unit.After,
        std.array.elem "docker.service" vllm_unit.sections.Unit.Requires,
        std.array.elem "llamacpp-server-qwen38-flash-next-aspen1.service" vllm_unit.sections.Unit.Conflicts,
        struct_unit.wanted_by == ["multi-user.target"],
        std.array.elem "docker-diffusion-gemma.service" struct_unit.sections.Unit.After,
        std.array.elem "docker-diffusion-gemma.service" struct_unit.sections.Unit.PartOf,
        rt.imageId == "sha256:d8f2be55de6fb93123f1bb6495c42f37f0ee750c423086702fc728da44d852b7",
        rt.modelRevision == "f7f5b7f5fa82ffc52addd066915886d497f5517b",
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" prep_nu,
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" vllm_nu,
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" struct_nu,
        !(std.string.is_match "/bin/sh([^a-z0-9]|$)" prep_nu),
        !(std.string.contains "/bin/bash" vllm_nu),
        std.string.contains "--device=/dev/kfd" vllm_nu,
        std.string.contains "--device=/dev/dri" vllm_nu,
        std.string.contains "\"--host\" \"127.0.0.1\"" vllm_nu,
        std.string.contains "\"--port\" \"8000\"" vllm_nu,
        std.string.contains "\"--host\" \"127.0.0.1\"" struct_nu,
        std.string.contains "\"--port\" \"8001\"" struct_nu,
        aspen1.firewall.allowed_tcp_ports == [],
        !(std.record.has_field "docker-diffusion-gemma-structured.service" no_proxy.units),

        # Negative contract tests
        onix.testing.assert_ok (_validate_settings_impl plain_cfg "aspen1"),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { hf_token = "inline-secret" }) "aspen1")
          "inline secret fields",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { vllm_host | force = "0.0.0.0" }) "aspen1")
          "loopback-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { structured_host | force = "0.0.0.0" }) "aspen1")
          "loopback-only",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { structured_port | force = 8000 }) "aspen1")
          "must be distinct",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { image_id | force = "latest" }) "aspen1")
          "sha256:<64-hex>",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { gpu_devices | force = ["/dev/dri"] }) "aspen1")
          "/dev/kfd and /dev/dri",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
