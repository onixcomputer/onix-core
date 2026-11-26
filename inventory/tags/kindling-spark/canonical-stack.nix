{ pkgs, lib }:
let
  abi = "6.17.0-1029-nvidia";
  version = "6.17.13";
  imageDeb = pkgs.fetchurl {
    url = "https://ports.ubuntu.com/ubuntu-ports/pool/main/l/linux-signed-nvidia-6.17/linux-image-6.17.0-1029-nvidia_6.17.0-1029.29_arm64.deb";
    sha256 = "48f6e261d1ca650e533101c6d399f9f5f7e257e1aa9124539c10df41d33f987b";
  };
  modulesDeb = pkgs.fetchurl {
    url = "https://ports.ubuntu.com/ubuntu-ports/pool/main/l/linux-nvidia-6.17/linux-modules-6.17.0-1029-nvidia_6.17.0-1029.29_arm64.deb";
    sha256 = "276a1a1858894dab7f6430a50172e4e3e3332a90971e2ab395ed1feaddb7649e";
  };
  nvidiaDeb = pkgs.fetchurl {
    url = "https://ports.ubuntu.com/ubuntu-ports/pool/restricted/l/linux-restricted-signatures-nvidia-6.17/linux-modules-nvidia-580-open-6.17.0-1029-nvidia_6.17.0-1029.29+1_arm64.deb";
    sha256 = "fecf150f3efc06bb990d35aa8160853e67e77955f70f3af5ea3557a7e1b964f4";
  };
  # Only the standard metadata/config reader is used. Nothing compiles this kernel.
  interface = pkgs.linuxManualConfig {
    inherit version;
    modDirVersion = abi;
    src = imageDeb;
    configfile = ./kernel.config;
  };
  kernel = lib.makeOverridable (
    {
      features ? { },
      kernelPatches ? [ ],
    }:
    assert kernelPatches == [ ];
    pkgs.stdenvNoCC.mkDerivation {
      pname = "linux-canonical-nvidia";
      inherit version;
      nativeBuildInputs = [
        pkgs.dpkg
        pkgs.kmod
      ];
      phases = [ "installPhase" ];
      installPhase = ''
        mkdir -p tree "$out/lib/modules"
        dpkg-deb -x ${imageDeb} tree
        dpkg-deb -x ${modulesDeb} tree
        dpkg-deb -x ${nvidiaDeb} tree
        cmp ${./kernel.config} tree/boot/config-${abi}
        cp tree/boot/vmlinuz-${abi} "$out/Image"
        cp tree/boot/System.map-${abi} "$out/System.map"
        cp tree/boot/config-${abi} "$out/config"
        cp -a tree/lib/modules/${abi} "$out/lib/modules/"
        rm -f "$out/lib/modules/${abi}/build" "$out/lib/modules/${abi}/source"
        depmod -b "$out" -a ${abi}
      '';
      passthru = {
        inherit features;
        buildDTBs = false;
        inherit (interface)
          config
          configfile
          modDirVersion
          target
          kernelAtLeast
          kernelOlder
          baseVersion
          moduleBuildDependencies
          stdenv
          ;
      };
    }
  ) { features.efiBootStub = true; };
  userspace =
    (pkgs.linuxPackages.nvidiaPackages.mkDriver {
      version = "580.173.02";
      sha256_64bit = null;
      sha256_aarch64 = "sha256-1lvVYIfvTXjwSoCNp4g8NaWQHF/TfpXRUKdgLrqXqoA=";
      persistencedVersion = "580.173.02";
      persistencedSha256 = "sha256-j8YM1w231X+JIP3c3TpUNurEBumEu1stVjzFGWu1JXE=";
      useSettings = false;
    }).override
      {
        firmware = true;
        acceptLicense = true;
      };
in
assert pkgs.stdenv.hostPlatform.isAarch64;
{
  kernelPackages = pkgs.linuxPackagesFor kernel;
  driver = userspace // {
    open = kernel;
    mod = kernel;
  };
  inherit imageDeb modulesDeb nvidiaDeb;
}
