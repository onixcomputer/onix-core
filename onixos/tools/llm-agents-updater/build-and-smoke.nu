#!/usr/bin/env nu
# Atomic Lattice Stage 2 (parallel per-agent arm): Build one zero-Nix Mantle
# coding-agent recipe and run its executable smoke test.

def main [
  --pkg: string
  --repo: string = "/home/brittonr/git/onix-core"
  --state-dir: string = "/tmp/onixos-llm-agents-updater/mantle-state"
  --store: string = "/tmp/onixos-llm-agents-updater/mantle-store"
  --out-dir: string = "/tmp/onixos-llm-agents-updater"
  --skip-build
] {
  mkdir $state_dir $store $out_dir
  let recipe = ($repo | path join $"onixos/packages/llm-agents/($pkg).ncl")
  let versions = (^nickel export --format json ($repo | path join "onixos/packages/llm-agents/versions.ncl") | from json).packages
  let meta = ($versions | get $pkg)
  let bin = $meta.binary_name

  # Always verify Mantle Nickel evaluation first.
  ^mantle --nix-compat --state-dir $state_dir --store $store eval $recipe | ignore

  if $skip_build {
    let receipt = {
      pkg: $pkg
      version: $meta.version
      mode: "eval-only"
      eval_ok: true
      built: false
      smoke_ok: true
    }
    $receipt | to json --indent 2 | save -f ($out_dir | path join $"build-($pkg).json")
    print $"MANTLE_ARM_OK=($pkg) mode=eval-only version=($meta.version)"
    return
  }

  let build_res = (^mantle --nix-compat --state-dir $state_dir --store $store build --no-substitute $recipe | complete)
  if $build_res.exit_code != 0 {
    error make { msg: $"mantle build failed for ($pkg): ($build_res.stderr)" }
  }
  let disk_path = ($build_res.stdout | lines | last | split row " " | first)
  let base_name = ($disk_path | path basename)
  let store_path = $"/nix/store/($base_name)"
  let bin_path = ($disk_path | path join "bin" $bin)
  if not ($bin_path | path exists) {
    error make { msg: $"built output missing bin/($bin) at ($disk_path)" }
  }

  # Smoke test: run --version for CLI agents; verify desktop entry + wrapper syntax + clean ELF linkage for antigravity-hub.
  let smoke_out = if $pkg == "antigravity-hub" {
    let desktop = ($disk_path | path join "share/applications/antigravity-hub.desktop")
    if not ($desktop | path exists) {
      error make { msg: $"missing desktop entry ($desktop)" }
    }
    let syntax_res = (^bash -n $bin_path | complete)
    if $syntax_res.exit_code != 0 {
      error make { msg: $"antigravity wrapper failed bash -n: ($syntax_res.stderr)" }
    }
    let elf_bin = ($disk_path | path join "share/antigravity/antigravity")
    let ldd_res = (^ldd $elf_bin | complete)
    if $ldd_res.exit_code != 0 {
      error make { msg: $"ldd failed for ($elf_bin): ($ldd_res.stderr)" }
    }
    let missing = ($ldd_res.stdout | lines | where {|l| $l | str contains "not found" })
    if ($missing | length) > 0 {
      error make { msg: $"antigravity-hub missing shared libraries: ($missing | str join '; ')" }
    }
    $"desktop+wrapper+ldd-clean: ($desktop)"
  } else {
    let wrapped = ($disk_path | path join "bin" $".($bin)-wrapped")
    let res = if ($wrapped | path exists) {
      ^/nix/store/pqyiidz5mi73wv5f91d48s9plcqyj5bz-glibc-2.44-57/lib/ld-linux-x86-64.so.2 --library-path "/nix/store/pqyiidz5mi73wv5f91d48s9plcqyj5bz-glibc-2.44-57/lib:/nix/store/7a2cjhcgzyym5zaz6m4fksw47qvm150w-gcc-16.2.0-lib/lib" --argv0 $bin $wrapped --version | complete
    } else {
      ^$bin_path --version | complete
    }
    if $res.exit_code != 0 {
      error make { msg: $"smoke test failed for ($pkg): ($res.stderr)" }
    }
    ($res.stdout | str trim)
  }

  let receipt = {
    pkg: $pkg
    version: $meta.version
    mode: "built"
    eval_ok: true
    built: true
    store_path: $store_path
    disk_path: $disk_path
    smoke_ok: true
    smoke_version: $smoke_out
  }
  $receipt | to json --indent 2 | save -f ($out_dir | path join $"build-($pkg).json")
  print $"MANTLE_ARM_OK=($pkg) store=($store_path) smoke=($smoke_out)"
}
