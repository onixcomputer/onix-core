# Native Zero-Nix Mantle recipe for Oh My Pi (`omp`).
#
# Uses upstream's official standalone `omp-linux-x64` release executable
# wrapped through pinned glibc ld.so (preserving embedded Bun payload).
#
# Build directly on zero-Nix OnixOS without Nix:
#   mantle --nix-compat build onixos/packages/llm-agents/omp.ncl
let L = import "lib.ncl" in
let meta = (import "versions.ncl").packages.omp in
let fod_name = "omp-%{meta.version}-linux-x64" in
let src = L.fetchurl {
  name = fod_name,
  url = meta.url,
  hash = meta.hash,
}
in
let tc = L.toolchain in

L.mkDerivation {
  name = "omp-%{meta.version}",
  inputs = [src, tc.bash],
  script = m%"
    src_file=""
    for cand in "$NIX_STORE"/*-%{fod_name}; do
      if [ -f "$cand" ]; then
        src_file="$cand"
        break
      fi
    done
    if [ -z "$src_file" ]; then
      echo "omp: source binary %{fod_name} not mounted in $NIX_STORE" >&2
      exit 1
    fi

    $BB mkdir -p "$out/bin"
    $BB cp "$src_file" "$out/bin/.omp-wrapped"
    $BB chmod 0755 "$out/bin/.omp-wrapped"
    $BB cat > "$out/bin/omp" <<EOF
#!%{tc.bash}/bin/bash -e
exec "%{tc.glibc}/lib/ld-linux-x86-64.so.2" \
  --library-path "%{tc.glibc}/lib:%{tc.gcc_lib}/lib" \
  --argv0 "omp" \
  "$out/bin/.omp-wrapped" "\$@"
EOF
    $BB chmod 0755 "$out/bin/omp"
  "%,
}
