{
  pkgs ? import <nixpkgs> {
    config = {
      allowUnfree = true;
      android_sdk.accept_license = true;
    };
  },
}:
let
  androidComposition = pkgs.androidenv.composeAndroidPackages {
    platformVersions = [ "35" ];
    buildToolsVersions = [ "35.0.0" ];
    includeEmulator = false;
    includeSystemImages = false;
    includeNDK = true;
    ndkVersions = [ "27.0.12077973" ];
  };
  androidSdk = "${androidComposition.androidsdk}/libexec/android-sdk";
  androidNdk = "${androidSdk}/ndk/27.0.12077973";
  androidNdkCc = "${androidNdk}/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android31-clang";

  libghosttyVtAndroid = pkgs.stdenvNoCC.mkDerivation {
    pname = "libghostty-vt-android-arm64";
    version = pkgs.libghostty-vt.version;
    src = pkgs.libghostty-vt.src;

    nativeBuildInputs = [
      pkgs.zig_0_16
      pkgs.gitMinimal
      pkgs.pkg-config
    ];

    dontConfigure = true;

    buildPhase = ''
      runHook preBuild
      export HOME="$TMPDIR"
      export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-cache"
      export ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local"
      export ANDROID_NDK_HOME="${androidNdk}"
      export ANDROID_NDK_ROOT="${androidNdk}"
      zig build \
        --system "${pkgs.libghostty-vt.deps}" \
        --prefix "$out" \
        -Dtarget=aarch64-linux-android.31 \
        -Dcpu=baseline \
        -Doptimize=ReleaseFast \
        -Dapp-runtime=none \
        -Demit-lib-vt=true \
        -Dsimd=true \
        -Dlib-version-string="${pkgs.libghostty-vt.version}-android"
      runHook postBuild
    '';

    dontInstall = true;
  };
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "rex-bridge-android";
  version = "1.0.0";
  src = ./.;

  nativeBuildInputs = [
    pkgs.bash
    pkgs.coreutils
    pkgs.findutils
    pkgs.jdk21_headless
  ];

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    export ANDROID_SDK_ROOT="${androidSdk}"
    export JAVA_HOME="${pkgs.jdk21_headless}"
    export ANDROID_NDK_CC="${androidNdkCc}"
    export LIBGHOSTTY_ANDROID_PREFIX="${libghosttyVtAndroid}"
    export NERD_FONT_DIR="${pkgs.nerd-fonts.caskaydia-cove}/share/fonts/truetype/NerdFonts/CaskaydiaCove"
    export REX_BRIDGE_OUT_DIR="$TMPDIR/out"
    export REX_BRIDGE_KEYSTORE="$TMPDIR/debug.keystore"
    bash ./build.sh
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 "$TMPDIR/out/rex-bridge-debug.apk" "$out/rex-bridge-debug.apk"
    runHook postInstall
  '';

  passthru = {
    inherit libghosttyVtAndroid;
  };

  meta = {
    description = "Native Android 16 Material 3 + libghostty-vt HOME launcher & Rex session windows";
    platforms = [ "x86_64-linux" ];
  };
}
