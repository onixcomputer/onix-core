#!/usr/bin/env nu
# Canonical ZERO-NIX first-party package publisher & store-adoption CLI
# for `onix-core` OnixOS catalogs (`mantle`, `onix`, `kiln`, `molten`,
# `aspen-vault`, `onixos-rescue`, and other first-party packages).
#
# Ingests compiled binary directories strictly through pure-Rust
# `mantle store add-path --json` (ZERO Nix CLI invocations, ZERO Python,
# ZERO POSIX shell helpers) and emits/updates exact `*-catalog.lock.ncl`
# and `*-packages.json` entries for target OnixOS hosts.
#
# Supports both `--store-prefix /nix/store` (current default) and
# `--store-prefix /mantle/store` (ready for Ratchet #6 store-prefix cutover).

const SCHEMA_VERSION = "onixos.firstparty-mantle-publish.v1"

const CANONICAL_FIRSTPARTY_PACKAGES = [
  "mantle"
  "onix"
  "kiln"
  "molten"
  "aspen-vault"
  "onixos-rescue"
]

const CATALOG_ONLY_UNLESS_PRESENT = [
  "aspen-vault"
  "onixos-rescue"
]

const FORBIDDEN_PACKAGES = [
  "nix"
  "nix-store"
  "nix-daemon"
]

const ALLOWED_ARCHS = [
  "x86_64"
  "aarch64"
]

const ALLOWED_STORE_PREFIXES = [
  "/nix/store"
  "/mantle/store"
]

const PINNED_MANTLE_BIN = "/nix/store/3hcdq2f2kgmimjqi9hlx1cw3fn2wygav-mantle-ed97d3833-x86_64/bin/mantle"
const PINNED_NICKEL_BIN = "/nix/store/pac5iqpjwzikq5gagg3vp3bcr6fj6ahh-nickel-1.18.0/bin/nickel"

def fail [msg: string] {
  error make --unspanned { msg: $msg }
}

def validate-package [pkg: string] {
  if ($pkg | is-empty) {
    fail "missing required flag: --package <name>"
  }
  if ($pkg | str contains "/") or ($pkg | str contains "..") or ($pkg | str contains "\\") {
    fail $"invalid --package '($pkg)': path traversal characters are forbidden"
  }
  if not ($pkg =~ '^[a-z0-9][a-z0-9_-]{0,63}$') {
    fail $"invalid --package '($pkg)': must match ^[a-z0-9][a-z0-9_-]{0,63}$"
  }
  if ($pkg in $FORBIDDEN_PACKAGES) {
    fail $"forbidden --package '($pkg)': zero-Nix invariant rejects Nix toolchain packages"
  }
}

def validate-source-rev [rev: string] {
  if ($rev | is-empty) {
    fail "missing required flag: --source-rev <repo/sha>"
  }
  let lower = ($rev | str lowercase)
  if ($lower | str starts-with "nixpkgs/") or ($lower == "nixpkgs") or ($lower | str contains "/nixpkgs/") {
    fail $"Ratchet #2A fail-closed rejection: --source-rev '($rev)' must NOT reference nixpkgs"
  }
  if ($rev | str contains "..") or ($rev | str contains "\"") or ($rev | str contains "'") or ($rev | str contains "\\") {
    fail $"invalid --source-rev '($rev)': forbidden traversal or quote characters"
  }
  let is_repo_rev = ($rev =~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}/[A-Za-z0-9._-]{4,64}$')
  let is_raw_sha = ($rev =~ '^[0-9a-fA-F]{7,64}$')
  if (not $is_repo_rev) and (not $is_raw_sha) {
    fail $"invalid --source-rev '($rev)': expected '<repo>/<rev>' or hex commit SHA"
  }
}

def validate-arch [arch: string]: nothing -> string {
  if not ($arch in $ALLOWED_ARCHS) {
    fail $"invalid --arch '($arch)': must be one of ($ALLOWED_ARCHS | str join ', ')"
  }
  if $arch == "x86_64" {
    "X86_64Linux"
  } else {
    "Aarch64Linux"
  }
}

def validate-store-prefix [prefix: string] {
  if not ($prefix in $ALLOWED_STORE_PREFIXES) {
    fail $"invalid --store-prefix '($prefix)': must be strictly '/nix/store' or '/mantle/store'"
  }
}

def validate-store-name [name: string] {
  if not ($name =~ '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$') {
    fail $"invalid store path name '($name)': must match ^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$"
  }
  if ($name | str contains "..") {
    fail $"invalid store path name '($name)': '..' is forbidden"
  }
}

def derive-short-rev [source_rev: string]: nothing -> string {
  let tail = ($source_rev | split row "/" | last)
  let cleaned = ($tail | str replace -a -r '[^A-Za-z0-9._-]' '')
  if ($cleaned | is-empty) {
    fail $"cannot derive short revision from --source-rev '($source_rev)'"
  }
  if ($cleaned | str length) > 9 {
    $cleaned | str substring 0..8
  } else {
    $cleaned
  }
}

def inspect-bin-dir [bin_dir: string]: nothing -> record {
  if ($bin_dir | is-empty) {
    fail "missing required flag: --bin-dir <dir>"
  }
  if not ($bin_dir | path exists) {
    fail $"--bin-dir does not exist: ($bin_dir)"
  }
  let expanded = ($bin_dir | path expand)
  if ($expanded | path type) != "dir" {
    fail $"--bin-dir is not a directory: ($expanded)"
  }

  let top_entries = (try { ls -l $expanded } catch { [] })
  let top_execs = (
    $top_entries
    | where {|e| $e.type == "file" and ($e.mode =~ 'x') }
    | sort-by name
  )

  let sub_bin = ($expanded | path join "bin")
  let sub_execs = if ($sub_bin | path exists) and (($sub_bin | path type) == "dir") {
    (try { ls -l $sub_bin } catch { [] })
    | where {|e| $e.type == "file" and ($e.mode =~ 'x') }
    | sort-by name
  } else {
    []
  }

  if (($top_execs | length) > 0) and (($sub_execs | length) > 0) {
    fail $"ambiguous --bin-dir layout in ($expanded): contains executables both at top level and in bin/"
  }

  if ($top_execs | length) > 0 {
    {
      layout: "flat"
      source_dir: $expanded
      files: ($top_execs | get name)
      names: ($top_execs | each {|e| $e.name | path basename })
    }
  } else if ($sub_execs | length) > 0 {
    {
      layout: "bin-subdir"
      source_dir: $sub_bin
      files: ($sub_execs | get name)
      names: ($sub_execs | each {|e| $e.name | path basename })
    }
  } else {
    fail $"--bin-dir contains zero executable files: ($expanded)"
  }
}

def mantle-supports-add-path [bin_path: string]: nothing -> bool {
  if ($bin_path | is-empty) or (not ($bin_path | path exists)) {
    return false
  }
  let res = (try { ^$bin_path store add-path --help | complete } catch { { exit_code: 1 } })
  $res.exit_code == 0
}

def find-mantle [override: string]: nothing -> string {
  if ($override | is-not-empty) {
    if not ($override | path exists) {
      fail $"--mantle-bin does not exist: ($override)"
    }
    if not (mantle-supports-add-path $override) {
      fail $"--mantle-bin does not support 'store add-path': ($override)"
    }
    return ($override | path expand)
  }

  let env_bin = ($env.MANTLE_BIN? | default "")
  if ($env_bin | is-not-empty) {
    if (mantle-supports-add-path $env_bin) {
      return ($env_bin | path expand)
    }
    fail $"MANTLE_BIN does not support 'store add-path': ($env_bin)"
  }

  let in_path = (which mantle | get -o 0.path | default "")
  if ($in_path | is-not-empty) and (mantle-supports-add-path $in_path) {
    return $in_path
  }

  if (mantle-supports-add-path $PINNED_MANTLE_BIN) {
    return $PINNED_MANTLE_BIN
  }

  let store_cands = (
    (try { glob "/mantle/store/*-mantle-*/bin/mantle" } catch { [] })
    | append (try { glob "/nix/store/*-mantle-*/bin/mantle" } catch { [] })
    | reverse
  )
  for cand in $store_cands {
    if (mantle-supports-add-path $cand) {
      return $cand
    }
  }

  fail $"no 'mantle' binary with 'store add-path' support found (checked PATH, ($PINNED_MANTLE_BIN), /mantle/store, /nix/store)"
}

def find-nickel []: nothing -> string {
  let in_path = (which nickel | get -o 0.path | default "")
  if ($in_path | is-not-empty) {
    return $in_path
  }
  for cand in ["/run/current-system/sw/bin/nickel", $PINNED_NICKEL_BIN] {
    if ($cand | path exists) {
      return $cand
    }
  }
  let store_cands = (
    (try { glob "/mantle/store/*-nickel-*/bin/nickel" } catch { [] })
    | append (try { glob "/nix/store/*-nickel-*/bin/nickel" } catch { [] })
  )
  if ($store_cands | is-not-empty) {
    return ($store_cands | last)
  }
  fail $"nickel binary not found (checked PATH, ($PINNED_NICKEL_BIN), /mantle/store, /nix/store)"
}

def detect-lock-system [lock_path: string]: nothing -> string {
  let raw = (open --raw $lock_path)
  let matches = (
    $raw
    | lines
    | where {|line| ($line | str trim) =~ "^system\\s*=\\s*'[A-Za-z0-9_]+,?" }
  )
  if ($matches | is-empty) {
    return ""
  }
  let parsed = ($matches | first | str trim | parse -r "^system\\s*=\\s*'([A-Za-z0-9_]+)")
  if ($parsed | is-empty) {
    ""
  } else {
    $parsed | first | get capture0
  }
}

def resolve-hosts [hosts_csv: string, repo_root: string, expected_system: string, write_catalog: bool]: nothing -> list<string> {
  let host_dir = ($repo_root | path join "onixos" "host")
  if ($hosts_csv | is-not-empty) {
    let raw_hosts = ($hosts_csv | split row "," | each {|h| $h | str trim })
    mut valid_hosts = []
    for h in $raw_hosts {
      if ($h | is-empty) {
        fail $"invalid --hosts '($hosts_csv)': empty host entry"
      }
      if not ($h =~ '^[a-z0-9][a-z0-9-]{0,63}$') {
        fail $"invalid host name '($h)' in --hosts: must match ^[a-z0-9][a-z0-9-]{0,63}$"
      }
      if $write_catalog {
        let lock_path = ($host_dir | path join $"($h)-catalog.lock.ncl")
        if not ($lock_path | path exists) {
          fail $"host catalog lockfile not found for '($h)': ($lock_path)"
        }
        let host_sys = (detect-lock-system $lock_path)
        if ($host_sys | is-not-empty) and ($host_sys != $expected_system) {
          fail $"architecture mismatch for host '($h)': lockfile is ($host_sys), requested ($expected_system)"
        }
      }
      $valid_hosts = ($valid_hosts | append $h)
    }
    return ($valid_hosts | uniq)
  }

  if not ($host_dir | path exists) {
    if $write_catalog {
      fail $"onixos/host directory not found under repo: ($repo_root)"
    }
    return []
  }

  let lock_files = (try { glob $"($host_dir)/*-catalog.lock.ncl" | sort } catch { [] })
  mut matched = []
  for lf in $lock_files {
    let sys = (detect-lock-system $lf)
    if $sys == $expected_system {
      let host_name = ($lf | path basename | str replace --regex '-catalog\.lock\.ncl$' '')
      $matched = ($matched | append $host_name)
    }
  }
  if $write_catalog and ($matched | is-empty) {
    fail $"no host catalog lockfiles matching ($expected_system) found in ($host_dir)"
  }
  $matched
}

def catalog-keys-for [pkg: string]: nothing -> list<string> {
  if $pkg == "mantle" {
    ["mantle", "mantle-bin"]
  } else {
    [$pkg]
  }
}

def packages-json-keys-for [pkg: string]: nothing -> list<string> {
  if $pkg == "mantle" {
    ["mantle-bin"]
  } else {
    [$pkg]
  }
}

def quote-ncl-key [k: string]: nothing -> string {
  if ($k =~ '^[a-zA-Z_][a-zA-Z0-9_-]*$') {
    $k
  } else {
    $"\"($k)\""
  }
}

def render-lock-entry [name: string, entry: record]: nothing -> string {
  let k = (quote-ncl-key $name)
  let outputs_str = ($entry.outputs | each {|o| $"\"($o)\"" } | str join ", ")
  $"    ($k) = {\n      store_path = \"($entry.store_path)\",\n      blake3 = \"($entry.blake3)\",\n      system = '($entry.system),\n      source_rev = \"($entry.source_rev)\",\n      nar_hash = \"($entry.nar_hash)\",\n      outputs = [($outputs_str)],\n    },"
}

def validate-ingest-result [result: record, store_prefix: string, store_name: string] {
  let sp = ($result.store_path? | default "")
  let nh = ($result.nar_hash? | default "")
  let b3 = ($result.blake3? | default "")
  let ns = ($result.nar_size? | default 0)

  if not ($sp | str starts-with $"($store_prefix)/") {
    fail $"mantle returned unexpected store_path '($sp)' (expected prefix '($store_prefix)/')"
  }
  if not ($sp | str ends-with $"-($store_name)") {
    fail $"mantle returned store_path '($sp)' not ending with '-($store_name)'"
  }
  if not ($nh =~ '^sha256-[A-Za-z0-9+/=]+$') {
    fail $"mantle returned invalid SRI nar_hash: '($nh)'"
  }
  if not ($b3 =~ '^[0-9a-f]{64}$') {
    fail $"mantle returned invalid 64-hex blake3 digest: '($b3)'"
  }
  if $ns <= 0 {
    fail $"mantle returned invalid nar_size: ($ns)"
  }
}

def update-host-catalog [
  nickel_bin: string
  repo_root: string
  host: string
  pkg: string
  catalog_keys: list<string>
  pkg_json_keys: list<string>
  lock_entry: record
]: nothing -> record {
  let host_dir = ($repo_root | path join "onixos" "host")
  let lock_path = ($host_dir | path join $"($host)-catalog.lock.ncl")
  let index_path = ($host_dir | path join $"($host)-packages.json")

  if not ($lock_path | path exists) {
    fail $"missing host catalog lockfile: ($lock_path)"
  }

  let export_res = (^$nickel_bin export --format json $lock_path | complete)
  if $export_res.exit_code != 0 {
    fail $"failed to parse ($lock_path) via nickel: ($export_res.stderr | str trim)"
  }
  let current_lock = ($export_res.stdout | from json)
  if $current_lock.system != $lock_entry.system {
    fail $"host ($host) lockfile system ($current_lock.system) != ($lock_entry.system)"
  }

  let raw_lines = (open --raw $lock_path | lines)
  let header_lines = ($raw_lines | take while {|line| ($line | str trim) != "{" })
  let lock_header = ($header_lines | str join "\n")

  mut next_lock_pkgs = $current_lock.packages
  for k in $catalog_keys {
    $next_lock_pkgs = ($next_lock_pkgs | upsert $k $lock_entry)
  }

  let final_lock_pkgs = $next_lock_pkgs
  let lock_body = (
    $final_lock_pkgs
    | columns
    | sort
    | each {|k| render-lock-entry $k ($final_lock_pkgs | get $k) }
    | str join "\n"
  )
  let prefix_block = if ($lock_header | is-empty) { "" } else { $"($lock_header)\n" }
  let next_lock_text = $"($prefix_block){\n  schema_version = ($current_lock.schema_version),\n  system = '($current_lock.system),\n  packages = {\n($lock_body)\n  },\n}\n"

  let nonce = (random chars --length 8)
  let tmp_lock = ($host_dir | path join $".($host)-catalog.lock.ncl.tmp.($nonce)")
  $next_lock_text | save -f $tmp_lock

  let verify_res = (^$nickel_bin export --format json $tmp_lock | complete)
  if $verify_res.exit_code != 0 {
    rm -f $tmp_lock
    fail $"staged ($lock_path) failed nickel validation: ($verify_res.stderr | str trim)"
  }
  let verified_lock = ($verify_res.stdout | from json)
  let verified_cols = ($verified_lock.packages | columns)
  if ("nix" in $verified_cols) or ("nix-store" in $verified_cols) {
    rm -f $tmp_lock
    fail $"zero-Nix violation: staged ($lock_path) contains nix/nix-store"
  }
  for k in $catalog_keys {
    let got = ($verified_lock.packages | get $k)
    if ($got.store_path != $lock_entry.store_path) or ($got.nar_hash != $lock_entry.nar_hash) or ($got.blake3 != $lock_entry.blake3) or ($got.source_rev != $lock_entry.source_rev) {
      rm -f $tmp_lock
      fail $"verification mismatch in staged ($lock_path) for key ($k)"
    }
  }
  mv -f $tmp_lock $lock_path

  mut index_updated = false
  mut updated_index_keys = []
  if ($index_path | path exists) {
    let current_index = (open $index_path)
    mut next_index_pkgs = $current_index.packages
    let existing_cols = ($current_index.packages | columns)

    for k in $pkg_json_keys {
      let should_write = if ($pkg in $CATALOG_ONLY_UNLESS_PRESENT) {
        $k in $existing_cols
      } else {
        true
      }
      if $should_write {
        $next_index_pkgs = ($next_index_pkgs | upsert $k $lock_entry.store_path)
        $updated_index_keys = ($updated_index_keys | append $k)
      }
    }
    if ($pkg == "mantle") and ("mantle" in $existing_cols) {
      $next_index_pkgs = ($next_index_pkgs | upsert "mantle" $lock_entry.store_path)
      $updated_index_keys = ($updated_index_keys | append "mantle")
    }

    if ($updated_index_keys | is-not-empty) {
      mut sorted_index_pkgs = {}
      for k in ($next_index_pkgs | columns | sort) {
        $sorted_index_pkgs = ($sorted_index_pkgs | insert $k ($next_index_pkgs | get $k))
      }
      let next_index_doc = {
        caches: $current_index.caches
        packages: $sorted_index_pkgs
        schema: ($current_index.schema? | default "onixos-host-package-index-v1")
      }
      let tmp_index = ($host_dir | path join $".($host)-packages.json.tmp.($nonce)")
      $"($next_index_doc | to json --indent 2)\n" | save -f $tmp_index
      let parsed_idx = (open --raw $tmp_index | from json)
      for k in $updated_index_keys {
        if ($parsed_idx.packages | get $k) != $lock_entry.store_path {
          rm -f $tmp_index
          fail $"verification mismatch in staged ($index_path) for key ($k)"
        }
      }
      mv -f $tmp_index $index_path
      $index_updated = true
    }
  }

  {
    host: $host
    lock_file: $lock_path
    lock_keys_updated: $catalog_keys
    packages_json_file: (if $index_updated { $index_path } else { null })
    packages_json_keys_updated: ($updated_index_keys | uniq)
  }
}

def main [
  --package: string = ""            # Strict first-party package name (e.g. mantle, onix, kiln, molten, aspen-vault, onixos-rescue)
  --source-rev: string = ""         # Immutable first-party source revision (<repo>/<sha> or hex sha; rejects nixpkgs/*)
  --bin-dir: string = ""            # Directory containing compiled executable binaries to package
  --arch: string = "x86_64"         # Target CPU architecture: x86_64 or aarch64
  --store-prefix: string = "/nix/store"  # Logical store prefix: /nix/store (default) or /mantle/store
  --hosts: string = ""              # Optional CSV of target OnixOS hosts (defaults to all hosts matching --arch)
  --state-dir: string = ""          # Optional Mantle state directory (defaults to MANTLE_STATE_DIR or ~/.local/state/onix/systemd-host/state)
  --store: string = ""              # Optional store export directory (used only with --export; defaults to --store-prefix)
  --name: string = ""               # Optional store path name override (defaults to <package>-<short-rev>-<arch>)
  --repo: string = ""               # Optional onix-core repository root override
  --mantle-bin: string = ""         # Optional explicit path to pure-Rust mantle binary
  --export                          # Materialize ingested path into --store via mantle store add-path --export
  --verify-elf-arch                 # Verify ELF64 target ISA via mantle store add-path --verify-elf-arch
  --assert-static-elf64             # Enforce pure-static ELF64 binaries via mantle store add-path --assert-static-elf64
  --stamp-provenance                # Stamp .note.mantle.provenance via mantle store add-path --stamp-provenance
  --dry-run                         # Plan and validate only (zero store or catalog mutations)
  --apply                           # Live mode: ingest via mantle store add-path --json and emit exact catalog entries
  --write-catalog                   # Atomically update target host *-catalog.lock.ncl and *-packages.json (requires --apply)
  --json                            # Emit machine-readable JSON output
] {
  # 1. Fail-closed mode & input validation
  if $dry_run and $apply {
    fail "mutually exclusive flags: pass either --dry-run or --apply, not both"
  }
  if $write_catalog and (not $apply) {
    fail "--write-catalog requires --apply"
  }
  let live_mode = $apply

  validate-package $package
  validate-source-rev $source_rev
  let target_system = (validate-arch $arch)
  validate-store-prefix $store_prefix

  let bin_info = (inspect-bin-dir $bin_dir)

  let short_rev = (derive-short-rev $source_rev)
  let store_name = if ($name | is-not-empty) {
    $name
  } else {
    $"($package)-($short_rev)-($arch)"
  }
  validate-store-name $store_name

  let repo_root = if ($repo | is-not-empty) {
    $repo | path expand
  } else if ($env.FILE_PWD? | default "" | is-not-empty) {
    ($env.FILE_PWD | path join ".." ".." | path expand)
  } else {
    (pwd)
  }

  let target_hosts = (resolve-hosts $hosts $repo_root $target_system $write_catalog)
  let mantle_path = (find-mantle $mantle_bin)

  let resolved_state_dir = if ($state_dir | is-not-empty) {
    $state_dir | path expand
  } else if ($env.MANTLE_STATE_DIR? | default "" | is-not-empty) {
    $env.MANTLE_STATE_DIR | path expand
  } else {
    ($env.HOME | path join ".local" "state" "onix" "systemd-host" "state")
  }
  let resolved_store_dir = if ($store | is-not-empty) {
    $store | path expand
  } else {
    $store_prefix
  }

  let catalog_keys = (catalog-keys-for $package)
  let pkg_json_keys = (packages-json-keys-for $package)

  # Build deterministic mantle store add-path argv (ZERO Nix binaries)
  mut base_args = [
    "store"
    "add-path"
    "--name" $store_name
    "--store-prefix" $store_prefix
    "--state-dir" $resolved_state_dir
    "--json"
  ]
  if $export {
    $base_args = ($base_args | append ["--export", "--store", $resolved_store_dir])
  }
  if $verify_elf_arch {
    $base_args = ($base_args | append ["--verify-elf-arch", $arch])
  }
  if $assert_static_elf64 {
    $base_args = ($base_args | append ["--assert-static-elf64"])
  }
  if $stamp_provenance {
    $base_args = ($base_args | append ["--stamp-provenance"])
  }

  # 2. Dry-run mode (default when --apply is omitted)
  if not $live_mode {
    let planned_cmd = ([$mantle_path] | append $base_args | append ["<staged-pkg-dir>"])
    let plan = {
      schema: $SCHEMA_VERSION
      mode: "dry-run"
      nix_invocations: 0
      package: $package
      canonical_firstparty: ($package in $CANONICAL_FIRSTPARTY_PACKAGES)
      store_name: $store_name
      source_rev: $source_rev
      arch: $arch
      system: $target_system
      store_prefix: $store_prefix
      bin_dir: ($bin_dir | path expand)
      bin_layout: $bin_info.layout
      executables: $bin_info.names
      hosts: $target_hosts
      catalog_keys: $catalog_keys
      packages_json_keys: $pkg_json_keys
      mantle_bin: $mantle_path
      state_dir: $resolved_state_dir
      export: $export
      store_dir: $resolved_store_dir
      planned_command: $planned_cmd
      applied: false
      catalog_written: false
    }
    if $json {
      print ($plan | to json --indent 2)
    } else {
      print $"[dry-run] zero-Nix first-party Mantle publish plan"
      print $"  package:      ($plan.package) \(store_name=($plan.store_name)\)"
      print $"  source_rev:   ($plan.source_rev)"
      print $"  arch/system:  ($plan.arch) \('($plan.system)\)"
      print $"  store_prefix: ($plan.store_prefix)"
      print $"  executables:  ($plan.executables | str join ', ')"
      print $"  hosts:        ($plan.hosts | str join ', ')"
      print $"  mantle_bin:   ($plan.mantle_bin)"
      print $"  state_dir:    ($plan.state_dir)"
      print $"  nix_calls:    0"
    }
    return
  }

  # 3. Live mode (--apply): stage canonical bin/ layout and ingest via pure-Rust mantle
  let nonce = (random chars --length 10)
  let stage_root = ($"/tmp/publish-firstparty-mantle-($nonce)")
  let stage_pkg = ($stage_root | path join "pkg")
  let stage_bin = ($stage_pkg | path join "bin")

  let ingest = try {
    mkdir $stage_bin
    for src_file in $bin_info.files {
      let base = ($src_file | path basename)
      cp $src_file ($stage_bin | path join $base)
    }
    mkdir $resolved_state_dir

    let full_args = ($base_args | append [$stage_pkg])
    let run_res = (^$mantle_path ...$full_args | complete)
    if $run_res.exit_code != 0 {
      fail $"mantle store add-path failed \(exit ($run_res.exit_code)\): ($run_res.stderr | str trim)"
    }
    let parsed = try {
      $run_res.stdout | from json
    } catch {
      fail $"mantle store add-path emitted non-JSON stdout: ($run_res.stdout | str trim)"
    }
    validate-ingest-result $parsed $store_prefix $store_name
    rm -rf $stage_root
    $parsed
  } catch {|err|
    if ($stage_root | path exists) {
      rm -rf $stage_root
    }
    fail $err.msg
  }

  let lock_entry = {
    store_path: $ingest.store_path
    blake3: $ingest.blake3
    system: $target_system
    source_rev: $source_rev
    nar_hash: $ingest.nar_hash
    outputs: ["out"]
  }

  let lock_snippets = (
    $catalog_keys
    | each {|k| { key: $k, snippet: (render-lock-entry $k $lock_entry) } }
  )

  mut pkg_json_map = {}
  for k in $pkg_json_keys {
    $pkg_json_map = ($pkg_json_map | insert $k $ingest.store_path)
  }

  mut catalog_updates = []
  if $write_catalog {
    let nickel_bin = (find-nickel)
    for host in $target_hosts {
      let upd = (update-host-catalog $nickel_bin $repo_root $host $package $catalog_keys $pkg_json_keys $lock_entry)
      $catalog_updates = ($catalog_updates | append $upd)
    }
  }

  let result = {
    schema: $SCHEMA_VERSION
    mode: "apply"
    nix_invocations: 0
    applied: true
    catalog_written: $write_catalog
    package: $package
    canonical_firstparty: ($package in $CANONICAL_FIRSTPARTY_PACKAGES)
    store_name: $store_name
    source_rev: $source_rev
    arch: $arch
    system: $target_system
    store_prefix: $store_prefix
    executables: $bin_info.names
    hosts: $target_hosts
    mantle_bin: $mantle_path
    state_dir: $resolved_state_dir
    store_path: $ingest.store_path
    nar_hash: $ingest.nar_hash
    nar_size: $ingest.nar_size
    blake3: $ingest.blake3
    ca: ($ingest.ca? | default "")
    catalog_lock_entry: $lock_entry
    catalog_lock_snippets: $lock_snippets
    packages_json_entries: $pkg_json_map
    catalog_updates: $catalog_updates
  }

  if $json {
    print ($result | to json --indent 2)
  } else {
    print $"[apply] zero-Nix first-party Mantle publish succeeded"
    print $"  package:      ($result.package) \(store_name=($result.store_name)\)"
    print $"  store_path:   ($result.store_path)"
    print $"  nar_hash:     ($result.nar_hash)"
    print $"  nar_size:     ($result.nar_size)"
    print $"  blake3:       ($result.blake3)"
    print $"  source_rev:   ($result.source_rev)"
    print $"  system:       '($result.system)"
    print $"  hosts:        ($result.hosts | str join ', ')"
    print $"  nix_calls:    0"
    print ""
    print "*-catalog.lock.ncl entries:"
    for s in $result.catalog_lock_snippets {
      print $s.snippet
    }
    print ""
    print "*-packages.json entries:"
    print ($result.packages_json_entries | to json --indent 2)
    if $write_catalog {
      print ""
      print "Updated host catalog files:"
      for u in $result.catalog_updates {
        print $"  - ($u.host): ($u.lock_file) \(keys: ($u.lock_keys_updated | str join ', ')\)"
        if ($u.packages_json_file != null) {
          print $"    ($u.packages_json_file) \(keys: ($u.packages_json_keys_updated | str join ', ')\)"
        }
      }
    }
  }
}
