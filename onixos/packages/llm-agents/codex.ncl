# Native Zero-Nix Mantle recipe for OpenAI Codex CLI (`codex`).
#
# Uses upstream's official static x86_64-unknown-linux-musl release tarball
# (zero 12 GiB ThinLTO Rust compile, zero glibc runtime dependency).
#
# Build directly on zero-Nix OnixOS without Nix:
#   mantle --nix-compat build onixos/packages/llm-agents/codex.ncl
let L = import "lib.ncl" in
let meta = (import "versions.ncl").packages.codex in
let fod_name = "codex-%{meta.version}-musl.tar.gz" in
let src = L.fetchurl {
  name = fod_name,
  url = meta.url,
  hash = meta.hash,
}
in

L.mkDerivation {
  name = "codex-%{meta.version}",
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
      echo "codex: source tarball %{fod_name} not mounted in $NIX_STORE" >&2
      exit 1
    fi

    work="$PWD/unpack"
    $BB mkdir -p "$work" "$out/bin"
    $BB tar -xzf "$src_file" -C "$work"

    bin_src=""
    for candidate in "$work/codex-x86_64-unknown-linux-musl" "$work/codex" "$work"/*/codex*; do
      if [ -f "$candidate" ]; then
        bin_src="$candidate"
        break
      fi
    done
    if [ -z "$bin_src" ]; then
      echo "codex: extracted tarball contained no codex binary" >&2
      $BB ls -la "$work" >&2
      exit 1
    fi

    $BB cp "$bin_src" "$out/bin/codex"
    $BB chmod 0755 "$out/bin/codex"
  "%,
}
