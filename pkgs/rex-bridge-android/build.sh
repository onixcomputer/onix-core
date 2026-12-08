#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${REX_BRIDGE_OUT_DIR:-$HOME/.cache/rex-bridge-android}"
WORK_DIR="$OUT_DIR/work"
OUT_APK="$OUT_DIR/rex-bridge-debug.apk"
KEYSTORE="${REX_BRIDGE_KEYSTORE:-$HOME/.android/debug.keystore}"

mkdir -p "$OUT_DIR"
rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR/gen" "$WORK_DIR/classes" "$WORK_DIR/dex"

if [[ -z "${ANDROID_SDK_ROOT:-}" ]]; then
  ANDROID_SDK_PKG="$(nix build --impure --no-link --print-out-paths --expr '
    let pkgs = import <nixpkgs> {
      config = { allowUnfree = true; android_sdk.accept_license = true; };
    };
    in (pkgs.androidenv.composeAndroidPackages {
      platformVersions = [ "35" ];
      buildToolsVersions = [ "35.0.0" ];
      includeEmulator = false;
      includeSystemImages = false;
      includeNDK = false;
    }).androidsdk
  ')"
  ANDROID_SDK_ROOT="$ANDROID_SDK_PKG/libexec/android-sdk"
fi

if [[ -z "${JAVA_HOME:-}" ]]; then
  JAVA_HOME="$(nix build --impure --no-link --print-out-paths --expr '(import <nixpkgs> {}).jdk21_headless')"
fi

export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"

BUILD_TOOLS="$ANDROID_SDK_ROOT/build-tools/35.0.0"
ANDROID_JAR="$ANDROID_SDK_ROOT/platforms/android-35/android.jar"

for tool in aapt2 d8 zipalign apksigner; do
  if [[ ! -x "$BUILD_TOOLS/$tool" ]]; then
    echo "error: missing $BUILD_TOOLS/$tool" >&2
    exit 1
  fi
done
if [[ ! -f "$ANDROID_JAR" ]]; then
  echo "error: missing $ANDROID_JAR" >&2
  exit 1
fi

if [[ ! -f "$KEYSTORE" ]]; then
  mkdir -p "$(dirname "$KEYSTORE")"
  "$JAVA_HOME/bin/keytool" -genkeypair -v \
    -keystore "$KEYSTORE" \
    -storepass android \
    -alias androiddebugkey \
    -keypass android \
    -keyalg RSA \
    -keysize 2048 \
    -validity 10000 \
    -dname "CN=Android Debug,O=Android,C=US"
fi

echo "==> [1/6] aapt2 compile"
"$BUILD_TOOLS/aapt2" compile \
  --dir "$SCRIPT_DIR/res" \
  -o "$WORK_DIR/res.zip"

echo "==> [2/6] aapt2 link"
"$BUILD_TOOLS/aapt2" link \
  -o "$WORK_DIR/unaligned.apk" \
  -I "$ANDROID_JAR" \
  --manifest "$SCRIPT_DIR/AndroidManifest.xml" \
  --java "$WORK_DIR/gen" \
  -R "$WORK_DIR/res.zip" \
  --auto-add-overlay \
  --min-sdk-version 31 \
  --target-sdk-version 35

echo "==> [3/6] javac (--release 17)"
mapfile -t JAVA_FILES < <(find "$WORK_DIR/gen" "$SCRIPT_DIR/src" -type f -name '*.java' | sort)
"$JAVA_HOME/bin/javac" \
  --release 17 \
  -Xlint:deprecation \
  -classpath "$ANDROID_JAR" \
  -d "$WORK_DIR/classes" \
  "${JAVA_FILES[@]}"

echo "==> [4/6] d8"
mapfile -t CLASS_FILES < <(find "$WORK_DIR/classes" -type f -name '*.class' | sort)
"$BUILD_TOOLS/d8" \
  --min-api 31 \
  --lib "$ANDROID_JAR" \
  --output "$WORK_DIR/dex" \
  "${CLASS_FILES[@]}"

echo "==> [5/6] package + zipalign"
(
  cd "$WORK_DIR/dex"
  "$JAVA_HOME/bin/jar" ufM "$WORK_DIR/unaligned.apk" classes.dex
)
"$BUILD_TOOLS/zipalign" -f -p 4 "$WORK_DIR/unaligned.apk" "$WORK_DIR/aligned.apk"

echo "==> [6/6] apksigner sign & verify"
"$BUILD_TOOLS/apksigner" sign \
  --ks "$KEYSTORE" \
  --ks-key-alias androiddebugkey \
  --ks-pass pass:android \
  --key-pass pass:android \
  --out "$OUT_APK" \
  "$WORK_DIR/aligned.apk"

"$BUILD_TOOLS/apksigner" verify --verbose "$OUT_APK"

echo ""
echo "Built APK: $OUT_APK ($(stat -c%s "$OUT_APK") bytes)"
