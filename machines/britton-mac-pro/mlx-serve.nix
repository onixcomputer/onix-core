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

  icd = "${omarchyCoopmatIcd}/share/vulkan/icd.d/omarchy_coopmat_icd.aarch64.json";
  vulkanLibPath = lib.makeLibraryPath [ cohort.vulkan-loader ];
  wrapperArgs = lib.escapeShellArgs [
    "--set-default"
    "VK_DRIVER_FILES"
    icd
    "--set-default"
    "MLX_OMARCHY_SDPA_ONLINE_ROPE"
    "1"
    "--set-default"
    "MLX_OMARCHY_BATCH_WORK"
    "100000"
    "--unset"
    "MLX_OMARCHY_ALLOW_NON_APPLE"
    "--prefix"
    "LD_LIBRARY_PATH"
    ":"
    vulkanLibPath
  ];

  # r[impl onix.britton-mac-pro.mlx-fast-declarative]
  mlxFast = cohort.stdenvNoCC.mkDerivation {
    pname = "omarchy-mlx-fast";
    version = release;
    dontUnpack = true;
    nativeBuildInputs = [ makeWrapper ];
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      makeWrapper ${python}/bin/python3.14 "$out/bin/mlx-omarchy" \
        ${wrapperArgs} --set PYTHONNOUSERSITE 1
      makeWrapper ${mlx}/${python314.sitePackages}/mlx/bin/mlx-omarchy-info \
        "$out/bin/mlx-omarchy-info" ${wrapperArgs}
      runHook postInstall
    '';
    meta = {
      description = "Declarative mlx-fast v0.7.58 superoptimized runtime for Apple GPUs via Honeykrisp Vulkan";
      license = lib.licenses.mit;
      platforms = [ "aarch64-linux" ];
      mainProgram = "mlx-omarchy";
    };
  };

  # r[impl onix.britton-mac-pro.mlx-openai-server]
  mlxServe = cohort.writeShellApplication {
    name = "mac-pro-mlx-serve";
    runtimeInputs = [ cohort.coreutils ];
    text = ''
      export VK_DRIVER_FILES=${lib.escapeShellArg icd}
      export LD_LIBRARY_PATH=${lib.escapeShellArg vulkanLibPath}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
      # Verified M2 Ultra Honeykrisp superoptimization: fuses RoPE+KV+SDPA (-72 dispatches/tok)
      # and packs each decode step into 1 vkQueueSubmit (7x fewer ioctls, 43x fewer flushes).
      export MLX_OMARCHY_SDPA_ONLINE_ROPE="''${MLX_OMARCHY_SDPA_ONLINE_ROPE:-1}"
      export MLX_OMARCHY_BATCH_WORK="''${MLX_OMARCHY_BATCH_WORK:-100000}"
      # Sandboxed persistent Mesa & SPIR-V caches inside StateDirectory (/var/lib/mac-pro-mlx-serve).
      cache_root="''${STATE_DIRECTORY:-/var/lib/mac-pro-mlx-serve}"
      export MESA_SHADER_CACHE_DIR="''${MESA_SHADER_CACHE_DIR:-$cache_root/mesa-cache}"
      export MLX_OMARCHY_SPIRV_CACHE="''${MLX_OMARCHY_SPIRV_CACHE:-$cache_root/spirv-cache}"
      mkdir -p "$MESA_SHADER_CACHE_DIR" "$MLX_OMARCHY_SPIRV_CACHE"
      unset MLX_OMARCHY_ALLOW_NON_APPLE
      exec ${python}/bin/python3.14 -IB ${./mlx-serve.py} \
        --vendor-site ${assets}/vendor-site \
        --model-dir ${assets}/model \
        --model-id mac-pro/qwen3-4b-4bit \
        "$@"
    '';
  };

  meshInvitePath = "/var/lib/mac-pro-mesh-llm/invite-britton-desktop";

  # r[impl onix.britton-mac-pro.mesh-llm-joiner]
  meshLlmConfig = import ../../modules/mesh-llm/mk-nixos-config.nix {
    inherit config lib pkgs;
    instanceName = "mesh-llm-private-inference";
    settings = {
      mode = "joiner";
      endpointUrl = "http://127.0.0.1:13305/v1";
      extraEndpoints = { };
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
      description = "Mac Pro MLX-Vulkan OpenAI-compatible inference server";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" ];
      serviceConfig = {
        Type = "simple";
        User = "mlx-serve";
        Group = "mlx-serve";
        SupplementaryGroups = [ "render" ];
        StateDirectory = "mac-pro-mlx-serve";
        StateDirectoryMode = "0750";
        WorkingDirectory = "/var/lib/mac-pro-mlx-serve";
        EnvironmentFile = "-/var/lib/mac-pro-mlx-serve/override.env";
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

    # Gate Mesh-LLM joiner startup on the operator-staged root-only invite token
    # so secrets stay outside Git and the Nix store (matching mac-pro-backup-wifi).
    systemd.services.mesh-llm-mesh-llm-private-inference = {
      after = [ "tailscaled.service" ];
      wants = [ "tailscaled.service" ];
      unitConfig.ConditionPathExists = meshInvitePath;
    };
  }
]
