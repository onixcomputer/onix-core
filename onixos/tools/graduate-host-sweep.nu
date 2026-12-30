#!/usr/bin/env nu
# Pure-Nushell Fleet `/mantle/store` Graduation Sweep Tool for OnixOS.
#
# Wraps `onixos/tools/graduate-mantle-store.nu --relocation-mode prefix` (with
# automatic TPM2 `MANTLEPROV01` stamping whenever `/dev/tpmrm0` exists) to
# batch-graduate remaining `/nix/store` packages on a target OnixOS host
# (`aspen3`, `aspen1`, or `britton-mac-pro`).
#
# When `--update-locks` is passed (live mode only), atomically updates:
#   1. `onixos/host/<host>-catalog.lock.ncl`
#   2. `onixos/host/<host>-packages.json`
#   3. `onixos/tools/nix-elimination-ratchet.nu` (`max_nix_store_paths` and
#      `MAX_TOTAL_NIX_STORE_PATHS` tightened with ZERO headroom)
# STRICTLY and ONLY for packages whose graduation + `0` `/nix/store` ELF refs +
# direct kernel `execve` smoke test ALL passed!
#
# Zero Python, zero Bash/POSIX shell scripts, ZERO `patchelf`, ZERO Nix commands.

const SCHEMA_VERSION = "onixos.graduate-host-sweep.v1"

const ALLOWED_SWEEP_HOSTS = [
  "aspen3"
  "aspen1"
  "britton-mac-pro"
]

const FORBIDDEN_PACKAGES = [
  "nix"
  "nix-daemon"
  "nix-store"
]

# Non-userspace / kernel / firmware / legacy-HM packages excluded by default
# under `--all-eligible` (may still be explicitly passed via `--packages` if valid).
const DEFAULT_NON_ELIGIBLE_PACKAGES = [
  "linux-firmware"
  "microcode-amd"
  "microcode-intel"
  "apple-silicon-vendorfw"
  "home-manager-activation"
  "home-manager-profile"
]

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

def validate-pkg-key [pkg: string] {
  let trimmed = ($pkg | str trim)
  if ($trimmed | is-empty) {
    fail "empty package key is not allowed"
  }
  if ($trimmed | str contains "/") or ($trimmed | str contains "..") or ($trimmed | str contains "\\") {
    fail $"invalid package key '($trimmed)': path traversal forbidden"
  }
  if not ($trimmed =~ '^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$') {
    fail $"invalid package key '($trimmed)': must match ^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$"
  }
  if ($trimmed in $FORBIDDEN_PACKAGES) {
    fail $"forbidden package key '($trimmed)': cannot graduate legacy Nix toolchain packages"
  }
}

def parse-csv [raw: string]: nothing -> list<string> {
  if ($raw | str trim | is-empty) {
    return []
  }
  $raw
  | split row ","
  | each { |x| $x | str trim }
  | where { |x| $x | is-not-empty }
  | uniq
}

def resolve-repo-root [explicit: string]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    return ($explicit | str trim | path expand)
  }
  let cwd = (pwd)
  if (($cwd | path join "onixos/tools/graduate-mantle-store.nu") | path exists) {
    return $cwd
  }
  let script_dir = ($env.FILE_PWD? | default ($env.CURRENT_FILE? | default "" | path dirname))
  if ($script_dir | is-not-empty) {
    let candidate = ($script_dir | path join "../.." | path expand)
    if (($candidate | path join "onixos/tools/graduate-mantle-store.nu") | path exists) {
      return $candidate
    }
  }
  $cwd
}

def probe-mantle-eval [bin_path: string]: nothing -> bool {
  if ($bin_path | is-empty) or (not ($bin_path | path exists)) {
    return false
  }
  let res = (try { ^$bin_path eval --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
  let help = $"($res.stdout)\n($res.stderr)"
  ($res.exit_code == 0) and ($help | str contains "--receipt") and ($help | str contains "--cache-dir")
}

def find-mantle [explicit: string]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if not ($p | path exists) {
      fail $"explicit --mantle-bin does not exist: ($p)"
    }
    return $p
  }
  let env_bin = ($env.MANTLE_BIN? | default "" | str trim)
  if ($env_bin | is-not-empty) and ($env_bin | path exists) {
    return ($env_bin | path expand)
  }
  let on_path = (which mantle | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let sw_bin = "/run/current-system/sw/bin/mantle"
  if ($sw_bin | path exists) {
    return $sw_bin
  }
  let hits = (
    (try { glob "/mantle/store/*-mantle-*/bin/mantle" | sort | reverse } catch { [] })
    | append (try { glob "/nix/store/*-mantle-*/bin/mantle" | sort | reverse } catch { [] })
  )
  if ($hits | is-not-empty) {
    return ($hits | first)
  }
  ""
}

def find-nickel [explicit: string]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if not ($p | path exists) {
      fail $"explicit --nickel-bin does not exist: ($p)"
    }
    return $p
  }
  let on_path = (which nickel | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let mantle_hits = (try { glob "/mantle/store/*-nickel-*/bin/nickel" | sort } catch { [] })
  if ($mantle_hits | is-not-empty) {
    return ($mantle_hits | last)
  }
  let nix_hits = (try { glob "/nix/store/*-nickel-*/bin/nickel" | sort } catch { [] })
  if ($nix_hits | is-not-empty) {
    let ranked = (
      $nix_hits
      | each { |p|
          let m = ($p | parse -r 'nickel-(?<ver>[0-9]+\.[0-9]+\.[0-9]+)')
          let ver = if ($m | is-not-empty) { $m.0.ver } else { "0.0.0" }
          { path: $p, ver: $ver }
        }
      | sort-by ver path
    )
    return ($ranked | last | get path)
  }
  ""
}

def export-ncl-json [ncl_path: string, mantle_bin: string, nickel_bin: string]: nothing -> record {
  if ($mantle_bin | is-not-empty) and (probe-mantle-eval $mantle_bin) {
    let cache_dir = ($env.XDG_CACHE_HOME? | default ($env.HOME? | default "/tmp" | path join ".cache") | path join "mantle/nickel-eval-v1")
    mkdir $cache_dir
    let res = (^$mantle_bin eval $ncl_path --cache-dir $cache_dir --receipt | complete)
    if $res.exit_code == 0 {
      let receipt = (try { $res.stdout | from json } catch { null })
      if ($receipt != null) and (($receipt | get -o value) != null) {
        return ($receipt | get value)
      }
    }
  }
  if ($nickel_bin | is-not-empty) {
    let res = (^$nickel_bin export --format json $ncl_path | complete)
    if $res.exit_code != 0 {
      fail $"nickel export failed for ($ncl_path): ($res.stderr | str trim)"
    }
    return ($res.stdout | from json)
  }
  fail $"unable to evaluate ($ncl_path): neither mantle eval nor nickel found"
}

def detect-tpm2-stamping []: nothing -> record<hw_kind: string, tpm2_device_present: bool, provenance_magic: string> {
  if ("/dev/tpmrm0" | path exists) {
    {
      hw_kind: "tpm2"
      tpm2_device_present: true
      provenance_magic: "MANTLEPROV01"
    }
  } else if ("/proc/device-tree/compatible" | path exists) {
    {
      hw_kind: "apple_m1n1"
      tpm2_device_present: false
      provenance_magic: "MANTLEPROV01"
    }
  } else {
    {
      hw_kind: "software_ephemeral"
      tpm2_device_present: false
      provenance_magic: "MANTLEPROV01"
    }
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
  let outputs_str = ($entry.outputs | each { |o| $"\"($o)\"" } | str join ", ")
  $"    ($k) = {\n      store_path = \"($entry.store_path)\",\n      blake3 = \"($entry.blake3)\",\n      system = '($entry.system),\n      source_rev = \"($entry.source_rev)\",\n      nar_hash = \"($entry.nar_hash)\",\n      outputs = [($outputs_str)],\n    },"
}

def verify-graduated-entry-passed [entry: record, dest_store_norm: string]: nothing -> record<ok: bool, reason: string> {
  let sp = ($entry.relocated_store_path? | default "")
  let b3 = ($entry.blake3? | default "")
  let nh = ($entry.nar_hash? | default "")
  let nix_refs = ($entry.nix_elf_refs_remaining? | default (-1))
  let exec_checks = ($entry.exec_checks? | default [])

  if not ($sp | str starts-with $"($dest_store_norm)/") {
    return { ok: false, reason: $"relocated_store_path '($sp)' does not start with '($dest_store_norm)/'" }
  }
  if not ($b3 =~ '^[0-9a-f]{64}$') {
    return { ok: false, reason: $"invalid blake3 '($b3)'" }
  }
  if not ($nh =~ '^sha256-[A-Za-z0-9+/=]+$') {
    return { ok: false, reason: $"invalid nar_hash '($nh)'" }
  }
  if $nix_refs != 0 {
    return { ok: false, reason: $"nix_elf_refs_remaining=($nix_refs) != 0" }
  }
  for c in $exec_checks {
    if ($c.ok? | default false) != true {
      return { ok: false, reason: $"smoke test failed for ($c.binary? | default 'unknown')" }
    }
    if ($c.exec_mode? | default "") != "direct-kernel-execve" {
      return { ok: false, reason: $"smoke test exec_mode '($c.exec_mode? | default '')' != 'direct-kernel-execve'" }
    }
  }
  { ok: true, reason: "" }
}

def atomic-update-host-locks [
  repo_root: string
  host: string
  passed_entries: list<record>
  mantle_bin: string
  nickel_bin: string
]: nothing -> record {
  let host_dir = ($repo_root | path join "onixos/host")
  let lock_path = ($host_dir | path join $"($host)-catalog.lock.ncl")
  let pkg_json_path = ($host_dir | path join $"($host)-packages.json")
  let ratchet_path = ($repo_root | path join "onixos/tools/nix-elimination-ratchet.nu")

  let current_lock = (export-ncl-json $lock_path $mantle_bin $nickel_bin)
  let raw_lines = (open --raw $lock_path | lines)
  let header_lines = ($raw_lines | take while { |line| ($line | str trim) != "{" })
  let lock_header = ($header_lines | str join "\n")

  mut next_lock_pkgs = $current_lock.packages
  mut updated_keys = []
  for e in $passed_entries {
    let k = $e.package_key
    let patch = {
      store_path: $e.relocated_store_path
      blake3: $e.blake3
      system: $e.system
      source_rev: $e.source_rev
      nar_hash: $e.nar_hash
      outputs: $e.outputs
    }
    $next_lock_pkgs = ($next_lock_pkgs | upsert $k $patch)
    $updated_keys = ($updated_keys | append $k)
  }

  let final_lock_pkgs = $next_lock_pkgs
  let lock_body = (
    $final_lock_pkgs
    | columns
    | sort
    | each { |k| render-lock-entry $k ($final_lock_pkgs | get $k) }
    | str join "\n"
  )
  let prefix_block = if ($lock_header | is-empty) { "" } else { $"($lock_header)\n" }
  let next_lock_text = $"($prefix_block){\n  schema_version = ($current_lock.schema_version),\n  system = '($current_lock.system),\n  packages = {\n($lock_body)\n  },\n}\n"

  let nonce = (random uuid)
  let tmp_lock = ($host_dir | path join $".($host)-catalog.lock.ncl.($nonce).tmp")
  let tmp_idx = ($host_dir | path join $".($host)-packages.json.($nonce).tmp")
  let tmp_ratchet = (($ratchet_path | path dirname) | path join $".nix-elimination-ratchet.nu.($nonce).tmp")

  # Two-phase staging: write and strictly validate ALL 3 temp files before
  # executing any rename so a validation failure never leaves partial state.
  try {
    # Phase 1a: stage and Nickel-validate <host>-catalog.lock.ncl
    $next_lock_text | save -f $tmp_lock
    let verified_lock = (export-ncl-json $tmp_lock $mantle_bin $nickel_bin)

    # Phase 1b: stage and JSON-validate <host>-packages.json (when applicable)
    mut pkg_json_updated_keys = []
    mut has_tmp_idx = false
    if ($pkg_json_path | path exists) {
      let current_idx = (open --raw $pkg_json_path | from json)
      let existing_cols = ($current_idx.packages | columns)
      mut next_idx_pkgs = $current_idx.packages
      for e in $passed_entries {
        if ($e.package_key in $existing_cols) {
          $next_idx_pkgs = ($next_idx_pkgs | upsert $e.package_key $e.relocated_store_path)
          $pkg_json_updated_keys = ($pkg_json_updated_keys | append $e.package_key)
        }
      }
      if ($pkg_json_updated_keys | is-not-empty) {
        mut sorted_pkgs = {}
        for k in ($next_idx_pkgs | columns | sort) {
          $sorted_pkgs = ($sorted_pkgs | insert $k ($next_idx_pkgs | get $k))
        }
        let next_idx_doc = {
          caches: $current_idx.caches
          packages: $sorted_pkgs
          schema: ($current_idx.schema? | default "onixos-host-package-index-v1")
        }
        $"($next_idx_doc | to json --indent 2)\n" | save -f $tmp_idx
        let _ = (open --raw $tmp_idx | from json)
        $has_tmp_idx = true
      }
    }

    # Phase 1c: compute exact post-update /nix/store counts using $verified_lock
    # in-memory for $host and on-disk locks for the other 4 fleet hosts, then
    # stage and ide-check onixos/tools/nix-elimination-ratchet.nu.
    let new_host_nix_paths = (
      $verified_lock.packages
      | transpose name val
      | where { |r| ($r.val.store_path | str starts-with "/nix/store/") }
      | length
    )

    let fleet_hosts = ["aspen1", "aspen2", "aspen3", "britton-desktop", "britton-mac-pro"]
    mut new_fleet_nix_paths = 0
    for fh in $fleet_hosts {
      let fl_doc = if $fh == $host {
        $verified_lock
      } else {
        export-ncl-json ($host_dir | path join $"($fh)-catalog.lock.ncl") $mantle_bin $nickel_bin
      }
      let cnt = (
        $fl_doc.packages
        | transpose name val
        | where { |r| ($r.val.store_path | str starts-with "/nix/store/") }
        | length
      )
      $new_fleet_nix_paths = $new_fleet_nix_paths + $cnt
    }

    let ratchet_lines = (open --raw $ratchet_path | lines)
    mut in_host_block = false
    mut host_line_updated = false
    mut total_line_updated = false
    mut out_lines = []

    for line in $ratchet_lines {
      mut next_line = $line
      if ($line =~ '^const MAX_TOTAL_NIX_STORE_PATHS\s*=\s*[0-9]+') {
        $next_line = $"const MAX_TOTAL_NIX_STORE_PATHS = ($new_fleet_nix_paths)"
        $total_line_updated = true
      } else if ($line | str trim) == $"name: \"($host)\"" {
        $in_host_block = true
      } else if $in_host_block and ($line =~ '^\s*max_nix_store_paths:\s*[0-9]+') {
        $next_line = $"    max_nix_store_paths: ($new_host_nix_paths)"
        $host_line_updated = true
        $in_host_block = false
      } else if $in_host_block and (($line | str trim) == "}") {
        $in_host_block = false
      }
      $out_lines = ($out_lines | append $next_line)
    }

    if (not $host_line_updated) or (not $total_line_updated) {
      fail $"failed to locate ratchet ceilings for host '($host)' in ($ratchet_path)"
    }

    (($out_lines | str join "\n") + "\n") | save -f $tmp_ratchet
    let chk = (^nu --ide-check 50 $tmp_ratchet | complete)
    let diags = ($chk.stdout | lines | where { |l| $l | str contains '"type":"diagnostic"' })
    if ($chk.exit_code != 0) or ($diags | is-not-empty) {
      fail $"staged ($ratchet_path) failed nu --ide-check: ($diags | str join '; ') ($chk.stderr)"
    }

    # Phase 2: all 3 staged files validated cleanly — commit renames together.
    mv -f $tmp_lock $lock_path
    if $has_tmp_idx {
      mv -f $tmp_idx $pkg_json_path
    }
    mv -f $tmp_ratchet $ratchet_path

    {
      lock_file: $lock_path
      packages_json_file: $pkg_json_path
      ratchet_file: $ratchet_path
      updated_lock_keys: $updated_keys
      updated_packages_json_keys: $pkg_json_updated_keys
      new_host_nix_store_paths: $new_host_nix_paths
      new_fleet_total_nix_store_paths: $new_fleet_nix_paths
    }
  } catch { |err|
    for tmp in [$tmp_lock, $tmp_idx, $tmp_ratchet] {
      if ($tmp | path exists) {
        try { rm -f $tmp }
      }
    }
    fail $"atomic lock update aborted before commit (zero files modified): ($err.msg)"
  }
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
  --host: string = ""                                # Target OnixOS host: aspen3, aspen1, or britton-mac-pro
  --packages: string = ""                            # CSV of catalog package keys to graduate
  --all-eligible                                     # Sweep all remaining eligible /nix/store/ packages on --host
  --exclude: string = ""                             # CSV of catalog package keys to skip
  --dry-run                                          # Resolve sweep cohort & emit plan JSON without mutating store or locks
  --update-locks                                     # Atomically update catalog.lock.ncl, packages.json, and nix-elimination-ratchet.nu for verified passes
  --dest-store: string = "/mantle/store"             # Destination Mantle store prefix (/nix/store forbidden)
  --state-dir: string = "/var/lib/kiln-mantle/state" # Mantle store state directory
  --signing-key-file: string = ""                    # Optional Ed25519 key for provenance stamping
  --repo: string = ""                                # Optional onix-core repository root override
  --mantle-bin: string = ""                          # Optional explicit pure-Rust mantle binary path
  --nickel-bin: string = ""                          # Optional explicit nickel binary path
  --report-out: string = ""                          # Optional atomic JSON report output path
  --json                                             # Emit structured JSON report
]: nothing -> nothing {
  let t0 = (date now)

  let host_norm = ($host | str trim)
  if not ($host_norm in $ALLOWED_SWEEP_HOSTS) {
    fail $"--host must be one of ($ALLOWED_SWEEP_HOSTS | str join ', ') (got '($host_norm)')"
  }

  let dest_store_norm = (normalize-abs-path $dest_store "--dest-store")
  if ($dest_store_norm == "/nix/store") or ($dest_store_norm | str starts-with "/nix/store/") {
    fail $"--dest-store must not target /nix/store: ($dest_store_norm)"
  }
  let state_dir_norm = (normalize-abs-path $state_dir "--state-dir")

  let explicit_pkgs = (parse-csv $packages)
  let exclude_pkgs = (parse-csv $exclude)
  for p in $explicit_pkgs { validate-pkg-key $p }
  for p in $exclude_pkgs { validate-pkg-key $p }

  if ($explicit_pkgs | is-not-empty) and $all_eligible {
    fail "mutually exclusive flags: pass either --packages <csv> or --all-eligible, not both"
  }
  if (not $dry_run) and ($explicit_pkgs | is-empty) and (not $all_eligible) {
    fail "live sweep requires either --packages <csv> or --all-eligible (or pass --dry-run to preview eligible packages)"
  }

  let repo_root = (resolve-repo-root $repo)
  let graduate_script = ($repo_root | path join "onixos/tools/graduate-mantle-store.nu")
  if not ($graduate_script | path exists) {
    fail $"missing graduation pipeline script: ($graduate_script)"
  }
  let lock_path = ($repo_root | path join "onixos/host" $"($host_norm)-catalog.lock.ncl")
  let pkg_json_path = ($repo_root | path join "onixos/host" $"($host_norm)-packages.json")
  if not ($lock_path | path exists) {
    fail $"missing host catalog lock: ($lock_path)"
  }

  let mantle_bin = (find-mantle $mantle_bin)
  let nickel_bin = (find-nickel $nickel_bin)
  let lock_doc = (export-ncl-json $lock_path $mantle_bin $nickel_bin)
  let pkg_rows = ($lock_doc.packages | transpose name val | sort-by name)

  let initial_nix_rows = ($pkg_rows | where { |r| ($r.val.store_path | str starts-with "/nix/store/") })
  let initial_mantle_rows = ($pkg_rows | where { |r| ($r.val.store_path | str starts-with "/mantle/store/") })

  mut selected_keys = []
  mut skipped_already_mantle = []
  mut skipped_excluded = []

  if ($explicit_pkgs | is-not-empty) {
    for k in $explicit_pkgs {
      if ($k in $exclude_pkgs) {
        $skipped_excluded = ($skipped_excluded | append $k)
        continue
      }
      let entry = ($lock_doc.packages | get -o $k)
      if $entry == null {
        fail $"package key '($k)' not found in ($lock_path)"
      }
      if ($entry.store_path | str starts-with $"($dest_store_norm)/") {
        $skipped_already_mantle = ($skipped_already_mantle | append $k)
      } else {
        $selected_keys = ($selected_keys | append $k)
      }
    }
  } else {
    for row in $initial_nix_rows {
      let k = $row.name
      if ($k in $FORBIDDEN_PACKAGES) or ($k in $DEFAULT_NON_ELIGIBLE_PACKAGES) or ($k in $exclude_pkgs) {
        $skipped_excluded = ($skipped_excluded | append $k)
      } else {
        $selected_keys = ($selected_keys | append $k)
      }
    }
  }

  let tpm_info = (detect-tpm2-stamping)
  let initial_nix_count = ($initial_nix_rows | length)
  let initial_mantle_count = ($initial_mantle_rows | length)

  if $dry_run {
    let planned_rows = (
      $selected_keys
      | each { |k|
          let e = ($lock_doc.packages | get $k)
          {
            package_key: $k
            source_store_path: $e.store_path
            source_rev: $e.source_rev
            source_exists_locally: ($e.store_path | path exists)
          }
        }
    )
    let elapsed_ms = ((((date now) - $t0) / 1ms) | math round --precision 2)
    let report = {
      schema: $SCHEMA_VERSION
      mode: "dry-run"
      host: $host_norm
      system: ($lock_doc.system? | default "X86_64Linux")
      catalog_lock: $lock_path
      packages_json: $pkg_json_path
      dest_store: $dest_store_norm
      state_dir: $state_dir_norm
      relocation_mode: "prefix"
      stamp_hw_kind: $tpm_info.hw_kind
      tpm2_device_present: $tpm_info.tpm2_device_present
      provenance_magic: $tpm_info.provenance_magic
      update_locks_requested: $update_locks
      locks_updated: false
      nix_invocations: 0
      patchelf_invocations: 0
      elapsed_ms: $elapsed_ms
      counts: {
        total_catalog_packages: ($pkg_rows | length)
        initial_nix_store_paths: $initial_nix_count
        initial_mantle_store_paths: $initial_mantle_count
        eligible_selected_count: ($selected_keys | length)
        projected_nix_store_paths_if_all_pass: ($initial_nix_count - ($selected_keys | length))
        skipped_already_mantle_count: ($skipped_already_mantle | length)
        skipped_excluded_count: ($skipped_excluded | length)
      }
      selected_packages: $selected_keys
      skipped_already_mantle: $skipped_already_mantle
      skipped_excluded: $skipped_excluded
      plan: $planned_rows
    }
    let out_json = (($report | to json --indent 2) + "\n")
    if ($report_out | str trim | is-not-empty) {
      write-atomic-json (normalize-abs-path $report_out "--report-out") $out_json
    }
    if $json {
      print $out_json
    } else {
      print $"=== Fleet Graduation Sweep [dry-run] for ($host_norm) \(($elapsed_ms) ms, nix_invocations=0\) ==="
      print $"  relocation_mode : prefix \(stamp_hw_kind=($tpm_info.hw_kind), tpm2=($tpm_info.tpm2_device_present), magic=($tpm_info.provenance_magic)\)"
      print $"  catalog paths   : /nix/store=($initial_nix_count), /mantle/store=($initial_mantle_count), total=($pkg_rows | length)"
      print $"  sweep selected  : ($selected_keys | length) eligible \(excluded=($skipped_excluded | length), already_mantle=($skipped_already_mantle | length)\)"
      print $"  projected /nix  : ($initial_nix_count) -> ($initial_nix_count - ($selected_keys | length))"
    }
    return
  }

  # Live sweep mode: graduate each package via `graduate-mantle-store.nu --relocation-mode prefix`
  # isolating failures per package so passing packages can still be verified & locked cleanly.
  mut passed_entries = []
  mut failed_packages = []

  for pkg_key in $selected_keys {
    mut grad_args = [
      $graduate_script
      $pkg_key
      "--host" $host_norm
      "--repo" $repo_root
      "--dest-store" $dest_store_norm
      "--state-dir" $state_dir_norm
      "--relocation-mode" "prefix"
      "--json"
    ]
    if ($mantle_bin | is-not-empty) {
      $grad_args = ($grad_args | append ["--mantle-bin", $mantle_bin])
    }
    if ($signing_key_file | str trim | is-not-empty) {
      $grad_args = ($grad_args | append ["--signing-key-file", (normalize-abs-path $signing_key_file "--signing-key-file")])
    }

    let run_res = (^nu ...$grad_args | complete)
    if $run_res.exit_code != 0 {
      $failed_packages = ($failed_packages | append {
        package_key: $pkg_key
        stage: "graduate"
        reason: ($run_res.stderr | str trim)
      })
      continue
    }

    let parsed = (try { $run_res.stdout | from json } catch { null })
    if $parsed == null {
      $failed_packages = ($failed_packages | append {
        package_key: $pkg_key
        stage: "parse_report"
        reason: "graduate-mantle-store.nu emitted non-JSON stdout"
      })
      continue
    }

    let entry = ($parsed.graduated? | default [] | get -o 0)
    if $entry == null {
      $failed_packages = ($failed_packages | append {
        package_key: $pkg_key
        stage: "missing_entry"
        reason: "graduation report missing graduated[0] entry"
      })
      continue
    }

    let check = (verify-graduated-entry-passed $entry $dest_store_norm)
    if not $check.ok {
      $failed_packages = ($failed_packages | append {
        package_key: $pkg_key
        stage: "post_verify"
        reason: $check.reason
      })
      continue
    }

    $passed_entries = ($passed_entries | append $entry)
  }

  mut lock_update_result: any = null
  if $update_locks and ($passed_entries | is-not-empty) {
    $lock_update_result = (atomic-update-host-locks $repo_root $host_norm $passed_entries $mantle_bin $nickel_bin)
  }

  let elapsed_ms = ((((date now) - $t0) / 1ms) | math round --precision 2)
  let passed_keys = ($passed_entries | each { |e| $e.package_key })
  let report = {
    schema: $SCHEMA_VERSION
    mode: "apply"
    host: $host_norm
    system: ($lock_doc.system? | default "X86_64Linux")
    catalog_lock: $lock_path
    packages_json: $pkg_json_path
    dest_store: $dest_store_norm
    state_dir: $state_dir_norm
    relocation_mode: "prefix"
    stamp_hw_kind: $tpm_info.hw_kind
    tpm2_device_present: $tpm_info.tpm2_device_present
    provenance_magic: $tpm_info.provenance_magic
    update_locks_requested: $update_locks
    locks_updated: ($lock_update_result != null)
    nix_invocations: 0
    patchelf_invocations: 0
    elapsed_ms: $elapsed_ms
    summary: {
      selected_count: ($selected_keys | length)
      passed_count: ($passed_entries | length)
      failed_count: ($failed_packages | length)
      skipped_already_mantle_count: ($skipped_already_mantle | length)
      skipped_excluded_count: ($skipped_excluded | length)
    }
    passed_packages: $passed_keys
    failed_packages: $failed_packages
    lock_update: $lock_update_result
  }

  let out_json = (($report | to json --indent 2) + "\n")
  if ($report_out | str trim | is-not-empty) {
    write-atomic-json (normalize-abs-path $report_out "--report-out") $out_json
  }
  if $json {
    print $out_json
  } else {
    print $"=== Fleet Graduation Sweep [apply] for ($host_norm) \(($elapsed_ms) ms, nix_invocations=0\) ==="
    print $"  passed : ($passed_entries | length)/($selected_keys | length)"
    print $"  failed : ($failed_packages | length)"
    if $lock_update_result != null {
      print $"  locks  : updated ($lock_update_result.updated_lock_keys | length) keys; ($host_norm) /nix/store=($lock_update_result.new_host_nix_store_paths), fleet total=($lock_update_result.new_fleet_total_nix_store_paths)"
    }
  }

  if ($failed_packages | is-not-empty) and ($passed_entries | is-empty) {
    exit 1
  }
}
