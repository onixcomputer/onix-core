{
  lib,
  stdenv,
  fetchurl,
  patchelf,
  makeWrapper,
  glib,
  gst_all_1,
  pipewire,
  fdk_aac,
  libpulseaudio,
  pulseaudio,
}:
let
  version = "0.7.0";

  sources = {
    x86_64-linux = {
      arch = "x86_64";
      hash = "sha256-xjfRaChFWiEUaRFN4668DDLQdAA492U0j4EjEC1NSbw=";
    };
    aarch64-linux = {
      arch = "arm64";
      hash = "sha256-AaR5xg/slaODJ7TmFp9QQA+QzkNgwveMHtTaUZAzvOk=";
    };
  };

  sourceInfo =
    sources.${stdenv.hostPlatform.system}
      or (throw "doubletake: unsupported system ${stdenv.hostPlatform.system}");

  gstPluginPackages = [
    gst_all_1.gstreamer
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
    gst_all_1.gst-plugins-bad
    gst_all_1.gst-plugins-ugly
    gst_all_1.gst-libav
    pipewire
  ];

  # doubletake is a prebuilt cgo Go binary. Modifying DT_RUNPATH via
  # autoPatchelfHook/patchelf --set-rpath corrupts its PHDR/LOAD layout
  # ("the PHDR segment is not covered by a LOAD segment" -> SIGSEGV).
  # Patch only the ELF interpreter and provide all needed + dlopen'd shared
  # libraries via wrapped LD_LIBRARY_PATH instead.
  runtimeLibraries = [
    glib
    gst_all_1.gstreamer
    gst_all_1.gst-plugins-base
    fdk_aac
    libpulseaudio
    pipewire
  ];
in
stdenv.mkDerivation {
  pname = "doubletake";
  inherit version;

  src = fetchurl {
    url = "https://github.com/omarroth/doubletake/releases/download/v${version}/doubletake-v${version}-linux-${sourceInfo.arch}.tar.gz";
    inherit (sourceInfo) hash;
  };

  sourceRoot = "usr";

  nativeBuildInputs = [
    patchelf
    makeWrapper
  ];

  buildInputs = gstPluginPackages ++ runtimeLibraries;

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontPatchELF = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 bin/doubletake "$out/bin/doubletake"
    patchelf --set-interpreter "$(cat "$NIX_CC/nix-support/dynamic-linker")" "$out/bin/doubletake"

    install -Dm644 share/man/man1/doubletake.1 "$out/share/man/man1/doubletake.1"
    install -Dm644 share/bash-completion/completions/doubletake \
      "$out/share/bash-completion/completions/doubletake"
    install -Dm644 share/licenses/doubletake/COPYING.GPL \
      "$out/share/licenses/doubletake/COPYING.GPL"
    install -Dm644 share/licenses/doubletake/LICENSE \
      "$out/share/licenses/doubletake/LICENSE"

    install -Dm644 lib/systemd/user/doubletake.service \
      "$out/lib/systemd/user/doubletake.service"
    substituteInPlace "$out/lib/systemd/user/doubletake.service" \
      --replace-fail "/usr/bin/doubletake" "$out/bin/doubletake"

    wrapProgram "$out/bin/doubletake" \
      --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : "${lib.makeSearchPathOutput "lib" "lib/gstreamer-1.0" gstPluginPackages}" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath runtimeLibraries}" \
      --prefix PATH : "${lib.makeBinPath [ pulseaudio ]}"

    runHook postInstall
  '';

  doInstallCheck = stdenv.buildPlatform.canExecute stdenv.hostPlatform;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/doubletake" -version
    "$out/bin/doubletake" --help > /dev/null
    runHook postInstallCheck
  '';

  meta = {
    description = "Wayland and X11 AirPlay screen mirroring and audio sender for Linux";
    homepage = "https://github.com/omarroth/doubletake";
    license = [
      lib.licenses.lgpl3Only
      lib.licenses.gpl3Only
    ];
    mainProgram = "doubletake";
    platforms = builtins.attrNames sources;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
