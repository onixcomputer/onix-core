#!/usr/bin/env nu
# Pure-Nushell builder for mantle_origin.bpf.o and mantle-origin-load.
#
# Zero Python, zero POSIX shell, zero Nix invocations.

def resolve-tool [explicit: string, name: string, store_glob: string]: nothing -> string {
  if ($explicit | is-not-empty) {
    let p = ($explicit | path expand)
    if ($p | path exists) {
      return $p
    }
    error make { msg: $"explicit ($name) path does not exist: ($p)" }
  }
  let on_path = (which $name | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let hits = (try { glob $store_glob | sort } catch { [] })
  if ($hits | is-not-empty) {
    $hits | last | into string
  } else {
    error make { msg: $"($name) not found on PATH or via ($store_glob)" }
    ""
  }
}

def main [
  --out-dir: string = "/var/lib/mantle-binfmt"  # Output directory for mantle_origin.bpf.o and mantle-origin-load
  --vmlinux-btf: string = "/sys/kernel/btf/vmlinux" # Path to kernel BTF file
  --vmlinux-h: string = ""                     # Pre-generated vmlinux.h path (skips bpftool btf dump)
  --clang: string = ""                         # Path to clang binary
  --cc: string = ""                            # Path to host C compiler for loader
  --bpftool: string = ""                       # Path to bpftool binary
  --libbpf-dir: string = ""                    # Path to libbpf prefix containing include/ and lib/
  --arch: string = "x86"                       # BPF __TARGET_ARCH_<arch> (x86 or arm64)
]: nothing -> nothing {
  let script_dir = ($env.CURRENT_FILE? | default "" | path dirname)
  let src_dir = if ($script_dir | is-not-empty) { $script_dir } else { pwd }
  let bpf_src = ($src_dir | path join "mantle_origin.bpf.c")
  let loader_src = ($src_dir | path join "mantle_origin_loader.c")

  if not ($bpf_src | path exists) {
    error make { msg: $"missing BPF source: ($bpf_src)" }
  }

  let clang_bin = (resolve-tool $clang "clang" "/nix/store/*-clang-*/bin/clang")
  let cc_bin = (resolve-tool $cc "gcc" "/nix/store/*-gcc-wrapper-*/bin/gcc")

  let libbpf_prefix = if ($libbpf_dir | is-not-empty) {
    $libbpf_dir | path expand
  } else {
    let hits = (
      (try { glob "/mantle/store/*-libbpf-*/include/bpf/libbpf.h" } catch { [] })
      | append (try { glob "/nix/store/*-libbpf-*/include/bpf/libbpf.h" } catch { [] })
      | sort
    )
    if ($hits | is-empty) {
      error make { msg: "libbpf headers not found; pass --libbpf-dir <prefix>" }
    }
    $hits | last | path dirname | path dirname | path dirname
  }

  mkdir $out_dir

  let header_path = if ($vmlinux_h | is-not-empty) {
    let p = ($vmlinux_h | path expand)
    if not ($p | path exists) {
      error make { msg: $"--vmlinux-h does not exist: ($p)" }
    }
    $p
  } else {
    if not ($vmlinux_btf | path exists) {
      error make { msg: $"kernel BTF missing at ($vmlinux_btf); pass --vmlinux-h <path>" }
    }
    let bpftool_bin = (resolve-tool $bpftool "bpftool" "/nix/store/*-bpftools-*/bin/bpftool")
    let out_hdr = ($out_dir | path join "vmlinux.h")
    let dump = (^$bpftool_bin btf dump file $vmlinux_btf format c | complete)
    if $dump.exit_code != 0 {
      error make { msg: $"bpftool btf dump failed: ($dump.stderr)" }
    }
    $dump.stdout | save -f $out_hdr
    $out_hdr
  }

  let header_dir = ($header_path | path dirname)
  let bpf_obj = ($out_dir | path join "mantle_origin.bpf.o")
  let libbpf_inc = ($libbpf_prefix | path join "include")
  let libbpf_lib = ($libbpf_prefix | path join "lib")

  let bpf_res = (
    ^$clang_bin
      -O2 -g -target bpf
      $"-D__TARGET_ARCH_($arch)"
      $"-I($header_dir)"
      $"-I($libbpf_inc)"
      -c $bpf_src
      -o $bpf_obj
    | complete
  )
  if $bpf_res.exit_code != 0 {
    error make { msg: $"clang BPF compile failed:\n($bpf_res.stderr)" }
  }

  let loader_out = ($out_dir | path join "mantle-origin-load")
  let cc_res = (
    ^$cc_bin
      -O2 -Wall
      $"-I($libbpf_inc)"
      $loader_src
      $"-L($libbpf_lib)"
      $"-Wl,-rpath,($libbpf_lib)"
      -lbpf
      -o $loader_out
    | complete
  )
  if $cc_res.exit_code != 0 {
    error make { msg: $"loader compile failed:\n($cc_res.stderr)" }
  }

  print $"built ($bpf_obj) and ($loader_out)"
}
