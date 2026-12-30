#!/usr/bin/env nu
# Pure-Nushell Automated `/mantle/store` Cohort Graduation Pipeline for OnixOS.
#
# Takes a list of catalog package keys (e.g. `jq`, `curl`, `ripgrep`, `fd`,
# `zstd`, `less`) on a live OnixOS host, resolves their current store paths
# from `*-catalog.lock.ncl` / `*-packages.json`, discovers their transitive
# shared-library ELF closures, relocates every package and closure library into
# `/mantle/store` strictly via pure-Rust `mantle` (ZERO `patchelf`!):
#   - Default `--relocation-mode prefix`: invokes `mantle store graduate-closure
#     --dest-store <dest_store> --json <source_path>` (or `mantle elf
#     make-relocatable --mode prefix --dest-store <dest_store>`) so `PT_INTERP`
#     points directly to `/mantle/store/.../ld-linux-*.so.*` and binaries execute
#     via direct Linux kernel `execve` (`exec_mode = "direct-kernel-execve"`) on
#     Linux 6.18+ hosts without `CONFIG_BINFMT_MISC_BPF`.
#   - Optional `--relocation-mode origin`: invokes `mantle elf make-relocatable
#     --mode origin` (`$ORIGIN/...`) for Linux 7.3+ `binfmt_misc_ops` hosts.
# Verifies each relocated binary executes cleanly directly from `/mantle/store`
# with ZERO remaining `/nix/store` `PT_INTERP`/`DT_RUNPATH` references, computes
# exact BLAKE3 + SRI NAR SHA-256 hashes via pure-Rust `mantle store add-path
# --store /mantle/store --store-prefix /mantle/store`, and prints a clean
# `onixos.mantle-store-graduation.v1` JSON graduation report ready to patch into
# `*-catalog.lock.ncl` and `*-packages.json`.
#
# Zero Python, zero POSIX shell scripts, ZERO `patchelf`, ZERO Nix commands.

const SCHEMA_VERSION = "onixos.mantle-store-graduation.v1"

const DEFAULT_LEAF_CLI_COHORT = [
  "jq"
  "curl"
  "less"
  "gzip"
  "xz"
  "which"
]

const DEFAULT_ASPEN3_CLI_COHORT = [
  "jq"
  "curl"
  "less"
  "gzip"
  "xz"
  "which"
  "btop"
  "gh"
  "nushell"
]

const FORBIDDEN_PACKAGES = [
  "nix"
  "nix-daemon"
]

const DEFAULT_SMOKE_ARGS = {
  jq: ["--version"]
  curl: ["--version"]
  ripgrep: ["--version"]
  rg: ["--version"]
  fd: ["--version"]
  zstd: ["--version"]
  less: ["--version"]
  gzip: ["--version"]
  xz: ["--version"]
  which: ["--version"]
  btop: ["--version"]
  gnugrep: ["--version"]
  grep: ["--version"]
  gnused: ["--version"]
  sed: ["--version"]
  gnutar: ["--version"]
  tar: ["--version"]
  findutils: ["--version"]
  find: ["--version"]
  git: ["--version"]
  direnv: ["--version"]
  helix: ["--version"]
  hx: ["--version"]
  nushell: ["--version"]
  nu: ["--version"]
  starship: ["--version"]
  fuzzel: ["--version"]
  jujutsu: ["--version"]
  jj: ["--version"]
  gh: ["--version"]
  bat: ["--version"]
  eza: ["--version"]
  niri: ["--version"]
  mantle: ["--version"]
  "mantle-bin": ["--version"]
}

def fail [msg: string] {
  error make --unspanned { msg: $msg }
}

def normalize-abs-path [raw: string, flag_name: string]: nothing -> string {
  let trimmed = ($raw | str trim)
  if ($trimmed | is-empty) {
    fail $"($flag_name) must be a non-empty absolute path"
  }
  if not ($trimmed | str starts-with "/") {
    fail $"($flag_name) must be an absolute path: ($trimmed)"
  }
  if ($trimmed | str contains "..") {
    fail $"($flag_name) must not contain '..': ($trimmed)"
  }
  let cleaned = ($trimmed | str trim --right --char '/')
  if ($cleaned | is-empty) {
    fail $"($flag_name) cannot be '/': ($trimmed)"
  }
  $cleaned
}

def validate-package-key [pkg: string] {
  let trimmed = ($pkg | str trim)
  if ($trimmed | is-empty) {
    fail "empty package key is not allowed"
  }
  if ($trimmed | str contains "/") or ($trimmed | str contains "..") or ($trimmed | str contains "\\") {
    fail $"invalid package key '($trimmed)': path traversal characters are forbidden"
  }
  if not ($trimmed =~ '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$') {
    fail $"invalid package key '($trimmed)': must match ^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$"
  }
  if ($trimmed in $FORBIDDEN_PACKAGES) {
    fail $"forbidden package key '($trimmed)': cannot graduate legacy Nix toolchain packages"
  }
}

def extract-nix-store-root [path_str: string]: nothing -> string {
  let trimmed = ($path_str | str trim)
  let m = ($trimmed | parse -r '^(?P<root>/nix/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+)')
  if ($m | is-not-empty) {
    $m.0.root
  } else {
    ""
  }
}

def extract-all-nix-store-roots [text: string]: nothing -> list<string> {
  if ($text | is-empty) {
    return []
  }
  $text
  | split row ":"
  | each { |seg| extract-nix-store-root ($seg | str trim) }
  | where { |r| $r | is-not-empty }
  | uniq
}

def extract-store-entry-name [store_path: string]: nothing -> string {
  let base = ($store_path | path basename)
  let m = ($base | parse -r '^[0-9a-df-np-sv-z]{32}-(?P<name>.+)$')
  if ($m | is-not-empty) {
    $m.0.name
  } else {
    let hex_m = ($base | parse -r '^[0-9a-f]{64}-(?P<name>.+)$')
    if ($hex_m | is-not-empty) {
      $hex_m.0.name
    } else {
      $base
    }
  }
}

def resolve-repo-root [explicit: string]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    return ($explicit | str trim | path expand)
  }
  let cwd = (pwd)
  if (($cwd | path join "onixos/tests.ncl") | path exists) {
    return $cwd
  }
  let script_dir = ($env.FILE_PWD? | default ($env.CURRENT_FILE? | default "" | path dirname))
  if ($script_dir | is-not-empty) {
    let candidate = ($script_dir | path join "../.." | path expand)
    if (($candidate | path join "onixos/tests.ncl") | path exists) {
      return $candidate
    }
  }
  $cwd
}

def mantle-supports-graduate-closure [bin_path: string]: nothing -> bool {
  if ($bin_path | is-empty) or (not ($bin_path | path exists)) {
    return false
  }
  let res = (try { ^$bin_path store graduate-closure --help | complete } catch { { exit_code: 1 } })
  $res.exit_code == 0
}

def mantle-supports-graduation [bin_path: string]: nothing -> bool {
  if ($bin_path | is-empty) or (not ($bin_path | path exists)) {
    return false
  }
  let add_res = (try { ^$bin_path store add-path --help | complete } catch { { exit_code: 1 } })
  if $add_res.exit_code != 0 {
    return false
  }
  if (mantle-supports-graduate-closure $bin_path) {
    return true
  }
  let reloc_res = (try { ^$bin_path elf make-relocatable --help | complete } catch { { exit_code: 1 } })
  $reloc_res.exit_code == 0
}

def find-mantle [explicit: string, require_live: bool]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if not ($p | path exists) {
      fail $"explicit --mantle-bin does not exist: ($p)"
    }
    if $require_live and (not (mantle-supports-graduation $p)) {
      fail $"--mantle-bin lacks pure-Rust 'elf make-relocatable' or 'store add-path': ($p)"
    }
    return $p
  }

  let env_bin = ($env.MANTLE_BIN? | default "" | str trim)
  if ($env_bin | is-not-empty) and ($env_bin | path exists) {
    if (not $require_live) or (mantle-supports-graduation $env_bin) {
      return ($env_bin | path expand)
    }
  }

  let on_path = (which mantle | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    if (not $require_live) or (mantle-supports-graduation $on_path) {
      return $on_path
    }
  }

  let sw_bin = "/run/current-system/sw/bin/mantle"
  if ($sw_bin | path exists) and ((not $require_live) or (mantle-supports-graduation $sw_bin)) {
    return $sw_bin
  }

  let store_cands = (
    (try { glob "/mantle/store/*-mantle-*/bin/mantle" | sort } catch { [] })
    | append (try { glob "/nix/store/*-mantle-*/bin/mantle" | sort } catch { [] })
    | reverse
  )
  for cand in $store_cands {
    if (not $require_live) or (mantle-supports-graduation $cand) {
      return $cand
    }
  }

  if $require_live {
    fail "no pure-Rust 'mantle' binary supporting 'elf make-relocatable' and 'store add-path' found; pass --mantle-bin <path>"
  }
  ""
}

def find-optional-tool [name: string, explicit: string, store_patterns: list<string>]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if not ($p | path exists) {
      fail $"explicit --($name) path does not exist: ($p)"
    }
    return $p
  }
  let on_path = (which $name | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let sw_bin = $"/run/current-system/sw/bin/($name)"
  if ($sw_bin | path exists) {
    return $sw_bin
  }
  for pat in $store_patterns {
    let hits = (try { glob $pat | sort } catch { [] })
    if ($hits | is-not-empty) {
      return ($hits | last)
    }
  }
  ""
}

def find-nickel []: nothing -> string {
  for cand in [
    (which nickel | get -o 0.path | default "")
    "/run/current-system/sw/bin/nickel"
  ] {
    if ($cand | is-not-empty) and ($cand | path exists) {
      return $cand
    }
  }
  let store_hit = (find-optional-tool "nickel" "" [
    "/mantle/store/*-nickel-*/bin/nickel"
    "/nix/store/*-nickel-*/bin/nickel"
  ])
  if ($store_hit | is-not-empty) {
    return $store_hit
  }
  let fallback = "/nix/store/pac5iqpjwzikq5gagg3vp3bcr6fj6ahh-nickel-1.18.0/bin/nickel"
  if ($fallback | path exists) {
    return $fallback
  }
  ""
}

def load-catalog-data [
  catalog_lock_path: string
  packages_json_path: string
  nickel_bin: string
]: nothing -> record<system: string, lock_packages: record, json_packages: record> {
  mut lock_packages = {}
  mut system = "X86_64Linux"

  if ($catalog_lock_path | is-not-empty) and ($catalog_lock_path | path exists) {
    if ($nickel_bin | is-not-empty) and ($nickel_bin | path exists) {
      let exp = (^$nickel_bin export --format json $catalog_lock_path | complete)
      if $exp.exit_code != 0 {
        fail $"nickel export failed on ($catalog_lock_path): ($exp.stderr | str trim)"
      }
      let parsed = ($exp.stdout | from json)
      $system = ($parsed.system? | default "X86_64Linux")
      $lock_packages = ($parsed.packages? | default {})
    } else {
      let raw = (open --raw $catalog_lock_path)
      let sys_m = ($raw | lines | where { |l| ($l | str trim) =~ "^system\\s*=\\s*'[A-Za-z0-9_]+" })
      if ($sys_m | is-not-empty) {
        let cap = ($sys_m.0 | str trim | parse -r "^system\\s*=\\s*'(?P<sys>[A-Za-z0-9_]+)")
        if ($cap | is-not-empty) {
          $system = $cap.0.sys
        }
      }
    }
  }

  let json_packages = if ($packages_json_path | is-not-empty) and ($packages_json_path | path exists) {
    let doc = (open --raw $packages_json_path | from json)
    $doc.packages? | default {}
  } else {
    {}
  }

  if ($lock_packages | is-empty) and ($json_packages | is-empty) {
    fail $"unable to load catalog entries from ($catalog_lock_path) or ($packages_json_path)"
  }

  {
    system: $system
    lock_packages: $lock_packages
    json_packages: $json_packages
  }
}

def walk-tree [root: string]: nothing -> record<dirs: list<string>, files: list<string>, symlinks: list<record<path: string, target: string>>> {
  let root_type = (try { $root | path type } catch { "" })
  if $root_type == "file" {
    return { dirs: [], files: [$root], symlinks: [] }
  }
  if $root_type == "symlink" {
    let meta = (try { ls -a --long $root | get -o 0 } catch { null })
    let tgt = if $meta != null { ($meta | get -o target | default "") } else { "" }
    return { dirs: [], files: [], symlinks: [{ path: $root, target: $tgt }] }
  }
  if $root_type != "dir" {
    return { dirs: [], files: [], symlinks: [] }
  }

  mut dirs = [$root]
  mut files = []
  mut symlinks = []
  mut queue = [$root]

  while ($queue | is-not-empty) {
    let cur = ($queue | first)
    $queue = ($queue | skip 1)
    let children = (try { ls -a --long $cur } catch { [] })
    for child in $children {
      let ctype = ($child | get -o type | default "")
      let cname = ($child | get -o name | default "")
      if ($cname | is-empty) {
        continue
      }
      if $ctype == "dir" {
        $dirs = ($dirs | append $cname)
        $queue = ($queue | append $cname)
      } else if $ctype == "file" {
        $files = ($files | append $cname)
      } else if $ctype == "symlink" {
        let tgt = ($child | get -o target | default "")
        $symlinks = ($symlinks | append { path: $cname, target: $tgt })
      }
    }
  }

  {
    dirs: ($dirs | sort)
    files: ($files | sort)
    symlinks: ($symlinks | sort-by path)
  }
}

def is-elf-file [file_path: string]: nothing -> bool {
  try {
    (open --raw $file_path | bytes at 0..<4) == 0x[7f 45 4c 46]
  } catch {
    false
  }
}

def inspect-elf-readelf [readelf_bin: string, elf_path: string]: nothing -> record<interp: string, runpath: string, rpath: string, needed: list<string>, nix_refs: list<string>> {
  let res = (^$readelf_bin -l -d $elf_path | complete)
  if $res.exit_code != 0 {
    fail $"readelf -l -d failed on ($elf_path): ($res.stderr | str trim)"
  }
  mut interp = ""
  mut runpath = ""
  mut rpath = ""
  mut needed = []

  for line in ($res.stdout | lines) {
    if ($line | str contains "Requesting program interpreter:") {
      let m = ($line | parse -r '\[Requesting program interpreter:\s*(?P<val>[^\]]+)\]')
      if ($m | is-not-empty) {
        $interp = ($m.0.val | str trim)
      }
    } else if ($line | str contains "(RUNPATH)") {
      let m = ($line | parse -r 'Library runpath:\s*\[(?P<val>[^\]]*)\]')
      if ($m | is-not-empty) {
        $runpath = ($m.0.val | str trim)
      }
    } else if ($line | str contains "(RPATH)") {
      let m = ($line | parse -r 'Library rpath:\s*\[(?P<val>[^\]]*)\]')
      if ($m | is-not-empty) {
        $rpath = ($m.0.val | str trim)
      }
    } else if ($line | str contains "(NEEDED)") {
      let m = ($line | parse -r 'Shared library:\s*\[(?P<val>[^\]]+)\]')
      if ($m | is-not-empty) {
        $needed = ($needed | append ($m.0.val | str trim))
      }
    }
  }

  mut nix_refs = []
  if ($interp | str contains "/nix/store/") {
    $nix_refs = ($nix_refs | append $"PT_INTERP:($interp)")
  }
  if ($runpath | str contains "/nix/store/") {
    for seg in ($runpath | split row ":") {
      if ($seg | str contains "/nix/store/") {
        $nix_refs = ($nix_refs | append $"DT_RUNPATH:($seg)")
      }
    }
  }
  if ($rpath | str contains "/nix/store/") {
    for seg in ($rpath | split row ":") {
      if ($seg | str contains "/nix/store/") {
        $nix_refs = ($nix_refs | append $"DT_RPATH:($seg)")
      }
    }
  }
  for n in $needed {
    if ($n | str contains "/nix/store/") {
      $nix_refs = ($nix_refs | append $"DT_NEEDED:($n)")
    }
  }

  {
    interp: $interp
    runpath: $runpath
    rpath: $rpath
    needed: $needed
    nix_refs: $nix_refs
  }
}

def inspect-elf-via-mantle-receipt [mantle_bin: string, elf_path: string]: nothing -> record<interp: string, runpath: string, rpath: string, needed: list<string>, nix_refs: list<string>> {
  let tmp_out = $"/tmp/.mantle-grad-probe-(random uuid).elf"
  let res = (
    try {
      ^$mantle_bin elf make-relocatable --mode origin --out $tmp_out --json $elf_path | complete
    } catch { |err|
      { exit_code: 1, stdout: "", stderr: $err.msg }
    }
  )
  if ($tmp_out | path exists) {
    rm -f $tmp_out
  }
  if $res.exit_code != 0 {
    fail $"pure-Rust mantle elf probe failed on ($elf_path): ($res.stderr | str trim)"
  }
  let receipt = ($res.stdout | from json)
  let entry = ($receipt.entries? | default [] | get -o 0 | default {})
  let interp = ($entry.orig_interp? | default "")
  let runpath = ($entry.orig_runpath? | default "")
  let rpath = ($entry.orig_rpath? | default "")

  mut nix_refs = []
  if ($interp | str contains "/nix/store/") {
    $nix_refs = ($nix_refs | append $"PT_INTERP:($interp)")
  }
  if ($runpath | str contains "/nix/store/") {
    for seg in ($runpath | split row ":") {
      if ($seg | str contains "/nix/store/") {
        $nix_refs = ($nix_refs | append $"DT_RUNPATH:($seg)")
      }
    }
  }
  if ($rpath | str contains "/nix/store/") {
    for seg in ($rpath | split row ":") {
      if ($seg | str contains "/nix/store/") {
        $nix_refs = ($nix_refs | append $"DT_RPATH:($seg)")
      }
    }
  }

  {
    interp: $interp
    runpath: $runpath
    rpath: $rpath
    needed: []
    nix_refs: $nix_refs
  }
}

def inspect-elf [mantle_bin: string, readelf_bin: string, elf_path: string]: nothing -> record<interp: string, runpath: string, rpath: string, needed: list<string>, nix_refs: list<string>> {
  if ($readelf_bin | is-not-empty) and ($readelf_bin | path exists) {
    inspect-elf-readelf $readelf_bin $elf_path
  } else {
    inspect-elf-via-mantle-receipt $mantle_bin $elf_path
  }
}

def discover-closure [mantle_bin: string, readelf_bin: string, initial_roots: list<string>]: nothing -> list<string> {
  mut queue = $initial_roots
  mut visited = []

  while ($queue | is-not-empty) {
    let cur = ($queue | first)
    $queue = ($queue | skip 1)
    if ($cur in $visited) {
      continue
    }
    if not ($cur | path exists) {
      fail $"store path does not exist during closure discovery: ($cur)"
    }
    $visited = ($visited | append $cur)

    let tree = (walk-tree $cur)
    for f in $tree.files {
      if not (is-elf-file $f) {
        continue
      }
      let info = (inspect-elf $mantle_bin $readelf_bin $f)
      mut dep_roots = []
      let interp_root = (extract-nix-store-root $info.interp)
      if ($interp_root | is-not-empty) {
        $dep_roots = ($dep_roots | append $interp_root)
      }
      $dep_roots = ($dep_roots | append (extract-all-nix-store-roots $info.runpath))
      $dep_roots = ($dep_roots | append (extract-all-nix-store-roots $info.rpath))
      for n in $info.needed {
        let nr = (extract-nix-store-root $n)
        if ($nr | is-not-empty) {
          $dep_roots = ($dep_roots | append $nr)
        }
      }
      for dep in ($dep_roots | uniq) {
        if ($dep | path exists) and (not ($dep in $visited)) and (not ($dep in $queue)) {
          $queue = ($queue | append $dep)
        }
      }
    }
  }

  $visited | sort
}

def verify-receipt-zero-nix [receipt: record, entry_label: string]: nothing -> record<elf_count: int, nix_refs_remaining: int, offending: list<string>> {
  let entries = ($receipt.entries? | default [])
  mut offending = []

  for e in $entries {
    let f = ($e.path? | default $entry_label)
    let new_interp = ($e.new_interp? | default "")
    let new_runpath = ($e.new_runpath? | default "")
    let new_rpath = ($e.new_rpath? | default "")

    if ($new_interp | str contains "/nix/store/") {
      $offending = ($offending | append $"($f) -> PT_INTERP:($new_interp)")
    }
    if ($new_runpath | str contains "/nix/store/") {
      $offending = ($offending | append $"($f) -> DT_RUNPATH:($new_runpath)")
    }
    if ($new_rpath | str contains "/nix/store/") {
      $offending = ($offending | append $"($f) -> DT_RPATH:($new_rpath)")
    }
  }

  {
    elf_count: ($entries | length)
    nix_refs_remaining: ($offending | length)
    offending: $offending
  }
}

def detect-hw-kind []: nothing -> string {
  if ("/dev/tpmrm0" | path exists) {
    "tpm2"
  } else if ("/proc/device-tree/compatible" | path exists) {
    "apple_m1n1"
  } else {
    "software_ephemeral"
  }
}

def is-origin-store-runpath-seg [seg: string]: nothing -> bool {
  let trimmed = ($seg | str trim)
  $trimmed =~ '^(?:\$ORIGIN|\$\{ORIGIN\})(?:/\.\.)+/[0-9a-df-np-sv-z]{32}-'
}

def verify-entry-for-mode [
  mantle_bin: string
  readelf_bin: string
  entry_path: string
  relocation_mode: string
]: nothing -> record<elf_count: int, nix_refs_remaining: int, origin_refs_remaining: int, offending: list<string>> {
  let tree = (walk-tree $entry_path)
  mut elf_count = 0
  mut nix_refs = 0
  mut origin_refs = 0
  mut offending = []

  for f in $tree.files {
    if not (is-elf-file $f) {
      continue
    }
    $elf_count = $elf_count + 1
    let info = (inspect-elf $mantle_bin $readelf_bin $f)
    if ($info.nix_refs | is-not-empty) {
      for r in $info.nix_refs {
        $nix_refs = $nix_refs + 1
        $offending = ($offending | append $"($f) -> ($r)")
      }
    }
    if $relocation_mode == "prefix" {
      if ($info.interp | str starts-with "$ORIGIN/") or ($info.interp | str starts-with "${ORIGIN}/") {
        $origin_refs = $origin_refs + 1
        $offending = ($offending | append $"($f) -> ORIGIN_PT_INTERP:($info.interp)")
      }
      if ($info.runpath | is-not-empty) {
        for seg in ($info.runpath | split row ":") {
          if (is-origin-store-runpath-seg $seg) {
            $origin_refs = $origin_refs + 1
            $offending = ($offending | append $"($f) -> ORIGIN_DT_RUNPATH:($seg)")
          }
        }
      }
      if ($info.rpath | is-not-empty) {
        for seg in ($info.rpath | split row ":") {
          if (is-origin-store-runpath-seg $seg) {
            $origin_refs = $origin_refs + 1
            $offending = ($offending | append $"($f) -> ORIGIN_DT_RPATH:($seg)")
          }
        }
      }
    }
  }

  {
    elf_count: $elf_count
    nix_refs_remaining: $nix_refs
    origin_refs_remaining: $origin_refs
    offending: $offending
  }
}

def finalize-entry-permissions [chmod_bin: string, stage_path: string]: nothing -> nothing {
  let tree = (walk-tree $stage_path)
  for f in $tree.files {
    let res = (^$chmod_bin a+r,a-w $f | complete)
    if $res.exit_code != 0 {
      fail $"chmod failed on file ($f): ($res.stderr | str trim)"
    }
  }
  for d in $tree.dirs {
    let res = (^$chmod_bin 0755 $d | complete)
    if $res.exit_code != 0 {
      fail $"chmod failed on dir ($d): ($res.stderr | str trim)"
    }
  }
}

def relocate-entry-with-mode [
  mantle_bin: string
  readelf_bin: string
  chmod_bin: string
  src: string
  dest_store_norm: string
  relocation_mode: string
  hw_kind: string
  signing_key_norm: string
]: nothing -> record<source: string, relocated: string, elf_count: int, relocated_files: int, nix_elf_refs_remaining: int, reused_existing: bool> {
  let base = ($src | path basename)
  let relocated = ($dest_store_norm | path join $base)

  if ($relocated | path exists) {
    let existing = (verify-entry-for-mode $mantle_bin $readelf_bin $relocated $relocation_mode)
    if ($existing.nix_refs_remaining == 0) and ($existing.origin_refs_remaining == 0) {
      return {
        source: $src
        relocated: $relocated
        elf_count: $existing.elf_count
        relocated_files: 0
        nix_elf_refs_remaining: 0
        reused_existing: true
      }
    }
    let _ = (^$chmod_bin -R u+w $relocated | complete)
    rm -rf $relocated
  }

  let stage = ($dest_store_norm | path join $".graduate-($base)-(random uuid).tmp")
  try {
    let src_type = ($src | path type)
    if $src_type == "dir" {
      cp -r -P $src $stage
    } else {
      cp -P $src $stage
    }
    let w_res = (^$chmod_bin -R u+w $stage | complete)
    if $w_res.exit_code != 0 {
      fail $"chmod -R u+w failed on ($stage): ($w_res.stderr | str trim)"
    }

    let r_args = if $relocation_mode == "origin" {
      if ($stage | path type) == "dir" {
        ["elf", "make-relocatable", "--mode", "origin", "--dir", $stage, "--json"]
      } else {
        ["elf", "make-relocatable", "--mode", "origin", "--json", $stage]
      }
    } else {
      if ($stage | path type) == "dir" {
        ["elf", "make-relocatable", "--mode", "prefix", "--dest-store", $dest_store_norm, "--dir", $stage, "--json"]
      } else {
        ["elf", "make-relocatable", "--mode", "prefix", "--dest-store", $dest_store_norm, "--json", $stage]
      }
    }
    let r_res = (^$mantle_bin ...$r_args | complete)
    if $r_res.exit_code != 0 {
      fail $"pure-Rust mantle elf make-relocatable --mode ($relocation_mode) failed on ($stage): ($r_res.stderr | str trim)"
    }
    let receipt = ($r_res.stdout | from json)
    let receipt_check = (verify-receipt-zero-nix $receipt $stage)
    if $receipt_check.nix_refs_remaining > 0 {
      fail $"fail-closed: mantle receipt still reports /nix/store/ refs in ($stage): ($receipt_check.offending | str join '; ')"
    }

    let post_check = (verify-entry-for-mode $mantle_bin $readelf_bin $stage $relocation_mode)
    if ($post_check.nix_refs_remaining > 0) or ($post_check.origin_refs_remaining > 0) {
      fail $"fail-closed: ELF(s) in ($stage) violate ($relocation_mode) mode invariants: ($post_check.offending | str join '; ')"
    }

    # Provenance-stamp every executable ELF64 before atomic move into /mantle/store
    # so Linux 7.3 BPF-LSM enforce mode admits the graduated binaries immediately.
    let stamp_probe = (try { ^$mantle_bin elf stamp-provenance --help | complete } catch { { exit_code: 1 } })
    if $stamp_probe.exit_code == 0 {
      let stree = (walk-tree $stage)
      for f in $stree.files {
        let bname = ($f | path basename)
        if ($bname | str ends-with ".so") or ($bname | str contains ".so.") { continue }
        if not (is-elf-file $f) { continue }
        let rel = ($f | str replace $stage "")
        let target_sp = $"($relocated)($rel)"
        mut stamp_args = ["elf", "stamp-provenance", $f, "--store-path", $target_sp, "--hw-kind", $hw_kind]
        if ($signing_key_norm | is-not-empty) {
          $stamp_args = ($stamp_args | append ["--signing-key-file", $signing_key_norm])
        }
        if $relocation_mode == "origin" {
          $stamp_args = ($stamp_args | append ["--origin-relocatable"])
        }
        let sres = (^$mantle_bin ...$stamp_args | complete)
        if $sres.exit_code != 0 {
          fail $"fail-closed: mantle elf stamp-provenance failed on ($f): ($sres.stderr | str trim)"
        }
      }
    }

    finalize-entry-permissions $chmod_bin $stage
    mv $stage $relocated

    {
      source: $src
      relocated: $relocated
      elf_count: $post_check.elf_count
      relocated_files: ($receipt.relocated_files? | default 0)
      nix_elf_refs_remaining: 0
      reused_existing: false
    }
  } catch { |err|
    if ($stage | path exists) {
      let _ = (^$chmod_bin -R u+w $stage | complete)
      rm -rf $stage
    }
    fail $err.msg
  }
}

def invoke-graduate-closure-prefix [
  mantle_bin: string
  src_root: string
  dest_store_norm: string
  hw_kind: string
  signing_key_norm: string
]: nothing -> record {
  mut g_args = [
    "store"
    "graduate-closure"
    "--dest-store" $dest_store_norm
    "--stamp-hw-kind" $hw_kind
  ]
  if ($signing_key_norm | is-not-empty) {
    $g_args = ($g_args | append ["--signing-key-file", $signing_key_norm])
  }
  $g_args = ($g_args | append ["--json", $src_root])

  let g_res = (^$mantle_bin ...$g_args | complete)
  if $g_res.exit_code != 0 {
    fail $"pure-Rust mantle store graduate-closure --dest-store ($dest_store_norm) --stamp-hw-kind ($hw_kind) failed on ($src_root): ($g_res.stderr | str trim)"
  }
  $g_res.stdout | from json
}

def graduate-closure-prefix [
  mantle_bin: string
  readelf_bin: string
  chmod_bin: string
  src_root: string
  dest_store_norm: string
  hw_kind: string
  signing_key_norm: string
]: nothing -> list<record<source: string, relocated: string, elf_count: int, relocated_files: int, nix_elf_refs_remaining: int, reused_existing: bool>> {
  let src_parent = ($src_root | path dirname)
  mut receipt = (invoke-graduate-closure-prefix $mantle_bin $src_root $dest_store_norm $hw_kind $signing_key_norm)

  # Check skipped/existing entries for stale /nix/store/ refs or $ORIGIN ELF headers
  # (e.g. from an earlier --relocation-mode origin run); cleanly remove & re-relocate
  # once into prefix mode with provenance stamping if chmod is available, else fail closed.
  let initial_skipped = ($receipt.skipped_existing_entries? | default [])
  mut stale_entries = []
  mut stale_offending = []
  for entry_name in $initial_skipped {
    let dest_path = ($dest_store_norm | path join $entry_name)
    if ($dest_path | path exists) {
      let verify = (verify-entry-for-mode $mantle_bin $readelf_bin $dest_path "prefix")
      if ($verify.nix_refs_remaining > 0) or ($verify.origin_refs_remaining > 0) {
        $stale_entries = ($stale_entries | append $dest_path)
        $stale_offending = ($stale_offending | append $verify.offending)
      }
    }
  }
  if ($stale_entries | is-not-empty) {
    if ($chmod_bin | is-empty) {
      fail $"fail-closed: existing /mantle/store entry violates prefix mode \(stale /nix/store or $ORIGIN ELF headers\) and chmod is unavailable for re-relocation: ($stale_offending | str join '; ')"
    }
    for stale_path in ($stale_entries | uniq) {
      let _ = (^$chmod_bin -R u+w $stale_path | complete)
      rm -rf $stale_path
    }
    $receipt = (invoke-graduate-closure-prefix $mantle_bin $src_root $dest_store_norm $hw_kind $signing_key_norm)
  }

  mut by_entry = {}
  for g in ($receipt.graduated_entries? | default []) {
    let entry_name = ($g.entry_name? | default "")
    let r = ($g.receipt? | default {})
    if ($entry_name | is-not-empty) {
      let src_path = ($r.source_path? | default ($src_parent | path join $entry_name))
      let dest_path = ($r.dest_path? | default ($dest_store_norm | path join $entry_name))
      $by_entry = ($by_entry | insert $entry_name {
        source: $src_path
        relocated: $dest_path
        elf_count: ($r.elf_files_processed? | default 0)
        relocated_files: ($r.elf_files_relocated? | default 0)
        nix_elf_refs_remaining: 0
        reused_existing: false
      })
    }
  }

  for entry_name in ($receipt.skipped_existing_entries? | default []) {
    if ($by_entry | get -o $entry_name) == null {
      let dest_path = ($dest_store_norm | path join $entry_name)
      let verify = (verify-entry-for-mode $mantle_bin $readelf_bin $dest_path "prefix")
      if ($verify.nix_refs_remaining > 0) or ($verify.origin_refs_remaining > 0) {
        fail $"fail-closed: existing closure entry ($dest_path) violates prefix mode \(/nix/store or $ORIGIN ELF headers\): ($verify.offending | str join '; ')"
      }
      $by_entry = ($by_entry | insert $entry_name {
        source: ($src_parent | path join $entry_name)
        relocated: $dest_path
        elf_count: $verify.elf_count
        relocated_files: 0
        nix_elf_refs_remaining: 0
        reused_existing: true
      })
    }
  }

  let root_base = ($src_root | path basename)
  let root_relocated = ($dest_store_norm | path join $root_base)
  if not ($root_relocated | path exists) {
    fail $"fail-closed: mantle store graduate-closure did not materialize ($root_relocated)"
  }
  let root_check = (verify-entry-for-mode $mantle_bin $readelf_bin $root_relocated "prefix")
  if ($root_check.nix_refs_remaining > 0) or ($root_check.origin_refs_remaining > 0) {
    fail $"fail-closed: ELF(s) in ($root_relocated) violate prefix mode \(/nix/store or $ORIGIN ELF headers\): ($root_check.offending | str join '; ')"
  }
  if ($by_entry | get -o $root_base) == null {
    $by_entry = ($by_entry | insert $root_base {
      source: $src_root
      relocated: $root_relocated
      elf_count: $root_check.elf_count
      relocated_files: 0
      nix_elf_refs_remaining: 0
      reused_existing: true
    })
  }

  let entries_map = $by_entry
  let topo = ($receipt.topological_entries? | default [])
  if ($topo | is-not-empty) {
    $topo
    | each { |name|
        let existing = ($entries_map | get -o $name)
        if $existing != null {
          $existing
        } else {
          let dest_path = ($dest_store_norm | path join $name)
          let verify = (verify-entry-for-mode $mantle_bin $readelf_bin $dest_path "prefix")
          if ($verify.nix_refs_remaining > 0) or ($verify.origin_refs_remaining > 0) {
            fail $"fail-closed: closure entry ($dest_path) violates prefix mode \(/nix/store or $ORIGIN ELF headers\): ($verify.offending | str join '; ')"
          }
          {
            source: ($src_parent | path join $name)
            relocated: $dest_path
            elf_count: $verify.elf_count
            relocated_files: 0
            nix_elf_refs_remaining: 0
            reused_existing: true
          }
        }
      }
  } else {
    $entries_map | values
  }
}

def ingest-relocated-entry [
  mantle_bin: string
  relocated_path: string
  dest_store_norm: string
  state_dir_norm: string
]: nothing -> record<store_path: string, blake3: string, nar_hash: string, nar_size: int> {
  let store_name = (extract-store-entry-name $relocated_path)
  let args = [
    "store"
    "add-path"
    "--name" $store_name
    "--store" $dest_store_norm
    "--store-prefix" $dest_store_norm
    "--state-dir" $state_dir_norm
    "--json"
    $relocated_path
  ]
  let res = (^$mantle_bin ...$args | complete)
  if $res.exit_code != 0 {
    fail $"mantle store add-path failed on ($relocated_path): ($res.stderr | str trim)"
  }
  let parsed = ($res.stdout | from json)
  let sp = ($parsed.store_path? | default "")
  let b3 = ($parsed.blake3? | default "")
  let nh = ($parsed.nar_hash? | default "")
  let ns = ($parsed.nar_size? | default 0)

  if not ($sp | str starts-with $"($dest_store_norm)/") {
    fail $"mantle store add-path returned unexpected store_path '($sp)' (expected '($dest_store_norm)/...')"
  }
  if not ($b3 =~ '^[0-9a-f]{64}$') {
    fail $"mantle store add-path returned invalid BLAKE3 digest '($b3)'"
  }
  if not ($nh =~ '^sha256-[A-Za-z0-9+/=]+$') {
    fail $"mantle store add-path returned invalid SRI NAR SHA-256 '($nh)'"
  }

  {
    store_path: $sp
    blake3: $b3
    nar_hash: $nh
    nar_size: $ns
  }
}

def resolve-origin-interp [bin_path: string, raw_interp: string, dest_store_norm: string]: nothing -> string {
  if ($raw_interp | is-empty) {
    return ""
  }
  if ($raw_interp | str contains "/nix/store/") {
    fail $"fail-closed: refusing to execute binary ($bin_path) with /nix/store PT_INTERP: ($raw_interp)"
  }
  let expanded = if ($raw_interp | str starts-with "$ORIGIN/") {
    let rel = ($raw_interp | str substring 8..)
    (($bin_path | path dirname) | path join $rel | path expand)
  } else if ($raw_interp | str starts-with "${ORIGIN}/") {
    let rel = ($raw_interp | str substring 10..)
    (($bin_path | path dirname) | path join $rel | path expand)
  } else {
    $raw_interp | path expand
  }
  if not ($expanded | str starts-with $"($dest_store_norm)/") {
    fail $"fail-closed: resolved PT_INTERP '($expanded)' for ($bin_path) escapes ($dest_store_norm)"
  }
  if not ($expanded | path exists) {
    fail $"fail-closed: resolved PT_INTERP '($expanded)' for ($bin_path) does not exist"
  }
  $expanded
}

def smoke-verify-package-binaries [
  pkg_key: string
  relocated_root: string
  dest_store_norm: string
  mantle_bin: string
  readelf_bin: string
  relocation_mode: string
]: nothing -> list<record<binary: string, args: list<string>, exec_mode: string, interp_used: string, exit_code: int, stdout_first_line: string, ok: bool>> {
  let bin_dir = ($relocated_root | path join "bin")
  if not ($bin_dir | path exists) {
    return []
  }
  let entries = (
    try { ls -a --long $bin_dir } catch { [] }
    | where { |e| ($e.type == "file") or ($e.type == "symlink") }
    | sort-by name
  )
  mut results = []

  for item in $entries {
    let bin_path = $item.name
    let bin_name = ($bin_path | path basename)
    if not (is-elf-file $bin_path) {
      continue
    }
    let probe_args = ($DEFAULT_SMOKE_ARGS | get -o $bin_name | default ($DEFAULT_SMOKE_ARGS | get -o $pkg_key | default ["--version"]))
    let elf_info = (inspect-elf $mantle_bin $readelf_bin $bin_path)
    if ($elf_info.interp | str contains "/nix/store/") {
      fail $"fail-closed: refusing to execute binary ($bin_path) with /nix/store PT_INTERP: ($elf_info.interp)"
    }
    if $relocation_mode == "prefix" and (($elf_info.interp | str starts-with "$ORIGIN/") or ($elf_info.interp | str starts-with "${ORIGIN}/")) {
      fail $"fail-closed: prefix-mode binary ($bin_path) has $ORIGIN PT_INTERP '($elf_info.interp)' which fails direct Linux 6.18 execve"
    }

    let direct_res = (
      with-env { LD_LIBRARY_PATH: "", LD_PRELOAD: "" } {
        try {
          ^$bin_path ...$probe_args | complete
        } catch { |err|
          { exit_code: 127, stdout: "", stderr: $err.msg }
        }
      }
    )

    mut final_res = $direct_res
    mut exec_mode = if $relocation_mode == "prefix" { "direct-kernel-execve" } else { "direct" }
    mut interp_used = $elf_info.interp

    if ($relocation_mode == "origin") and ($direct_res.exit_code != 0) {
      if ($elf_info.interp | str starts-with "$ORIGIN/") or ($elf_info.interp | str starts-with "${ORIGIN}/") {
        let resolved_ld = (resolve-origin-interp $bin_path $elf_info.interp $dest_store_norm)
        $interp_used = $resolved_ld
        $exec_mode = "origin-interp"
        $final_res = (
          with-env { LD_LIBRARY_PATH: "", LD_PRELOAD: "" } {
            try {
              ^$resolved_ld --inhibit-cache $bin_path ...$probe_args | complete
            } catch { |err|
              { exit_code: 127, stdout: "", stderr: $err.msg }
            }
          }
        )
      }
    }

    let first_line = (
      ($final_res.stdout | lines | get -o 0 | default ($final_res.stderr | lines | get -o 0 | default ""))
      | str trim
    )
    let ok = ($final_res.exit_code == 0)
    $results = ($results | append {
      binary: $bin_path
      args: $probe_args
      exec_mode: $exec_mode
      interp_used: $interp_used
      exit_code: $final_res.exit_code
      stdout_first_line: $first_line
      ok: $ok
    })
  }

  $results
}

def quote-ncl-key [k: string]: nothing -> string {
  if ($k =~ '^[a-zA-Z_][a-zA-Z0-9_-]*$') {
    $k
  } else {
    $"\"($k)\""
  }
}

def render-catalog-lock-snippet [name: string, entry: record]: nothing -> string {
  let k = (quote-ncl-key $name)
  let outputs_str = ($entry.outputs | each { |o| $"\"($o)\"" } | str join ", ")
  $"    ($k) = {\n      store_path = \"($entry.store_path)\",\n      blake3 = \"($entry.blake3)\",\n      system = '($entry.system),\n      source_rev = \"($entry.source_rev)\",\n      nar_hash = \"($entry.nar_hash)\",\n      outputs = [($outputs_str)],\n    },"
}

def write-atomic-json [dest: string, content: string]: nothing -> nothing {
  let parent = ($dest | path dirname)
  mkdir $parent
  let base = ($dest | path basename)
  let tmp = ($parent | path join $".($base).(random uuid).tmp")
  $content | save -f $tmp
  mv -f $tmp $dest
}

def main [
  ...package_keys: string                                # Catalog package keys to graduate (e.g. jq curl ripgrep fd zstd less); defaults to leaf-CLI cohort if --cohort leaf-cli is set
  --host: string = "aspen2"                              # Target OnixOS host for catalog lock / packages.json resolution
  --repo: string = ""                                    # Repository root override (auto-detected if omitted)
  --catalog-lock: string = ""                            # Explicit *-catalog.lock.ncl path override
  --packages-json: string = ""                           # Explicit *-packages.json path override
  --dest-store: string = "/mantle/store"                 # Destination Mantle store prefix (must not be /nix/store)
  --state-dir: string = "/var/lib/kiln-mantle/state"     # Mantle store state directory for `mantle store add-path`
  --mantle-bin: string = ""                              # Explicit pure-Rust `mantle` binary path
  --readelf: string = ""                                 # Optional explicit `readelf` path for secondary ELF cross-check
  --relocation-mode: string = "prefix"                   # ELF relocation mode: `prefix` (direct Linux 6.18+ kernel execve) or `origin` (Linux 7.3+ binfmt_misc_ops)
  --signing-key-file: string = ""                        # Optional Ed25519 signing key file (32 raw bytes or 64 hex chars) for provenance stamping
  --cohort: string = ""                                  # Optional built-in cohort preset (`leaf-cli` or `aspen3-cli`)
  --report-out: string = ""                              # Optional atomic JSON graduation report output path
  --skip-exec-verify                                     # Skip executing relocated binaries (only for cross-arch staging; default enforces execution)
  --dry-run                                              # Resolve cohort & emit graduation plan JSON without mutating /mantle/store
  --json                                                 # Emit machine-readable JSON graduation report (also default output format)
]: nothing -> nothing {
  let _ = $json
  let t0 = (date now)

  let relocation_mode_norm = ($relocation_mode | str trim | str lowercase)
  if not ($relocation_mode_norm in ["prefix", "origin"]) {
    fail $"invalid --relocation-mode '($relocation_mode)': expected 'prefix' or 'origin'"
  }

  let dest_store_norm = (normalize-abs-path $dest_store "--dest-store")
  if ($dest_store_norm == "/nix/store") or ($dest_store_norm | str starts-with "/nix/store/") {
    fail $"--dest-store must not target /nix/store: ($dest_store_norm)"
  }
  let state_dir_norm = (normalize-abs-path $state_dir "--state-dir")
  let hw_kind = (detect-hw-kind)
  let signing_key_norm = if ($signing_key_file | str trim | is-not-empty) {
    let kp = (normalize-abs-path $signing_key_file "--signing-key-file")
    if (not $dry_run) and (not ($kp | path exists)) {
      fail $"explicit --signing-key-file does not exist: ($kp)"
    }
    $kp
  } else {
    ""
  }

  let selected_keys = if ($package_keys | is-not-empty) {
    $package_keys | uniq
  } else if ($cohort | str trim) == "leaf-cli" {
    $DEFAULT_LEAF_CLI_COHORT
  } else if ($cohort | str trim) == "aspen3-cli" {
    $DEFAULT_ASPEN3_CLI_COHORT
  } else {
    fail "provide one or more catalog package keys (e.g. jq curl ripgrep fd zstd less) or pass --cohort leaf-cli|aspen3-cli"
  }

  for k in $selected_keys {
    validate-package-key $k
  }

  let repo_root = (resolve-repo-root $repo)
  let lock_path = if ($catalog_lock | str trim | is-not-empty) {
    $catalog_lock | str trim | path expand
  } else {
    $repo_root | path join "onixos" "host" $"($host)-catalog.lock.ncl"
  }
  let pkg_json_path = if ($packages_json | str trim | is-not-empty) {
    $packages_json | str trim | path expand
  } else {
    $repo_root | path join "onixos" "host" $"($host)-packages.json"
  }

  let nickel_bin = (find-nickel)
  let catalog = (load-catalog-data $lock_path $pkg_json_path $nickel_bin)
  let mantle_bin = (find-mantle $mantle_bin (not $dry_run))
  let readelf_bin = (find-optional-tool "readelf" $readelf ["/mantle/store/*-binutils-*/bin/readelf", "/nix/store/*-binutils-*/bin/readelf"])
  let chmod_bin = (find-optional-tool "chmod" "" ["/mantle/store/*-coreutils-*/bin/chmod", "/nix/store/*-coreutils-*/bin/chmod"])

  let use_graduate_closure = (
    ($relocation_mode_norm == "prefix")
    and ($mantle_bin | is-not-empty)
    and (mantle-supports-graduate-closure $mantle_bin)
  )

  if (not $dry_run) and (not $use_graduate_closure) and ($chmod_bin | is-empty) {
    fail "required permission helper 'chmod' not found on PATH or store"
  }

  mut resolved_cohort = []
  for pkg_key in $selected_keys {
    let lock_entry = ($catalog.lock_packages | get -o $pkg_key)
    let json_sp = ($catalog.json_packages | get -o $pkg_key | default "")

    let source_sp = if $lock_entry != null {
      $lock_entry.store_path? | default $json_sp
    } else {
      $json_sp
    }
    if ($source_sp | is-empty) {
      fail $"package key '($pkg_key)' not found in ($lock_path) or ($pkg_json_path)"
    }
    let source_rev = if $lock_entry != null {
      $lock_entry.source_rev? | default $"mantle-graduated/($relocation_mode_norm)"
    } else {
      $"mantle-graduated/($relocation_mode_norm)"
    }
    let outputs = if $lock_entry != null {
      $lock_entry.outputs? | default ["out"]
    } else {
      ["out"]
    }
    let pkg_system = if $lock_entry != null {
      $lock_entry.system? | default $catalog.system
    } else {
      $catalog.system
    }

    $resolved_cohort = ($resolved_cohort | append {
      package_key: $pkg_key
      source_store_path: $source_sp
      source_exists_locally: ($source_sp | path exists)
      system: $pkg_system
      source_rev: $source_rev
      outputs: $outputs
    })
  }

  if $dry_run {
    let elapsed_ms = ((((date now) - $t0) / 1ms) | math round --precision 2)
    let plan = {
      schema: $SCHEMA_VERSION
      mode: "dry-run"
      host: $host
      system: $catalog.system
      catalog_lock: $lock_path
      packages_json: $pkg_json_path
      dest_store: $dest_store_norm
      state_dir: $state_dir_norm
      mantle_bin: $mantle_bin
      relocation_mode: $relocation_mode_norm
      stamp_hw_kind: $hw_kind
      patchelf_invocations: 0
      nix_invocations: 0
      elapsed_ms: $elapsed_ms
      cohort: $resolved_cohort
    }
    let out_json = (($plan | to json --indent 2) + "\n")
    if ($report_out | str trim | is-not-empty) {
      write-atomic-json (normalize-abs-path $report_out "--report-out") $out_json
    }
    print $out_json
    return
  }

  mkdir $dest_store_norm
  mkdir $state_dir_norm

  mut relocated_cache = {}
  mut graduated_entries = []
  mut catalog_lock_patches = {}
  mut catalog_lock_ncl_snippets = {}
  mut packages_json_patches = {}
  mut total_elfs_verified = 0
  mut total_exec_passed = 0
  mut total_exec_checks = 0

  for item in $resolved_cohort {
    let pkg_key = $item.package_key
    let src_root = $item.source_store_path
    if not ($src_root | path exists) {
      fail $"source store path for '($pkg_key)' does not exist on this host: ($src_root)"
    }

    mut pkg_closure_relocated = []
    if $use_graduate_closure {
      let grad_recs = (graduate-closure-prefix $mantle_bin $readelf_bin $chmod_bin $src_root $dest_store_norm $hw_kind $signing_key_norm)
      for rec in $grad_recs {
        if ($relocated_cache | get -o $rec.source) == null {
          $relocated_cache = ($relocated_cache | insert $rec.source $rec)
        }
        $pkg_closure_relocated = ($pkg_closure_relocated | append $rec.relocated)
      }
      if ($relocated_cache | get -o $src_root) == null {
        let relocated_fallback = ($dest_store_norm | path join ($src_root | path basename))
        let root_check = (verify-entry-for-mode $mantle_bin $readelf_bin $relocated_fallback "prefix")
        if ($root_check.nix_refs_remaining > 0) or ($root_check.origin_refs_remaining > 0) {
          fail $"fail-closed: ELF(s) in ($relocated_fallback) violate prefix mode: ($root_check.offending | str join '; ')"
        }
        $relocated_cache = ($relocated_cache | insert $src_root {
          source: $src_root
          relocated: $relocated_fallback
          elf_count: $root_check.elf_count
          relocated_files: 0
          nix_elf_refs_remaining: $root_check.nix_refs_remaining
          reused_existing: true
        })
      }
    } else {
      let closure_roots = (discover-closure $mantle_bin $readelf_bin [$src_root])

      for dep_src in $closure_roots {
        let existing_rec = ($relocated_cache | get -o $dep_src)
        let rec = if $existing_rec != null {
          $existing_rec
        } else {
          let r = (relocate-entry-with-mode $mantle_bin $readelf_bin $chmod_bin $dep_src $dest_store_norm $relocation_mode_norm $hw_kind $signing_key_norm)
          $relocated_cache = ($relocated_cache | insert $dep_src $r)
          $r
        }
        $pkg_closure_relocated = ($pkg_closure_relocated | append $rec.relocated)
      }
    }

    let root_reloc_rec = ($relocated_cache | get $src_root)
    let relocated_root = $root_reloc_rec.relocated

    let exec_checks = if $skip_exec_verify {
      []
    } else {
      smoke-verify-package-binaries $pkg_key $relocated_root $dest_store_norm $mantle_bin $readelf_bin $relocation_mode_norm
    }

    let failed_exec = ($exec_checks | where { |c| not $c.ok })
    if ($failed_exec | is-not-empty) {
      let first_fail = ($failed_exec | first)
      fail $"fail-closed: graduated binary ($first_fail.binary) failed smoke check \(exit=($first_fail.exit_code)\): ($first_fail.stdout_first_line)"
    }

    let ingest = (ingest-relocated-entry $mantle_bin $relocated_root $dest_store_norm $state_dir_norm)

    let lock_patch = {
      store_path: $relocated_root
      blake3: $ingest.blake3
      system: $item.system
      source_rev: $item.source_rev
      nar_hash: $ingest.nar_hash
      outputs: $item.outputs
    }
    $catalog_lock_patches = ($catalog_lock_patches | insert $pkg_key $lock_patch)
    $catalog_lock_ncl_snippets = ($catalog_lock_ncl_snippets | insert $pkg_key (render-catalog-lock-snippet $pkg_key $lock_patch))
    $packages_json_patches = ($packages_json_patches | insert $pkg_key $relocated_root)

    $total_elfs_verified = $total_elfs_verified + $root_reloc_rec.elf_count
    $total_exec_checks = $total_exec_checks + ($exec_checks | length)
    $total_exec_passed = $total_exec_passed + ($exec_checks | where { |c| $c.ok } | length)

    $graduated_entries = ($graduated_entries | append {
      package_key: $pkg_key
      source_store_path: $src_root
      relocated_store_path: $relocated_root
      ingested_store_path: $ingest.store_path
      blake3: $ingest.blake3
      nar_hash: $ingest.nar_hash
      nar_size: $ingest.nar_size
      system: $item.system
      source_rev: $item.source_rev
      outputs: $item.outputs
      closure_entry_count: ($pkg_closure_relocated | length)
      closure_entries: $pkg_closure_relocated
      elf_count: $root_reloc_rec.elf_count
      nix_elf_refs_remaining: $root_reloc_rec.nix_elf_refs_remaining
      exec_checks: $exec_checks
    })
  }

  let all_closure_entries = ($relocated_cache | values | sort-by relocated)
  let total_nix_refs = ($all_closure_entries | get nix_elf_refs_remaining | math sum)
  if $total_nix_refs != 0 {
    fail $"fail-closed: ($total_nix_refs) /nix/store/ ELF reference(s) remain across graduated closure"
  }

  let elapsed_ms = ((((date now) - $t0) / 1ms) | math round --precision 2)
  let report = {
    schema: $SCHEMA_VERSION
    mode: "apply"
    host: $host
    system: $catalog.system
    catalog_lock: $lock_path
    packages_json: $pkg_json_path
    dest_store: $dest_store_norm
    state_dir: $state_dir_norm
    mantle_bin: $mantle_bin
    relocation_mode: $relocation_mode_norm
    stamp_hw_kind: $hw_kind
    patchelf_invocations: 0
    nix_invocations: 0
    elapsed_ms: $elapsed_ms
    summary: {
      requested_packages: ($selected_keys | length)
      graduated_packages: ($graduated_entries | length)
      closure_entries_relocated: ($all_closure_entries | length)
      total_elfs_verified: ($all_closure_entries | get elf_count | math sum)
      nix_elf_refs_remaining: $total_nix_refs
      exec_smoke_passed: $total_exec_passed
      exec_smoke_total: $total_exec_checks
      all_verified: ($total_nix_refs == 0 and ($total_exec_passed == $total_exec_checks))
    }
    graduated: $graduated_entries
    closure_entries: $all_closure_entries
    catalog_lock_patches: $catalog_lock_patches
    catalog_lock_ncl_snippets: $catalog_lock_ncl_snippets
    packages_json_patches: $packages_json_patches
  }

  let report_json = (($report | to json --indent 2) + "\n")
  if ($report_out | str trim | is-not-empty) {
    write-atomic-json (normalize-abs-path $report_out "--report-out") $report_json
  }
  print $report_json
}
