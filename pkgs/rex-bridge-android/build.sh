#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${REX_BRIDGE_OUT_DIR:-$HOME/.cache/rex-bridge-android}"
WORK_DIR="$OUT_DIR/work"
OUT_APK="$OUT_DIR/rex-bridge-debug.apk"
KEYSTORE="${REX_BRIDGE_KEYSTORE:-$HOME/.android/debug.keystore}"

mkdir -p "$OUT_DIR"
rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR/gen" "$WORK_DIR/classes" "$WORK_DIR/dex" "$WORK_DIR/jni/lib/arm64-v8a" "$WORK_DIR/assets/fonts"

if [[ -z "${ANDROID_SDK_ROOT:-}" ]]; then
  ANDROID_SDK_PKG="$(nix build --option builders '' --impure --no-link --print-out-paths --expr '
    let fl = builtins.getFlake "'"$SCRIPT_DIR/../.."'";
        pkgs = import fl.inputs.nixpkgs {
          system = "x86_64-linux";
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
  JAVA_HOME="$(nix build --option builders '' --impure --no-link --print-out-paths --expr '
    let fl = builtins.getFlake "'"$SCRIPT_DIR/../.."'";
        pkgs = import fl.inputs.nixpkgs { system = "x86_64-linux"; };
    in pkgs.jdk21_headless
  ')"
fi

if [[ -z "${ANDROID_NDK_CC:-}" ]]; then
  ANDROID_SDK_NDK_PKG="$(nix build --option builders '' --impure --no-link --print-out-paths --expr '
    let fl = builtins.getFlake "'"$SCRIPT_DIR/../.."'";
        pkgs = import fl.inputs.nixpkgs {
          system = "x86_64-linux";
          config = { allowUnfree = true; android_sdk.accept_license = true; };
        };
    in (pkgs.androidenv.composeAndroidPackages {
      platformVersions = [ "35" ];
      buildToolsVersions = [ "35.0.0" ];
      includeEmulator = false;
      includeSystemImages = false;
      includeNDK = true;
      ndkVersions = [ "27.0.12077973" ];
    }).androidsdk
  ')"
  ANDROID_NDK_CC="$ANDROID_SDK_NDK_PKG/libexec/android-sdk/ndk/27.0.12077973/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android31-clang"
fi

if [[ -z "${LIBGHOSTTY_ANDROID_PREFIX:-}" ]]; then
  LIBGHOSTTY_CACHE="$OUT_DIR/libghostty-vt-android-arm64"
  if [[ ! -f "$LIBGHOSTTY_CACHE/lib/libghostty-vt.a" || ! -f "$LIBGHOSTTY_CACHE/include/ghostty/vt/terminal.h" ]]; then
    echo "==> [0/7] cross-compiling libghostty-vt for aarch64-linux-android.31 (cached once)"
    LIBGHOSTTY_NIX="$(nix build --option builders '' --impure --no-link --print-out-paths --expr '
      let fl = builtins.getFlake "'"$SCRIPT_DIR/../.."'";
          pkgs = import fl.inputs.nixpkgs {
            system = "x86_64-linux";
            config = { allowUnfree = true; android_sdk.accept_license = true; };
          };
      in (pkgs.callPackage "'"$SCRIPT_DIR/default.nix"'" {}).passthru.libghosttyVtAndroid
    ')"
    rm -rf "$LIBGHOSTTY_CACHE"
    mkdir -p "$LIBGHOSTTY_CACHE"
    cp -rL "$LIBGHOSTTY_NIX"/* "$LIBGHOSTTY_CACHE/"
  fi
  LIBGHOSTTY_ANDROID_PREFIX="$LIBGHOSTTY_CACHE"
fi

if [[ -z "${NERD_FONT_DIR:-}" ]]; then
  NERD_FONT_PKG="$(nix build --option builders '' --impure --no-link --print-out-paths --expr '
    let fl = builtins.getFlake "'"$SCRIPT_DIR/../.."'";
        pkgs = import fl.inputs.nixpkgs { system = "x86_64-linux"; };
    in pkgs.nerd-fonts.caskaydia-cove
  ')"
  NERD_FONT_DIR="$NERD_FONT_PKG/share/fonts/truetype/NerdFonts/CaskaydiaCove"
fi

declare -A FONT_MAP=(
  ["CaskaydiaCoveNerdFontMono-Regular.ttf"]="nerd-regular.ttf"
  ["CaskaydiaCoveNerdFontMono-Bold.ttf"]="nerd-bold.ttf"
  ["CaskaydiaCoveNerdFontMono-Italic.ttf"]="nerd-italic.ttf"
  ["CaskaydiaCoveNerdFontMono-BoldItalic.ttf"]="nerd-bolditalic.ttf"
)
for src_ttf in "${!FONT_MAP[@]}"; do
  if [[ ! -f "$NERD_FONT_DIR/$src_ttf" ]]; then
    echo "error: missing Nerd Font file $NERD_FONT_DIR/$src_ttf" >&2
    exit 1
  fi
  cp "$NERD_FONT_DIR/$src_ttf" "$WORK_DIR/assets/fonts/${FONT_MAP[$src_ttf]}"
done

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

echo "==> [1/7] aapt2 compile"
"$BUILD_TOOLS/aapt2" compile \
  --dir "$SCRIPT_DIR/res" \
  -o "$WORK_DIR/res.zip"

echo "==> [2/7] aapt2 link"
"$BUILD_TOOLS/aapt2" link \
  -o "$WORK_DIR/unaligned.apk" \
  -I "$ANDROID_JAR" \
  --manifest "$SCRIPT_DIR/AndroidManifest.xml" \
  --java "$WORK_DIR/gen" \
  -R "$WORK_DIR/res.zip" \
  -A "$WORK_DIR/assets" \
  --auto-add-overlay \
  --min-sdk-version 31 \
  --target-sdk-version 35

echo "==> [3/7] javac (--release 17)"
mapfile -t JAVA_FILES < <(find "$WORK_DIR/gen" "$SCRIPT_DIR/src" -type f -name '*.java' | sort)
"$JAVA_HOME/bin/javac" \
  --release 17 \
  -Xlint:deprecation \
  -classpath "$ANDROID_JAR" \
  -d "$WORK_DIR/classes" \
  "${JAVA_FILES[@]}"

echo "==> [4/7] compile native JNI bridge against libghostty-vt (arm64-v8a, 16KB page aligned)"
"$ANDROID_NDK_CC" \
  --target=aarch64-linux-android31 \
  -shared -fPIC -O3 -Wall -Wextra \
  -I"$LIBGHOSTTY_ANDROID_PREFIX/include" \
  "$SCRIPT_DIR/jni/rex_ghostty_jni.c" \
  "$LIBGHOSTTY_ANDROID_PREFIX/lib/libghostty-vt.a" \
  -Wl,-z,max-page-size=16384 \
  -Wl,--gc-sections \
  -Wl,--strip-all \
  -llog -lm \
  -o "$WORK_DIR/jni/lib/arm64-v8a/librex_ghostty.so"

echo "==> [5/7] d8"
mapfile -t CLASS_FILES < <(find "$WORK_DIR/classes" -type f -name '*.class' | sort)
"$BUILD_TOOLS/d8" \
  --min-api 31 \
  --lib "$ANDROID_JAR" \
  --output "$WORK_DIR/dex" \
  "${CLASS_FILES[@]}"

echo "==> [6/7] package (classes.dex + uncompressed libghostty JNI) + zipalign (16KB)"
(
  cd "$WORK_DIR/dex"
  "$JAVA_HOME/bin/jar" ufM "$WORK_DIR/unaligned.apk" classes.dex
)
(
  cd "$WORK_DIR/jni"
  "$JAVA_HOME/bin/jar" ufM0 "$WORK_DIR/unaligned.apk" lib/arm64-v8a/librex_ghostty.so
)
"$BUILD_TOOLS/zipalign" -f -P 16 4 "$WORK_DIR/unaligned.apk" "$WORK_DIR/aligned.apk"

echo "==> [7/7] apksigner sign & verify"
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
