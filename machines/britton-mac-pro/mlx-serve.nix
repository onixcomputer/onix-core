{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Reuse the exact nixpkgs cohort, vendor wheelset, and Qwen3-4B-Instruct-2507-4bit
  # checkpoint hashes pinned by pkgs.mlx-review, paired with the superoptimized
  # omarchy-mlx v0.7.58 wheel qualified on physical M2 Ultra Honeykrisp.
  cohort = import (builtins.fetchTree {
    type = "github";
    owner = "NixOS";
    repo = "nixpkgs";
    rev = "4fe25e12eb9f4c744966dd3de5a05246cf098601";
    narHash = "sha256-WrSODdZFVIs/Hh2NzC0bY+ROByi0bATg8WfePX8dPj8=";
  }) { inherit (pkgs.stdenv.hostPlatform) system; };

  inherit (cohort) python314 fetchurl makeWrapper;
  release = "0.7.58";
  wheelVersion = "0.32.4.dev202612181808+53062f88";
  releases = "https://github.com/joshuaswarren/omarchy-mlx/releases/download";

  mlx = python314.pkgs.buildPythonPackage {
    pname = "mlx-omarchy";
    version = wheelVersion;
    format = "wheel";
    src = fetchurl {
      name = "mlx_omarchy-${wheelVersion}-cp314-cp314-linux_aarch64.whl";
      url = "${releases}/v${release}/mlx_omarchy-0.32.4.dev202612181808%2B53062f88-cp314-cp314-linux_aarch64.whl";
      sha256 = "f197f0850fdba01a57adeff40f9521444018c4d33765025e3f2bd2194a49c77e";
    };
    nativeBuildInputs = [ cohort.autoPatchelfHook ];
    buildInputs = [
      cohort.stdenv.cc.cc.lib
      cohort.gfortran.cc.lib
    ];
    postInstall = ''
      mlxDir="$out/${python314.sitePackages}/mlx"
      rm -rf "$mlxDir/share/mlx-omarchy/parakeet-1"
      rm -f "$mlxDir/bin/mlx-omarchy-ane-worker"
    '';
    preFixup = ''
      addAutoPatchelfSearchPath "$out/${python314.sitePackages}/mlx/lib"
    '';
  };
  python = python314.withPackages (_: [ mlx ]);

  modelRevision = "50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b";
  vendorArchiveHash = "bcffb15979dcb9fad0c43920af00de55b38c0bc584a7a11160bbdd618a514e22";
  vendorManifestHash = "e8d0a88bf0a4e954b8f1140d0a01b7ae847e0e9553ef7166d840fe48d2b897e7";
  modelHashes = {
    "chat_template.jinja" = "40c21f34cf67d8c760ef72f8ad3ae5afad514299d4b06e91dd9a8d705af7b541";
    "config.json" = "574349e5a343236546fda55e4744a76e181f534182d7dc60ff1bad7e7a502849";
    "model.safetensors" = "2a73c6c248601ab904e035548abd8e6abb65ea27dcb5f342fb0a8910eb44173f";
    "tokenizer.json" = "aeb13307a71acd8fe81861d94ad54ab689df773318809eed3cbe794b4492dae4";
    "tokenizer_config.json" = "4397cc477eb6d79715ccd2000accd6b3531928f30029665832fa1b255f24d2b9";
  };

  vendorArchive = fetchurl {
    url = "${releases}/v0.7.41/omarchy-mlx-vendor-wheels-v0.7.41-cp314-aarch64.tar";
    sha256 = vendorArchiveHash;
  };
  model = lib.mapAttrs (
    name: sha256:
    fetchurl {
      inherit name sha256;
      url = "https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit/resolve/${modelRevision}/${name}";
    }
  ) modelHashes;

  assets = cohort.runCommandLocal "mlx-review-assets" { nativeBuildInputs = [ cohort.unzip ]; } ''
    mkdir -p "$out/model" "$out/vendor-site" wheels
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (name: path: ''ln -s ${path} "$out/model/${name}"'') model
    )}
    tar -xf ${vendorArchive} -C wheels
    find wheels -type f -name '*.whl' ! -name 'mlx_omarchy-*.whl' -print0 | LC_ALL=C sort -z | \
      while IFS= read -r -d ''' wheel; do
        unzip -qo "$wheel" -d "$out/vendor-site"
      done
    ${python314}/bin/python3.14 -I - "$out/vendor-site" > wheelset <<'PY'
    import hashlib
    import sys
    from pathlib import Path

    root = Path(sys.argv[1])
    for path in sorted(root.rglob("*")):
        if path.is_file():
            with path.open("rb") as f:
                digest = hashlib.file_digest(f, "sha256").hexdigest()
            print(f"{digest}  {path.relative_to(root).as_posix()}")
    PY
    echo '${vendorManifestHash}  wheelset' | sha256sum -c
    install -m0444 wheelset "$out/vendor-site/WHEELSET.SHA256"
  '';

  # Private Stage 1 Honeykrisp VK_KHR_cooperative_matrix ICD (Mesa 26.3-devel 439dc032d7)
  # scoped strictly to mlx-omarchy & mac-pro-mlx-serve (desktop Mesa 26.2.6 & AVD untouched).
  # Verified live on britton-mac-pro (linux-asahi 7.3.7): 7.26x BF16 GEMM (2.09 -> 15.17 TFLOPS),
  # 3.04x FP16 GEMM (5.43 -> 16.50 TFLOPS), 746.9 tok/s long prefill, 446 GB/s DeepSeek-V4.1 MoE.
  omarchyCoopmatIcd = cohort.stdenvNoCC.mkDerivation {
    pname = "omarchy-mlx-vulkan-icd";
    version = "0.7.40-5";
    src = fetchurl {
      url = "https://pkgs.omarchy.org/edge/aarch64/omarchy-mlx-vulkan-0.7.40-5-aarch64.pkg.tar.zst";
      sha256 = "a1ed1771880d4568c3af124a77157ebb2e89265e40e85460eb0d56476b113562";
    };
    nativeBuildInputs = [
      cohort.zstd
      cohort.autoPatchelfHook
    ];
    buildInputs = [
      cohort.stdenv.cc.cc.lib
      cohort.expat
      cohort.libdrm
      cohort.elfutils
      cohort.llvmPackages_21.libllvm.lib
      cohort.spirv-tools.lib
      cohort.systemdLibs
      cohort.zlib
      cohort.zstd
    ];
    dontUnpack = true;
    installPhase = ''
      runHook preInstall
      mkdir -p work "$out/lib" "$out/share/vulkan/icd.d"
      tar --zstd -xf "$src" -C work
      install -m0755 work/usr/lib/omarchy-mlx/vulkan/libvulkan_asahi.so "$out/lib/libvulkan_asahi.so"
      install -m0444 work/usr/lib/omarchy-mlx/vulkan/mesa-git-sha "$out/lib/mesa-git-sha"
      ln -s ${cohort.spirv-tools.lib}/lib/libSPIRV-Tools-shared.so "$out/lib/libSPIRV-Tools.so"
      cat > "$out/share/vulkan/icd.d/omarchy_coopmat_icd.aarch64.json" <<EOF
      {
        "ICD": {
          "api_version": "1.4.362",
          "library_arch": "64",
          "library_path": "$out/lib/libvulkan_asahi.so"
        },
        "file_format_version": "1.0.1"
      }
      EOF
      runHook postInstall
    '';
    preFixup = ''
      addAutoPatchelfSearchPath "$out/lib"
    '';
  };

  # Private Stage 2 Aurora Borealis 27.0-devel Vulkan ICD (d3ab9bb2a0) + drirc heap_memory_percent=90
  # (~170.1 GiB GPU-addressable RAM on 189 GiB M2 Ultra, 4 GiB SSBOs, CoopMat, FP8, NV_cooperative_matrix2).
  # Auto-selected at runtime strictly when linux-aurora (/sys/module/aurora) is booted; falls back to
  # Stage 1 omarchyCoopmatIcd on linux-asahi 7.3.x so kernel-ICD ABI mismatch is impossible across rollbacks.
  vulkanAuroraBorealisIcd = pkgs.stdenvNoCC.mkDerivation {
    pname = "vulkan-aurora-borealis-icd";
    version = "27.0.0-devel-d3ab9bb2a0";
    src = pkgs.fetchurl {
      url = "https://pkgs.omarchy.org/edge/aarch64/vulkan-aurora-1%3A27.0.0_devel.20261220.243657.d3ab9bb2a08-3-aarch64.pkg.tar.zst";
      sha256 = "6515134dc43a7976983a8b16355f7aeebb80068f96975eeeeda98e6324ca3cbc";
    };
    nativeBuildInputs = [
      pkgs.zstd
      pkgs.autoPatchelfHook
    ];
    buildInputs = [
      pkgs.stdenv.cc.cc.lib
      pkgs.expat
      pkgs.libdrm
      pkgs.libdisplay-info
      pkgs.libx11
      pkgs.libxcb
      pkgs.libxshmfence
      pkgs.libxcb-keysyms
      pkgs.systemdLibs
      pkgs.wayland
      pkgs.zlib
      pkgs.zstd
    ];
    dontUnpack = true;
    installPhase = ''
      runHook preInstall
      mkdir -p work "$out/lib" "$out/share/vulkan/icd.d" "$out/share/drirc.d"
      tar --zstd -xf "$src" -C work
      install -m0755 work/usr/lib/libvulkan_aurora.so "$out/lib/libvulkan_aurora.so"
      cat > "$out/share/vulkan/icd.d/aurora_borealis_icd.aarch64.json" <<EOF
      {
        "ICD": {
          "api_version": "1.4.370",
          "library_arch": "64",
          "library_path": "$out/lib/libvulkan_aurora.so"
        },
        "file_format_version": "1.0.1"
      }
      EOF
      cat > "$out/share/drirc.d/99-onix-borealis-uma-90.conf" <<'EOF'
      <?xml version="1.0"?>
      <driconf>
        <device>
          <application name="OnixOS Apple Silicon Compute" executable="python3.14">
            <option name="heap_memory_percent" value="0.90" />
          </application>
          <application name="OnixOS MLX Serve" executable="mac-pro-mlx-serve">
            <option name="heap_memory_percent" value="0.90" />
          </application>
        </device>
      </driconf>
      EOF
      runHook postInstall
    '';
  };

  stage1Icd = "${omarchyCoopmatIcd}/share/vulkan/icd.d/omarchy_coopmat_icd.aarch64.json";
  stage2Icd = "${vulkanAuroraBorealisIcd}/share/vulkan/icd.d/aurora_borealis_icd.aarch64.json";
  stage2DrircDir = "${vulkanAuroraBorealisIcd}/share/drirc.d";
  vulkanLibPath = lib.makeLibraryPath [ cohort.vulkan-loader ];
  icdSelectSnippet = ''
    if [[ -z "''${VK_DRIVER_FILES:-}" ]]; then
      if [[ -d /sys/module/aurora ]]; then
        export VK_DRIVER_FILES=${lib.escapeShellArg stage2Icd}
        export DRIRC_CONFIGDIR="''${DRIRC_CONFIGDIR:-${stage2DrircDir}}"
        export MLX_OMARCHY_QUEUE_PRIORITY="''${MLX_OMARCHY_QUEUE_PRIORITY:-high}"
        export MLX_OMARCHY_CPU_UCLAMP="''${MLX_OMARCHY_CPU_UCLAMP:-1}"
        export MLX_OMARCHY_SDPA_ONLINE_ROPE_SPLIT="''${MLX_OMARCHY_SDPA_ONLINE_ROPE_SPLIT:-1}"
        export MLX_OMARCHY_SDPA_FLASH_STEEL="''${MLX_OMARCHY_SDPA_FLASH_STEEL:-1}"
        export MLX_OMARCHY_FUSED_CHAIN="''${MLX_OMARCHY_FUSED_CHAIN:-1}"
        export MLX_OMARCHY_CHAIN_KICK_EARLY="''${MLX_OMARCHY_CHAIN_KICK_EARLY:-1}"
        export MLX_OMARCHY_QMV_BATCH="''${MLX_OMARCHY_QMV_BATCH:-1}"
        export MLX_OMARCHY_QMV_BATCH8="''${MLX_OMARCHY_QMV_BATCH8:-1}"
        export MLX_OMARCHY_QMV_BATCH8_WIDE="''${MLX_OMARCHY_QMV_BATCH8_WIDE:-1}"
        export MLX_OMARCHY_QMV_Q4_B8_W2="''${MLX_OMARCHY_QMV_Q4_B8_W2:-1}"
        export MESA_VK_ENABLE_SUBMIT_THREAD="''${MESA_VK_ENABLE_SUBMIT_THREAD:-1}"
      else
        export VK_DRIVER_FILES=${lib.escapeShellArg stage1Icd}
      fi
    fi
    export LD_LIBRARY_PATH=${lib.escapeShellArg vulkanLibPath}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
    export MLX_OMARCHY_SDPA_ONLINE_ROPE="''${MLX_OMARCHY_SDPA_ONLINE_ROPE:-1}"
    export MLX_OMARCHY_BATCH_WORK="''${MLX_OMARCHY_BATCH_WORK:-10000000}"
    export MLX_OMARCHY_BATCH_NODES="''${MLX_OMARCHY_BATCH_NODES:-10000}"
    unset MLX_OMARCHY_ALLOW_NON_APPLE
  '';

  # r[impl onix.britton-mac-pro.mlx-fast-declarative]
  mlxFast = cohort.stdenvNoCC.mkDerivation {
    pname = "omarchy-mlx-fast";
    version = release;
    dontUnpack = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      cat > "$out/bin/mlx-omarchy" <<'EOF'
      #!${cohort.bash}/bin/bash
      set -euo pipefail
      ${icdSelectSnippet}
      export PYTHONNOUSERSITE=1
      exec ${python}/bin/python3.14 "$@"
      EOF
      cat > "$out/bin/mlx-omarchy-info" <<'EOF'
      #!${cohort.bash}/bin/bash
      set -euo pipefail
      ${icdSelectSnippet}
      exec ${mlx}/${python314.sitePackages}/mlx/bin/mlx-omarchy-info "$@"
      EOF
      chmod 0755 "$out/bin/mlx-omarchy" "$out/bin/mlx-omarchy-info"
      runHook postInstall
    '';
    meta = {
      description = "Declarative mlx-fast v0.7.58 superoptimized runtime (dual-ABI: Stage 1 Honeykrisp CoopMat & Stage 2 Aurora Borealis 170 GiB UMA)";
      license = lib.licenses.mit;
      platforms = [ "aarch64-linux" ];
      mainProgram = "mlx-omarchy";
    };
  };

  # r[impl onix.britton-mac-pro.mlx-openai-server]
  # Dynamic on-demand model residency & multi-model catalog controller (pure Nushell).
  # Removes the Qwen3-4B-4bit-only cap by discovering every staged MLX checkpoint
  # under /var/lib/mac-pro-mlx-serve/models/*, merging optional models.override.json,
  # exposing full 62 GiB Stage 1 Honeykrisp / 170 GiB Stage 2 Aurora Borealis G14D
  # budgets + 128 GiB AMX CPU spillover budget, and reaping idle isolated workers.
  residencyIdleEvictSeconds = 900;
  stage1GpuBudgetGiB = 62;
  stage2UmaBudgetGiB = 170;
  amxCpuBudgetGiB = 128;
  systemRamGiB = 192;
  maxResidentModels = 6;

  macProResidencyCtl = pkgs.writeScriptBin "mac-pro-model-residency-ctl" ''
    #!${lib.getExe pkgs.nushell}
    let state_root = ($env.STATE_DIRECTORY? | default "/var/lib/mac-pro-mlx-serve")
    let models_dir = $"($state_root)/models"
    let override_path = $"($state_root)/models.override.json"
    let catalog_path = $"($state_root)/models.json"
    let runtime_dir = ($env.RUNTIME_DIRECTORY? | default "/run/mac-pro-mlx-serve")
    let activity_path = $"($runtime_dir)/worker-activity.json"
    let idle_evict_sec = (($env.MLX_SERVE_IDLE_EVICT_SECONDS? | default "${toString residencyIdleEvictSeconds}") | into int)

    def active_gpu_budget_gib [] {
      if ("/sys/module/aurora" | path exists) {
        ${toString stage2UmaBudgetGiB}
      } else {
        ${toString stage1GpuBudgetGiB}
      }
    }

    def discover_models [] {
      if not ($models_dir | path exists) {
        return []
      }
      ls $models_dir
      | where type == "dir"
      | each {|d|
        let cfg = $"($d.name)/config.json"
        if ($cfg | path exists) {
          let base = ($d.name | path basename)
          {
            id: $"mac-pro/($base)",
            path: $d.name,
            preload: false,
            max_context: 131072,
            default_max_tokens: 16384,
            env: {},
          }
        } else {
          null
        }
      }
      | compact
    }

    def "main sync-catalog" [] {
      mkdir $models_dir
      let discovered = (discover_models)
      let overrides = if ($override_path | path exists) {
        try { (open $override_path | get -o models | default []) } catch { [] }
      } else {
        []
      }
      let override_ids = ($overrides | each {|m| $m.id? | default "" })
      let merged = (
        $overrides
        | append ($discovered | where {|m| not ($m.id in $override_ids) })
      )
      let budget = (active_gpu_budget_gib)
      let payload = {
        schema: "onix.mac-pro.model-residency.v1",
        residency_mode: "on-demand",
        idle_eviction_seconds: $idle_evict_sec,
        max_resident_models: ${toString maxResidentModels},
        active_gpu_budget_gib: $budget,
        stage1_gpu_budget_gib: ${toString stage1GpuBudgetGiB},
        stage2_uma_budget_gib: ${toString stage2UmaBudgetGiB},
        amx_cpu_budget_gib: ${toString amxCpuBudgetGiB},
        system_ram_gib: ${toString systemRamGiB},
        models: $merged,
      }
      $payload | to json --indent 2 | save -f $catalog_path
      $payload | to json --indent 2
    }

    def "main reap" [] {
      mkdir $runtime_dir
      let health_res = (do -i { ^${pkgs.curl}/bin/curl -fsS -m 3 http://127.0.0.1:13305/health } | complete)
      if $health_res.exit_code != 0 {
        exit 0
      }
      let health = (try { $health_res.stdout | from json } catch { return })
      let now = ((date now | format date "%s") | into int)
      let prev = if ($activity_path | path exists) {
        try { open $activity_path } catch { {} }
      } else {
        {}
      }
      let budget_gib = (active_gpu_budget_gib)
      let high_watermark_gib = (($budget_gib * 90) / 100)
      let total_active_gb = ($health.total_active_memory_gb? | default 0.0)
      let models = ($health.models? | default {})

      mut next_activity = {}
      mut evicted = []
      mut survivors = []
      mut remaining_active_gb = $total_active_gb
      for row in ($models | transpose id info) {
        let mid = $row.id
        let info = $row.info
        let is_worker = ($info.isolated_worker? | default false)
        let loaded = ($info.loaded? | default false)
        let pid = ($info.pid? | default null)
        if $is_worker and $loaded and ($pid != null) {
          let hits = (($info.ram_kv_hits? | default 0) + ($info.disk_kv_hits? | default 0))
          let prev_rec = ($prev | get -o $mid | default { last_active: $now, hits: $hits })
          let last_active = if $hits != ($prev_rec.hits? | default (-1)) {
            $now
          } else {
            ($prev_rec.last_active? | default $now)
          }
          let idle_for = ($now - $last_active)
          let worker_gb = ($info.active_memory_gb? | default 0.0)
          if $idle_for >= $idle_evict_sec {
            do -i { ^${pkgs.util-linux}/bin/kill -TERM ($pid | into string) }
            $remaining_active_gb = ($remaining_active_gb - $worker_gb)
            $evicted = ($evicted | append { model: $mid, pid: $pid, reason: "idle", idle_seconds: $idle_for, worker_memory_gb: $worker_gb })
          } else {
            $survivors = ($survivors | append { model: $mid, pid: $pid, last_active: $last_active, hits: $hits, idle_seconds: $idle_for, worker_memory_gb: $worker_gb })
          }
        }
      }
      for w in ($survivors | sort-by last_active) {
        if $remaining_active_gb > $high_watermark_gib {
          do -i { ^${pkgs.util-linux}/bin/kill -TERM ($w.pid | into string) }
          $remaining_active_gb = ($remaining_active_gb - $w.worker_memory_gb)
          $evicted = ($evicted | append { model: $w.model, pid: $w.pid, reason: "memory_pressure_lru", idle_seconds: $w.idle_seconds, worker_memory_gb: $w.worker_memory_gb })
        } else {
          $next_activity = ($next_activity | upsert $w.model { last_active: $w.last_active, hits: $w.hits, pid: $w.pid })
        }
      }
      $next_activity | to json --indent 2 | save -f $activity_path
      {
        budget_gib: $budget_gib,
        total_active_memory_gb: $total_active_gb,
        evicted: $evicted,
      } | to json --indent 2
    }

    def "main status" [] {
      let budget = (active_gpu_budget_gib)
      let catalog = if ($catalog_path | path exists) {
        try { open $catalog_path } catch { { models: [] } }
      } else {
        { models: [] }
      }
      {
        abi: (if ("/sys/module/aurora" | path exists) { "aurora-borealis-stage2" } else { "honeykrisp-stage1" }),
        active_gpu_budget_gib: $budget,
        stage1_gpu_budget_gib: ${toString stage1GpuBudgetGiB},
        stage2_uma_budget_gib: ${toString stage2UmaBudgetGiB},
        amx_cpu_budget_gib: ${toString amxCpuBudgetGiB},
        system_ram_gib: ${toString systemRamGiB},
        idle_eviction_seconds: $idle_evict_sec,
        registered_models: ($catalog.models? | default [] | length),
      } | to json --indent 2
    }

    def main [] {
      main status
    }
  '';

  mlxServe = cohort.writeShellApplication {
    name = "mac-pro-mlx-serve";
    runtimeInputs = [ cohort.coreutils ];
    text = ''
      # Verified M2 Ultra dual-ABI dispatch:
      # - linux-aurora (drm/aurora): Borealis 27.0-devel + 170.1 GiB UMA (heap_memory_percent=90) + 4 GiB SSBOs
      # - linux-asahi (drm/asahi): Stage 1 Honeykrisp CoopMat (439dc032d7, 7.26x BF16, 746.9 tok/s prefill)
      ${icdSelectSnippet}
      # Sandboxed persistent Mesa, SPIR-V, NVMe prefix KV caches, and dynamic multi-model registry inside StateDirectory.
      cache_root="''${STATE_DIRECTORY:-/var/lib/mac-pro-mlx-serve}"
      export MESA_SHADER_CACHE_DIR="''${MESA_SHADER_CACHE_DIR:-$cache_root/mesa-cache}"
      export MLX_OMARCHY_SPIRV_CACHE="''${MLX_OMARCHY_SPIRV_CACHE:-$cache_root/spirv-cache}"
      export MLX_SERVE_KV_CACHE_DIR="''${MLX_SERVE_KV_CACHE_DIR:-$cache_root/kv-cache}"
      export MLX_SERVE_MODELS_CONFIG="''${MLX_SERVE_MODELS_CONFIG:-$cache_root/models.json}"
      export MLX_SERVE_MAX_CONTEXT="''${MLX_SERVE_MAX_CONTEXT:-131072}"
      export MLX_SERVE_MAX_TOKENS="''${MLX_SERVE_MAX_TOKENS:-16384}"
      export MLX_SERVE_MAX_KV_BYTES="''${MLX_SERVE_MAX_KV_BYTES:-34359738368}"
      export MLX_SERVE_MAX_DISK_KV_BYTES="''${MLX_SERVE_MAX_DISK_KV_BYTES:-68719476736}"
      export MLX_SERVE_RESIDENCY_MODE="''${MLX_SERVE_RESIDENCY_MODE:-on-demand}"
      export MLX_SERVE_IDLE_EVICT_SECONDS="''${MLX_SERVE_IDLE_EVICT_SECONDS:-${toString residencyIdleEvictSeconds}}"
      export MLX_SERVE_STAGE1_GPU_BUDGET_GIB="''${MLX_SERVE_STAGE1_GPU_BUDGET_GIB:-${toString stage1GpuBudgetGiB}}"
      export MLX_SERVE_STAGE2_UMA_BUDGET_GIB="''${MLX_SERVE_STAGE2_UMA_BUDGET_GIB:-${toString stage2UmaBudgetGiB}}"
      export MLX_SERVE_AMX_CPU_BUDGET_GIB="''${MLX_SERVE_AMX_CPU_BUDGET_GIB:-${toString amxCpuBudgetGiB}}"
      export MLX_SERVE_SYSTEM_RAM_GIB="''${MLX_SERVE_SYSTEM_RAM_GIB:-${toString systemRamGiB}}"
      mkdir -p "$MESA_SHADER_CACHE_DIR" "$MLX_OMARCHY_SPIRV_CACHE" "$MLX_SERVE_KV_CACHE_DIR" "$cache_root/models"
      exec ${python}/bin/python3.14 -IB ${./mlx-serve.py} \
        --vendor-site ${assets}/vendor-site \
        --model-dir ${assets}/model \
        --model-id mac-pro/qwen3-4b-4bit \
        "$@"
    '';
  };

  amxServeStateDir = "/var/lib/mac-pro-amx-serve";
  amxServeModelPath = "${amxServeStateDir}/models/active.gguf";

  meshInvitePath = "/var/lib/mac-pro-mesh-llm/invite-britton-desktop";

  # r[impl onix.britton-mac-pro.mesh-llm-joiner]
  meshLlmConfig = import ../../modules/mesh-llm/mk-nixos-config.nix {
    inherit config lib pkgs;
    instanceName = "mesh-llm-private-inference";
    settings = {
      mode = "joiner";
      endpointUrl = "http://127.0.0.1:13305/v1";
      extraEndpoints = {
        # Port 13320 avoids mlx-serve.py's isolated worker ports (13306..13311).
        "mac-pro-amx" = "http://127.0.0.1:13320/v1";
      };
      researchMode = "disabled";
      researchArxivAddress = null;
      researchLayaAddress = null;
      researchTargetPeer = "";
      researchBackendUnits = [ ];
      researchHttpBindAddress = null;
      researchHttpPort = 7997;
      proxyActivationModel = "Qwen3-0.6B-Q4_K_M";
      proxyActivationContextSize = 512;
      apiPort = 9337;
      consolePort = 3131;
      meshBindAddress = "100.106.23.67";
      meshBindInterface = null;
      meshPort = 47916;
      meshName = "onix-private-inference";
      nodeName = "britton-mac-pro";
      backendUnit = "mac-pro-mlx-serve.service";
      backendExternallyManaged = false;
      residencyMode = "on-demand";
      memoryBudgetGiB = stage2UmaBudgetGiB;
      idleEvictionSeconds = residencyIdleEvictSeconds;
      spilloverPriority = 15;
      capabilities = [
        "vulkan"
        "g14d"
        "vulkan-coopmat"
        "aurora-borealis-uma-170g"
        "amx"
        "mlx-omarchy-v0.7.58"
        "multi-model-ondemand"
        "nvme-kv-cache"
      ];
    };
    joinTokens = [
      {
        name = "invite-britton-desktop";
        path = meshInvitePath;
      }
    ];
  };
in
lib.mkMerge [
  meshLlmConfig
  {
    environment.systemPackages = [
      mlxFast
      mlxServe
      macProResidencyCtl
    ];

    users.groups.mlx-serve = { };
    users.users.mlx-serve = {
      isSystemUser = true;
      group = "mlx-serve";
      extraGroups = [ "render" ];
      home = "/var/lib/mac-pro-mlx-serve";
    };

    # r[impl onix.britton-mac-pro.mlx-openai-server]
    systemd.services.mac-pro-mlx-serve = {
      description = "Mac Pro MLX-Vulkan dynamic multi-model OpenAI-compatible inference server (G14D 62/170 GiB UMA)";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" ];
      serviceConfig = {
        Type = "simple";
        User = "mlx-serve";
        Group = "mlx-serve";
        SupplementaryGroups = [ "render" ];
        StateDirectory = "mac-pro-mlx-serve";
        StateDirectoryMode = "0750";
        RuntimeDirectory = "mac-pro-mlx-serve";
        RuntimeDirectoryMode = "0750";
        WorkingDirectory = "/var/lib/mac-pro-mlx-serve";
        EnvironmentFile = "-/var/lib/mac-pro-mlx-serve/override.env";
        ExecStartPre = "${lib.getExe macProResidencyCtl} sync-catalog";
        ExecStart = lib.getExe mlxServe;
        Restart = "on-failure";
        RestartSec = "5s";
        TimeoutStartSec = "180s";
        TimeoutStopSec = "30s";
        NoNewPrivileges = true;
        PrivateDevices = false;
        DevicePolicy = "closed";
        DeviceAllow = [
          "/dev/dri/renderD128 rw"
          "/dev/dri/by-path/platform-406400000.gpu-render rw"
        ];
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        CapabilityBoundingSet = "";
        LockPersonality = true;
        UMask = "0027";
      };
    };

    # Dynamic on-demand residency idle-eviction reaper for Mac Pro isolated MLX workers.
    systemd.services.mac-pro-mlx-residency-reaper = {
      description = "Reap idle on-demand Mac Pro MLX model workers to reclaim G14D unified memory";
      after = [ "mac-pro-mlx-serve.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = "mlx-serve";
        Group = "mlx-serve";
        StateDirectory = "mac-pro-mlx-serve";
        RuntimeDirectory = "mac-pro-mlx-serve";
        RuntimeDirectoryPreserve = "yes";
        ExecStart = "${lib.getExe macProResidencyCtl} reap";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };

    systemd.timers.mac-pro-mlx-residency-reaper = {
      description = "Periodically reclaim idle Mac Pro MLX on-demand model workers";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "3min";
        OnUnitActiveSec = "2min";
        AccuracySec = "15s";
      };
    };

    # On-demand Apple AMX / 16 Avalanche P-core CPU spillover OpenAI server
    # (127.0.0.1:13320, clear of mlx-serve.py's isolated worker ports 13306..13311)
    # unlocking up to 128 GiB of the 192 GiB unified memory pool for oversized
    # GGUF models when Stage 1 G14D GPU heap is 62 GiB.
    systemd.tmpfiles.rules = [
      "d ${amxServeStateDir}/models 0750 mlx-serve mlx-serve -"
    ];

    systemd.services.mac-pro-amx-serve = {
      description = "Mac Pro Apple AMX / Avalanche P-core spillover OpenAI inference server (128 GiB pool)";
      after = [ "local-fs.target" ];
      wantedBy = [ "multi-user.target" ];
      unitConfig.ConditionPathExists = amxServeModelPath;
      environment = {
        OMP_NUM_THREADS = "16";
        OPENBLAS_NUM_THREADS = "16";
      };
      serviceConfig = {
        Type = "simple";
        Slice = "macproperformance.slice";
        User = "mlx-serve";
        Group = "mlx-serve";
        StateDirectory = "mac-pro-amx-serve";
        StateDirectoryMode = "0750";
        WorkingDirectory = amxServeStateDir;
        ExecStart = lib.escapeShellArgs [
          "${lib.getBin pkgs.llama-cpp}/bin/llama-server"
          "--host"
          "127.0.0.1"
          "--port"
          "13320"
          "--model"
          amxServeModelPath
          "--ctx-size"
          "32768"
          "--threads"
          "16"
          "--threads-batch"
          "16"
          "--flash-attn"
          "on"
          "--metrics"
          "--no-ui"
        ];
        Restart = "on-failure";
        RestartSec = "10s";
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_UNIX"
        ];
        CapabilityBoundingSet = "";
        LockPersonality = true;
        UMask = "0027";
      };
    };

    # Gate Mesh-LLM joiner startup on the operator-staged root-only invite token
    # so secrets stay outside Git and the Nix store (matching mac-pro-backup-wifi).
    systemd.services.mesh-llm-mesh-llm-private-inference = {
      after = [ "tailscaled.service" ];
      wants = [ "tailscaled.service" ];
      unitConfig.ConditionPathExists = meshInvitePath;
    };
  }
]
