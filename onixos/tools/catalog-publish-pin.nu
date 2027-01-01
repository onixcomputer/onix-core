#!/usr/bin/env nu
# Pure-Nushell Atomic Catalog Publish & 3-File Pin CLI for `onix-core`.
#
# Eliminates the manual 4-step workflow:
#   1. ELF relocation (`mantle elf make-relocatable` + pure-Nushell ELF64 header/dynamic
#      & raw staged byte zero-`/nix/store/` verification, or `relocate-to-mantle-store.nu`
#      for `/nix/store/` closures)
#   2. `mantle store add-path --store /mantle/store --store-prefix /mantle/store --verify-elf-arch <arch> --export --json`
#   3. Optional Aspen CAS / binary cache publication:
#        - `http://`/`https://` -> `mantle ca-store publish --cas-url`
#        - `s3://` or `/...`    -> `mantle store push --to`
#   4. Transactional lockstep atomic 3-file catalog pin across:
#        - `onixos/host/<host>-catalog.lock.ncl`
#        - `onixos/host/<host>-packages.json`
#        - `onixos/tests.ncl` (host-scoped catalog lock pin assertions)
#      with pre-rename syntax/schema validation of BOTH lockfile and tests.ncl,
#      followed by `onixos/tools/verify-onixos-pure.nu` inside a byte-for-byte
#      3-file rollback transaction.
#
# Zero Python, zero POSIX shell scripts, zero GNU readelf/chmod, ZERO Nix CLI invocations.

const SCHEMA_VERSION = "onixos.catalog-publish-pin.v1"
const SELF_TEST_SCHEMA_VERSION = "onixos.catalog-publish-pin.self-test.v1"
const SYNTHETIC_SELFTEST_STORE_PATH = "/mantle/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-mantle-selftest-x86_64"
const SYNTHETIC_SELFTEST_BLAKE3 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
const SYNTHETIC_SELFTEST_NAR_HASH = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="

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
  if ($url | str starts-with "quic://") or ($url | str starts-with "tcp://") {
    fail $"invalid --cas-url '($url)': quic:// and tcp:// schemes are unsupported fail-closed \(expected http\(s\)://, s3://, or absolute path /...\)"
  }
  if not ($url =~ '^(https?://|s3://|/)') {
    fail $"invalid --cas-url '($url)': expected http\(s\)://, s3://, or absolute path /..."
  }
}

def validate-optional-delta-base [delta_base: string] {
  if ($delta_base | is-empty) {
    return
  }
  if ($delta_base =~ '\s') {
    fail $"invalid --delta-base '($delta_base)': whitespace is forbidden"
  }
  if ($delta_base | str contains "..") {
    fail $"invalid --delta-base '($delta_base)': path traversal '..' is forbidden"
  }
  if ($delta_base | str starts-with "/nix/store/") or ($delta_base == "/nix/store") {
    fail $"fail-closed rejection: '/nix/store/' paths are forbidden for --delta-base, got '($delta_base)'"
  }
  if not ($delta_base | str starts-with "/") {
    fail $"invalid --delta-base '($delta_base)': must be an absolute path"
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

def resolve-target-keys [pkg: string, explicit_keys_csv: string]: nothing -> record {
  let trimmed = ($explicit_keys_csv | str trim)
  if ($trimmed | is-not-empty) {
    let raw_parts = ($trimmed | split row ",")
    mut parsed = []
    for part in $raw_parts {
      let k = ($part | str trim)
      if ($k | is-empty) {
        fail $"invalid --keys '($explicit_keys_csv)': empty key element is forbidden"
      }
      if ($k =~ '\s') or ($k | str contains "/") or ($k | str contains "\\") or ($k | str contains "..") {
        fail $"invalid key '($k)' in --keys: whitespace or path traversal characters are forbidden"
      }
      if not ($k =~ '^[a-z0-9][a-z0-9._+-]{0,63}$') {
        fail $"invalid key '($k)' in --keys: must match ^[a-z0-9][a-z0-9._+-]{0,63}$"
      }
      if ($k in $FORBIDDEN_PACKAGES) {
        fail $"forbidden key '($k)' in --keys: zero-Nix invariant rejects Nix toolchain packages"
      }
      $parsed = ($parsed | append $k)
    }
    return {
      keys: ($parsed | uniq)
      explicit: true
    }
  }

  # Explicit built-in companion map ONLY (no loose prefix/regex matching).
  let built_in = if ($pkg == "mantle") or ($pkg == "mantle-bin") {
    ["mantle", "mantle-bin"]
  } else {
    [$pkg]
  }
  {
    keys: $built_in
    explicit: false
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
    fail $"catalog lockfile not found for host '($host)' \(checked ($host_lock) and ($inst_lock)\)"
  }

  let packages_file = if ($host_pkgs | path exists) {
    $host_pkgs
  } else if ($inst_pkgs | path exists) {
    $inst_pkgs
  } else {
    fail $"packages index JSON not found for host '($host)' \(checked ($host_pkgs) and ($inst_pkgs)\)"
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

def mantle-invoke-cmd [bin_path: string, args: list<string>]: nothing -> list<string> {
  if ($bin_path | str ends-with ".nu") {
    ["nu", $bin_path] | append $args
  } else {
    [$bin_path] | append $args
  }
}

def mantle-supports-subcmd [bin_path: string, subcmd: list<string>]: nothing -> bool {
  if ($bin_path | is-empty) or (not ($bin_path | path exists)) {
    return false
  }
  let cmd = (mantle-invoke-cmd $bin_path ($subcmd | append "--help"))
  let res = (try { ^($cmd | first) ...($cmd | skip 1) | complete } catch { { exit_code: 1 } })
  $res.exit_code == 0
}

def mantle-ca-store-publish-supports-delta-base [bin_path: string]: nothing -> bool {
  if ($bin_path | is-empty) or (not ($bin_path | path exists)) {
    return false
  }
  let cmd = (mantle-invoke-cmd $bin_path ["ca-store", "publish", "--help"])
  let res = (try { ^($cmd | first) ...($cmd | skip 1) | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
  if $res.exit_code != 0 {
    return false
  }
  let help = $"($res.stdout)\n($res.stderr)"
  $help | str contains "--delta-base"
}

def find-optional-mantle [override: string, required_subcmd: list<string>]: nothing -> string {
  if ($override | str trim | is-not-empty) {
    let p = ($override | str trim | path expand)
    if not ($p | path exists) {
      fail $"--mantle-bin does not exist: ($p)"
    }
    if ($required_subcmd | is-not-empty) and (not (mantle-supports-subcmd $p $required_subcmd)) {
      fail $"--mantle-bin does not support '($required_subcmd | str join ' ')': ($p)"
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
    if ($required_subcmd | is-empty) {
      if ($cand | path exists) {
        return ($cand | path expand)
      }
    } else if (mantle-supports-subcmd $cand $required_subcmd) {
      return ($cand | path expand)
    }
  }
  ""
}

def find-mantle [override: string]: nothing -> string {
  let found = (find-optional-mantle $override ["store", "add-path"])
  if ($found | is-empty) {
    fail "no 'mantle' binary supporting 'store add-path' found (checked MANTLE_BIN, PATH, /mantle/store, /nix/store)"
  }
  $found
}

def find-optional-nickel []: nothing -> string {
  let on_path = (which nickel | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let sw_bin = "/run/current-system/sw/bin/nickel"
  if ($sw_bin | path exists) {
    return $sw_bin
  }
  let mantle_hits = (try { glob "/mantle/store/*-nickel-*/bin/nickel" | sort } catch { [] })
  if ($mantle_hits | is-not-empty) {
    return ($mantle_hits | last)
  }
  let nix_hits = (try { glob "/nix/store/*-nickel-*/bin/nickel" | sort } catch { [] })
  if ($nix_hits | is-not-empty) {
    let ranked = (
      $nix_hits
      | each {|p|
          let m = ($p | parse -r 'nickel-(?P<ver>[0-9]+\.[0-9]+\.[0-9]+)')
          let ver = if ($m | is-not-empty) { $m.0.ver } else { "0.0.0" }
          { path: $p, ver: $ver }
        }
      | sort-by ver path
    )
    return ($ranked | last | get path)
  }
  ""
}

def hex-sha256-to-sri [hex_digest: string]: nothing -> string {
  let clean = ($hex_digest | str trim | str lowercase)
  if not ($clean =~ '^[0-9a-f]{64}$') {
    return ""
  }
  try {
    $"sha256-($clean | decode hex | encode base64)"
  } catch {
    ""
  }
}

def query-store-info-digests [
  mantle_bin: string
  state_dir: string
  store_path: string
]: nothing -> record {
  if ($mantle_bin | is-empty) or (not (mantle-supports-subcmd $mantle_bin ["store", "info"])) {
    return {
      queried: false
      ok: false
      blake3: ""
      nar_hash: ""
      error: "mantle binary supporting 'store info' unavailable"
    }
  }

  let res = (
    try {
      ^$mantle_bin store info --state-dir $state_dir --store-prefix /mantle/store --json $store_path
      | complete
    } catch {|e|
      { exit_code: 1, stdout: "", stderr: $e.msg }
    }
  )
  if $res.exit_code != 0 {
    let detail = ($"($res.stderr | str trim) ($res.stdout | str trim)" | str trim)
    return {
      queried: true
      ok: false
      blake3: ""
      nar_hash: ""
      error: $"mantle store info exited ($res.exit_code): ($detail)"
    }
  }

  let parsed = (try { $res.stdout | from json } catch { null })
  if $parsed == null {
    return {
      queried: true
      ok: false
      blake3: ""
      nar_hash: ""
      error: "mantle store info emitted non-JSON output"
    }
  }

  let base = ($store_path | path basename)
  let paths_list = ($parsed.paths? | default [])
  let entry = if ($paths_list | is-not-empty) {
    let exact = (
      $paths_list
      | where {|p|
          let sp = ($p.store_path? | default "")
          ($sp == $store_path) or ($sp == $base)
        }
    )
    if ($exact | is-not-empty) { $exact.0 } else { $paths_list.0 }
  } else {
    $parsed
  }

  mut resolved_b3 = ""
  for cand in [($entry.blake3? | default ""), ($entry.nar_blake3? | default ""), ($parsed.blake3? | default "")] {
    let c = ($cand | into string | str trim | str lowercase)
    if ($c =~ '^[0-9a-f]{64}$') {
      $resolved_b3 = $c
      break
    }
  }

  mut resolved_nh = ""
  for cand in [($entry.nar_hash? | default ""), ($parsed.nar_hash? | default "")] {
    let c = ($cand | into string | str trim)
    if ($c =~ '^(sha256|blake3)-[A-Za-z0-9+/=]+$') {
      $resolved_nh = $c
      break
    }
  }
  if ($resolved_nh | is-empty) {
    let member_hex = ($parsed.runtime_closure?.members?.0?.nar_sha256_hex? | default "")
    for hex_cand in [($entry.nar_sha256? | default ""), ($parsed.nar_sha256? | default ""), $member_hex] {
      let sri = (hex-sha256-to-sri ($hex_cand | into string))
      if ($sri | is-not-empty) {
        $resolved_nh = $sri
        break
      }
    }
  }

  {
    queried: true
    ok: (($resolved_b3 | is-not-empty) or ($resolved_nh | is-not-empty))
    blake3: $resolved_b3
    nar_hash: $resolved_nh
    error: ""
  }
}

def is-elf-file [file_path: string]: nothing -> bool {
  try {
    (open --raw $file_path | into binary | bytes at 0..<4) == 0x[7f 45 4c 46]
  } catch {
    false
  }
}

def walk-tree-entries [root: string]: nothing -> record {
  let t = (try { $root | path type } catch { "" })
  if $t == "file" {
    return { files: [$root], symlinks: [] }
  }
  if $t == "symlink" {
    let meta = (try { ls -a --long $root | get -o 0 } catch { null })
    let tgt = if $meta != null { ($meta | get -o target | default "") } else { "" }
    return { files: [], symlinks: [{ path: $root, target: $tgt }] }
  }
  if $t != "dir" {
    return { files: [], symlinks: [] }
  }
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
        $queue = ($queue | append $cname)
      } else if $ctype == "file" {
        $files = ($files | append $cname)
      } else if $ctype == "symlink" {
        $symlinks = ($symlinks | append {
          path: $cname
          target: ($child | get -o target | default "")
        })
      }
    }
  }
  {
    files: ($files | sort)
    symlinks: ($symlinks | sort-by path)
  }
}

# Pure-Nushell recursive copy that creates every directory via `mkdir` (user-writable)
# so staging trees copied from read-only /nix/store or /mantle/store never need POSIX `^chmod`.
def copy-tree-writable [src_dir: string, dst_dir: string] {
  mkdir $dst_dir
  mut queue = [{ src: $src_dir, dst: $dst_dir }]
  while ($queue | is-not-empty) {
    let cur = ($queue | first)
    $queue = ($queue | skip 1)
    for entry in (ls -a --long $cur.src) {
      let base = ($entry.name | path basename)
      let target = ($cur.dst | path join $base)
      if $entry.type == "dir" {
        mkdir $target
        $queue = ($queue | append { src: $entry.name, dst: $target })
      } else {
        cp -P $entry.name $target
      }
    }
  }
}

def read-cstr [buf: binary, start: int, max_len: int]: nothing -> string {
  let buf_len = ($buf | bytes length)
  if ($start < 0) or ($start >= $buf_len) {
    return ""
  }
  let end = ([$buf_len, ($start + $max_len)] | math min)
  let slice = ($buf | bytes at $start..<$end)
  let nul = ($slice | bytes index-of 0x[00])
  let trimmed = if $nul >= 0 { $slice | bytes at 0..<$nul } else { $slice }
  try { $trimmed | decode utf-8 } catch { "" }
}

# Pure-Nushell little-endian ELF64 PT_INTERP & PT_DYNAMIC inspector (ZERO GNU `readelf`!).
def inspect-elf64-nix-refs [elf_path: string]: nothing -> record {
  let raw = (open --raw $elf_path | into binary)
  let total = ($raw | bytes length)
  if $total < 64 {
    fail $"fail-closed: truncated ELF file ($elf_path) \(($total) bytes\)"
  }
  if (($raw | bytes at 0..<4) != 0x[7f 45 4c 46]) {
    fail $"fail-closed: file is not ELF: ($elf_path)"
  }
  let elf_class = ($raw | bytes at 4..<5)
  let elf_endian = ($raw | bytes at 5..<6)
  if ($elf_class != 0x[02]) or ($elf_endian != 0x[01]) {
    fail $"fail-closed: unsupported non-little-endian ELF64 binary: ($elf_path)"
  }

  let e_phoff = ($raw | bytes at 32..<40 | into int --endian little)
  let e_phentsize = ($raw | bytes at 54..<56 | into int --endian little)
  let e_phnum = ($raw | bytes at 56..<58 | into int --endian little)

  mut loads = []
  mut interp = ""
  mut dyn_off = -1
  mut dyn_sz = 0

  for i in 0..<$e_phnum {
    let ph = ($e_phoff + ($i * $e_phentsize))
    if ($ph + 56) > $total {
      break
    }
    let p_type = ($raw | bytes at $ph..<($ph + 4) | into int --endian little)
    let p_offset = ($raw | bytes at ($ph + 8)..<($ph + 16) | into int --endian little)
    let p_vaddr = ($raw | bytes at ($ph + 16)..<($ph + 24) | into int --endian little)
    let p_filesz = ($raw | bytes at ($ph + 32)..<($ph + 40) | into int --endian little)
    if $p_type == 1 {
      $loads = ($loads | append { vaddr: $p_vaddr, offset: $p_offset, filesz: $p_filesz })
    } else if $p_type == 3 {
      $interp = (read-cstr $raw $p_offset $p_filesz)
    } else if $p_type == 2 {
      $dyn_off = $p_offset
      $dyn_sz = $p_filesz
    }
  }

  mut runpaths = []
  mut rpaths = []
  mut neededs = []
  if ($dyn_off >= 0) and ($dyn_sz >= 16) {
    mut strtab_vaddr = -1
    mut strsz = 0
    mut rp_offs = []
    mut rpath_offs = []
    mut need_offs = []
    let n_entries = ($dyn_sz // 16)
    for j in 0..<$n_entries {
      let ent = ($dyn_off + ($j * 16))
      if ($ent + 16) > $total {
        break
      }
      let d_tag = ($raw | bytes at $ent..<($ent + 8) | into int --endian little --signed)
      let d_val = ($raw | bytes at ($ent + 8)..<($ent + 16) | into int --endian little)
      if $d_tag == 0 {
        break
      }
      if $d_tag == 5 { $strtab_vaddr = $d_val }
      if $d_tag == 10 { $strsz = $d_val }
      if $d_tag == 29 { $rp_offs = ($rp_offs | append $d_val) }
      if $d_tag == 15 { $rpath_offs = ($rpath_offs | append $d_val) }
      if $d_tag == 1 { $need_offs = ($need_offs | append $d_val) }
    }
    if $strtab_vaddr >= 0 {
      mut strtab_off = -1
      for seg in $loads {
        if ($strtab_vaddr >= $seg.vaddr) and ($strtab_vaddr < ($seg.vaddr + $seg.filesz)) {
          $strtab_off = ($seg.offset + ($strtab_vaddr - $seg.vaddr))
          break
        }
      }
      if $strtab_off < 0 {
        fail $"fail-closed: could not map ELF64 DT_STRTAB vaddr ($strtab_vaddr) into PT_LOAD segments for ($elf_path)"
      }
      let cap = if $strsz > 0 { $strsz } else { 4096 }
      for o in $rp_offs { $runpaths = ($runpaths | append (read-cstr $raw ($strtab_off + $o) $cap)) }
      for o in $rpath_offs { $rpaths = ($rpaths | append (read-cstr $raw ($strtab_off + $o) $cap)) }
      for o in $need_offs { $neededs = ($neededs | append (read-cstr $raw ($strtab_off + $o) $cap)) }
    }
  }

  let runpath = ($runpaths | where {|s| $s | is-not-empty } | str join ":")
  let rpath = ($rpaths | where {|s| $s | is-not-empty } | str join ":")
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
  for n in $neededs {
    if ($n | str contains "/nix/store/") {
      $nix_refs = ($nix_refs | append $"DT_NEEDED:($n)")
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

# Pure-Nushell raw byte scan for `/nix/store/` references in non-ELF staged files (scripts, wrappers, configs).
def scan-file-bytes-for-nix-store [file_path: string]: nothing -> int {
  let needle = ("/nix/store/" | into binary)
  let raw = (open --raw $file_path | into binary)
  $raw | bytes index-of $needle
}

def relocate-and-verify-staged-dir [
  stage_dir: string
  mantle_bin: string
  dest_store: string
]: nothing -> record {
  let tree = (walk-tree-entries $stage_dir)
  let files = $tree.files
  let elf_files = ($files | where {|f| is-elf-file $f })
  let non_elf_files = ($files | where {|f| not (is-elf-file $f) })

  let dest_prefix = $"($dest_store | str trim --right --char '/')/"
  mut method = "none"
  mut patched_count = 0

  if ($elf_files | is-not-empty) {
    if (mantle-supports-subcmd $mantle_bin ["elf", "make-relocatable"]) {
      $method = "mantle-elf-make-relocatable"
      let reloc_res = (
        ^$mantle_bin elf make-relocatable --mode prefix --dest-store $dest_store --dir $stage_dir --json
        | complete
      )
      if $reloc_res.exit_code != 0 {
        fail $"mantle elf make-relocatable failed on ($stage_dir): ($reloc_res.stderr | str trim)"
      }
      let receipt = try {
        $reloc_res.stdout | from json
      } catch {
        fail $"mantle elf make-relocatable emitted non-JSON receipt: ($reloc_res.stdout | str trim)"
      }
      let entries = ($receipt.entries? | default [])
      for ent in $entries {
        let ep = ($ent.path? | default "<unknown>")
        for field_name in ["new_interp", "new_runpath", "new_rpath"] {
          let fv = ($ent | get -o $field_name | default "")
          if ($fv != null) and (($fv | into string) | str contains "/nix/store/") {
            fail $"fail-closed: mantle elf make-relocatable receipt still reports /nix/store/ in ($ep).($field_name): ($fv)"
          }
        }
      }
      $patched_count = ($receipt.relocated_files? | default ($elf_files | length))
    } else {
      $method = "patchelf"
      let patchelf_bin = (find-tool-optional "patchelf" "" [
        "/mantle/store/*-patchelf-*/bin/patchelf"
        "/nix/store/*-patchelf-*/bin/patchelf"
      ])
      if ($patchelf_bin | is-empty) {
        fail "neither 'mantle elf make-relocatable' nor 'patchelf' was found to relocate ELF binaries"
      }
      for f in $elf_files {
        let info = (inspect-elf64-nix-refs $f)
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
  }

  # Unconditional fail-closed verification in pure Nushell (ZERO GNU `readelf` dependency!):
  # 1. Inspect every ELF64 binary's live PT_INTERP / DT_RUNPATH / DT_RPATH / DT_NEEDED.
  mut remaining = []
  for f in $elf_files {
    let post = (inspect-elf64-nix-refs $f)
    for ref in $post.nix_refs {
      $remaining = ($remaining | append $"ELF:($f) -> ($ref)")
    }
  }
  # 2. Scan raw bytes of every non-ELF staged file (scripts, wrappers, data) for `/nix/store/`.
  for f in $non_elf_files {
    let idx = (scan-file-bytes-for-nix-store $f)
    if $idx >= 0 {
      $remaining = ($remaining | append $"FILE_BYTES:($f)@offset=($idx)")
    }
  }
  # 3. Verify no staged symlink targets `/nix/store/`.
  for s in $tree.symlinks {
    if ($s.target | str contains "/nix/store/") {
      $remaining = ($remaining | append $"SYMLINK:($s.path) -> ($s.target)")
    }
  }

  if ($remaining | is-not-empty) {
    fail $"fail-closed: staged artifact still references /nix/store/ after relocation: ($remaining | str join '; ')"
  }

  {
    method: $method
    elf_count: ($elf_files | length)
    non_elf_scanned: ($non_elf_files | length)
    symlinks_scanned: ($tree.symlinks | length)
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
  let reloc_manifest_out = ($state_dir | path join "mantle-store-manifest.json")
  let reloc_lazy_roots_out = ($state_dir | path join "lazy-store-roots.json")

  let planned_relocate_cmd = if $is_nix_store_src and ($relocator_script | path exists) {
    [
      "nu"
      $relocator_script
      "--dest-store" "/mantle/store"
      "--state-dir" $state_dir
      "--mantle-bin" $mantle_bin
      "--manifest-out" $reloc_manifest_out
      "--lazy-roots-out" $reloc_lazy_roots_out
      "--adopt"
      "--json"
      $expanded_src
    ]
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
    "--verify-elf-arch" $arch
    "--export"
    "--json"
    "<staged-dir>"
  ]

  if $dry_run {
    let src_tree = (walk-tree-entries $expanded_src)
    let elf_count = ($src_tree.files | where {|f| is-elf-file $f } | length)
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
      cp -P $expanded_src ($stage_bin | path join ($expanded_src | path basename))
    } else {
      let has_bin_subdir = (($expanded_src | path join "bin") | path exists)
      if $has_bin_subdir {
        copy-tree-writable $expanded_src $stage_pkg
      } else {
        let stage_bin = ($stage_pkg | path join "bin")
        copy-tree-writable $expanded_src $stage_bin
      }
    }

    mkdir $state_dir

    # If the source is a /nix/store/ path, also relocate its shared-library closure first,
    # keeping manifest/lazy-roots strictly inside $state_dir (never touching /var/lib/kiln-mantle).
    mut closure_reloc: any = null
    if $is_nix_store_src and ($relocator_script | path exists) {
      let c_res = (
        ^nu $relocator_script
          --dest-store /mantle/store
          --state-dir $state_dir
          --mantle-bin $mantle_bin
          --manifest-out $reloc_manifest_out
          --lazy-roots-out $reloc_lazy_roots_out
          --adopt
          --json
          $expanded_src
        | complete
      )
      if $c_res.exit_code != 0 {
        fail $"relocate-to-mantle-store.nu failed: ($c_res.stderr | str trim)"
      }
      $closure_reloc = (try { $c_res.stdout | from json } catch { null })
    }

    let reloc_info = (relocate-and-verify-staged-dir $stage_pkg $mantle_bin "/mantle/store")

    let add_res = (
      ^$mantle_bin store add-path
        --name $store_name
        --store /mantle/store
        --store-prefix /mantle/store
        --state-dir $state_dir
        --verify-elf-arch $arch
        --export
        --json
        $stage_pkg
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
      try { rm -rf $stage_root }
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
  explicit_delta_base: string
  old_store_paths: list<string>
]: nothing -> record {
  if ($cas_url | is-empty) {
    return {
      requested: false
      executed: false
      cas_url: null
      protocol: null
      command: null
      delta_base: null
      delta_base_candidate: null
      delta_base_source: "none"
      delta_base_supported: false
      delta_base_fallback_reason: null
      response: null
    }
  }

  validate-optional-cas-url $cas_url
  validate-optional-delta-base $explicit_delta_base

  let is_http = (($cas_url | str starts-with "http://") or ($cas_url | str starts-with "https://"))
  let is_push = (($cas_url | str starts-with "s3://") or ($cas_url | str starts-with "/"))

  mut effective_delta_base: any = null
  mut delta_base_candidate: any = null
  mut delta_base_source = "none"
  mut delta_base_supported = false
  mut delta_base_fallback_reason: any = null

  let route = if $is_http {
    if not (mantle-supports-subcmd $mantle_bin ["ca-store", "publish"]) {
      fail $"--cas-url '($cas_url)' requires 'mantle ca-store publish', which is unsupported by ($mantle_bin)"
    }

    mut candidate = ""
    if ($explicit_delta_base | is-not-empty) {
      if (not $dry_run) and (not ($explicit_delta_base | path exists)) {
        fail $"explicit --delta-base path does not exist on disk: ($explicit_delta_base)"
      }
      $candidate = $explicit_delta_base
      $delta_base_source = "explicit"
    } else {
      for old_p in $old_store_paths {
        let trimmed_old = ($old_p | str trim)
        if ($trimmed_old | is-empty) or ($trimmed_old == $store_path) {
          continue
        }
        if ($trimmed_old | str starts-with "/nix/store/") or ($trimmed_old == "/nix/store") {
          continue
        }
        if (try { $trimmed_old | path exists } catch { false }) {
          $candidate = $trimmed_old
          $delta_base_source = "auto-detected"
          break
        }
      }
    }

    if ($candidate | is-not-empty) {
      $delta_base_candidate = $candidate
    }
    $delta_base_supported = (mantle-ca-store-publish-supports-delta-base $mantle_bin)

    mut publish_args = ["ca-store", "publish", "--cas-url", $cas_url, "--state-dir", $state_dir]
    if ($candidate | is-not-empty) and $delta_base_supported {
      $publish_args = ($publish_args | append ["--delta-base", $candidate])
      $effective_delta_base = $candidate
    } else if ($candidate | is-not-empty) and (not $delta_base_supported) {
      $delta_base_fallback_reason = $"mantle ca-store publish on ($mantle_bin) does not support --delta-base; falling back to full publish"
    }
    $publish_args = ($publish_args | append ["--json", $store_path])

    {
      protocol: "aspen-cas.delta.v1"
      command: (mantle-invoke-cmd $mantle_bin $publish_args)
    }
  } else if $is_push {
    if not (mantle-supports-subcmd $mantle_bin ["store", "push"]) {
      fail $"--cas-url '($cas_url)' requires 'mantle store push', which is unsupported by ($mantle_bin)"
    }
    {
      protocol: "mantle-store-push"
      command: (mantle-invoke-cmd $mantle_bin ["store", "push", "--to", $cas_url, "--store-prefix", "/mantle/store", "--state-dir", $state_dir, "--trust-unsigned", "--json", $store_path])
    }
  } else {
    fail $"unsupported --cas-url scheme: ($cas_url)"
  }

  let cmd = $route.command
  if $dry_run {
    return {
      requested: true
      executed: false
      cas_url: $cas_url
      protocol: $route.protocol
      command: $cmd
      delta_base: $effective_delta_base
      delta_base_candidate: $delta_base_candidate
      delta_base_source: $delta_base_source
      delta_base_supported: $delta_base_supported
      delta_base_fallback_reason: $delta_base_fallback_reason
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
    protocol: $route.protocol
    command: $cmd
    delta_base: $effective_delta_base
    delta_base_candidate: $delta_base_candidate
    delta_base_source: $delta_base_source
    delta_base_supported: $delta_base_supported
    delta_base_fallback_reason: $delta_base_fallback_reason
    response: $parsed
  }
}

# Plan lockfile updates in pure Nushell while preserving exact comments, key ordering, and indentation.
# Matches ONLY exact target catalog keys inside `packages = { ... }` (ZERO prefix regex fallback).
# Supports `+` in unquoted keys, flexible indentation, optional trailing commas, and inserting `nar_hash`.
def plan-catalog-lock-update [
  lock_file: string
  package: string
  target_keys: list<string>
  explicit_keys: bool
  new_store_path: string
  new_blake3: string
  new_source_rev: string
  new_nar_hash: string
]: nothing -> record {
  let raw = (open --raw $lock_file)
  let raw_lines = ($raw | lines)

  # Pass 1: discover exact target keys present inside `packages = { ... }`.
  mut in_packages = false
  mut packages_indent = ""
  mut cur_key = ""
  mut cur_indent = ""
  mut exact_keys_present = []
  mut keys_with_blake3 = []
  mut keys_with_nar_hash = []
  mut seen_key_counts: record = {}

  for line in $raw_lines {
    if not $in_packages {
      let pkg_start = ($line | parse -r '^(?P<pindent>\s*)packages\s*=\s*\{\s*$')
      if ($pkg_start | is-not-empty) {
        $in_packages = true
        $packages_indent = $pkg_start.0.pindent
      }
      continue
    }

    if ($cur_key | is-empty) {
      let pkg_end_re = ('^' + (escape-regex $packages_indent) + '\},?\s*$')
      if ($line =~ $pkg_end_re) {
        $in_packages = false
        continue
      }
      let start_m = ($line | parse -r '^(?P<indent>\s+)(?:"(?P<qkey>[^"]+)"|(?P<ukey>[A-Za-z0-9_.+-]+))\s*=\s*\{\s*$')
      if ($start_m | is-not-empty) {
        let ind = $start_m.0.indent
        if ($ind | str length) > ($packages_indent | str length) {
          let q = ($start_m.0.qkey? | default "")
          let u = ($start_m.0.ukey? | default "")
          let k = if ($q | is-not-empty) { $q } else { $u }
          $cur_key = $k
          $cur_indent = $ind
          if ($k in $target_keys) {
            $exact_keys_present = ($exact_keys_present | append $k)
            let prev_c = ($seen_key_counts | get -o $k | default 0)
            $seen_key_counts = ($seen_key_counts | upsert $k ($prev_c + 1))
          }
        }
      }
      continue
    }

    let close_re = ('^' + (escape-regex $cur_indent) + '\},?\s*$')
    if ($line =~ $close_re) {
      $cur_key = ""
      $cur_indent = ""
      continue
    }

    if ($cur_key in $target_keys) {
      if ($line =~ '^\s*blake3\s*=\s*"[^"]+",?\s*$') {
        $keys_with_blake3 = ($keys_with_blake3 | append $cur_key)
      }
      if ($line =~ '^\s*nar_hash\s*=\s*"[^"]+",?\s*$') {
        $keys_with_nar_hash = ($keys_with_nar_hash | append $cur_key)
      }
    }
  }

  let matched_keys = ($exact_keys_present | uniq)

  if ($matched_keys | is-empty) {
    fail $"fail-closed: no exact catalog key matched '($package)' \(checked exact keys: ($target_keys | str join ', ')\) in ($lock_file)"
  }

  for k in $matched_keys {
    if not ($k in $target_keys) {
      fail $"fail-closed: unintended catalog key '($k)' matched outside allowed target set \(($target_keys | str join ', ')\)"
    }
    if (($seen_key_counts | get -o $k | default 0) > 1) {
      fail $"fail-closed: duplicate catalog lock key '($k)' in ($lock_file)"
    }
  }

  if $explicit_keys {
    let missing_explicit = ($target_keys | where {|k| not ($k in $matched_keys) })
    if ($missing_explicit | is-not-empty) {
      fail $"fail-closed: explicit --keys missing from ($lock_file): ($missing_explicit | str join ', ')"
    }
  }

  # Pass 2: stream-build updated lines in O(N) with optional nar_hash insertion.
  mut out_lines = []
  mut in_pkgs_2 = false
  mut pkgs_indent_2 = ""
  mut active_key = ""
  mut active_indent = ""
  mut block_field_indent = ""
  mut block_has_nar_hash = false
  mut block_last_field_out_idx = -1
  mut changes = []
  mut old_store_paths = []
  mut old_blake3s = []
  mut old_nar_hashes = []

  for item in ($raw_lines | enumerate) {
    let line = $item.item
    let line_no = ($item.index + 1)

    if not $in_pkgs_2 {
      let pkg_start = ($line | parse -r '^(?P<pindent>\s*)packages\s*=\s*\{\s*$')
      if ($pkg_start | is-not-empty) {
        $in_pkgs_2 = true
        $pkgs_indent_2 = $pkg_start.0.pindent
      }
      $out_lines = ($out_lines | append $line)
      continue
    }

    if ($active_key | is-empty) {
      let pkg_end_re = ('^' + (escape-regex $pkgs_indent_2) + '\},?\s*$')
      if ($line =~ $pkg_end_re) {
        $in_pkgs_2 = false
        $out_lines = ($out_lines | append $line)
        continue
      }
      let start_m = ($line | parse -r '^(?P<indent>\s+)(?:"(?P<qkey>[^"]+)"|(?P<ukey>[A-Za-z0-9_.+-]+))\s*=\s*\{\s*$')
      if ($start_m | is-not-empty) {
        let ind = $start_m.0.indent
        if ($ind | str length) > ($pkgs_indent_2 | str length) {
          let q = ($start_m.0.qkey? | default "")
          let u = ($start_m.0.ukey? | default "")
          let k = if ($q | is-not-empty) { $q } else { $u }
          if ($k in $matched_keys) {
            $active_key = $k
            $active_indent = $ind
            $block_field_indent = $"($ind)  "
            $block_has_nar_hash = false
            $block_last_field_out_idx = -1
          }
        }
      }
      $out_lines = ($out_lines | append $line)
      continue
    }

    let close_re = ('^' + (escape-regex $active_indent) + '\},?\s*$')
    if ($line =~ $close_re) {
      if ($new_nar_hash | is-not-empty) and (not $block_has_nar_hash) {
        if $block_last_field_out_idx >= 0 {
          let prev_line = ($out_lines | get $block_last_field_out_idx)
          if not (($prev_line | str trim --right) | str ends-with ",") {
            let trimmed_prev = ($prev_line | str trim --right)
            $out_lines = ($out_lines | update $block_last_field_out_idx $"($trimmed_prev),")
          }
        }
        let inserted_line = $"($block_field_indent)nar_hash = \"($new_nar_hash)\","
        $out_lines = ($out_lines | append $inserted_line)
        $changes = ($changes | append {
          key: $active_key
          field: "nar_hash"
          line: ($out_lines | length)
          old: null
          new: $new_nar_hash
          changed: true
        })
      }
      $out_lines = ($out_lines | append $line)
      $active_key = ""
      $active_indent = ""
      $block_field_indent = ""
      $block_has_nar_hash = false
      $block_last_field_out_idx = -1
      continue
    }

    mut next_line = $line
    let trimmed_line = ($line | str trim)
    let is_field_line = (($trimmed_line | is-not-empty) and (not ($trimmed_line | str starts-with "#")))

    let sp_m = ($line | parse -r '^(?P<ind>\s*)(?P<pre>store_path\s*=\s*")(?P<val>[^"]+)(?P<post>",?\s*)$')
    if ($sp_m | is-not-empty) {
      let old_val = $sp_m.0.val
      $block_field_indent = $sp_m.0.ind
      $old_store_paths = ($old_store_paths | append $old_val)
      $changes = ($changes | append {
        key: $active_key
        field: "store_path"
        line: $line_no
        old: $old_val
        new: $new_store_path
        changed: ($old_val != $new_store_path)
      })
      if $old_val != $new_store_path {
        $next_line = $"($sp_m.0.ind)($sp_m.0.pre)($new_store_path)($sp_m.0.post)"
      }
      $out_lines = ($out_lines | append $next_line)
      $block_last_field_out_idx = (($out_lines | length) - 1)
      continue
    }

    let b3_m = ($line | parse -r '^(?P<pre>\s*blake3\s*=\s*")(?P<val>[^"]+)(?P<post>",?\s*)$')
    if ($b3_m | is-not-empty) {
      let old_val = $b3_m.0.val
      $old_blake3s = ($old_blake3s | append $old_val)
      if ($new_blake3 | is-not-empty) {
        $changes = ($changes | append {
          key: $active_key
          field: "blake3"
          line: $line_no
          old: $old_val
          new: $new_blake3
          changed: ($old_val != $new_blake3)
        })
        if $old_val != $new_blake3 {
          $next_line = $"($b3_m.0.pre)($new_blake3)($b3_m.0.post)"
        }
      }
      $out_lines = ($out_lines | append $next_line)
      $block_last_field_out_idx = (($out_lines | length) - 1)
      continue
    }

    let rev_m = ($line | parse -r '^(?P<pre>\s*source_rev\s*=\s*")(?P<val>[^"]+)(?P<post>",?\s*)$')
    if ($rev_m | is-not-empty) {
      if ($new_source_rev | is-not-empty) {
        let old_val = $rev_m.0.val
        $changes = ($changes | append {
          key: $active_key
          field: "source_rev"
          line: $line_no
          old: $old_val
          new: $new_source_rev
          changed: ($old_val != $new_source_rev)
        })
        if $old_val != $new_source_rev {
          $next_line = $"($rev_m.0.pre)($new_source_rev)($rev_m.0.post)"
        }
      }
      $out_lines = ($out_lines | append $next_line)
      $block_last_field_out_idx = (($out_lines | length) - 1)
      continue
    }

    let nh_m = ($line | parse -r '^(?P<pre>\s*nar_hash\s*=\s*")(?P<val>[^"]+)(?P<post>",?\s*)$')
    if ($nh_m | is-not-empty) {
      let old_val = $nh_m.0.val
      $block_has_nar_hash = true
      $old_nar_hashes = ($old_nar_hashes | append $old_val)
      if ($new_nar_hash | is-not-empty) {
        $changes = ($changes | append {
          key: $active_key
          field: "nar_hash"
          line: $line_no
          old: $old_val
          new: $new_nar_hash
          changed: ($old_val != $new_nar_hash)
        })
        if $old_val != $new_nar_hash {
          $next_line = $"($nh_m.0.pre)($new_nar_hash)($nh_m.0.post)"
        }
      }
      $out_lines = ($out_lines | append $next_line)
      $block_last_field_out_idx = (($out_lines | length) - 1)
      continue
    }

    $out_lines = ($out_lines | append $next_line)
    if $is_field_line {
      $block_last_field_out_idx = (($out_lines | length) - 1)
    }
  }

  let sp_changes = ($changes | where {|c| $c.field == "store_path" })
  if ($sp_changes | is-empty) {
    fail $"fail-closed: matched key\(s\) ($matched_keys | str join ', ') in ($lock_file) but found 0 store_path fields"
  }
  if ($sp_changes | length) != ($matched_keys | length) {
    fail $"fail-closed: expected ($matched_keys | length) store_path updates for ($matched_keys | str join ', ') in ($lock_file), found ($sp_changes | length)"
  }

  let next_content = (($out_lines | str join "\n") + "\n")
  {
    file: $lock_file
    matched_keys: $matched_keys
    matched_count: ($sp_changes | length)
    changed_count: ($changes | where {|c| $c.changed } | length)
    keys_with_blake3: ($keys_with_blake3 | uniq)
    keys_with_nar_hash: ($keys_with_nar_hash | uniq)
    old_store_paths: ($old_store_paths | uniq)
    old_blake3s: ($old_blake3s | uniq)
    old_nar_hashes: ($old_nar_hashes | uniq)
    changes: $changes
    content: $next_content
    content_changed: ($raw != $next_content)
  }
}

# Plan packages.json updates preserving exact schema, caches, sorted packages map, and 2-space indent.
# Matches ONLY exact target keys (ZERO store-path prefix regex or value-scan fallback).
def plan-packages-json-update [
  packages_file: string
  package: string
  target_keys: list<string>
  new_store_path: string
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
  let matched_keys = ($target_keys | where {|k| $k in $existing_cols } | uniq)

  if ($matched_keys | is-empty) {
    fail $"fail-closed: no exact package key matched '($package)' \(checked exact keys: ($target_keys | str join ', ')\) in ($packages_file)"
  }
  for k in $matched_keys {
    if not ($k in $target_keys) {
      fail $"fail-closed: unintended packages.json key '($k)' matched outside allowed target set \(($target_keys | str join ', ')\)"
    }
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
# Strictly scopes updates to `let <host_snake>_catalog_lock_tests = ... in` when present so other hosts' pins are never touched.
# Anchors direct `$old_sp` replacement on trailing `"` or `/` so sibling paths sharing `$old_sp` as a prefix are never corrupted.
def plan-tests-ncl-update [
  tests_file: string
  host: string
  target_keys: list<string>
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
      let end_re = ('^' + (escape-regex $block_indent) + 'in\s*$')
      if ($item.item =~ $end_re) {
        $scope_end = $item.index
        break
      }
    }
  }

  let keys_to_match = ($matched_lock_keys | append $target_keys | uniq)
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

    # Inside the host's scoped test block, also update direct binary path assertions referencing old_store_paths,
    # anchored strictly on trailing `"` or `/` so paths sharing `$old_sp` as a prefix can never be corrupted.
    if $scoped_block {
      mut updated_line = $line
      mut matched_old = ""
      for old_sp in $old_store_paths {
        if ($old_sp | is-not-empty) and ($updated_line | str contains $old_sp) {
          let old_esc = (escape-regex $old_sp)
          let anchored_re = ($old_esc + '(?P<tail>["/])')
          if ($updated_line =~ $anchored_re) {
            $updated_line = ($updated_line | str replace -a -r $anchored_re ($new_store_path + '${tail}'))
            $matched_old = $old_sp
          }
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

def restore-file-atomic [target: string, orig_bytes: binary] {
  let nonce = (random chars --length 8)
  let rtmp = (($target | path dirname) | path join $".($target | path basename).pin-restore-($nonce)")
  try {
    $orig_bytes | save --raw -f $rtmp
    mv -f $rtmp $target
  } catch {
    if ($rtmp | path exists) {
      try { rm -f $rtmp }
    }
    $orig_bytes | save --raw -f $target
  }
}

def validate-staged-lockfile [
  tmp_lock: string
  orig_lock_path: string
  matched_keys: list<string>
  new_store_path: string
  new_blake3: string
  new_nar_hash: string
  nickel_bin: string
  mantle_bin: string
]: nothing -> string {
  mut parsed_lock: any = null
  mut validator = ""

  if ($nickel_bin | is-not-empty) {
    let tc_res = (^$nickel_bin typecheck $tmp_lock | complete)
    if $tc_res.exit_code != 0 {
      fail $"staged ($orig_lock_path) failed nickel typecheck: ($tc_res.stderr | str trim)"
    }
    let n_res = (^$nickel_bin export --format json $tmp_lock | complete)
    if $n_res.exit_code != 0 {
      fail $"staged ($orig_lock_path) failed nickel export: ($n_res.stderr | str trim)"
    }
    $parsed_lock = ($n_res.stdout | from json)
    $validator = "nickel"
  } else if ($mantle_bin | is-not-empty) and (mantle-supports-subcmd $mantle_bin ["eval"]) {
    let m_res = (^$mantle_bin eval --no-cache $tmp_lock | complete)
    if $m_res.exit_code != 0 {
      fail $"staged ($orig_lock_path) failed mantle eval: ($m_res.stderr | str trim)"
    }
    $parsed_lock = ($m_res.stdout | from json)
    $validator = "mantle-eval"
  } else {
    fail $"fail-closed: neither 'nickel' nor 'mantle eval' is available to validate staged ($orig_lock_path)"
  }

  for k in $matched_keys {
    let entry = ($parsed_lock.packages | get -o $k)
    if $entry == null {
      fail $"staged ($orig_lock_path) missing expected key '($k)' after evaluation"
    }
    let got_sp = ($entry | get -o store_path | default "")
    if $got_sp != $new_store_path {
      fail $"staged ($orig_lock_path) verification mismatch for key '($k)'.store_path: expected ($new_store_path), got ($got_sp)"
    }
    if ($new_blake3 | is-not-empty) and (($entry | get -o blake3) != null) {
      let got_b3 = ($entry | get -o blake3 | default "")
      if $got_b3 != $new_blake3 {
        fail $"staged ($orig_lock_path) verification mismatch for key '($k)'.blake3: expected ($new_blake3), got ($got_b3)"
      }
    }
    if ($new_nar_hash | is-not-empty) {
      let got_nh = ($entry | get -o nar_hash | default "")
      if $got_nh != $new_nar_hash {
        fail $"staged ($orig_lock_path) verification mismatch for key '($k)'.nar_hash: expected ($new_nar_hash), got ($got_nh)"
      }
    }
  }
  $validator
}

def validate-staged-tests-ncl [
  tmp_tests: string
  orig_tests_path: string
  repo_root: string
  nickel_bin: string
  mantle_bin: string
]: nothing -> string {
  if ($nickel_bin | is-not-empty) {
    let ast_res = (^$nickel_bin pprint-ast $tmp_tests | complete)
    if $ast_res.exit_code != 0 {
      fail $"staged ($orig_tests_path) failed nickel syntax/AST validation: ($ast_res.stderr | str trim)"
    }
    let has_full_repo_imports = (($repo_root | path join "onixos" "lib" "credentials.ncl") | path exists)
    if $has_full_repo_imports {
      let tc_res = (^$nickel_bin typecheck $tmp_tests | complete)
      if $tc_res.exit_code != 0 {
        fail $"staged ($orig_tests_path) failed nickel typecheck: ($tc_res.stderr | str trim)"
      }
      return "nickel-typecheck"
    }
    return "nickel-pprint-ast"
  }

  # Fallback when `nickel` binary is unavailable: try `mantle eval` on standalone tests files
  # (if the file has no missing sibling imports), otherwise verify basic non-empty structure.
  if ($mantle_bin | is-not-empty) and (mantle-supports-subcmd $mantle_bin ["eval"]) {
    let raw_t = (open --raw $tmp_tests)
    if not ($raw_t | str contains "import \"") {
      let m_res = (^$mantle_bin eval --no-cache $tmp_tests | complete)
      if $m_res.exit_code != 0 {
        fail $"staged ($orig_tests_path) failed mantle eval: ($m_res.stderr | str trim)"
      }
      return "mantle-eval"
    }
    return "deferred-to-verify-onixos-pure"
  }

  fail $"fail-closed: neither 'nickel' nor 'mantle eval' is available to validate staged ($orig_tests_path)"
}

# Atomically snapshot all 3 live files, stage & validate BOTH lockfile and tests.ncl BEFORE rename,
# rename all files, and run `verify-onixos-pure.nu` inside a single rollback transaction so ANY failure
# restores all 3 live files byte-for-byte with zero dirty checkout.
def apply-and-verify-atomic [
  lock_plan: record
  pkgs_plan: record
  tests_plan: record
  new_store_path: string
  new_blake3: string
  new_nar_hash: string
  repo_root: string
  mantle_bin: string
  verify: bool
]: nothing -> record {
  # Snapshot all 3 live target files byte-for-byte in memory before any mutation.
  let snap_lock = (open --raw $lock_plan.file | into binary)
  let snap_pkgs = (open --raw $pkgs_plan.file | into binary)
  let snap_tests = (open --raw $tests_plan.file | into binary)

  let nonce = (random chars --length 10)
  let tmp_lock = (($lock_plan.file | path dirname) | path join $".($lock_plan.file | path basename).pin-tmp-($nonce)")
  let tmp_pkgs = (($pkgs_plan.file | path dirname) | path join $".($pkgs_plan.file | path basename).pin-tmp-($nonce)")
  let tmp_tests = (($tests_plan.file | path dirname) | path join $".($tests_plan.file | path basename).pin-tmp-($nonce)")

  # Phase A: stage all 3 temp files and run pre-rename validation (zero live files modified).
  let validators = try {
    $lock_plan.content | save -f $tmp_lock
    $pkgs_plan.content | save -f $tmp_pkgs
    $tests_plan.content | save -f $tmp_tests

    let nickel_bin = (find-optional-nickel)
    let lock_validator = (
      validate-staged-lockfile
        $tmp_lock
        $lock_plan.file
        $lock_plan.matched_keys
        $new_store_path
        $new_blake3
        $new_nar_hash
        $nickel_bin
        $mantle_bin
    )

    # Validate staged packages.json parse & parity
    let parsed_pkgs = (open --raw $tmp_pkgs | from json)
    for k in $pkgs_plan.matched_keys {
      let got_sp = ($parsed_pkgs.packages | get -o $k | default "")
      if $got_sp != $new_store_path {
        fail $"staged ($pkgs_plan.file) verification mismatch for key '($k)': expected ($new_store_path), got ($got_sp)"
      }
    }

    # Pre-rename syntax/typecheck validation of staged tests.ncl
    let tests_validator = (
      validate-staged-tests-ncl
        $tmp_tests
        $tests_plan.file
        $repo_root
        $nickel_bin
        $mantle_bin
    )

    {
      lock_validator: $lock_validator
      tests_validator: $tests_validator
    }
  } catch {|err|
    for tf in [$tmp_lock, $tmp_pkgs, $tmp_tests] {
      if ($tf | path exists) {
        try { rm -f $tf }
      }
    }
    fail $err.msg
  }

  # Phase B: transactional atomic renames + post-write verify-onixos-pure.nu.
  # ANY rename failure OR verification failure restores ALL 3 live files byte-for-byte.
  try {
    mv -f $tmp_lock $lock_plan.file
    mv -f $tmp_pkgs $pkgs_plan.file
    if $tests_plan.content_changed {
      mv -f $tmp_tests $tests_plan.file
    } else if ($tmp_tests | path exists) {
      rm -f $tmp_tests
    }

    let write_report = {
      written_files: (
        [$lock_plan.file, $pkgs_plan.file]
        | append (if $tests_plan.content_changed { [$tests_plan.file] } else { [] })
      )
      lock_validator: $validators.lock_validator
      tests_validator: $validators.tests_validator
      nickel_lock_validated: ($validators.lock_validator == "nickel")
      rollback_armed: true
    }

    mut verify_report: record = {
      requested: $verify
      ran: false
      passed: null
      skipped_reason: (if (not $verify) { "disabled-by-flag" } else { null })
      evaluator: null
      elapsed_ms: null
    }
    if $verify {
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

    {
      atomic_write: $write_report
      verify: $verify_report
    }
  } catch {|err|
    for tf in [$tmp_lock, $tmp_pkgs, $tmp_tests] {
      if ($tf | path exists) {
        try { rm -f $tf }
      }
    }
    restore-file-atomic $lock_plan.file $snap_lock
    restore-file-atomic $pkgs_plan.file $snap_pkgs
    restore-file-atomic $tests_plan.file $snap_tests
    fail $"($err.msg) [rolled back all 3 files byte-for-byte]"
  }
}

def execute-pin [
  package: string
  keys_csv: string
  store_path: string
  source_dir: string
  name: string
  arch: string
  source_rev: string
  blake3: string
  nar_hash: string
  cas_url: string
  delta_base: string
  host: string
  repo: string
  state_dir: string
  mantle_bin: string
  allow_stale_digests: bool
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
  validate-optional-delta-base $delta_base

  let key_spec = (resolve-target-keys $package $keys_csv)
  let target_keys = $key_spec.keys
  let explicit_keys = $key_spec.explicit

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

  # 2. Resolve target store_path and fresh digests
  mut effective_store_path = $store_path
  mut effective_blake3 = $blake3
  mut effective_nar_hash = $nar_hash
  mut ingest_report: any = null
  mut store_info_report: any = null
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
    if (not $allow_stale_digests) and (($effective_blake3 | is-empty) or ($effective_nar_hash | is-empty)) {
      $resolved_mantle = (find-optional-mantle $mantle_bin ["store", "info"])
      $store_info_report = (query-store-info-digests $resolved_mantle $resolved_state_dir $effective_store_path)
      if ($effective_blake3 | is-empty) and ($store_info_report.blake3 | is-not-empty) {
        $effective_blake3 = $store_info_report.blake3
      }
      if ($effective_nar_hash | is-empty) and ($store_info_report.nar_hash | is-not-empty) {
        $effective_nar_hash = $store_info_report.nar_hash
      }
      validate-optional-blake3 $effective_blake3
      validate-optional-nar-hash $effective_nar_hash
    }
  }

  # Re-enforce strict /mantle/store/<32char>-<name> invariant on final store path
  validate-mantle-store-path $effective_store_path

  # 3. Plan all 3 file updates in memory BEFORE CAS publish or disk writes
  let lock_plan = (
    plan-catalog-lock-update
      $pin_files.lock_file
      $package
      $target_keys
      $explicit_keys
      $effective_store_path
      $effective_blake3
      $source_rev
      $effective_nar_hash
  )

  # Fail-closed stale-digest guard: never leave stale blake3 or nar_hash in catalog.lock.ncl!
  let enforce_fresh_digests = ((not $allow_stale_digests) and (($source_dir | is-empty) or (not $dry_run)))
  if $enforce_fresh_digests {
    if ($lock_plan.keys_with_blake3 | is-not-empty) and ($effective_blake3 | is-empty) {
      let info_hint = if ($store_info_report != null) and (($store_info_report.error? | default "") | is-not-empty) {
        $" \(mantle store info: ($store_info_report.error)\)"
      } else {
        ""
      }
      fail $"fail-closed: lockfile entry\(s\) ($lock_plan.keys_with_blake3 | str join ', ') carry 'blake3', but no fresh blake3 digest was supplied or resolved($info_hint); pass --blake3 <64-hex>, use --source-dir, or pass --allow-stale-digests for metadata-only dry testing"
    }
    if ($lock_plan.keys_with_nar_hash | is-not-empty) and ($effective_nar_hash | is-empty) {
      let info_hint = if ($store_info_report != null) and (($store_info_report.error? | default "") | is-not-empty) {
        $" \(mantle store info: ($store_info_report.error)\)"
      } else {
        ""
      }
      fail $"fail-closed: lockfile entry\(s\) ($lock_plan.keys_with_nar_hash | str join ', ') carry 'nar_hash', but no fresh nar_hash digest was supplied or resolved($info_hint); pass --nar-hash <sri>, use --source-dir, or pass --allow-stale-digests for metadata-only dry testing"
    }
  }

  let pkgs_plan = (
    plan-packages-json-update
      $pin_files.packages_file
      $package
      $target_keys
      $effective_store_path
  )
  let tests_plan = (
    plan-tests-ncl-update
      $pin_files.tests_file
      $host
      $target_keys
      $lock_plan.matched_keys
      $lock_plan.old_store_paths
      $effective_store_path
      $effective_blake3
      $effective_nar_hash
  )

  # 4. Optional CAS / binary cache publication
  if ($cas_url | is-not-empty) and ($resolved_mantle | is-empty) {
    $resolved_mantle = (find-mantle $mantle_bin)
  }
  let cas_report = (
    publish-to-cas $cas_url $effective_store_path $resolved_mantle $resolved_state_dir $dry_run $delta_base $lock_plan.old_store_paths
  )

  # 5. Apply atomically + verify inside a single rollback transaction (unless --dry-run)
  mut write_report: record = {
    written_files: []
    lock_validator: null
    tests_validator: null
    nickel_lock_validated: false
    rollback_armed: false
  }
  mut verify_report: record = {
    requested: $verify
    ran: false
    passed: null
    skipped_reason: (if $dry_run { "dry-run" } else if (not $verify) { "disabled-by-flag" } else { null })
    evaluator: null
    elapsed_ms: null
  }
  if not $dry_run {
    let validator_mantle = if ($resolved_mantle | is-not-empty) {
      $resolved_mantle
    } else {
      find-optional-mantle $mantle_bin ["eval"]
    }
    let tx_res = (
      apply-and-verify-atomic
        $lock_plan
        $pkgs_plan
        $tests_plan
        $effective_store_path
        $effective_blake3
        $effective_nar_hash
        $repo_root
        $validator_mantle
        $verify
    )
    $write_report = $tx_res.atomic_write
    $verify_report = $tx_res.verify
  }

  let report = {
    schema: $SCHEMA_VERSION
    mode: (if $dry_run { "dry-run" } else { "apply" })
    applied: (not $dry_run)
    nix_invocations: 0
    host: $host
    repo: $repo_root
    package: $package
    target_keys: $target_keys
    allow_stale_digests: $allow_stale_digests
    store_path: $effective_store_path
    blake3: (if ($effective_blake3 | is-not-empty) { $effective_blake3 } else { null })
    nar_hash: (if ($effective_nar_hash | is-not-empty) { $effective_nar_hash } else { null })
    store_info_lookup: $store_info_report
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
    print $"($tag) catalog-publish-pin \(host=($host), package=($package), keys=($target_keys | str join ', ')\)"
    print $"  store_path    : ($effective_store_path)"
    if ($effective_blake3 | is-not-empty) {
      print $"  blake3        : ($effective_blake3)"
    }
    if ($effective_nar_hash | is-not-empty) {
      print $"  nar_hash      : ($effective_nar_hash)"
    }
    print $"  catalog.lock  : ($lock_plan.file) \(matched=($lock_plan.matched_count), changed=($lock_plan.changed_count), keys=($lock_plan.matched_keys | str join ', ')\)"
    for c in $lock_plan.changes {
      print $"    L($c.line) ($c.key).($c.field): ($c.old | default '<inserted>') -> ($c.new)"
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
      let delta_info = if $cas_report.delta_base != null {
        $", delta_base=($cas_report.delta_base) [($cas_report.delta_base_source)]"
      } else if $cas_report.delta_base_fallback_reason != null {
        ", delta_base=fallback-full-publish"
      } else {
        ""
      }
      print $"  cas_publish   : ($cas_report.cas_url) \(protocol=($cas_report.protocol), executed=($cas_report.executed)($delta_info)\)"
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
  --keys: string = ""           # Optional explicit comma-separated catalog keys override (e.g. kernel,kernel-modules)
  --store-path: string = ""     # Target /mantle/store/<32char>-<name> store path
  --source-dir: string = ""     # Optional staged directory to relocate + ingest via mantle store add-path --export --json
  --name: string = ""           # Optional store path name override when using --source-dir
  --arch: string = "x86_64"     # Target architecture when using --source-dir (x86_64 or aarch64)
  --source-rev: string = ""     # Optional source_rev override for catalog.lock.ncl
  --blake3: string = ""         # 64-hex BLAKE3 digest for catalog.lock.ncl (required in --store-path mode unless resolved by mantle store info)
  --nar-hash: string = ""       # SRI nar_hash for catalog.lock.ncl (required in --store-path mode unless resolved by mantle store info)
  --cas-url: string = ""        # Optional Aspen CAS HTTP(S) URL or binary cache s3:// / local path
  --delta-base: string = ""     # Optional prior store path for delta publishing (auto-detected from catalog.lock.ncl if on local disk)
  --host: string = "aspen3"     # Target OnixOS host (default: aspen3)
  --repo: string = "."          # Path to onix-core repository root (default: .)
  --state-dir: string = ""      # Optional Mantle state directory override
  --mantle-bin: string = ""     # Optional explicit mantle binary path
  --allow-stale-digests         # Explicit opt-in to skip fresh blake3/nar_hash enforcement in --store-path mode (metadata-only testing ONLY)
  --dry-run                     # Plan and validate only (zero disk, store, or CAS mutations)
  --verify = true               # Run onixos/tools/verify-onixos-pure.nu after apply (default: true; skipped on --dry-run)
  --no-verify                   # Convenience switch to skip verify-onixos-pure.nu
  --json                        # Emit structured JSON report
] {
  let effective_verify = ($verify and (not $no_verify))
  execute-pin $package $keys $store_path $source_dir $name $arch $source_rev $blake3 $nar_hash $cas_url $delta_base $host $repo $state_dir $mantle_bin $allow_stale_digests $dry_run $effective_verify $json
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
  let tmp_tools_dir = ($tmp_root | path join "onixos" "tools")
  let tmp_lock = ($tmp_host_dir | path join "aspen3-catalog.lock.ncl")
  let tmp_pkgs = ($tmp_host_dir | path join "aspen3-packages.json")
  let tmp_tests = ($tmp_root | path join "onixos" "tests.ncl")

  let result = try {
    mkdir $tmp_host_dir
    mkdir $tmp_tools_dir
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

    # Check 1: --dry-run with fresh digests succeeds, plans updates across all 3 files, and leaves disk byte-for-byte untouched
    let dry_res = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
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

    # Check 2: Fail-closed stale-digest rejection in --store-path mode when blake3/nar_hash omitted
    let stale_both = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --host aspen3
        --repo $tmp_root
        --state-dir ($tmp_root | path join "empty-state")
        --dry-run
      | complete
    )
    if $stale_both.exit_code == 0 {
      fail "self-test expected --store-path without blake3/nar_hash to fail closed, but exit_code was 0"
    }
    let stale_nh = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --host aspen3
        --repo $tmp_root
        --state-dir ($tmp_root | path join "empty-state")
        --dry-run
      | complete
    )
    if $stale_nh.exit_code == 0 {
      fail "self-test expected --store-path missing --nar-hash to fail closed, but exit_code was 0"
    }
    let stale_b3 = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host aspen3
        --repo $tmp_root
        --state-dir ($tmp_root | path join "empty-state")
        --dry-run
      | complete
    )
    if $stale_b3.exit_code == 0 {
      fail "self-test expected --store-path missing --blake3 to fail closed, but exit_code was 0"
    }
    # Explicit --allow-stale-digests opt-in succeeds for metadata-only dry testing
    let opt_in = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --host aspen3
        --repo $tmp_root
        --allow-stale-digests
        --dry-run
        --json
      | complete
    )
    if $opt_in.exit_code != 0 {
      fail $"self-test expected --allow-stale-digests opt-in to succeed: ($opt_in.stderr | str trim)"
    }
    $checks = ($checks | append { name: "reject_stale_digests_and_allow_opt_in", passed: true })

    # Check 3: Auto-query mantle store info --json populates nar_hash when path exists in state-dir
    let real_mantle = (find-optional-mantle "" ["store", "add-path"])
    if ($real_mantle | is-not-empty) and (mantle-supports-subcmd $real_mantle ["store", "info"]) {
      let info_state = ($tmp_root | path join "info-state")
      let info_store = ($tmp_root | path join "info-store")
      let info_src_file = ($tmp_root | path join "info-src-probe.nu")
      mkdir $info_state $info_store
      "#!/usr/bin/env nu\nprint 'ok'\n" | save -f $info_src_file
      let add_out = (
        ^$real_mantle store add-path
          --name "mantle-selftest-probe"
          --store $info_store
          --store-prefix /mantle/store
          --state-dir $info_state
          --json
          $info_src_file
        | complete
      )
      if $add_out.exit_code == 0 {
        let added = ($add_out.stdout | from json)
        let info_dry = (
          ^nu $self_script pin
            --package mantle
            --store-path $added.store_path
            --blake3 $added.blake3
            --host aspen3
            --repo $tmp_root
            --state-dir $info_state
            --mantle-bin $real_mantle
            --dry-run
            --json
          | complete
        )
        if $info_dry.exit_code != 0 {
          fail $"self-test mantle store info auto-populate failed: ($info_dry.stderr | str trim)"
        }
        let info_doc = ($info_dry.stdout | from json)
        if $info_doc.nar_hash != $added.nar_hash {
          fail $"self-test store info nar_hash mismatch: expected ($added.nar_hash), got ($info_doc.nar_hash)"
        }
        $checks = ($checks | append { name: "store_info_auto_populate_nar_hash", passed: true })
      }
    }

    # Check 4: Fail-closed rejection of /nix/store/ path
    let nix_rej = (
      ^nu $self_script pin
        --package mantle
        --store-path "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-mantle-selftest-x86_64"
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $nix_rej.exit_code == 0 {
      fail "self-test expected /nix/store/ path to be rejected, but exit_code was 0"
    }
    $checks = ($checks | append { name: "reject_nix_store_path", passed: true, exit_code: $nix_rej.exit_code })

    # Check 5: Fail-closed rejection of path traversal '..'
    let trav_rej = (
      ^nu $self_script pin
        --package mantle
        --store-path "/mantle/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-../evil"
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $trav_rej.exit_code == 0 {
      fail "self-test expected path traversal '..' to be rejected, but exit_code was 0"
    }
    $checks = ($checks | append { name: "reject_path_traversal", passed: true, exit_code: $trav_rej.exit_code })

    # Check 6: Fail-closed rejection of whitespace in store path
    let ws_rej = (
      ^nu $self_script pin
        --package mantle
        --store-path "/mantle/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-mantle bad"
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $ws_rej.exit_code == 0 {
      fail "self-test expected whitespace store path to be rejected, but exit_code was 0"
    }
    $checks = ($checks | append { name: "reject_whitespace_store_path", passed: true, exit_code: $ws_rej.exit_code })

    # Check 7: Fail-closed rejection of unmatched package
    let miss_rej = (
      ^nu $self_script pin
        --package nonexistent-selftest-pkg
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $miss_rej.exit_code == 0 {
      fail "self-test expected unmatched package to fail closed, but exit_code was 0"
    }
    $checks = ($checks | append { name: "reject_zero_match_package", passed: true, exit_code: $miss_rej.exit_code })

    # Check 8: Negative prefix-clobber tests — `--package cargo` and `--package linux` MUST FAIL CLOSED
    # without mutating `cargo-nextest`, `cargo-sweep`, `kernel`, `kernel-modules`, `linux-firmware`, or `linux-pam`!
    let cargo_rej = (
      ^nu $self_script pin
        --package cargo
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host aspen3
        --repo $tmp_root
        --no-verify
      | complete
    )
    if $cargo_rej.exit_code == 0 {
      fail "self-test expected --package cargo to fail closed (must not clobber cargo-nextest/cargo-sweep)"
    }
    if ((open --raw $tmp_lock) != $orig_lock) or ((open --raw $tmp_pkgs) != $orig_pkgs) or ((open --raw $tmp_tests) != $orig_tests) {
      fail "self-test --package cargo mutated catalog files on disk"
    }
    let linux_rej = (
      ^nu $self_script pin
        --package linux
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host aspen3
        --repo $tmp_root
        --no-verify
      | complete
    )
    if $linux_rej.exit_code == 0 {
      fail "self-test expected --package linux to fail closed (must not clobber kernel/linux-firmware/linux-pam)"
    }
    if ((open --raw $tmp_lock) != $orig_lock) or ((open --raw $tmp_pkgs) != $orig_pkgs) or ((open --raw $tmp_tests) != $orig_tests) {
      fail "self-test --package linux mutated catalog files on disk"
    }
    $checks = ($checks | append { name: "reject_prefix_clobber_cargo_and_linux", passed: true })

    # Check 9: `--cas-url` validation (reject quic:// and tcp:// fail-closed) + scheme routing
    let quic_rej = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --cas-url "quic://127.0.0.1:7780"
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $quic_rej.exit_code == 0 {
      fail "self-test expected quic:// --cas-url to fail closed"
    }
    let tcp_rej = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --cas-url "tcp://127.0.0.1:7780"
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $tcp_rej.exit_code == 0 {
      fail "self-test expected tcp:// --cas-url to fail closed"
    }
    if ($real_mantle | is-not-empty) {
      let http_dry = (
        ^nu $self_script pin
          --package mantle
          --store-path $SYNTHETIC_SELFTEST_STORE_PATH
          --blake3 $SYNTHETIC_SELFTEST_BLAKE3
          --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
          --cas-url "http://127.0.0.1:7780"
          --host aspen3
          --repo $tmp_root
          --mantle-bin $real_mantle
          --dry-run
          --json
        | complete
      )
      if $http_dry.exit_code != 0 {
        fail $"self-test http --cas-url dry-run failed: ($http_dry.stderr | str trim)"
      }
      let http_cmd = (($http_dry.stdout | from json).cas_publish.command | str join " ")
      if not ($http_cmd | str contains "ca-store publish --cas-url http://127.0.0.1:7780") {
        fail $"self-test expected http --cas-url to route to 'ca-store publish --cas-url', got: ($http_cmd)"
      }
      let s3_dry = (
        ^nu $self_script pin
          --package mantle
          --store-path $SYNTHETIC_SELFTEST_STORE_PATH
          --blake3 $SYNTHETIC_SELFTEST_BLAKE3
          --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
          --cas-url "s3://onix-cache/aspen3"
          --host aspen3
          --repo $tmp_root
          --mantle-bin $real_mantle
          --dry-run
          --json
        | complete
      )
      if $s3_dry.exit_code != 0 {
        fail $"self-test s3 --cas-url dry-run failed: ($s3_dry.stderr | str trim)"
      }
      let s3_cmd = (($s3_dry.stdout | from json).cas_publish.command | str join " ")
      if not ($s3_cmd | str contains "store push --to s3://onix-cache/aspen3") {
        fail $"self-test expected s3 --cas-url to route to 'store push --to', got: ($s3_cmd)"
      }
      let dir_dry = (
        ^nu $self_script pin
          --package mantle
          --store-path $SYNTHETIC_SELFTEST_STORE_PATH
          --blake3 $SYNTHETIC_SELFTEST_BLAKE3
          --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
          --cas-url "/tmp/onix-local-cache"
          --host aspen3
          --repo $tmp_root
          --mantle-bin $real_mantle
          --dry-run
          --json
        | complete
      )
      if $dir_dry.exit_code != 0 {
        fail $"self-test path --cas-url dry-run failed: ($dir_dry.stderr | str trim)"
      }
      let dir_cmd = (($dir_dry.stdout | from json).cas_publish.command | str join " ")
      if not ($dir_cmd | str contains "store push --to /tmp/onix-local-cache") {
        fail $"self-test expected local path --cas-url to route to 'store push --to', got: ($dir_cmd)"
      }
    }
    $checks = ($checks | append { name: "cas_url_validation_and_scheme_routing", passed: true })

    # Check 10: --source-dir dry-run verifies `--verify-elf-arch` flag AND staged non-ELF `/nix/store/` byte scan fails closed
    if ($real_mantle | is-not-empty) {
      let src_fixture = ($tmp_root | path join "src-fixture")
      mkdir ($src_fixture | path join "bin")
      "#!/usr/bin/env nu\nprint '/nix/store/00000000000000000000000000000000-leaked/bin/foo'\n" | save -f ($src_fixture | path join "bin" "leaked-wrapper")
      let src_dry = (
        ^nu $self_script pin
          --package mantle
          --source-dir $src_fixture
          --arch aarch64
          --host aspen3
          --repo $tmp_root
          --mantle-bin $real_mantle
          --dry-run
          --json
        | complete
      )
      if $src_dry.exit_code != 0 {
        fail $"self-test --source-dir dry-run failed: ($src_dry.stderr | str trim)"
      }
      let add_cmd = (($src_dry.stdout | from json).ingest.planned_add_path_command | str join " ")
      if not ($add_cmd | str contains "--verify-elf-arch aarch64") {
        fail $"self-test expected '--verify-elf-arch aarch64' in planned_add_path_command, got: ($add_cmd)"
      }
      # Direct pure-Nushell staged byte scan MUST fail closed on leaked `/nix/store/` script
      let leak_caught = try {
        let _ = (relocate-and-verify-staged-dir $src_fixture $real_mantle "/mantle/store")
        false
      } catch {
        true
      }
      if not $leak_caught {
        fail "self-test expected pure-Nushell staged byte scanner to reject script referencing /nix/store/"
      }
      # Verify /nix/store/ --source-dir dry-run wires custom --state-dir into relocate-to-mantle-store.nu --manifest-out/--lazy-roots-out
      let relocator_path = ($repo_root | path join "onixos" "tools" "relocate-to-mantle-store.nu")
      if ($relocator_path | path exists) {
        cp $relocator_path ($tmp_tools_dir | path join "relocate-to-mantle-store.nu")
        let nix_sample = (try { glob "/nix/store/*-nickel-*" | first } catch { "" })
        if ($nix_sample | is-not-empty) and ($nix_sample | path exists) {
          let custom_state = ($tmp_root | path join "custom-state")
          let nix_src_dry = (
            ^nu $self_script pin
              --package mantle
              --source-dir $nix_sample
              --state-dir $custom_state
              --host aspen3
              --repo $tmp_root
              --mantle-bin $real_mantle
              --dry-run
              --json
            | complete
          )
          if $nix_src_dry.exit_code != 0 {
            fail $"self-test /nix/store/ --source-dir dry-run failed: ($nix_src_dry.stderr | str trim)"
          }
          let reloc_cmd = (($nix_src_dry.stdout | from json).ingest.planned_relocate_command | str join " ")
          let exp_manifest = ($custom_state | path join "mantle-store-manifest.json")
          let exp_lazy = ($custom_state | path join "lazy-store-roots.json")
          if (not ($reloc_cmd | str contains $"--manifest-out ($exp_manifest)")) or (not ($reloc_cmd | str contains $"--lazy-roots-out ($exp_lazy)")) {
            fail $"self-test expected relocate-to-mantle-store.nu to receive custom --manifest-out/--lazy-roots-out, got: ($reloc_cmd)"
          }
        }
      }
      $checks = ($checks | append { name: "source_dir_verify_elf_arch_relocator_paths_and_byte_scan", passed: true })
    }

    # Check 11: Transactional rollback proves all 3 files are restored byte-for-byte when verify-onixos-pure.nu fails
    let fake_verify = ($tmp_tools_dir | path join "verify-onixos-pure.nu")
    "#!/usr/bin/env nu\ndef main [--repo: string = '.', --json] {\n  print '{\"passed\": false, \"error\": \"injected selftest verification failure\"}'\n  exit 1\n}\n" | save -f $fake_verify
    let rb_res = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host aspen3
        --repo $tmp_root
        --verify
        --json
      | complete
    )
    if $rb_res.exit_code == 0 {
      fail "self-test expected failing verify-onixos-pure.nu to abort pin with non-zero exit"
    }
    if ((open --raw $tmp_lock) != $orig_lock) or ((open --raw $tmp_pkgs) != $orig_pkgs) or ((open --raw $tmp_tests) != $orig_tests) {
      fail "self-test rollback FAILED: one or more live files were not restored byte-for-byte!"
    }
    let stray_tmps = (
      (ls -a $tmp_host_dir | append (ls -a ($tmp_root | path join "onixos")))
      | where {|e| ($e.name | str contains ".pin-tmp-") or ($e.name | str contains ".pin-restore-") or ($e.name | str ends-with ".bak") }
    )
    if ($stray_tmps | is-not-empty) {
      fail $"self-test rollback left stray temp/backup files: ($stray_tmps | get name | str join ', ')"
    }
    $checks = ($checks | append { name: "atomic_rollback_on_verify_failure", passed: true })

    # Check 12: Real atomic 3-file pin update against synthetic /mantle/store/aaaa... path + fresh digests
    let apply_res = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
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
    if ($apply_doc.atomic_write.tests_validator | is-empty) {
      fail "self-test expected pre-rename tests.ncl validator to be recorded"
    }

    # Verify File 1: aspen3-catalog.lock.ncl updated both mantle and mantle-bin cleanly (store_path + blake3 + nar_hash)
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
      if ($n_doc.packages.mantle.blake3 != $SYNTHETIC_SELFTEST_BLAKE3) or ($n_doc.packages.mantle.nar_hash != $SYNTHETIC_SELFTEST_NAR_HASH) {
        fail "self-test nickel-exported catalog lock did not update blake3 and nar_hash"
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

    # Check 13: Precision fixture — `+` in lockfile keys (both quoted valid-Nickel and unquoted planner),
    # flexible indent, optional trailing commas, missing nar_hash insertion, anchored `$old_sp` replacement
    # in tests.ncl, and explicit `--keys` CSV override.
    let prec_root = ($tmp_root | path join "precision-fixture")
    let prec_host = ($prec_root | path join "onixos" "host")
    mkdir $prec_host
    let old_plus_sp = "/mantle/store/11111111111111111111111111111111-gtk+3-3.24"
    let sibling_prefix_sp = "/mantle/store/11111111111111111111111111111111-gtk+3-3.24-dev"
    let new_plus_sp = "/mantle/store/22222222222222222222222222222222-gtk+3-3.25"
    let prec_lock = ($prec_host | path join "mini-catalog.lock.ncl")
    let prec_pkgs = ($prec_host | path join "mini-packages.json")
    let prec_tests = ($prec_root | path join "onixos" "tests.ncl")

    # 13a. Verify unquoted `+` key + 2-space indent + optional trailing commas in planner directly
    let unquoted_lock = ($prec_host | path join "unquoted-plus.lock.ncl")
    $"{\n  packages = {\n    gtk+3 = {\n      store_path = \"($old_plus_sp)\"\n      blake3 = \"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\"\n      outputs = [\"out\"]\n    }\n  }\n}\n" | save -f $unquoted_lock
    let unquoted_plan = (
      plan-catalog-lock-update
        $unquoted_lock
        "gtk+3"
        ["gtk+3"]
        false
        $new_plus_sp
        $SYNTHETIC_SELFTEST_BLAKE3
        ""
        $SYNTHETIC_SELFTEST_NAR_HASH
    )
    if ($unquoted_plan.matched_keys != ["gtk+3"]) or (not ($unquoted_plan.content | str contains $"nar_hash = \"($SYNTHETIC_SELFTEST_NAR_HASH)\"")) {
      fail "self-test planner failed to match unquoted '+' key or insert nar_hash"
    }
    rm -f $unquoted_lock

    # 13b. End-to-end Nickel-typechecked apply on 2-space indented lockfile lacking nar_hash + trailing commas
    $"{\n  schema_version = 1,\n  system = 'X86_64Linux,\n  packages = {\n    \"gtk+3\" = {\n      store_path = \"($old_plus_sp)\",\n      blake3 = \"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\",\n      outputs = [\"out\"]\n    }\n  }\n}\n" | save -f $prec_lock
    $"{\n  \"caches\": [],\n  \"packages\": {\n    \"gtk+3\": \"($old_plus_sp)\"\n  },\n  \"schema\": \"onixos.packages.v1\"\n}\n" | save -f $prec_pkgs
    $"let mini_catalog_lock_tests =\n  let lock = import \"host/mini-catalog.lock.ncl\" in\n  [\n    \"($old_plus_sp)\" == \"($old_plus_sp)\",\n    \"($old_plus_sp)/bin/gtk\" == \"($old_plus_sp)/bin/gtk\",\n    \"($sibling_prefix_sp)\" == \"($sibling_prefix_sp)\",\n  ]\nin\n{ mini = mini_catalog_lock_tests }\n" | save -f $prec_tests

    let prec_res = (
      ^nu $self_script pin
        --package "gtk+3"
        --store-path $new_plus_sp
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host mini
        --repo $prec_root
        --no-verify
        --json
      | complete
    )
    if $prec_res.exit_code != 0 {
      fail $"self-test precision fixture failed \(exit ($prec_res.exit_code)\): ($prec_res.stderr | str trim)"
    }
    let prec_lock_after = (open --raw $prec_lock)
    if not ($prec_lock_after | str contains $"nar_hash = \"($SYNTHETIC_SELFTEST_NAR_HASH)\"") {
      fail "self-test precision fixture failed to insert missing nar_hash"
    }
    let prec_tests_after = (open --raw $prec_tests)
    if not ($prec_tests_after | str contains $"\"($new_plus_sp)\"") {
      fail "self-test precision fixture failed to update exact quoted store_path in tests.ncl"
    }
    if not ($prec_tests_after | str contains $"\"($new_plus_sp)/bin/gtk\"") {
      fail "self-test precision fixture failed to update subpath store_path/bin/gtk in tests.ncl"
    }
    if not ($prec_tests_after | str contains $"\"($sibling_prefix_sp)\"") {
      fail $"self-test precision fixture corrupted sibling prefix path ($sibling_prefix_sp) in tests.ncl"
    }

    # 13c. Explicit `--keys` CSV override works for valid keys and fails closed on missing key
    let keys_ok = (
      ^nu $self_script pin
        --package mantle
        --keys "mantle,mantle-bin"
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host aspen3
        --repo $tmp_root
        --dry-run
        --json
      | complete
    )
    if $keys_ok.exit_code != 0 {
      fail $"self-test explicit --keys valid CSV failed: ($keys_ok.stderr | str trim)"
    }
    let keys_bad = (
      ^nu $self_script pin
        --package mantle
        --keys "mantle,nonexistent-explicit-key"
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $keys_bad.exit_code == 0 {
      fail "self-test expected missing explicit --keys entry to fail closed"
    }
    $checks = ($checks | append { name: "precision_plus_key_nar_hash_insert_anchored_tests_and_keys_csv", passed: true })

    # Check 14: Pre-rename syntax validation rejects broken tests.ncl BEFORE touching any live file
    let bad_tests_before = (open --raw $prec_tests)
    let bad_lock_before = (open --raw $prec_lock)
    let bad_pkgs_before = (open --raw $prec_pkgs)
    "let mini_catalog_lock_tests = {\n  unclosed_broken_nickel =\n" | save -f $prec_tests
    let syntax_rej = (
      ^nu $self_script pin
        --package "gtk+3"
        --store-path $old_plus_sp
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --host mini
        --repo $prec_root
        --no-verify
      | complete
    )
    if $syntax_rej.exit_code == 0 {
      fail "self-test expected pre-rename syntax validation to reject broken tests.ncl"
    }
    if ((open --raw $prec_lock) != $bad_lock_before) or ((open --raw $prec_pkgs) != $bad_pkgs_before) {
      fail "self-test pre-rename syntax rejection mutated lockfile or packages.json!"
    }
    $bad_tests_before | save -f $prec_tests
    $checks = ($checks | append { name: "pre_rename_tests_ncl_syntax_validation", passed: true })

    # Check 17: --delta-base explicit, auto-detection from catalog.lock.ncl, and fail-closed validation
    let fake_mantle_dir = ($tmp_root | path join "fake-mantle")
    mkdir $fake_mantle_dir
    let fake_with_delta = ($fake_mantle_dir | path join "fake-mantle-with-delta.nu")
    "#!/usr/bin/env nu\ndef --wrapped main [...args] {\n  let joined = ($args | str join ' ')\n  if ($joined | str contains 'ca-store publish --help') {\n    print 'Usage: mantle ca-store publish [OPTIONS] <STORE_PATH>'\n    print '  --cas-url <CAS_URL>'\n    print '  --delta-base <DELTA_BASE>'\n    print '  --state-dir <STATE_DIR>'\n    print '  --json'\n    exit 0\n  }\n  if ($joined | str contains '--help') {\n    print 'ok'\n    exit 0\n  }\n  print '{\"status\":\"ok\"}'\n}\n" | save -f $fake_with_delta
    let fake_no_delta = ($fake_mantle_dir | path join "fake-mantle-no-delta.nu")
    "#!/usr/bin/env nu\ndef --wrapped main [...args] {\n  let joined = ($args | str join ' ')\n  if ($joined | str contains 'ca-store publish --help') {\n    print 'Usage: mantle ca-store publish [OPTIONS] <STORE_PATH>'\n    print '  --cas-url <CAS_URL>'\n    print '  --state-dir <STATE_DIR>'\n    print '  --json'\n    exit 0\n  }\n  if ($joined | str contains '--help') {\n    print 'ok'\n    exit 0\n  }\n  print '{\"status\":\"ok\"}'\n}\n" | save -f $fake_no_delta

    # Fail-closed validation rejects /nix/store/ and '..' traversal in --delta-base
    let db_nix_rej = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --cas-url "http://127.0.0.1:7780"
        --delta-base "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-forbidden"
        --mantle-bin $fake_with_delta
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $db_nix_rej.exit_code == 0 {
      fail "self-test expected /nix/store/ --delta-base to fail closed"
    }
    let db_trav_rej = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --cas-url "http://127.0.0.1:7780"
        --delta-base "/mantle/store/../etc/passwd"
        --mantle-bin $fake_with_delta
        --host aspen3
        --repo $tmp_root
        --dry-run
      | complete
    )
    if $db_trav_rej.exit_code == 0 {
      fail "self-test expected traversal '..' in --delta-base to fail closed"
    }

    # Explicit --delta-base passed to delta-capable mantle
    let existing_old_base = ($tmp_root | path join "existing-old-mantle-base")
    mkdir $existing_old_base
    let db_explicit = (
      ^nu $self_script pin
        --package mantle
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --cas-url "http://127.0.0.1:7780"
        --delta-base $existing_old_base
        --mantle-bin $fake_with_delta
        --host aspen3
        --repo $tmp_root
        --dry-run
        --json
      | complete
    )
    if $db_explicit.exit_code != 0 {
      fail $"self-test explicit --delta-base dry-run failed: ($db_explicit.stderr | str trim)"
    }
    let db_exp_cas = (($db_explicit.stdout | from json).cas_publish)
    let db_exp_cmd = ($db_exp_cas.command | str join " ")
    if ($db_exp_cas.delta_base != $existing_old_base) or ($db_exp_cas.delta_base_source != "explicit") or ($db_exp_cas.delta_base_supported != true) or (not ($db_exp_cmd | str contains $"--delta-base ($existing_old_base)")) {
      fail $"self-test explicit --delta-base mismatch: ($db_exp_cas | to json --raw)"
    }

    # Auto-detect existing old store_path from catalog.lock.ncl when --delta-base is omitted
    let delta_root = ($tmp_root | path join "delta-fixture")
    mkdir ($delta_root | path join "onixos" "host")
    let delta_lock = ($delta_root | path join "onixos" "host" "delta-catalog.lock.ncl")
    let delta_pkgs = ($delta_root | path join "onixos" "host" "delta-packages.json")
    let delta_tests = ($delta_root | path join "onixos" "tests.ncl")
    $"{\n  packages = {\n    demo = {\n      store_path = \"($existing_old_base)\",\n      blake3 = \"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\",\n      nar_hash = \"sha256-BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=\",\n    },\n  },\n}\n" | save -f $delta_lock
    $"{\"schema\":\"onixos.packages.v1\",\"packages\":{\"demo\":\"($existing_old_base)\"}}\n" | save -f $delta_pkgs
    $"let delta_pin = {\n  demo = \"($existing_old_base)\",\n} in\n{\n  delta_host = delta_pin,\n}\n" | save -f $delta_tests

    let db_auto = (
      ^nu $self_script pin
        --package demo
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --cas-url "http://127.0.0.1:7780"
        --mantle-bin $fake_with_delta
        --host delta
        --repo $delta_root
        --dry-run
        --json
      | complete
    )
    if $db_auto.exit_code != 0 {
      fail $"self-test auto-detect --delta-base dry-run failed: ($db_auto.stderr | str trim)"
    }
    let db_auto_cas = (($db_auto.stdout | from json).cas_publish)
    let db_auto_cmd = ($db_auto_cas.command | str join " ")
    if ($db_auto_cas.delta_base != $existing_old_base) or ($db_auto_cas.delta_base_source != "auto-detected") or ($db_auto_cas.delta_base_supported != true) or (not ($db_auto_cmd | str contains $"--delta-base ($existing_old_base)")) {
      fail $"self-test auto-detected --delta-base mismatch: ($db_auto_cas | to json --raw)"
    }

    # Non-existent old store_path must NOT pass --delta-base
    let missing_old = "/mantle/store/zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-does-not-exist"
    $"{\n  packages = {\n    demo = {\n      store_path = \"($missing_old)\",\n      blake3 = \"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\",\n      nar_hash = \"sha256-BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=\",\n    },\n  },\n}\n" | save -f $delta_lock
    $"{\"schema\":\"onixos.packages.v1\",\"packages\":{\"demo\":\"($missing_old)\"}}\n" | save -f $delta_pkgs
    $"let delta_pin = {\n  demo = \"($missing_old)\",\n} in\n{\n  delta_host = delta_pin,\n}\n" | save -f $delta_tests
    let db_missing = (
      ^nu $self_script pin
        --package demo
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --cas-url "http://127.0.0.1:7780"
        --mantle-bin $fake_with_delta
        --host delta
        --repo $delta_root
        --dry-run
        --json
      | complete
    )
    if $db_missing.exit_code != 0 {
      fail $"self-test missing old store_path --delta-base dry-run failed: ($db_missing.stderr | str trim)"
    }
    let db_miss_cas = (($db_missing.stdout | from json).cas_publish)
    let db_miss_cmd = ($db_miss_cas.command | str join " ")
    if ($db_miss_cas.delta_base != null) or ($db_miss_cas.delta_base_source != "none") or ($db_miss_cmd | str contains "--delta-base") {
      fail $"self-test expected missing old store_path to omit --delta-base: ($db_miss_cas | to json --raw)"
    }
    $checks = ($checks | append { name: "delta_base_explicit_auto_detect_and_validation", passed: true })

    # Check 18: Graceful fallback when older mantle ca-store publish lacks --delta-base
    $"{\n  packages = {\n    demo = {\n      store_path = \"($existing_old_base)\",\n      blake3 = \"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\",\n      nar_hash = \"sha256-BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=\",\n    },\n  },\n}\n" | save -f $delta_lock
    $"{\"schema\":\"onixos.packages.v1\",\"packages\":{\"demo\":\"($existing_old_base)\"}}\n" | save -f $delta_pkgs
    $"let delta_pin = {\n  demo = \"($existing_old_base)\",\n} in\n{\n  delta_host = delta_pin,\n}\n" | save -f $delta_tests
    let db_fb_auto = (
      ^nu $self_script pin
        --package demo
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --cas-url "http://127.0.0.1:7780"
        --mantle-bin $fake_no_delta
        --host delta
        --repo $delta_root
        --dry-run
        --json
      | complete
    )
    if $db_fb_auto.exit_code != 0 {
      fail $"self-test graceful fallback (auto) failed: ($db_fb_auto.stderr | str trim)"
    }
    let fb_auto_cas = (($db_fb_auto.stdout | from json).cas_publish)
    let fb_auto_cmd = ($fb_auto_cas.command | str join " ")
    if ($fb_auto_cas.delta_base != null) or ($fb_auto_cas.delta_base_supported != false) or ($fb_auto_cas.delta_base_candidate != $existing_old_base) or (($fb_auto_cas.delta_base_fallback_reason | default "") | is-empty) or ($fb_auto_cmd | str contains "--delta-base") {
      fail $"self-test graceful fallback (auto) mismatch: ($fb_auto_cas | to json --raw)"
    }
    let db_fb_exp = (
      ^nu $self_script pin
        --package demo
        --store-path $SYNTHETIC_SELFTEST_STORE_PATH
        --blake3 $SYNTHETIC_SELFTEST_BLAKE3
        --nar-hash $SYNTHETIC_SELFTEST_NAR_HASH
        --cas-url "http://127.0.0.1:7780"
        --delta-base $existing_old_base
        --mantle-bin $fake_no_delta
        --host delta
        --repo $delta_root
        --dry-run
        --json
      | complete
    )
    if $db_fb_exp.exit_code != 0 {
      fail $"self-test graceful fallback (explicit) failed: ($db_fb_exp.stderr | str trim)"
    }
    let fb_exp_cas = (($db_fb_exp.stdout | from json).cas_publish)
    let fb_exp_cmd = ($fb_exp_cas.command | str join " ")
    if ($fb_exp_cas.delta_base != null) or ($fb_exp_cas.delta_base_supported != false) or ($fb_exp_cas.delta_base_source != "explicit") or (($fb_exp_cas.delta_base_fallback_reason | default "") | is-empty) or ($fb_exp_cmd | str contains "--delta-base") {
      fail $"self-test graceful fallback (explicit) mismatch: ($fb_exp_cas | to json --raw)"
    }
    $checks = ($checks | append { name: "delta_base_graceful_fallback_for_older_mantle", passed: true })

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
      try { rm -rf $tmp_root }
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
  --keys: string = ""           # Optional explicit comma-separated catalog keys override (e.g. kernel,kernel-modules)
  --store-path: string = ""     # Target /mantle/store/<32char>-<name> store path
  --source-dir: string = ""     # Optional staged directory to relocate + ingest via mantle store add-path --export --json
  --name: string = ""           # Optional store path name override when using --source-dir
  --arch: string = "x86_64"     # Target architecture when using --source-dir (x86_64 or aarch64)
  --source-rev: string = ""     # Optional source_rev override for catalog.lock.ncl
  --blake3: string = ""         # 64-hex BLAKE3 digest for catalog.lock.ncl (required in --store-path mode unless resolved by mantle store info)
  --nar-hash: string = ""       # SRI nar_hash for catalog.lock.ncl (required in --store-path mode unless resolved by mantle store info)
  --cas-url: string = ""        # Optional Aspen CAS HTTP(S) URL or binary cache s3:// / local path
  --delta-base: string = ""     # Optional prior store path for delta publishing (auto-detected from catalog.lock.ncl if on local disk)
  --host: string = "aspen3"     # Target OnixOS host (default: aspen3)
  --repo: string = "."          # Path to onix-core repository root (default: .)
  --state-dir: string = ""      # Optional Mantle state directory override
  --mantle-bin: string = ""     # Optional explicit mantle binary path
  --allow-stale-digests         # Explicit opt-in to skip fresh blake3/nar_hash enforcement in --store-path mode (metadata-only testing ONLY)
  --dry-run                     # Plan and validate only (zero disk, store, or CAS mutations)
  --verify = true               # Run onixos/tools/verify-onixos-pure.nu after apply (default: true; skipped on --dry-run)
  --no-verify                   # Convenience switch to skip verify-onixos-pure.nu
  --json                        # Emit structured JSON report
] {
  let effective_verify = ($verify and (not $no_verify))
  execute-pin $package $keys $store_path $source_dir $name $arch $source_rev $blake3 $nar_hash $cas_url $delta_base $host $repo $state_dir $mantle_bin $allow_stale_digests $dry_run $effective_verify $json
}
