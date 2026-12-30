#!/usr/bin/env nu
# Pure-Nushell Monotonic Nix-Elimination Ratchet for `onixcomputer/onix-core`.
#
# Computes and enforces all 6 Nix-elimination ratchet counters at their exact
# observed baselines (ZERO headroom — ceilings may only decrease):
#   #1 nixos_hosts          : <= 1 (only `britton-desktop` until physical cutover; 4 converged hosts locked)
#   #2 nixpkgs_roots        : per-host `nixpkgs/*` source_rev ceilings across all 5 catalog locks
#                             + #2A: 0 `nixpkgs/*` source_revs among first-party fleet packages
#   #3 nix_files_devshell   : repo-wide `.nix` files <= 511 (dead .nix audit: removed 3 orphaned files), `nix develop` in `onixos/tools/` == 0
#   #4 nix_ci_checks        : `nix build` in `onixos/tools/` == 0, `verify-onixos-pure.nu` present & zero-Nix
#   #5 nix_deploy_tools     : `nix-store` invocations in `onixos/tools/` <= 1 (legacy `parity` only)
#   #6 nix_store_prefix     : per-host `/nix/store/` store_path ceilings across all 5 catalog locks
#
# Zero Python, zero Bash/POSIX coreutils, ZERO `nix` binary invocations.

const MAX_NIXOS_HOSTS = 1
const MIN_CONVERGED_ONIXOS_HOSTS = 4
const MAX_REPO_NIX_FILES = 511
const MAX_TOOLS_NIX_DEVELOP = 0
const MAX_TOOLS_NIX_BUILD = 0
const MAX_TOOLS_NIX_STORE = 1
const MAX_TOTAL_NIXPKGS_ROOTS = 592
const MAX_TOTAL_NIX_STORE_PATHS = 573

const FIRST_PARTY_FLEET_PKGS = [
  "onix"
  "molten"
  "mantle-bin"
  "kiln-fleet"
  "noble-fleet-tcb"
]

const FLEET_HOSTS = [
  {
    name: "aspen1"
    live_os: "onixos"
    inventory: "onixos/host/aspen1-inventory.ncl"
    catalog: "onixos/host/aspen1-catalog.lock.ncl"
    max_nixpkgs_roots: 126
    max_nix_store_paths: 161
  }
  {
    name: "aspen2"
    live_os: "onixos"
    inventory: "onixos/host/inventory.ncl"
    catalog: "onixos/host/aspen2-catalog.lock.ncl"
    max_nixpkgs_roots: 112
    max_nix_store_paths: 0
  }
  {
    name: "aspen3"
    live_os: "onixos"
    inventory: "onixos/host/aspen3-inventory.ncl"
    catalog: "onixos/host/aspen3-catalog.lock.ncl"
    max_nixpkgs_roots: 145
    max_nix_store_paths: 160
  }
  {
    name: "britton-desktop"
    live_os: "nixos"
    inventory: "onixos/host/britton-desktop-inventory.ncl"
    catalog: "onixos/host/britton-desktop-catalog.lock.ncl"
    max_nixpkgs_roots: 126
    max_nix_store_paths: 164
  }
  {
    name: "britton-mac-pro"
    live_os: "onixos"
    inventory: "onixos/host/britton-mac-pro-inventory.ncl"
    catalog: "onixos/host/britton-mac-pro-catalog.lock.ncl"
    max_nixpkgs_roots: 83
    max_nix_store_paths: 88
  }
]

def find-nickel [] {
  let on_path = (which nickel | get -o 0.path)
  if ($on_path != null) and ($on_path | path exists) {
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
  error make { msg: "nickel binary not found on PATH, /mantle/store, or /nix/store" }
}

def resolve-repo-root [explicit?: string] {
  if ($explicit != null) and (($explicit | str trim) | is-not-empty) {
    return ($explicit | path expand)
  }
  let cwd = (pwd)
  if (($cwd | path join "onixos/tests.ncl") | path exists) {
    return $cwd
  }
  let script_dir = ($env.CURRENT_FILE? | default "" | path dirname)
  if ($script_dir | is-not-empty) {
    let candidate = ($script_dir | path join "../.." | path expand)
    if (($candidate | path join "onixos/tests.ncl") | path exists) {
      return $candidate
    }
  }
  error make { msg: "unable to locate onix-core repository root (pass --repo <path>)" }
}

def collect-repo-nix-files [repo: string] {
  let tracked = (
    ^git -C $repo ls-files "*.nix"
    | complete
  )
  if $tracked.exit_code != 0 {
    error make { msg: $"git ls-files failed in ($repo): ($tracked.stderr)" }
  }
  let untracked = (
    ^git -C $repo ls-files --others --exclude-standard "*.nix"
    | complete
  )
  let tracked_list = ($tracked.stdout | lines | where { |x| ($x | str trim | is-not-empty) })
  let untracked_list = if $untracked.exit_code == 0 {
    $untracked.stdout | lines | where { |x| ($x | str trim | is-not-empty) }
  } else {
    []
  }
  $tracked_list | append $untracked_list | uniq | sort
}

def scan-tools-nix-invocations [repo: string]: nothing -> record {
  let tracked_tools = (
    ^git -C $repo ls-files "onixos/tools/*"
    | complete
  )
  let untracked_tools = (
    ^git -C $repo ls-files --others --exclude-standard "onixos/tools/*"
    | complete
  )
  let files = (
    ($tracked_tools.stdout | lines)
    | append (if $untracked_tools.exit_code == 0 { $untracked_tools.stdout | lines } else { [] })
    | where { |x| ($x | str trim | is-not-empty) }
    | where { |x| $x != "onixos/tools/nix-elimination-ratchet.nu" }
    | uniq
    | sort
  )

  mut nix_build_hits = []
  mut nix_develop_hits = []
  mut nix_store_hits = []
  mut verify_pure_nix_hits = []

  for rel in $files {
    let full = ($repo | path join $rel)
    if not ($full | path exists) {
      continue
    }
    let raw = (try { open --raw $full } catch { "" })
    let file_lines = ($raw | lines | enumerate)
    for item in $file_lines {
      let line_no = ($item.index + 1)
      let trimmed = ($item.item | str trim)
      if ($trimmed | is-empty) or ($trimmed | str starts-with "#") or ($trimmed | str starts-with "//") {
        continue
      }
      let has_nb = ($trimmed =~ '(?:^|[\s;|&(`\^\[\("''=])nix\s+build(?:\s|$|["''\]\)])')
      let has_nd = ($trimmed =~ '(?:^|[\s;|&(`\^\[\("''=])nix\s+develop(?:\s|$|["''\]\)])')
      # Match actual nix-store command invocations (shell, Nushell ^nix-store, or argv ["nix-store" "--..."]),
      # without false-matching string membership guards like `"nix-store" in (...)`.
      let has_ns = (
        ($trimmed =~ '(?:^|[\s;|&(`\^\[])nix-store(?:\s|$)')
        or ($trimmed =~ '["'']nix-store["'']\s+["'']-?')
      )
      if $has_nb {
        $nix_build_hits = ($nix_build_hits | append $"($rel):($line_no)")
      }
      if $has_nd {
        $nix_develop_hits = ($nix_develop_hits | append $"($rel):($line_no)")
      }
      if $has_ns {
        $nix_store_hits = ($nix_store_hits | append $"($rel):($line_no)")
      }
      if $rel == "onixos/tools/verify-onixos-pure.nu" {
        if ($has_nb or $has_nd or $has_ns or ($trimmed =~ '(?:^|[\s;|&(`\^\[])nix\s+(?:eval|flake|run|shell|copy|hash|store)\b')) {
          $verify_pure_nix_hits = ($verify_pure_nix_hits | append $"($rel):($line_no)")
        }
      }
    }
  }

  {
    scanned_files: ($files | length)
    nix_build_count: ($nix_build_hits | length)
    nix_build_hits: $nix_build_hits
    nix_develop_count: ($nix_develop_hits | length)
    nix_develop_hits: $nix_develop_hits
    nix_store_count: ($nix_store_hits | length)
    nix_store_hits: $nix_store_hits
    verify_pure_nix_hits: $verify_pure_nix_hits
  }
}

def main [
  --repo: string   # Path to onix-core repository root (auto-detected if omitted)
  --json           # Emit structured JSON scorecard
]: nothing -> nothing {
  let t0 = (date now)
  let root = (resolve-repo-root $repo)
  let nickel = (find-nickel)

  mut failures = []
  mut per_host = {}
  mut total_packages = 0
  mut total_nixpkgs_roots = 0
  mut total_nix_store_paths = 0
  mut total_mantle_store_paths = 0
  mut first_party_violations = []
  mut invalid_store_prefixes = []
  mut nixos_host_names = []
  mut converged_onixos_host_names = []
  mut inventories_ready = true

  for h in $FLEET_HOSTS {
    if $h.live_os == "nixos" {
      $nixos_host_names = ($nixos_host_names | append $h.name)
    } else {
      $converged_onixos_host_names = ($converged_onixos_host_names | append $h.name)
    }

    let inv_path = ($root | path join $h.inventory)
    let inv_ok = if ($inv_path | path exists) {
      let inv_raw = (open --raw $inv_path)
      ($inv_raw =~ "class\\s*=\\s*'onixos") and ($inv_raw =~ "runtime\\s*=\\s*'systemd_host")
    } else {
      false
    }
    if not $inv_ok {
      $inventories_ready = false
      $failures = ($failures | append $"Ratchet #1: ($h.name) OnixOS systemd_host inventory missing or invalid: ($h.inventory)")
    }

    let lock_path = ($root | path join $h.catalog)
    if not ($lock_path | path exists) {
      $failures = ($failures | append $"Catalog lock missing for ($h.name): ($h.catalog)")
      continue
    }

    let export_res = (^$nickel export --format json $lock_path | complete)
    if $export_res.exit_code != 0 {
      $failures = ($failures | append $"Nickel export failed for ($h.catalog): ($export_res.stderr | str trim)")
      continue
    }
    let parsed = ($export_res.stdout | from json)
    let pkgs = ($parsed.packages | transpose name val)
    let pkg_count = ($pkgs | length)
    let nixpkgs_roots = ($pkgs | where { |r| ($r.val.source_rev | str starts-with "nixpkgs/") } | length)
    let nix_store_paths = ($pkgs | where { |r| ($r.val.store_path | str starts-with "/nix/store/") } | length)
    let mantle_store_paths = ($pkgs | where { |r| ($r.val.store_path | str starts-with "/mantle/store/") } | length)

    let bad_prefixes = (
      $pkgs
      | where { |r|
          (not ($r.val.store_path | str starts-with "/nix/store/")) and (not ($r.val.store_path | str starts-with "/mantle/store/"))
        }
      | each { |r| $"($h.name):($r.name)=($r.val.store_path)" }
    )
    $invalid_store_prefixes = ($invalid_store_prefixes | append $bad_prefixes)

    for fp in $FIRST_PARTY_FLEET_PKGS {
      let entry = ($parsed.packages | get -o $fp)
      if $entry == null {
        $first_party_violations = ($first_party_violations | append $"($h.name):($fp)=MISSING")
      } else if (($entry.source_rev | str trim | is-empty) or ($entry.source_rev | str starts-with "nixpkgs/")) {
        $first_party_violations = ($first_party_violations | append $"($h.name):($fp)=($entry.source_rev)")
      }
    }

    if $nixpkgs_roots > $h.max_nixpkgs_roots {
      $failures = ($failures | append $"Ratchet #2 exceeded on ($h.name): nixpkgs_roots=($nixpkgs_roots) > ceiling ($h.max_nixpkgs_roots)")
    }
    if $nix_store_paths > $h.max_nix_store_paths {
      $failures = ($failures | append $"Ratchet #6 exceeded on ($h.name): nix_store_paths=($nix_store_paths) > ceiling ($h.max_nix_store_paths)")
    }

    $total_packages = $total_packages + $pkg_count
    $total_nixpkgs_roots = $total_nixpkgs_roots + $nixpkgs_roots
    $total_nix_store_paths = $total_nix_store_paths + $nix_store_paths
    $total_mantle_store_paths = $total_mantle_store_paths + $mantle_store_paths

    $per_host = ($per_host | insert $h.name {
      live_os: $h.live_os
      onixos_inventory_ready: $inv_ok
      total_packages: $pkg_count
      nixpkgs_roots: $nixpkgs_roots
      max_nixpkgs_roots: $h.max_nixpkgs_roots
      nix_store_paths: $nix_store_paths
      max_nix_store_paths: $h.max_nix_store_paths
      mantle_store_paths: $mantle_store_paths
    })
  }

  # Ratchet #1 checks
  let nixos_hosts_count = ($nixos_host_names | length)
  let converged_count = ($converged_onixos_host_names | length)
  if $nixos_hosts_count > $MAX_NIXOS_HOSTS {
    $failures = ($failures | append $"Ratchet #1 exceeded: nixos_hosts=($nixos_hosts_count) > ceiling ($MAX_NIXOS_HOSTS)")
  }
  if $converged_count < $MIN_CONVERGED_ONIXOS_HOSTS {
    $failures = ($failures | append $"Ratchet #1 regression: converged_onixos_hosts=($converged_count) < floor ($MIN_CONVERGED_ONIXOS_HOSTS)")
  }
  for nh in $nixos_host_names {
    if $nh != "britton-desktop" {
      $failures = ($failures | append $"Ratchet #1 violation: only britton-desktop may remain NixOS, found ($nh)")
    }
  }

  # Ratchet #2 & #2A aggregate checks
  if $total_nixpkgs_roots > $MAX_TOTAL_NIXPKGS_ROOTS {
    $failures = ($failures | append $"Ratchet #2 fleet total exceeded: ($total_nixpkgs_roots) > ceiling ($MAX_TOTAL_NIXPKGS_ROOTS)")
  }
  if ($first_party_violations | is-not-empty) {
    $failures = ($failures | append $"Ratchet #2A violation: first-party packages using nixpkgs/ or missing: ($first_party_violations | str join ', ')")
  }

  # Ratchet #3, #4, #5 repo & tools scans
  let nix_files = (collect-repo-nix-files $root)
  let repo_nix_file_count = ($nix_files | length)
  if $repo_nix_file_count > $MAX_REPO_NIX_FILES {
    $failures = ($failures | append $"Ratchet #3 exceeded: repo .nix files=($repo_nix_file_count) > ceiling ($MAX_REPO_NIX_FILES)")
  }

  let tools_scan = (scan-tools-nix-invocations $root)
  if $tools_scan.nix_develop_count > $MAX_TOOLS_NIX_DEVELOP {
    $failures = ($failures | append $"Ratchet #3 exceeded: nix develop in onixos/tools/=($tools_scan.nix_develop_count) > ceiling ($MAX_TOOLS_NIX_DEVELOP) [($tools_scan.nix_develop_hits | str join ', ')]")
  }
  if $tools_scan.nix_build_count > $MAX_TOOLS_NIX_BUILD {
    $failures = ($failures | append $"Ratchet #4 exceeded: nix build in onixos/tools/=($tools_scan.nix_build_count) > ceiling ($MAX_TOOLS_NIX_BUILD) [($tools_scan.nix_build_hits | str join ', ')]")
  }
  let verify_pure_path = ($root | path join "onixos/tools/verify-onixos-pure.nu")
  let verify_pure_exists = ($verify_pure_path | path exists)
  if not $verify_pure_exists {
    $failures = ($failures | append "Ratchet #4 violation: onixos/tools/verify-onixos-pure.nu is missing")
  }
  if ($tools_scan.verify_pure_nix_hits | is-not-empty) {
    $failures = ($failures | append $"Ratchet #4 violation: verify-onixos-pure.nu invokes nix at ($tools_scan.verify_pure_nix_hits | str join ', ')")
  }
  if $tools_scan.nix_store_count > $MAX_TOOLS_NIX_STORE {
    $failures = ($failures | append $"Ratchet #5 exceeded: nix-store in onixos/tools/=($tools_scan.nix_store_count) > ceiling ($MAX_TOOLS_NIX_STORE) [($tools_scan.nix_store_hits | str join ', ')]")
  }

  # Ratchet #6 aggregate checks
  if $total_nix_store_paths > $MAX_TOTAL_NIX_STORE_PATHS {
    $failures = ($failures | append $"Ratchet #6 fleet total exceeded: ($total_nix_store_paths) > ceiling ($MAX_TOTAL_NIX_STORE_PATHS)")
  }
  if ($invalid_store_prefixes | is-not-empty) {
    $failures = ($failures | append $"Ratchet #6 violation: invalid store_path prefix: ($invalid_store_prefixes | str join ', ')")
  }

  let elapsed_ms = ((((date now) - $t0) / 1ms) | math round --precision 2)
  let passed = ($failures | is-empty)

  let report = {
    schema: "onixos.nix-elimination-ratchet.v1"
    repo: $root
    nickel_bin: $nickel
    nix_invocations: 0
    elapsed_ms: $elapsed_ms
    passed: $passed
    ratchets: {
      r1_nixos_hosts: {
        current: $nixos_hosts_count
        ceiling: $MAX_NIXOS_HOSTS
        converged_onixos_hosts: $converged_count
        min_converged_onixos_hosts: $MIN_CONVERGED_ONIXOS_HOSTS
        nixos_host_names: $nixos_host_names
        converged_onixos_host_names: $converged_onixos_host_names
        inventories_ready: $inventories_ready
        passed: (($nixos_hosts_count <= $MAX_NIXOS_HOSTS) and ($converged_count >= $MIN_CONVERGED_ONIXOS_HOSTS) and $inventories_ready)
      }
      r2_nixpkgs_roots: {
        fleet_total: $total_nixpkgs_roots
        ceiling: $MAX_TOTAL_NIXPKGS_ROOTS
        first_party_violations: ($first_party_violations | length)
        first_party_packages_checked: $FIRST_PARTY_FLEET_PKGS
        passed: (($total_nixpkgs_roots <= $MAX_TOTAL_NIXPKGS_ROOTS) and ($first_party_violations | is-empty))
      }
      r3_nix_files_and_devshell: {
        repo_nix_files: $repo_nix_file_count
        repo_nix_files_ceiling: $MAX_REPO_NIX_FILES
        tools_nix_develop: $tools_scan.nix_develop_count
        tools_nix_develop_ceiling: $MAX_TOOLS_NIX_DEVELOP
        passed: (($repo_nix_file_count <= $MAX_REPO_NIX_FILES) and ($tools_scan.nix_develop_count <= $MAX_TOOLS_NIX_DEVELOP))
      }
      r4_nix_ci_checks: {
        tools_nix_build: $tools_scan.nix_build_count
        tools_nix_build_ceiling: $MAX_TOOLS_NIX_BUILD
        verify_onixos_pure_exists: $verify_pure_exists
        verify_onixos_pure_nix_invocations: ($tools_scan.verify_pure_nix_hits | length)
        passed: (($tools_scan.nix_build_count <= $MAX_TOOLS_NIX_BUILD) and $verify_pure_exists and ($tools_scan.verify_pure_nix_hits | is-empty))
      }
      r5_nix_deploy_tools: {
        tools_nix_store: $tools_scan.nix_store_count
        tools_nix_store_ceiling: $MAX_TOOLS_NIX_STORE
        tools_nix_store_hits: $tools_scan.nix_store_hits
        tools_files_scanned: $tools_scan.scanned_files
        passed: ($tools_scan.nix_store_count <= $MAX_TOOLS_NIX_STORE)
      }
      r6_nix_store_prefix: {
        fleet_total_nix_store: $total_nix_store_paths
        ceiling: $MAX_TOTAL_NIX_STORE_PATHS
        fleet_total_mantle_store: $total_mantle_store_paths
        fleet_total_packages: $total_packages
        invalid_store_prefixes: ($invalid_store_prefixes | length)
        passed: (($total_nix_store_paths <= $MAX_TOTAL_NIX_STORE_PATHS) and ($invalid_store_prefixes | is-empty))
      }
    }
    per_host: $per_host
    failures: $failures
  }

  if $json {
    print ($report | to json)
  } else {
    print $"=== OnixOS Nix-Elimination Monotonic Ratchet \(($elapsed_ms) ms, nix_invocations=0\) ==="
    print $"  #1 nixos_hosts         : ($nixos_hosts_count) <= ($MAX_NIXOS_HOSTS) \(converged OnixOS: ($converged_count)/5 — ($converged_onixos_host_names | str join ', '); remaining NixOS: ($nixos_host_names | str join ', ')\)"
    print $"  #2 nixpkgs_roots       : ($total_nixpkgs_roots) <= ($MAX_TOTAL_NIXPKGS_ROOTS) \(first-party nixpkgs violations: ($first_party_violations | length)/0\)"
    for h in $FLEET_HOSTS {
      let row = ($per_host | get $h.name)
      print $"     - ($h.name): nixpkgs=($row.nixpkgs_roots)/($row.max_nixpkgs_roots), /nix/store=($row.nix_store_paths)/($row.max_nix_store_paths), /mantle/store=($row.mantle_store_paths), total=($row.total_packages)"
    }
    print $"  #3 .nix / nix develop  : .nix files=($repo_nix_file_count) <= ($MAX_REPO_NIX_FILES), tools nix develop=($tools_scan.nix_develop_count) <= ($MAX_TOOLS_NIX_DEVELOP)"
    print $"  #4 CI / nix build      : tools nix build=($tools_scan.nix_build_count) <= ($MAX_TOOLS_NIX_BUILD), verify-onixos-pure.nu=($verify_pure_exists)"
    print $"  #5 tools nix-store     : ($tools_scan.nix_store_count) <= ($MAX_TOOLS_NIX_STORE) \(($tools_scan.nix_store_hits | str join ', ')\)"
    print $"  #6 /nix/store prefix   : ($total_nix_store_paths) <= ($MAX_TOTAL_NIX_STORE_PATHS) \(/mantle/store=($total_mantle_store_paths)\)"
    if $passed {
      print "VERDICT: PASS (6/6 Nix-elimination ratchets locked)"
    } else {
      print "VERDICT: FAIL"
      for f in $failures {
        print $"  FAIL: ($f)"
      }
    }
  }

  if not $passed {
    exit 1
  }
}
