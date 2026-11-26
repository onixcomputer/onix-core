# Keep the dedicated package authority and runtime pins; repair its consumers
# for the TT-Metal SDK already selected by that authority.
{ inputs, pkgs }:
let
  upstream = inputs.tenstorrent-nix.packages.${pkgs.stdenv.hostPlatform.system};
  umd = upstream.tt-umd.overrideAttrs (previous: {
    # Python's feature-test macros must precede fmt's standard-library headers.
    # TT-Metal's vendored UMD has no simulation bindings, so only the
    # standalone package takes the second patch.
    patches = (previous.patches or [ ]) ++ [
      ./umd-python-include-order.patch
      ./umd-simulation-include-order.patch
    ];
    # GoogleTest 1.18 deprecates gmock's Invoke() wrappers, which UMD's tests
    # still use under -Werror. Keep the warning, not the build failure.
    env = (previous.env or { }) // {
      NIX_CFLAGS_COMPILE = toString [
        (previous.env.NIX_CFLAGS_COMPILE or "")
        "-Wno-error=deprecated-declarations"
      ];
    };
  });
  # Reuse the authority's exact ELFIO source selected for nested tt-exalens.
  elfioSourcePrefix = "-DCPM_ELFIO_SOURCE:STRING=";
  elfioSourceFlag =
    pkgs.lib.findFirst (pkgs.lib.hasPrefix elfioSourcePrefix)
      (throw "The pinned TT-Metal package no longer selects an ELFIO source")
      upstream.tt-metal.cmakeFlags;
  elfio = pkgs.applyPatches {
    name = "elfio-cstdint";
    src = pkgs.lib.removePrefix elfioSourcePrefix elfioSourceFlag;
    patches = [ ./elfio-cstdint.patch ];
  };
  metal = upstream.tt-metal.overrideAttrs (previous: {
    sfpi = previous.sfpi.overrideAttrs (sfpiPrevious: {
      # The x86_64 frontends need more than one 4 KiB page for relocated ELF
      # metadata. Otherwise patchelf 0.19.2 creates overlapping PT_LOADs and
      # glibc's loader crashes before cc1/cc1plus can process any source.
      patchelfFlags =
        (sfpiPrevious.patchelfFlags or [ ])
        ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isx86_64 [
          "--page-size"
          "65536"
        ];
    });
    cmakeFlags = map (
      flag:
      if pkgs.lib.hasPrefix elfioSourcePrefix flag then
        pkgs.lib.cmakeFeature "CPM_ELFIO_SOURCE" (toString elfio)
      else
        flag
    ) previous.cmakeFlags;
    postPatch = (previous.postPatch or "") + ''
      patch -d tt_metal/third_party/umd -p1 < ${./umd-python-include-order.patch}
    '';
  });
  tracyTools = upstream.tt-metal-tracy-tools.override { tt-metal = metal; };
  qwen = upstream.qwen38.override {
    tt-metal = metal;
    tt-metal-tracy-tools = tracyTools;
  };
  smi = upstream.tt-smi.override { tt-umd = umd; };
  simulator = upstream.ttsim.override { tt-metal = metal; };
  patchRwkv =
    package:
    package.overrideAttrs (previous: {
      patches = (previous.patches or [ ]) ++ [ ./rwkv-shape-diagnostics.patch ];
    });
  diagnosticMetal = metal.overrideAttrs (previous: {
    pname = "${previous.pname}-fetch-queue-diagnostics";
    patches = (previous.patches or [ ]) ++ [ ./fetch-queue-diagnostics.patch ];
  });
  runtime = patchRwkv (
    upstream.rwkv7-p150x2-runtime.override {
      tt-metal = metal;
      tt-umd = umd;
    }
  );
  diagnosticRuntime = patchRwkv (
    upstream.rwkv7-p150x2-fetch-queue-diagnostic-runtime.override {
      tt-metal = diagnosticMetal;
      tt-umd = umd;
    }
  );
  # Match the pinned fork's CTest fixture, including its upstream checksum.
  llamaTestModel = pkgs.fetchurl {
    url = "https://huggingface.co/ggml-org/models/resolve/main/tinyllamas/stories15M-q4_0.gguf";
    hash = "sha256-ZpZ/vs5tvpeIZZP9u3NYlYSSfikRnsMfCAkHMtGGFzk=";
  };
in
upstream
// {
  tt-umd = umd;
  tt-metal = metal;
  tt-metal-tracy-tools = tracyTools;
  tt-smi = smi;
  tt-system-tools = upstream.tt-system-tools.override { tt-smi = smi; };
  ttsim = simulator;
  ttwkv7 = upstream.ttwkv7.override { tt-metal = metal; };
  qwen38 = qwen;
  qwen36 = qwen;
  llama-cpp-metalium =
    (upstream.llama-cpp-metalium.override {
      tt-metal = metal;
      tt-umd = umd;
    }).overrideAttrs
      (previous: {
        # The fork selects linked backends; nixpkgs' dynamic-backend install
        # directory is invalid when GGML_BACKEND_DL is disabled.
        cmakeFlags = builtins.filter (
          flag: !(pkgs.lib.hasPrefix "-DGGML_BACKEND_DIR:" flag)
        ) previous.cmakeFlags;
        # Nixpkgs' backend-init fix remains necessary, but its newer logger
        # context is absent from the pinned Metalium fork. Rebase only it.
        patches = map (
          patch:
          if pkgs.lib.hasSuffix "-07ccce23cf7fe3c84e13d810accff672b1d966bf.patch" (toString patch) then
            ./llama-archs-backend-init.patch
          else
            patch
        ) (previous.patches or [ ]);
        # Upstream's strict substitutions must run before the SDK migration.
        postPatch = (previous.postPatch or "") + ''
          patch -p1 < ${./llama-metal-077.patch}
          patch -p1 < ${./llama-metal-lifecycle.patch}
        '';
        # CMake verifies this fixture's hash and skips its network download.
        preCheck = (previous.preCheck or "") + ''
          install -Dm644 ${llamaTestModel} tinyllamas/stories15M-q4_0.gguf
        '';
      });
  rwkv7-p150x2-runtime = runtime;
  rwkv7-p150x2-fetch-queue-diagnostic-runtime = diagnosticRuntime;
  rwkv7-p150x2-evidence = upstream.rwkv7-p150x2-evidence.override {
    ttsim = simulator;
    tt-smi = smi;
    deviceRuntime = runtime;
    diagnosticDeviceRuntime = diagnosticRuntime;
  };
}
