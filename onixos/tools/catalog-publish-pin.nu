#!/usr/bin/env nu
# Pure-Nushell Atomic Catalog Publish & 3-File Pin CLI for `onix-core`.
#
# Eliminates the manual 4-step workflow:
#   1. ELF relocation (`mantle elf make-relocatable` / `patchelf` + `readelf` zero-`/nix/store/` check,
#      or `relocate-to-mantle-store.nu` for `/nix/store/` closures)
#   2. `mantle store add-path --store /mantle/store --store-prefix /mantle/store --export --json`
#   3. Optional Aspen CAS / `delta.v1` publication (`mantle ca-store publish` / `mantle store push`)
#   4. Lockstep atomic 3-file catalog pin across:
#        - `onixos/host/<host>-catalog.lock.ncl`
#        - `onixos/host/<host>-packages.json`
#        - `onixos/tests.ncl` (host-scoped catalog lock pin assertions)
#      followed by `onixos/tools/verify-onixos-pure.nu` verification.
#
# Zero Python, zero POSIX shell scripts, ZERO Nix CLI invocations.

const SCHEMA_VERSION = "onixos.catalog-publish-pin.v1"
const SELF_TEST_SCHEMA_VERSION = "onixos.catalog-publish-pin.self-test.v1"
const SYNTHETIC_SELFTEST_STORE_PATH = "/mantle/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-mantle-selftest-x86_64"

const FORBIDDEN_PACKAGES = [
  "nix"
  "nix-store"
  "nix-daemon"
]

const ALLOWED_ARCHS = [
  "x86_64"
  "aarch64"
]

def fail [msg: string] {
  error make --unspanned { msg: $msg }
}

def escape-regex [text: string]: nothing -> string {
  $text
  | str replace --all '\' '\\'
  | str replace --all '.' '\.'
  | str replace --all '+' '\+'
  | str replace --all '*' '\*'
  | str replace --all '?' '\?'
  | str replace --all '(' '\('
  | str replace --all ')' '\)'
  | str replace --all '[' '\['
  | str replace --all ']' '\]'
  | str replace --all '{' '\{'
  | str replace --all '}' '\}'
  | str replace --all '^' '\^'
  | str replace --all '$' '\$'
  | str replace --all '|' '\|'
}

def validate-package [pkg: string] {
  if ($pkg | is-empty) {
    fail "missing required flag: --package <name>"
  }
  if ($pkg =~ '\s') {
    fail $"invalid --package '($pkg)': whitespace is forbidden"
  }
  if ($pkg | str contains "/") or ($pkg | str contains "\\") or ($pkg | str contains "..") {
    fail $"invalid --package '($pkg)': path traversal characters are forbidden"
  }
  if not ($pkg =~ '^[a-z0-9][a-z0-9._+-]{0,63}$') {
    fail $"invalid --package '($pkg)': must match ^[a-z0-9][a-z0-9._+-]{0,63}$"
  }
  if ($pkg in $FORBIDDEN_PACKAGES) {
    fail $"forbidden --package '($pkg)': zero-Nix invariant rejects Nix toolchain packages"
  }
}

def validate-host [host: string] {
  if ($host | is-empty) {
    fail "missing required flag: --host <name>"
  }
  if ($host =~ '\s') {
    fail $"invalid --host '($host)': whitespace is forbidden"
  }
  if ($host | str contains "/") or ($host | str contains "\\") or ($host | str contains "..") {
    fail $"invalid --host '($host)': path traversal characters are forbidden"
  }
  if not ($host =~ '^[a-z0-9][a-z0-9-]{0,63}$') {
    fail $"invalid --host '($host)': must match ^[a-z0-9][a-z0-9-]{0,63}$"
  }
}

def validate-mantle-store-path [store_path: string] {
  if ($store_path | is-empty) {
    fail "missing required --store-path <mantle-store-path> (or pass --source-dir <staged-dir>)"
  }
  if ($store_path =~ '\s') {
    fail $"invalid --store-path '($store_path)': whitespace is forbidden"
  }
  if ($store_path | str contains "..") {
    fail $"invalid --store-path '($store_path)': path traversal '..' is forbidden"
  }
  if ($store_path | str starts-with "/nix/store/") or ($store_path == "/nix/store") {
    fail $"fail-closed rejection: '/nix/store/' paths are forbidden; expected '/mantle/store/<32char>-<name>', got '($store_path)'"
  }
  if not ($store_path =~ '^/mantle/store/[0-9a-z]{32}-[A-Za-z0-9._+-]+$') {
    fail $"invalid --store-path '($store_path)': must strictly match ^/mantle/store/[0-9a-z]{32}-[A-Za-z0-9._+-]+$"
  }
}

def validate-optional-blake3 [b3: string] {
  if ($b3 | is-empty) {
    return
  }
  if ($b3 =~ '\s') or (not ($b3 =~ '^[0-9a-f]{64}$')) {
    fail $"invalid --blake3 '($b3)': must be a 64-character lowercase hex digest"
  }
}

def validate-optional-nar-hash [nh: string] {
  if ($nh | is-empty) {
    return
  }
  if ($nh =~ '\s') or (not ($nh =~ '^(sha256|blake3)-[A-Za-z0-9+/=]+$')) {
    fail $"invalid --nar-hash '($nh)': must match ^(sha256|blake3)-[A-Za-z0-9+/=]+$"
  }
}

def validate-optional-source-rev [rev: string] {
  if ($rev | is-empty) {
    return
  }
  if ($rev =~ '\s') or ($rev | str contains "..") or ($rev | str contains "\"") or ($rev | str contains "'") or ($rev | str contains "\\") {
    fail $"invalid --source-rev '($rev)': whitespace, traversal, or quote characters are forbidden"
  }
  if not ($rev =~ '^[A-Za-z0-9._/@:+-]+$') {
    fail $"invalid --source-rev '($rev)': must match ^[A-Za-z0-9._/@:+-]+$"
  }
}

def validate-optional-cas-url [url: string] {
  if ($url | is-empty) {
    return
  }
  if ($url =~ '\s') or ($url | str contains "..") {
    fail $"invalid --cas-url '($url)': whitespace and '..' are forbidden"
  }
  if not ($url =~ '^(https?://|s3://|quic://|tcp://|/)') {
    fail $"invalid --cas-url '($url)': expected http(s)://, s3://, quic://, tcp://, or absolute path"
  }
}

def validate-arch [arch: string] {
  if not ($arch in $ALLOWED_ARCHS) {
    fail $"invalid --arch '($arch)': must be one of ($ALLOWED_ARCHS | str join ', ')"
  }
}

def validate-store-name [name: string] {
  if ($name | is-empty) or ($name =~ '\s') or ($name | str contains "..") or ($name | str contains "/") {
    fail $"invalid store path name '($name)'"
  }
  if not ($name =~ '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$') {
    fail $"invalid store path name '($name)': must match ^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$"
  }
}

def derive-short-rev [source_rev: string]: nothing -> string {
  let tail = ($source_rev | split row "/" | last)
  let cleaned = ($tail | str replace -a -r '[^A-Za-z0-9._-]' '')
  if ($cleaned | is-empty) {
    return ""
  }
  if ($cleaned | str length) > 9 {
    $cleaned | str substring 0..8
  } else {
    $cleaned
  }
}

def resolve-repo-root [explicit: string]: nothing -> string {
  let trimmed = ($explicit | str trim)
  if ($trimmed | is-not-empty) and ($trimmed != ".") {
    if ($trimmed | str contains "..") {
      # Allow relative traversal only via path expand when explicitly requested by user
    }
    let expanded = ($trimmed | path expand)
    if not ($expanded | path exists) {
      fail $"--repo directory does not exist: ($expanded)"
    }
    return $expanded
  }
  let cwd = (pwd)
  if (($cwd | path join "onixos" "tests.ncl") | path exists) {
    return $cwd
  }
  if ($trimmed == ".") {
    return $cwd
  }
  let current_file = ($env.CURRENT_FILE? | default ($env.FILE_PWD? | default ""))
  if ($current_file | is-not-empty) {
    let base_dir = if (($current_file | path type) == "dir") {
      $current_file
    } else {
      $current_file | path dirname
    }
    let cand = ($base_dir | path join ".." ".." | path expand)
    if (($cand | path join "onixos" "tests.ncl") | path exists) {
      return $cand
    }
  }
  $cwd
}

def resolve-pin-files [repo_root: string, host: string]: nothing -> record {
  let host_lock = ($repo_root | path join "onixos" "host" $"($host)-catalog.lock.ncl")
  let host_pkgs = ($repo_root | path join "onixos" "host" $"($host)-packages.json")
  let inst_lock = ($repo_root | path join "onixos" "instances" $"($host)-catalog.lock.ncl")
  let inst_pkgs = ($repo_root | path join "onixos" "instances" $"($host)-packages.json")
  let tests_ncl = ($repo_root | path join "onixos" "tests.ncl")

  let lock_file = if ($host_lock | path exists) {
    $host_lock
  } else if ($inst_lock | path exists) {
    $inst_lock
  } else {
    fail $"catalog lockfile not found for host '($host)' (checked ($host_lock) and ($inst_lock))"
  }

  let packages_file = if ($host_pkgs | path exists) {
    $host_pkgs
  } else if ($inst_pkgs | path exists) {
    $inst_pkgs
  } else {
    fail $"packages index JSON not found for host '($host)' (checked ($host_pkgs) and ($inst_pkgs))"
  }

  if not ($tests_ncl | path exists) {
    fail $"onixos/tests.ncl not found at ($tests_ncl)"
  }

  {
    lock_file: $lock_file
    packages_file: $packages_file
    tests_file: $tests_ncl
  }
}

def catalog-keys-for [pkg: string]: nothing -> list<string> {
  if ($pkg == "mantle") or ($pkg == "mantle-bin") {
    ["mantle", "mantle-bin"]
  } else {
    [$pkg]
  }
}

def packages-json-keys-for [pkg: string]: nothing -> list<string> {
  if ($pkg == "mantle") or ($pkg == "mantle-bin") {
    ["mantle-bin", "mantle"]
  } else {
    [$pkg]
  }
}

def find-tool-optional [name: string, explicit: string, store_patterns: list<string>]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if ($p | path exists) {
      return $p
    }
    fail $"explicit --($name) path does not exist: ($p)"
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

def mantle-supports-subcmd [bin_path: string, subcmd: list<string>]: nothing -> bool {
  if ($bin_path | is-empty) or (not ($bin_path | path exists)) {
    return false
  }
  let args = ($subcmd | append "--help")
  let res = (try { ^$bin_path ...$args | complete } catch { { exit_code: 1 } })
  $res.exit_code == 0
}

def find-mantle [override: string]: nothing -> string {
  if ($override | str trim | is-not-empty) {
    let p = ($override | str trim | path expand)
    if not ($p | path exists) {
      fail $"--mantle-bin does not exist: ($p)"
    }
    if not (mantle-supports-subcmd $p ["store", "add-path"]) {
      fail $"--mantle-bin does not support 'store add-path': ($p)"
    }
    return $p
  }

  mut cands = []
  let env_bin = ($env.MANTLE_BIN? | default "" | str trim)
  if ($env_bin | is-not-empty) {
    $cands = ($cands | append $env_bin)
  }
  let in_path = (which mantle | get -o 0.path | default "")
  if ($in_path | is-not-empty) {
    $cands = ($cands | append $in_path)
  }
  let mantle_store_hits = (try { glob "/mantle/store/*-mantle-*/bin/mantle" | sort | reverse } catch { [] })
  let nix_store_hits = (try { glob "/nix/store/*-mantle-*/bin/mantle" | sort | reverse } catch { [] })
  $cands = ($cands | append $mantle_store_hits | append $nix_store_hits)

  for cand in ($cands | uniq) {
    if (mantle-supports-subcmd $cand ["store", "add-path"]) {
      return ($cand | path expand)
    }
  }
  fail "no 'mantle' binary supporting 'store add-path' found (checked MANTLE_BIN, PATH, /mantle/store, /nix/store)"
}

def find-optional-nickel []: nothing -> string {
  find-tool-optional "nickel" "" [
    "/mantle/store/*-nickel-*/bin/nickel"
    "/nix/store/*-nickel-*/bin/nickel"
  ]
}

def is-elf-file [file_path: string]: nothing -> bool {
  try {
    (open --raw $file_path | bytes at 0..<4) == 0x[7f 45 4c 46]
  } catch {
    false
  }
}

def walk-files [root: string]: nothing -> list<string> {
  let t = (try { $root | path type } catch { "" })
  if $t == "file" {
    return [$root]
  }
  if $t != "dir" {
    return []
  }
  mut files = []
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
        $queue = ($queue | append $cname)
      } else if $ctype == "file" {
        $files = ($files | append $cname)
      }
    }
  }
  $files | sort
}

def inspect-elf-nix-refs [readelf_bin: string, elf_path: string]: nothing -> record {
  let res = (^$readelf_bin -l -d $elf_path | complete)
  if $res.exit_code != 0 {
    fail $"readelf -l -d failed on ($elf_path): ($res.stderr | str trim)"
  }
  mut interp = ""
  mut runpath = ""
  mut rpath = ""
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
  {
    interp: $interp
    runpath: $runpath
    rpath: $rpath
    nix_refs: $nix_refs
  }
}

def rewrite-colon-list [colon_list: string, dest_prefix: string]: nothing -> string {
  $colon_list
  | split row ":"
  | where {|s| ($s | str trim | is-not-empty) }
  | each {|s| $s | str replace --all "/nix/store/" $dest_prefix }
  | uniq
  | str join ":"
}

def relocate-staged-dir-elves [
  stage_dir: string
  mantle_bin: string
  dest_store: string
]: nothing -> record {
  let files = (walk-files $stage_dir)
  let elf_files = ($files | where {|f| is-elf-file $f })
  if ($elf_files | is-empty) {
    return {
      method: "none"
      elf_count: 0
      patched_count: 0
      nix_refs_remaining: 0
    }
  }

  let dest_prefix = $"($dest_store | str trim --right --char '/')/"
  let readelf_bin = (find-tool-optional "readelf" "" [
    "/mantle/store/*-binutils-*/bin/readelf"
    "/nix/store/*-binutils-*/bin/readelf"
  ])

  mut method = "mantle-elf-make-relocatable"
  mut patched_count = 0

  if (mantle-supports-subcmd $mantle_bin ["elf", "make-relocatable"]) {
    let reloc_res = (
      ^$mantle_bin elf make-relocatable --mode prefix --dest-store $dest_store --dir $stage_dir --json
      | complete
    )
    if $reloc_res.exit_code != 0 {
      fail $"mantle elf make-relocatable failed on ($stage_dir): ($reloc_res.stderr | str trim)"
    }
    $patched_count = ($elf_files | length)
  } else {
    $method = "patchelf"
    let patchelf_bin = (find-tool-optional "patchelf" "" [
      "/mantle/store/*-patchelf-*/bin/patchelf"
      "/nix/store/*-patchelf-*/bin/patchelf"
    ])
    if ($patchelf_bin | is-empty) {
      fail "neither 'mantle elf make-relocatable' nor 'patchelf' was found to relocate ELF binaries"
    }
    if ($readelf_bin | is-empty) {
      fail "readelf binary not found for ELF inspection/verification"
    }
    for f in $elf_files {
      let info = (inspect-elf-nix-refs $readelf_bin $f)
      mut did_patch = false
      if ($info.interp | str contains "/nix/store/") {
        let new_interp = ($info.interp | str replace --all "/nix/store/" $dest_prefix)
        let r = (^$patchelf_bin --set-interpreter $new_interp $f | complete)
        if $r.exit_code != 0 {
          fail $"patchelf --set-interpreter failed on ($f): ($r.stderr | str trim)"
        }
        $did_patch = true
      }
      let has_rp = ($info.runpath | str contains "/nix/store/")
      let has_old_rp = ($info.rpath | str contains "/nix/store/")
      if $has_rp and $has_old_rp {
        let combined = (rewrite-colon-list $"($info.runpath):($info.rpath)" $dest_prefix)
        let r = (^$patchelf_bin --set-rpath $combined $f | complete)
        if $r.exit_code != 0 {
          fail $"patchelf --set-rpath failed on ($f): ($r.stderr | str trim)"
        }
        $did_patch = true
      } else if $has_rp {
        let new_rp = (rewrite-colon-list $info.runpath $dest_prefix)
        let r = (^$patchelf_bin --set-rpath $new_rp $f | complete)
        if $r.exit_code != 0 {
          fail $"patchelf --set-rpath failed on ($f): ($r.stderr | str trim)"
        }
        $did_patch = true
      } else if $has_old_rp {
        let new_rp = (rewrite-colon-list $info.rpath $dest_prefix)
        let r = (^$patchelf_bin --force-rpath --set-rpath $new_rp $f | complete)
        if $r.exit_code != 0 {
          fail $"patchelf --force-rpath --set-rpath failed on ($f): ($r.stderr | str trim)"
        }
        $did_patch = true
      }
      if $did_patch {
        $patched_count = $patched_count + 1
      }
    }
  }

  # Fail-closed verification: zero /nix/store/ ELF refs may remain.
  mut remaining = []
  if ($readelf_bin | is-not-empty) {
    for f in $elf_files {
      let post = (inspect-elf-nix-refs $readelf_bin $f)
      for ref in $post.nix_refs {
        $remaining = ($remaining | append $"($f) -> ($ref)")
      }
    }
  }
  if ($remaining | is-not-empty) {
    fail $"fail-closed: ELF(s) still reference /nix/store/ after relocation: ($remaining | str join '; ')"
  }

  {
    method: $method
    elf_count: ($elf_files | length)
    patched_count: $patched_count
    nix_refs_remaining: 0
  }
}

def ingest-source-dir [
  source_dir: string
  package: string
  store_name_override: string
  source_rev: string
  arch: string
  repo_root: string
  mantle_bin: string
  state_dir: string
  dry_run: bool
]: nothing -> record {
  if ($source_dir | str contains "..") {
    fail $"invalid --source-dir '($source_dir)': '..' traversal is forbidden"
  }
  let expanded_src = ($source_dir | path expand)
  if not ($expanded_src | path exists) {
    fail $"--source-dir does not exist: ($expanded_src)"
  }

  let short_rev = if ($source_rev | is-not-empty) { derive-short-rev $source_rev } else { "" }
  let store_name = if ($store_name_override | is-not-empty) {
    $store_name_override
  } else if ($short_rev | is-not-empty) {
    $"($package)-($short_rev)-($arch)"
  } else {
    let base = ($expanded_src | path basename)
    if ($base | str starts-with $"($package)-") {
      $base
    } else {
      $"($package)-($arch)"
    }
  }
  validate-store-name $store_name

  let relocator_script = ($repo_root | path join "onixos" "tools" "relocate-to-mantle-store.nu")
  let is_nix_store_src = ($expanded_src =~ '^/nix/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$')

  let planned_relocate_cmd = if $is_nix_store_src and ($relocator_script | path exists) {
    ["nu", $relocator_script, "--dest-store", "/mantle/store", "--state-dir", $state_dir, "--adopt", "--json", $expanded_src]
  } else if (mantle-supports-subcmd $mantle_bin ["elf", "make-relocatable"]) {
    [$mantle_bin, "elf", "make-relocatable", "--mode", "prefix", "--dest-store", "/mantle/store", "--dir", "<staged-dir>", "--json"]
  } else {
    ["patchelf", "--set-interpreter/--set-rpath", "/mantle/store/...", "<staged-dir>"]
  }
  let planned_add_path_cmd = [
    $mantle_bin
    "store"
    "add-path"
    "--name" $store_name
    "--store" "/mantle/store"
    "--store-prefix" "/mantle/store"
    "--state-dir" $state_dir
    "--export"
    "--json"
    "<staged-dir>"
  ]

  if $dry_run {
    let src_files = (walk-files $expanded_src)
    let elf_count = ($src_files | where {|f| is-elf-file $f } | length)
    return {
      executed: false
      source_dir: $expanded_src
      store_name: $store_name
      elf_count: $elf_count
      store_path: $"/mantle/store/00000000000000000000000000000000-($store_name)"
      store_path_is_placeholder: true
      blake3: ""
      nar_hash: ""
      nar_size: 0
      planned_relocate_command: $planned_relocate_cmd
      planned_add_path_command: $planned_add_path_cmd
    }
  }

  let nonce = (random chars --length 10)
  let stage_root = $"/tmp/catalog-publish-pin-stage-($nonce)"
  let stage_pkg = ($stage_root | path join "pkg")

  try {
    mkdir $stage_pkg
    let src_type = ($expanded_src | path type)
    if $src_type == "file" {
      let stage_bin = ($stage_pkg | path join "bin")
      mkdir $stage_bin
      cp $expanded_src ($stage_bin | path join ($expanded_src | path basename))
    } else {
      let has_bin_subdir = (($expanded_src | path join "bin") | path exists)
      if $has_bin_subdir {
        # Copy staged package tree preserving bin/, lib/, share/
        for entry in (ls -a $expanded_src) {
          let dst = ($stage_pkg | path join ($entry.name | path basename))
          if $entry.type == "dir" {
            cp -r -P $entry.name $dst
          } else {
            cp -P $entry.name $dst
          }
        }
      } else {
        # Wrap flat executables into canonical bin/ layout
        let stage_bin = ($stage_pkg | path join "bin")
        mkdir $stage_bin
        for entry in (ls -a $expanded_src) {
          let dst = ($stage_bin | path join ($entry.name | path basename))
          if $entry.type == "dir" {
            cp -r -P $entry.name $dst
          } else {
            cp -P $entry.name $dst
          }
        }
      }
    }

    let chmod_bin = (find-tool-optional "chmod" "" ["/mantle/store/*-coreutils-*/bin/chmod", "/nix/store/*-coreutils-*/bin/chmod"])
    if ($chmod_bin | is-not-empty) {
      let _ = (^$chmod_bin -R u+w $stage_pkg | complete)
    }

    # If the source is a /nix/store/ path, also relocate its shared-library closure first.
    mut closure_reloc: any = null
    if $is_nix_store_src and ($relocator_script | path exists) {
      let c_res = (^nu $relocator_script --dest-store /mantle/store --state-dir $state_dir --adopt --json $expanded_src | complete)
      if $c_res.exit_code != 0 {
        fail $"relocate-to-mantle-store.nu failed: ($c_res.stderr | str trim)"
      }
      $closure_reloc = (try { $c_res.stdout | from json } catch { null })
    }

    let reloc_info = (relocate-staged-dir-elves $stage_pkg $mantle_bin "/mantle/store")

    mkdir $state_dir
    let add_res = (
      ^$mantle_bin store add-path --name $store_name --store /mantle/store --store-prefix /mantle/store --state-dir $state_dir --export --json $stage_pkg
      | complete
    )
    if $add_res.exit_code != 0 {
      fail $"mantle store add-path failed \(exit ($add_res.exit_code)\): ($add_res.stderr | str trim)"
    }
    let parsed = try {
      $add_res.stdout | from json
    } catch {
      fail $"mantle store add-path emitted non-JSON stdout: ($add_res.stdout | str trim)"
    }

    let sp = ($parsed.store_path? | default "")
    validate-mantle-store-path $sp
    let b3 = ($parsed.blake3? | default "")
    validate-optional-blake3 $b3
    let nh = ($parsed.nar_hash? | default "")
    validate-optional-nar-hash $nh

    if ($chmod_bin | is-not-empty) {
      let _ = (^$chmod_bin -R u+w $stage_root | complete)
    }
    rm -rf $stage_root

    {
      executed: true
      source_dir: $expanded_src
      store_name: $store_name
      relocation: $reloc_info
      closure_relocation: $closure_reloc
      store_path: $sp
      store_path_is_placeholder: false
      blake3: $b3
      nar_hash: $nh
      nar_size: ($parsed.nar_size? | default 0)
    }
  } catch {|err|
    if ($stage_root | path exists) {
      let chmod_bin = (find-tool-optional "chmod" "" ["/mantle/store/*-coreutils-*/bin/chmod", "/nix/store/*-coreutils-*/bin/chmod"])
      if ($chmod_bin | is-not-empty) {
        let _ = (^$chmod_bin -R u+w $stage_root | complete)
      }
      rm -rf $stage_root
    }
    fail $err.msg
  }
}

def publish-to-cas [
  cas_url: string
  store_path: string
  mantle_bin: string
  state_dir: string
  dry_run: bool
]: nothing -> record {
  if ($cas_url | is-empty) {
    return {
      requested: false
      executed: false
      cas_url: null
      command: null
      response: null
    }
  }

  let use_ca_store_publish = (mantle-supports-subcmd $mantle_bin ["ca-store", "publish"])
  let cmd = if $use_ca_store_publish {
    [$mantle_bin, "ca-store", "publish", "--cas-url", $cas_url, "--state-dir", $state_dir, "--json", $store_path]
  } else {
    [$mantle_bin, "store", "push", "--to", $cas_url, "--store-prefix", "/mantle/store", "--state-dir", $state_dir, "--trust-unsigned", "--json", $store_path]
  }

  if $dry_run {
    return {
      requested: true
      executed: false
      cas_url: $cas_url
      protocol: (if $use_ca_store_publish { "aspen-cas.delta.v1" } else { "nix-binary-cache" })
      command: $cmd
      response: null
    }
  }

  let res = (^($cmd | first) ...($cmd | skip 1) | complete)
  if $res.exit_code != 0 {
    fail $"CAS publish to '($cas_url)' failed \(exit ($res.exit_code)\): ($res.stderr | str trim)"
  }
  let parsed = (try { $res.stdout | from json } catch { $res.stdout | str trim })
  {
    requested: true
    executed: true
    cas_url: $cas_url
    protocol: (if $use_ca_store_publish { "aspen-cas.delta.v1" } else { "nix-binary-cache" })
    command: $cmd
    response: $parsed
  }
}

# Plan lockfile updates in pure Nushell while preserving exact comments, key ordering, and indentation.
def plan-catalog-lock-update [
  lock_file: string
  package: string
  new_store_path: string
  new_blake3: string
  new_source_rev: string
  new_nar_hash: string
]: nothing -> record {
  let raw = (open --raw $lock_file)
  let raw_lines = ($raw | lines)
  let target_keys = (catalog-keys-for $package)
  let pkg_esc = (escape-regex $package)
  let fallback_re_exact = ('^/(mantle|nix)/store/[0-9a-z]{32}-' + $pkg_esc + '(?:-[A-Za-z0-9._+-]+)?$')

  # Pass 1: discover which entry keys match exact package keys (or store-path prefix fallback).
  mut exact_keys_present = []
  mut fallback_keys = []
  mut cur_key = ""
  for line in $raw_lines {
    let start_m = ($line | parse -r '^\s{4}(?:"(?P<qkey>[^"]+)"|(?P<ukey>[A-Za-z0-9_.-]+))\s*=\s*\{\s*$')
    if ($start_m | is-not-empty) {
      let q = ($start_m.0.qkey? | default "")
      let u = ($start_m.0.ukey? | default "")
      $cur_key = if ($q | is-not-empty) { $q } else { $u }
      if ($cur_key in $target_keys) {
        $exact_keys_present = ($exact_keys_present | append $cur_key)
      }
      continue
    }
    if ($cur_key | is-not-empty) and ($line =~ '^\s{4}\},?\s*$') {
      $cur_key = ""
      continue
    }
    if ($cur_key | is-not-empty) {
      let sp_m = ($line | parse -r '^\s*store_path\s*=\s*"(?P<val>[^"]+)",\s*$')
      if ($sp_m | is-not-empty) {
        let sp_val = $sp_m.0.val
        if ($sp_val =~ $fallback_re_exact) {
          $fallback_keys = ($fallback_keys | append $cur_key)
        }
      }
    }
  }

  let matched_keys = if ($exact_keys_present | is-not-empty) {
    $exact_keys_present | uniq
  } else {
    $fallback_keys | uniq
  }

  if ($matched_keys | is-empty) {
    fail $"fail-closed: no package pin matched '($package)' \(checked keys: ($target_keys | str join ', ')\) in ($lock_file)"
  }

  # Pass 2: collect sparse line edits for matched blocks (O(N), zero O(N^2) list rebuilds).
  mut out_lines = $raw_lines
  mut active_key = ""
  mut changes = []
  mut old_store_paths = []
  mut old_blake3s = []
  mut old_nar_hashes = []

  for item in ($raw_lines | enumerate) {
    let idx = $item.index
    let line = $item.item
    let line_no = ($idx + 1)

    let start_m = ($line | parse -r '^\s{4}(?:"(?P<qkey>[^"]+)"|(?P<ukey>[A-Za-z0-9_.-]+))\s*=\s*\{\s*$')
    if ($start_m | is-not-empty) {
      let q = ($start_m.0.qkey? | default "")
      let u = ($start_m.0.ukey? | default "")
      let k = if ($q | is-not-empty) { $q } else { $u }
      if ($k in $matched_keys) {
        $active_key = $k
      }
      continue
    }
    if ($active_key | is-not-empty) and ($line =~ '^\s{4}\},?\s*$') {
      $active_key = ""
      continue
    }
    if ($active_key | is-empty) {
      continue
    }

    let sp_m = ($line | parse -r '^(?P<pre>\s*store_path\s*=\s*")(?P<val>[^"]+)(?P<post>",\s*)$')
    if ($sp_m | is-not-empty) {
      let old_val = $sp_m.0.val
      $old_store_paths = ($old_store_paths | append $old_val)
      let next_line = $"($sp_m.0.pre)($new_store_path)($sp_m.0.post)"
      $changes = ($changes | append {
        key: $active_key
        field: "store_path"
        line: $line_no
        old: $old_val
        new: $new_store_path
        changed: ($old_val != $new_store_path)
      })
      if $old_val != $new_store_path {
        $out_lines = ($out_lines | update $idx $next_line)
      }
      continue
    }

    let b3_m = ($line | parse -r '^(?P<pre>\s*blake3\s*=\s*")(?P<val>[^"]+)(?P<post>",\s*)$')
    if ($b3_m | is-not-empty) {
      let old_val = $b3_m.0.val
      $old_blake3s = ($old_blake3s | append $old_val)
      if ($new_blake3 | is-not-empty) {
        let next_line = $"($b3_m.0.pre)($new_blake3)($b3_m.0.post)"
        $changes = ($changes | append {
          key: $active_key
          field: "blake3"
          line: $line_no
          old: $old_val
          new: $new_blake3
          changed: ($old_val != $new_blake3)
        })
        if $old_val != $new_blake3 {
          $out_lines = ($out_lines | update $idx $next_line)
        }
        continue
      }
    }

    let rev_m = ($line | parse -r '^(?P<pre>\s*source_rev\s*=\s*")(?P<val>[^"]+)(?P<post>",\s*)$')
    if ($rev_m | is-not-empty) and ($new_source_rev | is-not-empty) {
      let old_val = $rev_m.0.val
      let next_line = $"($rev_m.0.pre)($new_source_rev)($rev_m.0.post)"
      $changes = ($changes | append {
        key: $active_key
        field: "source_rev"
        line: $line_no
        old: $old_val
        new: $new_source_rev
        changed: ($old_val != $new_source_rev)
      })
      if $old_val != $new_source_rev {
        $out_lines = ($out_lines | update $idx $next_line)
      }
      continue
    }

    let nh_m = ($line | parse -r '^(?P<pre>\s*nar_hash\s*=\s*")(?P<val>[^"]+)(?P<post>",\s*)$')
    if ($nh_m | is-not-empty) {
      let old_val = $nh_m.0.val
      $old_nar_hashes = ($old_nar_hashes | append $old_val)
      if ($new_nar_hash | is-not-empty) {
        let next_line = $"($nh_m.0.pre)($new_nar_hash)($nh_m.0.post)"
        $changes = ($changes | append {
          key: $active_key
          field: "nar_hash"
          line: $line_no
          old: $old_val
          new: $new_nar_hash
          changed: ($old_val != $new_nar_hash)
        })
        if $old_val != $new_nar_hash {
          $out_lines = ($out_lines | update $idx $next_line)
        }
        continue
      }
    }
  }

  let sp_changes = ($changes | where {|c| $c.field == "store_path" })
  if ($sp_changes | is-empty) {
    fail $"fail-closed: matched key\(s\) ($matched_keys | str join ', ') in ($lock_file) but found 0 store_path fields"
  }

  let next_content = (($out_lines | str join "\n") + "\n")
  {
    file: $lock_file
    matched_keys: $matched_keys
    matched_count: ($sp_changes | length)
    changed_count: ($changes | where {|c| $c.changed } | length)
    old_store_paths: ($old_store_paths | uniq)
    old_blake3s: ($old_blake3s | uniq)
    old_nar_hashes: ($old_nar_hashes | uniq)
    changes: $changes
    content: $next_content
    content_changed: ($raw != $next_content)
  }
}

# Plan packages.json updates preserving exact schema, caches, sorted packages map, and 2-space indent.
def plan-packages-json-update [
  packages_file: string
  package: string
  new_store_path: string
  old_store_paths: list<string>
]: nothing -> record {
  let raw = (open --raw $packages_file)
  let doc = try {
    $raw | from json
  } catch {
    fail $"failed to parse JSON in ($packages_file)"
  }
  if ($doc.packages? == null) {
    fail $"($packages_file) is missing required top-level 'packages' object"
  }

  let existing_cols = ($doc.packages | columns)
  let preferred_keys = (packages-json-keys-for $package)
  let exact_matched = ($preferred_keys | where {|k| $k in $existing_cols })

  let matched_keys = if ($exact_matched | is-not-empty) {
    $exact_matched
  } else {
    let pkg_esc = (escape-regex $package)
    let fallback_re = ('^/(mantle|nix)/store/[0-9a-z]{32}-' + $pkg_esc + '(?:-[A-Za-z0-9._+-]+)?$')
    $existing_cols
    | where {|k|
        let v = ($doc.packages | get $k)
        ($v in $old_store_paths) or ($v =~ $fallback_re)
      }
  }

  if ($matched_keys | is-empty) {
    fail $"fail-closed: no package pin matched '($package)' \(checked keys: ($preferred_keys | str join ', ')\) in ($packages_file)"
  }

  mut next_pkgs = $doc.packages
  mut changes = []
  for k in $matched_keys {
    let old_val = ($doc.packages | get $k)
    $next_pkgs = ($next_pkgs | upsert $k $new_store_path)
    $changes = ($changes | append {
      key: $k
      old: $old_val
      new: $new_store_path
      changed: ($old_val != $new_store_path)
    })
  }

  mut sorted_pkgs = {}
  for k in ($next_pkgs | columns | sort) {
    $sorted_pkgs = ($sorted_pkgs | insert $k ($next_pkgs | get $k))
  }

  # Preserve top-level key order (caches, packages, schema, plus any extra keys).
  mut next_doc = {}
  for col in ($doc | columns) {
    if $col == "packages" {
      $next_doc = ($next_doc | insert "packages" $sorted_pkgs)
    } else {
      $next_doc = ($next_doc | insert $col ($doc | get $col))
    }
  }

  let next_content = $"($next_doc | to json --indent 2)\n"
  # Round-trip JSON sanity verification before writing
  let roundtrip = try {
    $next_content | from json
  } catch {
    fail $"internal error: serialized JSON for ($packages_file) failed round-trip parse"
  }
  for k in $matched_keys {
    if ($roundtrip.packages | get $k) != $new_store_path {
      fail $"internal error: round-trip verification mismatch in ($packages_file) for key '($k)'"
    }
  }

  {
    file: $packages_file
    matched_keys: $matched_keys
    matched_count: ($matched_keys | length)
    changed_count: ($changes | where {|c| $c.changed } | length)
    changes: $changes
    content: $next_content
    content_changed: ($raw != $next_content)
  }
}

# Plan host-scoped pin assertion updates in onixos/tests.ncl.
# Strictly scopes updates to `let <host_snake>_catalog_lock_tests = ... in` when present so other hosts' pins are never touched!
def plan-tests-ncl-update [
  tests_file: string
  host: string
  package: string
  matched_lock_keys: list<string>
  old_store_paths: list<string>
  new_store_path: string
  new_blake3: string
  new_nar_hash: string
]: nothing -> record {
  let raw = (open --raw $tests_file)
  let raw_lines = ($raw | lines)
  let total_lines = ($raw_lines | length)

  let host_snake = ($host | str replace --all "-" "_")
  let block_start_re = ('^(?P<indent>\s*)let\s+' + $host_snake + '_catalog_lock_tests\s*=')

  mut scope_start = 0
  mut scope_end = ($total_lines - 1)
  mut scoped_block = false
  mut block_indent = ""

  for item in ($raw_lines | enumerate) {
    if not $scoped_block {
      let m = ($item.item | parse -r $block_start_re)
      if ($m | is-not-empty) {
        $scoped_block = true
        $scope_start = $item.index
        $block_indent = $m.0.indent
      }
    } else if $item.index > $scope_start {
      let end_re = ('^' + $block_indent + 'in\s*$')
      if ($item.item =~ $end_re) {
        $scope_end = $item.index
        break
      }
    }
  }

  let keys_to_match = ($matched_lock_keys | append (catalog-keys-for $package) | uniq)
  let key_alts = (
    $keys_to_match
    | each {|k|
        let ke = (escape-regex $k)
        '(?:' + $ke + '|"' + $ke + '")'
      }
    | str join "|"
  )
  let sp_assert_re = ('^(?P<pre>.*lock\.packages\.(?:' + $key_alts + ')\.store_path\s*==\s*")(?P<val>[^"]+)(?P<post>".*)$')
  let b3_assert_re = ('^(?P<pre>.*lock\.packages\.(?:' + $key_alts + ')\.blake3\s*==\s*")(?P<val>[^"]+)(?P<post>".*)$')
  let nh_assert_re = ('^(?P<pre>.*lock\.packages\.(?:' + $key_alts + ')\.nar_hash\s*==\s*")(?P<val>[^"]+)(?P<post>".*)$')

  mut out_lines = $raw_lines
  mut changes = []

  let scoped_slice = ($raw_lines | slice $scope_start..$scope_end | enumerate)
  for item in $scoped_slice {
    let idx = ($scope_start + $item.index)
    let line = $item.item
    let line_no = ($idx + 1)

    let sp_m = ($line | parse -r $sp_assert_re)
    if ($sp_m | is-not-empty) {
      let old_val = $sp_m.0.val
      let next_line = $"($sp_m.0.pre)($new_store_path)($sp_m.0.post)"
      $changes = ($changes | append {
        line: $line_no
        kind: "store_path_assertion"
        old: $old_val
        new: $new_store_path
        changed: ($old_val != $new_store_path)
      })
      if $old_val != $new_store_path {
        $out_lines = ($out_lines | update $idx $next_line)
      }
      continue
    }

    if ($new_blake3 | is-not-empty) {
      let b3_m = ($line | parse -r $b3_assert_re)
      if ($b3_m | is-not-empty) {
        let old_val = $b3_m.0.val
        let next_line = $"($b3_m.0.pre)($new_blake3)($b3_m.0.post)"
        $changes = ($changes | append {
          line: $line_no
          kind: "blake3_assertion"
          old: $old_val
          new: $new_blake3
          changed: ($old_val != $new_blake3)
        })
        if $old_val != $new_blake3 {
          $out_lines = ($out_lines | update $idx $next_line)
        }
        continue
      }
    }

    if ($new_nar_hash | is-not-empty) {
      let nh_m = ($line | parse -r $nh_assert_re)
      if ($nh_m | is-not-empty) {
        let old_val = $nh_m.0.val
        let next_line = $"($nh_m.0.pre)($new_nar_hash)($nh_m.0.post)"
        $changes = ($changes | append {
          line: $line_no
          kind: "nar_hash_assertion"
          old: $old_val
          new: $new_nar_hash
          changed: ($old_val != $new_nar_hash)
        })
        if $old_val != $new_nar_hash {
          $out_lines = ($out_lines | update $idx $next_line)
        }
        continue
      }
    }

    # Inside the host's scoped test block, also update direct binary path assertions referencing old_store_paths.
    if $scoped_block {
      mut updated_line = $line
      mut matched_old = ""
      for old_sp in $old_store_paths {
        if ($old_sp | is-not-empty) and ($updated_line | str contains $old_sp) {
          $updated_line = ($updated_line | str replace --all $old_sp $new_store_path)
          $matched_old = $old_sp
        }
      }
      if ($matched_old | is-not-empty) {
        $changes = ($changes | append {
          line: $line_no
          kind: "host_block_store_path_ref"
          old: $matched_old
          new: $new_store_path
          changed: ($line != $updated_line)
        })
        if $line != $updated_line {
          $out_lines = ($out_lines | update $idx $updated_line)
        }
        continue
      }
    }
  }

  let next_content = (($out_lines | str join "\n") + "\n")
  {
    file: $tests_file
    host_block: (if $scoped_block { $"($host_snake)_catalog_lock_tests" } else { null })
    scope_lines: (if $scoped_block { [($scope_start + 1), ($scope_end + 1)] } else { null })
    matched_count: ($changes | length)
    changed_count: ($changes | where {|c| $c.changed } | length)
    changes: $changes
    content: $next_content
    content_changed: ($raw != $next_content)
  }
}

# Atomically stage all 3 files to same-directory temp files, validate lockfile via nickel if available, then rename.
def write-lockstep-atomic [
  lock_plan: record
  pkgs_plan: record
  tests_plan: record
  new_store_path: string
]: nothing -> record {
  let nonce = (random chars --length 10)
  let tmp_lock = (($lock_plan.file | path dirname) | path join $".($lock_plan.file | path basename).pin-tmp-($nonce)")
  let tmp_pkgs = (($pkgs_plan.file | path dirname) | path join $".($pkgs_plan.file | path basename).pin-tmp-($nonce)")
  let tmp_tests = (($tests_plan.file | path dirname) | path join $".($tests_plan.file | path basename).pin-tmp-($nonce)")

  try {
    $lock_plan.content | save -f $tmp_lock
    $pkgs_plan.content | save -f $tmp_pkgs
    if $tests_plan.content_changed {
      $tests_plan.content | save -f $tmp_tests
    }

    # Validate staged catalog.lock.ncl via nickel export if nickel binary is present
    let nickel_bin = (find-optional-nickel)
    mut nickel_validated = false
    if ($nickel_bin | is-not-empty) {
      let n_res = (^$nickel_bin export --format json $tmp_lock | complete)
      if $n_res.exit_code != 0 {
        fail $"staged ($lock_plan.file) failed nickel syntax/schema validation: ($n_res.stderr | str trim)"
      }
      let parsed_lock = ($n_res.stdout | from json)
      for k in $lock_plan.matched_keys {
        let got_sp = ($parsed_lock.packages | get -o $k | get -o store_path | default "")
        if $got_sp != $new_store_path {
          fail $"staged ($lock_plan.file) verification mismatch for key '($k)': expected ($new_store_path), got ($got_sp)"
        }
      }
      $nickel_validated = true
    }

    # Validate staged packages.json parse & parity
    let parsed_pkgs = (open --raw $tmp_pkgs | from json)
    for k in $pkgs_plan.matched_keys {
      let got_sp = ($parsed_pkgs.packages | get -o $k | default "")
      if $got_sp != $new_store_path {
        fail $"staged ($pkgs_plan.file) verification mismatch for key '($k)': expected ($new_store_path), got ($got_sp)"
      }
    }

    # Atomic same-filesystem renames
    mv -f $tmp_lock $lock_plan.file
    mv -f $tmp_pkgs $pkgs_plan.file
    if $tests_plan.content_changed {
      mv -f $tmp_tests $tests_plan.file
    }

    {
      written_files: (
        [$lock_plan.file, $pkgs_plan.file]
        | append (if $tests_plan.content_changed { [$tests_plan.file] } else { [] })
      )
      nickel_lock_validated: $nickel_validated
    }
  } catch {|err|
    for tf in [$tmp_lock, $tmp_pkgs, $tmp_tests] {
      if ($tf | path exists) {
        rm -f $tf
      }
    }
    fail $err.msg
  }
}

def execute-pin [
  package: string
  store_path: string
  source_dir: string
  name: string
  arch: string
  source_rev: string
  blake3: string
  nar_hash: string
  cas_url: string
  host: string
  repo: string
  state_dir: string
  mantle_bin: string
  dry_run: bool
  verify: bool
  as_json: bool
] {
  # 1. Fail-closed input validation
  validate-package $package
  validate-host $host
  validate-arch $arch
  validate-optional-source-rev $source_rev
  validate-optional-blake3 $blake3
  validate-optional-nar-hash $nar_hash
  validate-optional-cas-url $cas_url

  if ($store_path | is-not-empty) and ($source_dir | is-not-empty) {
    fail "mutually exclusive flags: pass either --store-path or --source-dir, not both"
  }
  if ($store_path | is-empty) and ($source_dir | is-empty) {
    fail "missing required input: pass --store-path <mantle-store-path> or --source-dir <staged-dir>"
  }

  let repo_root = (resolve-repo-root $repo)
  let pin_files = (resolve-pin-files $repo_root $host)
  let resolved_state_dir = if ($state_dir | str trim | is-not-empty) {
    $state_dir | path expand
  } else if ($env.MANTLE_STATE_DIR? | default "" | is-not-empty) {
    $env.MANTLE_STATE_DIR | path expand
  } else {
    "/var/lib/kiln-mantle/state"
  }

  # 2. Resolve target store_path (either explicit --store-path or automated --source-dir relocate + mantle store add-path)
  mut effective_store_path = $store_path
  mut effective_blake3 = $blake3
  mut effective_nar_hash = $nar_hash
  mut ingest_report: any = null
  mut resolved_mantle = ""

  if ($source_dir | is-not-empty) {
    $resolved_mantle = (find-mantle $mantle_bin)
    $ingest_report = (
      ingest-source-dir $source_dir $package $name $source_rev $arch $repo_root $resolved_mantle $resolved_state_dir $dry_run
    )
    $effective_store_path = $ingest_report.store_path
    if ($effective_blake3 | is-empty) and ($ingest_report.blake3 | is-not-empty) {
      $effective_blake3 = $ingest_report.blake3
    }
    if ($effective_nar_hash | is-empty) and ($ingest_report.nar_hash | is-not-empty) {
      $effective_nar_hash = $ingest_report.nar_hash
    }
  } else {
    validate-mantle-store-path $effective_store_path
  }

  # Re-enforce strict /mantle/store/<32char>-<name> invariant on final store path
  validate-mantle-store-path $effective_store_path

  # 3. Optional CAS / delta.v1 publication
  if ($cas_url | is-not-empty) and ($resolved_mantle | is-empty) {
    $resolved_mantle = (find-mantle $mantle_bin)
  }
  let cas_report = (
    publish-to-cas $cas_url $effective_store_path $resolved_mantle $resolved_state_dir $dry_run
  )

  # 4. Plan all 3 file updates in memory (fail-closed if catalog.lock.ncl or packages.json has 0 matches)
  let lock_plan = (
    plan-catalog-lock-update
      $pin_files.lock_file
      $package
      $effective_store_path
      $effective_blake3
      $source_rev
      $effective_nar_hash
  )
  let pkgs_plan = (
    plan-packages-json-update
      $pin_files.packages_file
      $package
      $effective_store_path
      $lock_plan.old_store_paths
  )
  let tests_plan = (
    plan-tests-ncl-update
      $pin_files.tests_file
      $host
      $package
      $lock_plan.matched_keys
      $lock_plan.old_store_paths
      $effective_store_path
      $effective_blake3
      $effective_nar_hash
  )

  # 5. Apply atomically (unless --dry-run)
  mut write_report: record = {
    written_files: []
    nickel_lock_validated: false
  }
  if not $dry_run {
    $write_report = (write-lockstep-atomic $lock_plan $pkgs_plan $tests_plan $effective_store_path)
  }

  # 6. Post-write verification via verify-onixos-pure.nu (default true when not --dry-run)
  mut verify_report: record = {
    requested: $verify
    ran: false
    passed: null
    skipped_reason: (if $dry_run { "dry-run" } else if (not $verify) { "disabled-by-flag" } else { null })
    evaluator: null
    elapsed_ms: null
  }
  if (not $dry_run) and $verify {
    let verify_script = ($repo_root | path join "onixos" "tools" "verify-onixos-pure.nu")
    if not ($verify_script | path exists) {
      fail $"--verify is enabled but verify script is missing: ($verify_script)"
    }
    let v_res = (^nu $verify_script --repo $repo_root --json | complete)
    let v_parsed = (try { $v_res.stdout | from json } catch { null })
    let v_ok = ($v_res.exit_code == 0) and ($v_parsed != null) and (($v_parsed.passed? | default false) == true)
    $verify_report = {
      requested: true
      ran: true
      passed: $v_ok
      skipped_reason: null
      evaluator: (if $v_parsed != null { $v_parsed.evaluator? } else { null })
      elapsed_ms: (if $v_parsed != null { $v_parsed.total_elapsed_ms? } else { null })
    }
    if not $v_ok {
      let err_detail = if ($v_parsed != null) and (($v_parsed.error? | default "") | is-not-empty) {
        $v_parsed.error
      } else {
        $"($v_res.stderr | str trim) ($v_res.stdout | str trim)" | str trim
      }
      fail $"verify-onixos-pure.nu failed after pin update: ($err_detail)"
    }
  }

  let report = {
    schema: $SCHEMA_VERSION
    mode: (if $dry_run { "dry-run" } else { "apply" })
    applied: (not $dry_run)
    nix_invocations: 0
    host: $host
    repo: $repo_root
    package: $package
    store_path: $effective_store_path
    ingest: $ingest_report
    cas_publish: $cas_report
    catalog_lock: {
      file: $lock_plan.file
      matched_keys: $lock_plan.matched_keys
      matched_count: $lock_plan.matched_count
      changed_count: $lock_plan.changed_count
      changes: $lock_plan.changes
    }
    packages_json: {
      file: $pkgs_plan.file
      matched_keys: $pkgs_plan.matched_keys
      matched_count: $pkgs_plan.matched_count
      changed_count: $pkgs_plan.changed_count
      changes: $pkgs_plan.changes
    }
    tests_ncl: {
      file: $tests_plan.file
      host_block: $tests_plan.host_block
      scope_lines: $tests_plan.scope_lines
      matched_count: $tests_plan.matched_count
      changed_count: $tests_plan.changed_count
      changes: $tests_plan.changes
    }
    atomic_write: $write_report
    verify: $verify_report
  }

  if $as_json {
    print ($report | to json --indent 2)
  } else {
    let tag = if $dry_run { "[dry-run]" } else { "[apply]" }
    print $"($tag) catalog-publish-pin \(host=($host), package=($package)\)"
    print $"  store_path    : ($effective_store_path)"
    print $"  catalog.lock  : ($lock_plan.file) \(matched=($lock_plan.matched_count), changed=($lock_plan.changed_count), keys=($lock_plan.matched_keys | str join ', ')\)"
    for c in $lock_plan.changes {
      print $"    L($c.line) ($c.key).($c.field): ($c.old) -> ($c.new)"
    }
    print $"  packages.json : ($pkgs_plan.file) \(matched=($pkgs_plan.matched_count), changed=($pkgs_plan.changed_count), keys=($pkgs_plan.matched_keys | str join ', ')\)"
    for c in $pkgs_plan.changes {
      print $"    ($c.key): ($c.old) -> ($c.new)"
    }
    print $"  tests.ncl     : ($tests_plan.file) \(block=($tests_plan.host_block | default 'global'), matched=($tests_plan.matched_count), changed=($tests_plan.changed_count)\)"
    for c in $tests_plan.changes {
      print $"    L($c.line) ($c.kind): ($c.old) -> ($c.new)"
    }
    if $cas_report.requested {
      print $"  cas_publish   : ($cas_report.cas_url) \(executed=($cas_report.executed)\)"
    }
    if $verify_report.ran {
      print $"  verify        : PASS \(evaluator=($verify_report.evaluator), elapsed_ms=($verify_report.elapsed_ms)\)"
    } else {
      print $"  verify        : skipped \(($verify_report.skipped_reason)\)"
    }
  }
}

# Atomically publish (optional ELF relocation + mantle store add-path + CAS push) and pin a package across all 3 OnixOS catalog files.
def "main pin" [
  --package: string = ""        # Package name to pin (e.g. mantle, onix, kiln-fleet, molten)
  --store-path: string = ""     # Target /mantle/store/<32char>-<name> store path
  --source-dir: string = ""     # Optional staged directory to relocate + ingest via mantle store add-path --export --json
  --name: string = ""           # Optional store path name override when using --source-dir
  --arch: string = "x86_64"     # Target architecture when using --source-dir (x86_64 or aarch64)
  --source-rev: string = ""     # Optional source_rev override for catalog.lock.ncl
  --blake3: string = ""         # Optional 64-hex BLAKE3 digest override for catalog.lock.ncl
  --nar-hash: string = ""       # Optional SRI nar_hash override for catalog.lock.ncl
  --cas-url: string = ""        # Optional Aspen CAS / binary cache URL to publish the store path
  --host: string = "aspen3"     # Target OnixOS host (default: aspen3)
  --repo: string = "."          # Path to onix-core repository root (default: .)
  --state-dir: string = ""      # Optional Mantle state directory override
  --mantle-bin: string = ""     # Optional explicit mantle binary path
  --dry-run                     # Plan and validate only (zero disk, store, or CAS mutations)
  --verify = true               # Run onixos/tools/verify-onixos-pure.nu after apply (default: true; skipped on --dry-run)
  --no-verify                   # Convenience switch to skip verify-onixos-pure.nu
  --json                        # Emit structured JSON report
] {
  let effective_verify = ($verify and (not $no_verify))
  execute-pin $package $store_path $source_dir $name $arch $source_rev $blake3 $nar_hash $cas_url $host $repo $state_dir $mantle_bin $dry_run $effective_verify $json
}

# Run isolated end-to-end self-test against copied real aspen3 pin files in /tmp (always cleans up).
def "main self-test" [
  --repo: string = ""   # Optional onix-core repository root override
  --json                # Emit structured JSON test report
] {
  let repo_root = (resolve-repo-root $repo)
  let real_files = (resolve-pin-files $repo_root "aspen3")
  let self_script = ($repo_root | path join "onixos" "tools" "catalog-publish-pin.nu")
  if not ($self_script | path exists) {
    fail $"self-test could not locate script at ($self_script)"
  }

  let nonce = (random chars --length 10)
  let tmp_root = $"/tmp/catalog-publish-pin-selftest-($nonce)"
  let tmp_host_dir = ($tmp_root | path join "onixos" "host")
  let tmp_lock = ($tmp_host_dir | path join "aspen3-catalog.lock.ncl")
  let tmp_pkgs = ($tmp_host_dir | path join "aspen3-packages.json")
  let tmp_tests = ($tmp_root | path join "onixos" "tests.ncl")

  let result = try {
    mkdir $tmp_host_dir
    cp $real_files.lock_file $tmp_lock
    cp $real_files.packages_file $tmp_pkgs
    cp $real_files.tests_file $tmp_tests

    let orig_lock = (open --raw $tmp_lock)
    let orig_pkgs = (open --raw $tmp_pkgs)
    let orig_tests = (open --raw $tmp_tests)
    let orig_pkgs_doc = ($orig_pkgs | from json)
    let orig_aspen3_mantle = ($orig_pkgs_doc.packages | get "mantle-bin")
    let orig_pkg_count = ($orig_pkgs_doc.packages | columns | length)

    # Capture aspen2 mantle pin in tests.ncl to prove host-scoped isolation
    let orig_aspen2_mantle_lines = (
      $orig_tests
      | lines
      | where {|l| ($l | str contains "lock.packages.mantle.store_path ==") and (not ($l | str contains $orig_aspen3_mantle)) }
    )

    mut checks = []

    # Check 1: --dry-run succeeds, plans updates across all 3 files, and leaves disk byte-for-byte untouched
    let dry_res = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --host aspen3
        --repo $tmp_root
        --dry-run
        --json
      | complete
    )
    if $dry_res.exit_code != 0 {
      fail $"self-test dry-run failed \(exit ($dry_res.exit_code)\): ($dry_res.stderr | str trim)"
    }
    let dry_doc = ($dry_res.stdout | from json)
    if ($dry_doc.mode != "dry-run") or ($dry_doc.applied != false) {
      fail "self-test dry-run reported unexpected mode/applied state"
    }
    if ($dry_doc.catalog_lock.matched_count < 2) or ($dry_doc.packages_json.matched_count < 1) or ($dry_doc.tests_ncl.matched_count < 1) {
      fail $"self-test dry-run expected matches in all 3 files, got lock=($dry_doc.catalog_lock.matched_count) pkgs=($dry_doc.packages_json.matched_count) tests=($dry_doc.tests_ncl.matched_count)"
    }
    if ((open --raw $tmp_lock) != $orig_lock) or ((open --raw $tmp_pkgs) != $orig_pkgs) or ((open --raw $tmp_tests) != $orig_tests) {
      fail "self-test dry-run mutated files on disk"
    }
    $checks = ($checks | append { name: "dry_run_plan_and_no_mutation", passed: true })

    # Check 2: Fail-closed rejection of /nix/store/ path
    let nix_rej = (
      ^nu $self_script pin
        --package mantle
        --store-path "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-mantle-selftest-x86_64"
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $nix_rej.exit_code == 0 {
      fail "self-test expected /nix/store/ path to be rejected, but exit_code was 0"
    }
    $checks = ($checks | append { name: "reject_nix_store_path", passed: true, exit_code: $nix_rej.exit_code })

    # Check 3: Fail-closed rejection of path traversal '..'
    let trav_rej = (
      ^nu $self_script pin
        --package mantle
        --store-path "/mantle/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-../evil"
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $trav_rej.exit_code == 0 {
      fail "self-test expected path traversal '..' to be rejected, but exit_code was 0"
    }
    $checks = ($checks | append { name: "reject_path_traversal", passed: true, exit_code: $trav_rej.exit_code })

    # Check 4: Fail-closed rejection of whitespace in store path
    let ws_rej = (
      ^nu $self_script pin
        --package mantle
        --store-path "/mantle/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-mantle bad"
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $ws_rej.exit_code == 0 {
      fail "self-test expected whitespace store path to be rejected, but exit_code was 0"
    }
    $checks = ($checks | append { name: "reject_whitespace_store_path", passed: true, exit_code: $ws_rej.exit_code })

    # Check 5: Fail-closed rejection of unmatched package (never silently writes 0 changes)
    let miss_rej = (
      ^nu $self_script pin
        --package nonexistent-selftest-pkg
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $miss_rej.exit_code == 0 {
      fail "self-test expected unmatched package to fail closed, but exit_code was 0"
    }
    $checks = ($checks | append { name: "reject_zero_match_package", passed: true, exit_code: $miss_rej.exit_code })

    # Check 6: Real atomic 3-file pin update against synthetic /mantle/store/aaaa... path
    let apply_res = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --host aspen3
        --repo $tmp_root
        --no-verify
        --json
      | complete
    )
    if $apply_res.exit_code != 0 {
      fail $"self-test apply failed \(exit ($apply_res.exit_code)\): ($apply_res.stderr | str trim)"
    }
    let apply_doc = ($apply_res.stdout | from json)
    if ($apply_doc.mode != "apply") or ($apply_doc.applied != true) {
      fail "self-test apply reported unexpected mode/applied state"
    }

    # Verify File 1: aspen3-catalog.lock.ncl updated both mantle and mantle-bin cleanly
    let next_lock_raw = (open --raw $tmp_lock)
    let lock_hits = ($next_lock_raw | lines | where {|l| $l | str contains $SYNTHETIC_SELFTEST_STORE_PATH } | length)
    if $lock_hits != 2 {
      fail $"self-test expected 2 synthetic store_path entries in aspen3-catalog.lock.ncl \(mantle + mantle-bin\), got ($lock_hits)"
    }
    if ($next_lock_raw | str contains $orig_aspen3_mantle) {
      fail $"self-test found stale aspen3 mantle path still present in aspen3-catalog.lock.ncl: ($orig_aspen3_mantle)"
    }
    let nickel_bin = (find-optional-nickel)
    mut lock_nickel_ok = false
    if ($nickel_bin | is-not-empty) {
      let n_res = (^$nickel_bin export --format json $tmp_lock | complete)
      if $n_res.exit_code != 0 {
        fail $"self-test updated aspen3-catalog.lock.ncl failed nickel export: ($n_res.stderr | str trim)"
      }
      let n_doc = ($n_res.stdout | from json)
      if ($n_doc.packages.mantle.store_path != $SYNTHETIC_SELFTEST_STORE_PATH) or ($n_doc.packages."mantle-bin".store_path != $SYNTHETIC_SELFTEST_STORE_PATH) {
        fail "self-test nickel-exported catalog lock did not match synthetic store path"
      }
      $lock_nickel_ok = true
    }
    $checks = ($checks | append { name: "apply_catalog_lock_updated", passed: true, updated_entries: $lock_hits, nickel_validated: $lock_nickel_ok })

    # Verify File 2: aspen3-packages.json updated cleanly preserving JSON schema & package count
    let next_pkgs_doc = (open --raw $tmp_pkgs | from json)
    if ($next_pkgs_doc.packages."mantle-bin" != $SYNTHETIC_SELFTEST_STORE_PATH) {
      fail $"self-test aspen3-packages.json mantle-bin mismatch: ($next_pkgs_doc.packages.'mantle-bin')"
    }
    if (($next_pkgs_doc.packages | columns | length) != $orig_pkg_count) {
      fail "self-test aspen3-packages.json package count changed unexpectedly"
    }
    if ($next_pkgs_doc.schema != $orig_pkgs_doc.schema) or (($next_pkgs_doc.caches | length) != ($orig_pkgs_doc.caches | length)) {
      fail "self-test aspen3-packages.json schema or caches altered unexpectedly"
    }
    $checks = ($checks | append { name: "apply_packages_json_updated", passed: true, package_count: $orig_pkg_count })

    # Verify File 3: onixos/tests.ncl updated aspen3 block AND left aspen2 block untouched
    let next_tests_raw = (open --raw $tmp_tests)
    let tests_hits = ($next_tests_raw | lines | where {|l| $l | str contains $SYNTHETIC_SELFTEST_STORE_PATH } | length)
    if $tests_hits < 1 {
      fail $"self-test expected >= 1 synthetic mantle pin assertion in onixos/tests.ncl, got ($tests_hits)"
    }
    if ($next_tests_raw | str contains $orig_aspen3_mantle) {
      fail $"self-test found stale aspen3 mantle path still present in onixos/tests.ncl: ($orig_aspen3_mantle)"
    }
    for preserved_line in $orig_aspen2_mantle_lines {
      if not ($next_tests_raw | str contains $preserved_line) {
        fail $"self-test isolation violation: non-aspen3 assertion was modified in onixos/tests.ncl: ($preserved_line)"
      }
    }
    $checks = ($checks | append { name: "apply_tests_ncl_host_scoped_updated", passed: true, updated_assertions: $tests_hits })

    rm -rf $tmp_root
    if ($tmp_root | path exists) {
      fail $"self-test failed to clean up temporary directory: ($tmp_root)"
    }
    $checks = ($checks | append { name: "temp_dir_cleaned", passed: true })

    {
      schema: $SELF_TEST_SCHEMA_VERSION
      passed: true
      repo: $repo_root
      synthetic_store_path: $SYNTHETIC_SELFTEST_STORE_PATH
      temp_dir: $tmp_root
      temp_dir_cleaned: true
      checks_passed: ($checks | length)
      checks: $checks
    }
  } catch {|err|
    if ($tmp_root | path exists) {
      rm -rf $tmp_root
    }
    fail $err.msg
  }

  if $json {
    print ($result | to json --indent 2)
  } else {
    print $"=== catalog-publish-pin.nu self-test: PASS \(($result.checks_passed)/($result.checks_passed) checks\) ==="
    for c in $result.checks {
      print $"  [PASS] ($c.name)"
    }
    print $"  temp_dir cleaned: ($result.temp_dir)"
  }
}

# Pure-Nushell atomic catalog publish & 3-file pin tool (`pin` or `self-test`).
# Invoking directly with --package / --store-path (or --source-dir) runs `pin`.
def main [
  --package: string = ""        # Package name to pin (e.g. mantle, onix, kiln-fleet, molten)
  --store-path: string = ""     # Target /mantle/store/<32char>-<name> store path
  --source-dir: string = ""     # Optional staged directory to relocate + ingest via mantle store add-path --export --json
  --name: string = ""           # Optional store path name override when using --source-dir
  --arch: string = "x86_64"     # Target architecture when using --source-dir (x86_64 or aarch64)
  --source-rev: string = ""     # Optional source_rev override for catalog.lock.ncl
  --blake3: string = ""         # Optional 64-hex BLAKE3 digest override for catalog.lock.ncl
  --nar-hash: string = ""       # Optional SRI nar_hash override for catalog.lock.ncl
  --cas-url: string = ""        # Optional Aspen CAS / binary cache URL to publish the store path
  --host: string = "aspen3"     # Target OnixOS host (default: aspen3)
  --repo: string = "."          # Path to onix-core repository root (default: .)
  --state-dir: string = ""      # Optional Mantle state directory override
  --mantle-bin: string = ""     # Optional explicit mantle binary path
  --dry-run                     # Plan and validate only (zero disk, store, or CAS mutations)
  --verify = true               # Run onixos/tools/verify-onixos-pure.nu after apply (default: true; skipped on --dry-run)
  --no-verify                   # Convenience switch to skip verify-onixos-pure.nu
  --json                        # Emit structured JSON report
] {
  let effective_verify = ($verify and (not $no_verify))
  execute-pin $package $store_path $source_dir $name $arch $source_rev $blake3 $nar_hash $cas_url $host $repo $state_dir $mantle_bin $dry_run $effective_verify $json
}
