# Self-contained zero-Nix Mantle derivation helpers and pinned toolchain paths
# for `onixos/packages/llm-agents/*.ncl`.
#
# Uses static musl busybox inside Mantle's sandbox plus explicitly pinned
# patchelf/glibc/gcc-lib store paths so every recipe builds hermetically even
# in a brand-new empty Mantle state directory with ZERO Nix.
let idx = (import "../../host/aspen3-packages.json").packages in

let detect_algo = fun hash =>
  if std.string.is_match "^blake3-" hash then
    'blake3
  else if std.string.is_match "^sha512-" hash then
    'sha512
  else
    'sha256
in

let _fetchurl = fun p =>
  let f_name = p.name in
  let f_url = p.url in
  let f_hash = p.hash in
  {
    name = f_name,
    builder = "builtin:fetchurl",
    system = 'x86_64-linux,
    args = [],
    outputs = ["out"],
    env = { url = f_url },
    inputs = [],
    fixed_output = {
      hash = f_hash,
      algo = detect_algo f_hash,
      mode = 'flat,
    },
    addressing_mode = 'input-addressed,
    sandbox = 'native,
  }
in

let _toolchain = {
  busybox = idx."busybox-static",
  bash = idx.bash,
  coreutils = idx.coreutils,
  gnused = idx.gnused,
  jq = idx.jq,
  procps = idx.procps,
  python3 = "/nix/store/xahxrjs30p3mw0a42bqg9ikgkikskw8m-python3-3.14.8",
  patchelf = idx.patchelf,
  patchelf_glibc = "/nix/store/j193mfi0f921y0kfs8vjc1znnr45ispv-glibc-2.40-66",
  patchelf_gcc_lib = "/nix/store/xc0ga87wdclrx54qjaryahkkmkmqi9qz-gcc-15.2.0-lib",
  patchelf_libgcc = "/nix/store/b7kx9bkjsma9wslr1cg0316m5jy450l8-gcc-15.2.0-libgcc",
  bubblewrap = idx.bubblewrap,
  socat = idx.socat,
  glibc = "/nix/store/pqyiidz5mi73wv5f91d48s9plcqyj5bz-glibc-2.44-57",
  gcc_lib = "/nix/store/7a2cjhcgzyym5zaz6m4fksw47qvm150w-gcc-16.2.0-lib",
  libgcc = "/nix/store/3sj8msrsym648f35mk3gb3pp385hhk8r-gcc-16.2.0-libgcc",
}
in

let _mkScriptDerivation = fun p =>
  let drv_name = p.name in
  let extra_inputs = p.inputs in
  let build_script = p.script in
  let extra_env = if std.record.has_field "env" p then p.env else {} in
  let preamble = m%"
    set -eu
    BB="%{_toolchain.busybox}/bin/busybox"
  "%
  in
  {
    name = drv_name,
    builder = "/bin/sh",
    system = 'x86_64-linux,
    args = ["-c", preamble ++ "\n" ++ build_script],
    outputs = ["out"],
    env = extra_env,
    inputs = [_toolchain.busybox] @ extra_inputs,
    addressing_mode = 'input-addressed,
    sandbox = 'native,
  }
in

let _mkDerivation = fun p =>
  let drv_name = p.name in
  let extra_inputs = p.inputs in
  let build_script = p.script in
  let extra_env = if std.record.has_field "env" p then p.env else {} in
  let preamble = m%"
    set -eu
    BB="%{_toolchain.busybox}/bin/busybox"
    PATCHELF="%{_toolchain.patchelf}/bin/patchelf"
  "%
  in
  {
    name = drv_name,
    builder = "/bin/sh",
    system = 'x86_64-linux,
    args = ["-c", preamble ++ "\n" ++ build_script],
    outputs = ["out"],
    env = extra_env,
    inputs =
      [
        _toolchain.busybox,
        _toolchain.patchelf,
        _toolchain.patchelf_glibc,
        _toolchain.patchelf_gcc_lib,
        _toolchain.patchelf_libgcc,
        _toolchain.glibc,
        _toolchain.gcc_lib,
        _toolchain.libgcc,
      ]
      @ extra_inputs,
    addressing_mode = 'input-addressed,
    sandbox = 'native,
  }
in

{
  fetchurl = _fetchurl,
  mkDerivation = _mkDerivation,
  mkScriptDerivation = _mkScriptDerivation,
  toolchain = _toolchain,
}
