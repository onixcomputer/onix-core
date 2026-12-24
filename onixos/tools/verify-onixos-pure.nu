#!/usr/bin/env nu
# Pure-Nickel + Nushell replacement for `.#checks.x86_64-linux.onixos-services` (Ratchet #4).
#
# Evaluates `onixos/tests.ncl` directly via `nickel export --format json` (exact
# eager evaluation parity with `flake-outputs/_onixos-checks.nix`) and runs
# `onixos/tools/nix-elimination-ratchet.nu` — ZERO `nix` binary invoked!
#
# Zero Python, zero Bash/POSIX coreutils, zero Nix daemon/evaluator calls.

def find-nickel [explicit?: string] {
  if ($explicit != null) and (($explicit | str trim) | is-not-empty) {
    let p = ($explicit | path expand)
    if ($p | path exists) {
      return $p
    }
    error make { msg: $"explicit --nickel path does not exist: ($p)" }
  }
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
    # Prefer the highest nickel version (e.g. nickel-1.18.0 over 1.16.0)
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

def is-compatible-onixos-lib [lib_dir: string] {
  let onix_ncl = ($lib_dir | path join "onix.ncl")
  let testing_ncl = ($lib_dir | path join "testing.ncl")
  if (not ($onix_ncl | path exists)) or (not ($testing_ncl | path exists)) {
    return false
  }
  let testing_raw = (try { open --raw $testing_ncl } catch { "" })
  $testing_raw | str contains "package_paths"
}

def resolve-onixos-lib-dir [explicit?: string] {
  if ($explicit != null) and (($explicit | str trim) | is-not-empty) {
    let p = ($explicit | path expand)
    if (($p | path join "onix.ncl") | path exists) {
      return $p
    }
    if (($p | path join "lib/onix.ncl") | path exists) {
      return ($p | path join "lib")
    }
    error make { msg: $"--onixos-lib does not contain onix.ncl or lib/onix.ncl: ($p)" }
  }

  let from_env = ($env.ONIXOS_LIB? | default "")
  if ($from_env | is-not-empty) {
    let p = ($from_env | path expand)
    if (($p | path join "onix.ncl") | path exists) {
      return $p
    }
    if (($p | path join "lib/onix.ncl") | path exists) {
      return ($p | path join "lib")
    }
  }

  let home = ($env.HOME? | default "/home/brittonr")
  let direct_candidates = [
    "/var/lib/onixos-builder/onixos/lib"
    ($home | path join "git/OnixResearch/onixos/lib")
    ($home | path join "git/onixcomputer/OnixOS/lib")
    ($home | path join "git/onixos/lib")
  ]
  for cand in $direct_candidates {
    if (is-compatible-onixos-lib $cand) {
      return $cand
    }
  }

  let store_patterns = [
    "/mantle/store/*-source/lib/onix.ncl"
    "/nix/store/*-source/lib/onix.ncl"
  ]
  mut store_candidates = []
  for pat in $store_patterns {
    let hits = (try { glob $pat } catch { [] })
    for hit in $hits {
      let dir = ($hit | path dirname)
      if (is-compatible-onixos-lib $dir) {
        let sz = (try { ls -l $hit | get 0.size | into int } catch { 0 })
        $store_candidates = ($store_candidates | append { dir: $dir, size: $sz })
      }
    }
  }
  if ($store_candidates | is-not-empty) {
    return ($store_candidates | sort-by size dir | last | get dir)
  }

  error make {
    msg: "unable to locate compatible OnixOS lib/onix.ncl (with testing.ncl package_paths); pass --onixos-lib <path>"
  }
}

def main [
  --repo: string         # Path to onix-core repository root (auto-detected if omitted)
  --onixos-lib: string   # Path to OnixOS repo or lib/ directory containing onix.ncl
  --nickel: string       # Explicit path to nickel binary
  --json                 # Emit structured JSON summary
]: nothing -> nothing {
  let t_total = (date now)
  let root = (resolve-repo-root $repo)
  let nickel_bin = (find-nickel $nickel)
  let lib_dir = (resolve-onixos-lib-dir $onixos_lib)
  let onix_ncl = ($lib_dir | path join "onix.ncl")
  let tests_ncl = ($root | path join "onixos/tests.ncl")

  if not ($tests_ncl | path exists) {
    error make { msg: $"missing onixos/tests.ncl at ($tests_ncl)" }
  }

  # 1. Pure-Nickel strict evaluation of onixos/tests.ncl (exact parity with flake onixos-services check).
  let expr = $"let onix = import \"($onix_ncl)\" in \(import \"($tests_ncl)\"\) onix"
  let t_ncl = (date now)
  let ncl_res = ($expr | ^$nickel_bin export --format json | complete)
  let nickel_elapsed_ms = ((((date now) - $t_ncl) / 1ms) | math round --precision 2)

  if $ncl_res.exit_code != 0 {
    let err_out = {
      schema: "onixos.verify-pure.v1"
      passed: false
      stage: "nickel_eval"
      nix_invocations: 0
      nickel_bin: $nickel_bin
      onixos_lib: $lib_dir
      nickel_elapsed_ms: $nickel_elapsed_ms
      stderr: ($ncl_res.stderr | str trim)
    }
    if $json {
      print ($err_out | to json)
    } else {
      print $"FAIL: pure-Nickel evaluation of onixos/tests.ncl failed in ($nickel_elapsed_ms) ms"
      print $ncl_res.stderr
    }
    exit 1
  }

  let exported = ($ncl_res.stdout | from json)
  let top_keys = ($exported | columns)
  let services_tested = ($exported.services | length)
  let ratchet_in_ncl = ($exported | get -o nix_elimination_ratchet | default false)
  if not $ratchet_in_ncl {
    error make { msg: "onixos/tests.ncl exported nix_elimination_ratchet != true" }
  }

  # 2. Run pure-Nushell 6-ratchet enforcement gate (zero Nix).
  let ratchet_script = ($root | path join "onixos/tools/nix-elimination-ratchet.nu")
  let t_rat = (date now)
  let rat_res = (^nu $ratchet_script --repo $root --json | complete)
  let ratchet_elapsed_ms = ((((date now) - $t_rat) / 1ms) | math round --precision 2)
  let total_elapsed_ms = ((((date now) - $t_total) / 1ms) | math round --precision 2)

  let ratchet_parsed = (try { $rat_res.stdout | from json } catch { null })
  let ratchet_ok = ($rat_res.exit_code == 0) and ($ratchet_parsed != null) and ($ratchet_parsed.passed == true)
  let passed = $ratchet_ok

  let report = {
    schema: "onixos.verify-pure.v1"
    passed: $passed
    nix_invocations: 0
    repo: $root
    nickel_bin: $nickel_bin
    onixos_lib: $lib_dir
    nickel_elapsed_ms: $nickel_elapsed_ms
    ratchet_elapsed_ms: $ratchet_elapsed_ms
    total_elapsed_ms: $total_elapsed_ms
    exported_fields: ($top_keys | length)
    services_tested: $services_tested
    nickel_ratchet_passed: $ratchet_in_ncl
    ratchet_passed: $ratchet_ok
    ratchet: $ratchet_parsed
  }

  if $json {
    print ($report | to json)
  } else {
    print $"=== Pure-Nickel OnixOS Verification \(nix_invocations=0\) ==="
    print $"  nickel_bin      : ($nickel_bin)"
    print $"  onixos_lib      : ($lib_dir)"
    print $"  onixos/tests.ncl: PASS \(($nickel_elapsed_ms) ms, ($top_keys | length) suites/audits, ($services_tested) tested services\)"
    print $"  ratchet gate    : (if $ratchet_ok { 'PASS' } else { 'FAIL' }) \(($ratchet_elapsed_ms) ms\)"
    print $"  total wall time : ($total_elapsed_ms) ms"
    if not $ratchet_ok {
      print $rat_res.stdout
      print $rat_res.stderr
    }
    print $"VERDICT: (if $passed { 'PASS' } else { 'FAIL' })"
  }

  if not $passed {
    exit 1
  }
}
