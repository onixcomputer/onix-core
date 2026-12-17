# Native Zero-Nix Mantle recipe for Anthropic Claude Code CLI (`claude`).
#
# Preserves the standalone Bun executable intact (no stripping / no patchelf on
# the appended JS payload) and wraps it through pinned glibc ld.so with
# DISABLE_AUTOUPDATER=1, DISABLE_INSTALLATION_CHECKS=1, and pinned socat + bwrap.
#
# Build directly on zero-Nix OnixOS without Nix:
#   mantle --nix-compat build onixos/packages/llm-agents/claude-code.ncl
let L = import "lib.ncl" in
let meta = (import "versions.ncl").packages."claude-code" in
let fod_name = "claude-code-%{meta.version}-bin" in
let src = L.fetchurl {
  name = fod_name,
  url = meta.url,
  hash = meta.hash,
}
in
let tc = L.toolchain in

L.mkDerivation {
  name = "claude-code-%{meta.version}",
  inputs = [src, tc.bash, tc.socat, tc.bubblewrap],
  script = m%"
    src_file=""
    for cand in "$NIX_STORE"/*-%{fod_name}; do
      if [ -f "$cand" ]; then
        src_file="$cand"
        break
      fi
    done
    if [ -z "$src_file" ]; then
      echo "claude-code: source binary %{fod_name} not mounted in $NIX_STORE" >&2
      exit 1
    fi

    $BB mkdir -p "$out/bin"
    $BB cp "$src_file" "$out/bin/.claude-wrapped"
    $BB chmod 0755 "$out/bin/.claude-wrapped"
    $BB cat > "$out/bin/claude" <<EOF
#!%{tc.bash}/bin/bash -e
export DISABLE_AUTOUPDATER='1'
export FORCE_AUTOUPDATE_PLUGINS=\${FORCE_AUTOUPDATE_PLUGINS-'1'}
export CLAUDE_CODE_CERT_STORE=\${CLAUDE_CODE_CERT_STORE-'system'}
export DISABLE_NON_ESSENTIAL_MODEL_CALLS=\${DISABLE_NON_ESSENTIAL_MODEL_CALLS-'1'}
export DISABLE_INSTALLATION_CHECKS='1'
export PATH="%{tc.bubblewrap}/bin:%{tc.socat}/bin:\${PATH}"
exec "%{tc.glibc}/lib/ld-linux-x86-64.so.2" \
  --library-path "%{tc.glibc}/lib:%{tc.gcc_lib}/lib" \
  --argv0 "claude" \
  "$out/bin/.claude-wrapped" "\$@"
EOF
    $BB chmod 0755 "$out/bin/claude"
  "%,
}
