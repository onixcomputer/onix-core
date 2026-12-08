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
    includeNDK = false;
  };
  androidSdk = "${androidComposition.androidsdk}/libexec/android-sdk";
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

  meta = {
    description = "Pure-Android-SDK native companion APK for Rex fleet (Pixel Fold / Android 16)";
    platforms = [ "x86_64-linux" ];
  };
}
