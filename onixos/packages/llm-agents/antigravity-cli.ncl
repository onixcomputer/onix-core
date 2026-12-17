# Native Zero-Nix Mantle recipe for Google Antigravity CLI (`agy`).
#
# Build directly on zero-Nix OnixOS without Nix:
#   mantle --nix-compat build onixos/packages/llm-agents/antigravity-cli.ncl
let L = import "lib.ncl" in
let meta = (import "versions.ncl").packages."antigravity-cli" in
let fod_name = "antigravity-cli-%{meta.version}-src.tar.gz" in
let src = L.fetchurl {
  name = fod_name,
  url = meta.url,
  hash = meta.hash,
}
in
let tc = L.toolchain in

L.mkDerivation {
  name = "antigravity-cli-%{meta.version}",
  inputs = [src],
  script = m%"
    src_file=""
    for cand in "$NIX_STORE"/*-%{fod_name}; do
      if [ -f "$cand" ]; then
        src_file="$cand"
        break
      fi
    done
    if [ -z "$src_file" ]; then
      echo "antigravity-cli: source tarball %{fod_name} not mounted in $NIX_STORE" >&2
      exit 1
    fi

    work="$PWD/unpack"
    $BB mkdir -p "$work" "$out/bin"
    $BB tar -xzf "$src_file" -C "$work"

    bin_src=""
    for candidate in "$work/antigravity" "$work/agy" "$work"/*/antigravity "$work"/*/agy; do
      if [ -f "$candidate" ]; then
        bin_src="$candidate"
        break
      fi
    done
    if [ -z "$bin_src" ]; then
      echo "antigravity-cli: extracted tarball contained no antigravity/agy binary" >&2
      $BB ls -la "$work" >&2
      exit 1
    fi

    $BB cp "$bin_src" "$out/bin/agy"
    $BB chmod 0755 "$out/bin/agy"
    "$PATCHELF" \
      --set-interpreter "%{tc.glibc}/lib/ld-linux-x86-64.so.2" \
      --set-rpath "%{tc.glibc}/lib:%{tc.gcc_lib}/lib" \
      "$out/bin/agy"
  "%,
}
