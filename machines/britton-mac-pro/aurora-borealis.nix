# Stage 2 opt-in Apple Silicon past-Asahi compute profile for britton-mac-pro:
# Aurora Borealis 27.0-devel Vulkan ICD (CoopMat + FP8 + NV_cooperative_matrix2 + 4 GiB SSBO)
# + drirc heap_memory_percent=90 (~170 GiB out of 189 GiB GPU-addressable RAM) + omarchy-ane tools.
#
# Guarded by an eval-time kernel-ICD ABI assertion: Borealis 27.0-devel requires linux-aurora
# (drm/aurora); stock linux-asahi 7.3.7 rejects Borealis 27.0 vkQueueSubmit with EINVAL.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.macPro.auroraBorealis;
  omarchyRepo = "https://pkgs.omarchy.org/edge/aarch64";

  vulkanAuroraBorealisIcd = pkgs.stdenvNoCC.mkDerivation {
    pname = "vulkan-aurora-borealis-icd";
    version = "27.0.0-devel-d3ab9bb2a0";
    src = pkgs.fetchurl {
      url = "${omarchyRepo}/vulkan-aurora-1%3A27.0.0_devel.20261220.243657.d3ab9bb2a08-3-aarch64.pkg.tar.zst";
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
      mkdir -p work "$out/lib" "$out/share/vulkan/icd.d"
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
      runHook postInstall
    '';
  };

  omarchyAneTools = pkgs.stdenvNoCC.mkDerivation {
    pname = "omarchy-ane-tools";
    version = "0.5.14-1";
    src = pkgs.fetchurl {
      url = "${omarchyRepo}/omarchy-ane-0.5.14-1-aarch64.pkg.tar.zst";
      sha256 = "0a5414923e8aa820b273f3d89497c5d9d235d075ec8d01a1540464f9ea5d8481";
    };
    nativeBuildInputs = [ pkgs.zstd ];
    dontUnpack = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      tar --zstd -xf "$src" -C "$out" --exclude='.PKGINFO' --exclude='.MTREE' --exclude='.BUILDINFO' --exclude='.INSTALL'
      runHook postInstall
    '';
  };
in
{
  options.macPro.auroraBorealis = {
    enable = lib.mkEnableOption "Stage 2 Aurora Borealis 27.0 + 170 GiB UMA heap + ANE tools (requires linux-aurora kernel)";

    linuxAuroraActive = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Set true only when booting linux-aurora (drm/aurora); enforces kernel-ICD ABI safety at eval time.";
    };

    heapMemoryPercent = lib.mkOption {
      type = lib.types.ints.between 25 92;
      default = 90;
      description = "Borealis drirc heap_memory_percent (90 => ~170.1 GiB GPU-addressable RAM on 189 GiB M2 Ultra).";
    };

    enableAneTools = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install open-source omarchy-ane tools and M2 Ultra t6022 overlays.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.linuxAuroraActive;
        message = ''
          macPro.auroraBorealis.enable requires linux-aurora (drm/aurora) with linuxAuroraActive = true.
          Stock linux-asahi 7.3.7 rejects Borealis 27.0 vkQueueSubmit with EINVAL; use mlx-serve.nix's
          Stage 1 omarchy-mlx-vulkan CoopMat ICD on linux-asahi instead.
        '';
      }
    ];

    environment.systemPackages = [
      vulkanAuroraBorealisIcd
    ] ++ lib.optional cfg.enableAneTools omarchyAneTools;

    environment.etc."drirc.d/99-onix-borealis-uma.conf".text = ''
      <?xml version="1.0"?>
      <driconf>
        <device driver="hk">
          <application name="OnixOS Apple Silicon Compute" executable="python3.14">
            <option name="heap_memory_percent" value="${toString cfg.heapMemoryPercent}" />
          </application>
          <application name="OnixOS MLX Serve" executable="mac-pro-mlx-serve">
            <option name="heap_memory_percent" value="${toString cfg.heapMemoryPercent}" />
          </application>
        </device>
      </driconf>
    '';

    systemd.services.mac-pro-mlx-serve.environment = {
      VK_DRIVER_FILES = lib.mkForce "${vulkanAuroraBorealisIcd}/share/vulkan/icd.d/aurora_borealis_icd.aarch64.json";
    };
  };
}
