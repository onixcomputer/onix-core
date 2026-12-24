#!/usr/bin/env nu
# Pure-Nushell verification suite for `onixos/tools/verify-onixos-pure.nu`
# embedded `mantle eval` integration + `onixos/tools/nix-elimination-ratchet.nu`.
#
# Verifies:
#   1. `verify-onixos-pure.nu --json` (`auto` mode: exported_fields==44, services_tested==78, nix_invocations==0)
#   2. `verify-onixos-pure.nu --evaluator nickel --json` (exact parity, nickel_subprocesses==1)
#   3. Fail-closed `--evaluator mantle` when binary is missing or legacy (lacks `--receipt`/`--cache-dir`)
#   4. End-to-end `--evaluator mantle` contract (driver determinism, `--import-path` x2,
#      `--cache-dir`, `--peers`, `--host`, `--parallel` / `--fields` 44-field dispatch,
#      `--receipt` parsing, `nickel_subprocesses==0`, cold `Miss` -> warm `HitDisk` + `fleet_cache_hit`)
#   5. `nix-elimination-ratchet.nu --json` (6/6 PASS, zero headroom, zero Nix invocations)
#
# Zero Python, zero Bash/POSIX, zero Nix invocations.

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

def make-executable-nu-stub [template_exec: string, dst: string, content: string]: nothing -> nothing {
  cp $template_exec $dst
  $content | save -f $dst
}

def build-legacy-mantle-stub []: nothing -> string {
  r##'#!/usr/bin/env nu
def main --wrapped [...args] {
  if (($args | length) >= 2) and ($args.0 == "eval") and ($args.1 == "--help") {
    print "Evaluate a .ncl file and print the derivation JSON (no build)"
    print "Options:"
    print "  --eval-cache-dir <DIR>"
    print "  --all-roots"
    return
  }
  error make { msg: "legacy mantle stub does not support pure-Nickel eval" }
}
'##
}

def build-modern-mantle-stub [state_file: string, args_log: string]: nothing -> string {
  let template = r##'#!/usr/bin/env nu
def main --wrapped [...args] {
  if (($args | length) >= 2) and ($args.0 == "eval") and ($args.1 == "--help") {
    print "Evaluate a .ncl file in-process with BLAKE3 disk & Aspen fleet cache"
    print "Options:"
    print "  --import-path <DIR>"
    print "  --cache-dir <DIR>"
    print "  --peers <PATH>"
    print "  --host <NAME>"
    print "  --fields <CSV>"
    print "  --receipt"
    return
  }
  if (($args | length) < 2) or ($args.0 != "eval") {
    error make { msg: $"unexpected subcommand: ($args | str join ' ')" }
  }
  let driver = $args.1
  if not ($driver | path exists) {
    error make { msg: $"driver does not exist: ($driver)" }
  }
  let driver_raw = (open --raw $driver)
  if (not ($driver_raw | str contains "onix.ncl")) or (not ($driver_raw | str contains "onixos/tests.ncl")) {
    error make { msg: $"unexpected driver content: ($driver_raw)" }
  }

  mut import_paths = []
  mut cache_dir = ""
  mut peers = ""
  mut host = ""
  mut fields_csv = ""
  mut receipt = false
  mut i = 2
  while $i < ($args | length) {
    let tok = ($args | get $i)
    if $tok == "--import-path" {
      $import_paths = ($import_paths | append ($args | get ($i + 1)))
      $i = $i + 2
    } else if $tok == "--cache-dir" {
      $cache_dir = ($args | get ($i + 1))
      $i = $i + 2
    } else if $tok == "--peers" {
      $peers = ($args | get ($i + 1))
      $i = $i + 2
    } else if $tok == "--host" {
      $host = ($args | get ($i + 1))
      $i = $i + 2
    } else if $tok == "--fields" {
      $fields_csv = ($args | get ($i + 1))
      $i = $i + 2
    } else if $tok == "--receipt" {
      $receipt = true
      $i = $i + 1
    } else {
      error make { msg: $"unexpected flag: ($tok)" }
    }
  }

  let fields = ($fields_csv | split row "," | where { |f| ($f | str trim | is-not-empty) })
  let prev = (try { open --raw "__STATE_FILE__" | from json } catch { { calls: 0, last_driver: "" } })
  let call_no = ($prev.calls + 1)
  let same_driver = ($prev.last_driver == $driver)
  { calls: $call_no, last_driver: $driver } | to json | save -f "__STATE_FILE__"

  let invocation = {
    call: $call_no
    driver: $driver
    same_driver_as_prev: $same_driver
    import_paths: $import_paths
    cache_dir: $cache_dir
    peers: $peers
    host: $host
    field_count: ($fields | length)
    receipt: $receipt
  }
  let log_prev = (try { open --raw "__ARGS_LOG__" | from json } catch { [] })
  ($log_prev | append $invocation) | to json | save -f "__ARGS_LOG__"

  mut val = {}
  for f in $fields {
    if $f == "services" {
      $val = ($val | insert $f (1..78 | each { |n| { idx: $n, ok: true } }))
    } else if $f == "nix_elimination_ratchet" {
      $val = ($val | insert $f true)
    } else {
      $val = ($val | insert $f true)
    }
  }

  let cache_status = if $call_no == 1 { "miss" } else if $same_driver { "hit_disk" } else { "miss" }
  let fleet_hit = ($call_no >= 2) and ($peers | is-not-empty) and ($host | is-not-empty)
  let out = {
    schema: "mantle.nickel-eval-receipt.v1"
    status: "ok"
    file: $driver
    cache_status: $cache_status
    fleet_cache_hit: $fleet_hit
    closure_blake3: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    elapsed_ms: 1.25
    nix_invocations: 0
    nickel_subprocesses: 0
    value: $val
  }
  print ($out | to json)
}
'##
  $template | str replace -a "__STATE_FILE__" $state_file | str replace -a "__ARGS_LOG__" $args_log
}

def run-all-checks [
  root: string
  verify_script: string
  ratchet_script: string
  tmp_dir: string
]: nothing -> record {
  mut checks = []
  mut failures = []

  # Check 1: Default auto mode
  let auto_res = (^nu $verify_script --repo $root --json | complete)
  let auto_json = (try { $auto_res.stdout | from json } catch { null })
  let auto_expected_ncl_subs = if ($auto_json != null) and ($auto_json.evaluator == "mantle") { 0 } else { 1 }
  let auto_ok = (
    ($auto_res.exit_code == 0)
    and ($auto_json != null)
    and ($auto_json.schema == "onixos.verify-pure.v1")
    and ($auto_json.passed == true)
    and ($auto_json.nix_invocations == 0)
    and ($auto_json.exported_fields == 44)
    and ($auto_json.services_tested == 78)
    and ($auto_json.nickel_ratchet_passed == true)
    and ($auto_json.ratchet_passed == true)
    and ($auto_json.evaluator in ["mantle", "nickel"])
    and ($auto_json.nickel_subprocesses == $auto_expected_ncl_subs)
    and (($auto_json | get -o cache_status) != null)
    and (($auto_json | get -o fleet_cache_hit) != null)
  )
  $checks = ($checks | append {
    name: "auto_mode"
    passed: $auto_ok
    evaluator: (if $auto_json != null { $auto_json.evaluator } else { null })
    exported_fields: (if $auto_json != null { $auto_json.exported_fields } else { null })
    services_tested: (if $auto_json != null { $auto_json.services_tested } else { null })
    nickel_subprocesses: (if $auto_json != null { $auto_json.nickel_subprocesses } else { null })
    nix_invocations: (if $auto_json != null { $auto_json.nix_invocations } else { null })
  })
  if not $auto_ok {
    $failures = ($failures | append $"auto_mode failed: exit=($auto_res.exit_code) stderr=($auto_res.stderr | str trim)")
  }

  # Check 2: Explicit nickel mode
  let ncl_res = (^nu $verify_script --repo $root --evaluator nickel --json | complete)
  let ncl_json = (try { $ncl_res.stdout | from json } catch { null })
  let ncl_ok = (
    ($ncl_res.exit_code == 0)
    and ($ncl_json != null)
    and ($ncl_json.schema == "onixos.verify-pure.v1")
    and ($ncl_json.passed == true)
    and ($ncl_json.evaluator == "nickel")
    and ($ncl_json.nix_invocations == 0)
    and ($ncl_json.nickel_subprocesses == 1)
    and ($ncl_json.cache_status == "none")
    and ($ncl_json.fleet_cache_hit == false)
    and ($ncl_json.exported_fields == 44)
    and ($ncl_json.services_tested == 78)
    and ($ncl_json.nickel_ratchet_passed == true)
    and ($ncl_json.ratchet_passed == true)
  )
  $checks = ($checks | append {
    name: "nickel_mode"
    passed: $ncl_ok
    evaluator: (if $ncl_json != null { $ncl_json.evaluator } else { null })
    exported_fields: (if $ncl_json != null { $ncl_json.exported_fields } else { null })
    services_tested: (if $ncl_json != null { $ncl_json.services_tested } else { null })
    nickel_subprocesses: (if $ncl_json != null { $ncl_json.nickel_subprocesses } else { null })
    nix_invocations: (if $ncl_json != null { $ncl_json.nix_invocations } else { null })
  })
  if not $ncl_ok {
    $failures = ($failures | append $"nickel_mode failed: exit=($ncl_res.exit_code) stderr=($ncl_res.stderr | str trim)")
  }

  # Check 3: Fail-closed --evaluator mantle when binary is missing or legacy
  let legacy_stub = ($tmp_dir | path join "legacy-mantle.nu")
  make-executable-nu-stub $verify_script $legacy_stub (build-legacy-mantle-stub)

  let missing_res = (^nu $verify_script --repo $root --evaluator mantle --mantle ($tmp_dir | path join "does-not-exist") --json | complete)
  let missing_json = (try { $missing_res.stdout | from json } catch { null })
  let legacy_res = (^nu $verify_script --repo $root --evaluator mantle --mantle $legacy_stub --json | complete)
  let legacy_json = (try { $legacy_res.stdout | from json } catch { null })
  let fail_closed_ok = (
    ($missing_res.exit_code != 0)
    and ($missing_json != null)
    and ($missing_json.passed == false)
    and ($missing_json.nix_invocations == 0)
    and ($legacy_res.exit_code != 0)
    and ($legacy_json != null)
    and ($legacy_json.passed == false)
    and ($legacy_json.nix_invocations == 0)
    and ($legacy_json.nickel_subprocesses == 0)
  )
  $checks = ($checks | append {
    name: "mantle_fail_closed"
    passed: $fail_closed_ok
    missing_exit: $missing_res.exit_code
    legacy_exit: $legacy_res.exit_code
  })
  if not $fail_closed_ok {
    $failures = ($failures | append "mantle_fail_closed did not fail closed on missing/legacy mantle binary")
  }

  # Check 4: End-to-end embedded mantle eval contract (cold Miss -> warm HitDisk + fleet_cache_hit + --parallel 44 fields)
  let state_file = ($tmp_dir | path join "stub-state.json")
  let args_log = ($tmp_dir | path join "stub-args.json")
  let cache_dir = ($tmp_dir | path join "eval-cache")
  let peers_file = ($tmp_dir | path join "peers.json")
  '{"peers": []}' | save -f $peers_file

  let modern_stub = ($tmp_dir | path join "modern-mantle.nu")
  make-executable-nu-stub $verify_script $modern_stub (build-modern-mantle-stub $state_file $args_log)

  let m1_res = (^nu $verify_script --repo $root --evaluator mantle --mantle $modern_stub --cache-dir $cache_dir --peers $peers_file --host test-host --parallel --json | complete)
  let m1_json = (try { $m1_res.stdout | from json } catch { null })
  let m2_res = (^nu $verify_script --repo $root --evaluator auto --mantle $modern_stub --cache-dir $cache_dir --peers $peers_file --host test-host --parallel --json | complete)
  let m2_json = (try { $m2_res.stdout | from json } catch { null })
  let invocations = (try { open --raw $args_log | from json } catch { [] })

  let mantle_contract_ok = (
    ($m1_res.exit_code == 0)
    and ($m1_json != null)
    and ($m1_json.passed == true)
    and ($m1_json.evaluator == "mantle")
    and ($m1_json.nix_invocations == 0)
    and ($m1_json.nickel_subprocesses == 0)
    and ($m1_json.cache_status == "miss")
    and ($m1_json.fleet_cache_hit == false)
    and ($m1_json.parallel == true)
    and ($m1_json.exported_fields == 44)
    and ($m1_json.services_tested == 78)
    and ($m2_res.exit_code == 0)
    and ($m2_json != null)
    and ($m2_json.passed == true)
    and ($m2_json.evaluator == "mantle")
    and ($m2_json.nix_invocations == 0)
    and ($m2_json.nickel_subprocesses == 0)
    and ($m2_json.cache_status == "hit_disk")
    and ($m2_json.fleet_cache_hit == true)
    and ($m2_json.parallel == true)
    and (($invocations | length) == 2)
    and ($invocations.0.field_count == 44)
    and (($invocations.0.import_paths | length) == 2)
    and ($invocations.0.receipt == true)
    and ($invocations.0.host == "test-host")
    and ($invocations.1.same_driver_as_prev == true)
  )
  $checks = ($checks | append {
    name: "mantle_eval_contract"
    passed: $mantle_contract_ok
    cold_cache_status: (if $m1_json != null { $m1_json.cache_status } else { null })
    warm_cache_status: (if $m2_json != null { $m2_json.cache_status } else { null })
    warm_fleet_cache_hit: (if $m2_json != null { $m2_json.fleet_cache_hit } else { null })
    parallel_fields: (if ($invocations | is-not-empty) { $invocations.0.field_count } else { 0 })
    deterministic_driver_path: (if ($invocations | length) >= 2 { $invocations.1.same_driver_as_prev } else { false })
  })
  if not $mantle_contract_ok {
    $failures = ($failures | append $"mantle_eval_contract failed: m1_exit=($m1_res.exit_code) m1_err=($m1_res.stderr | str trim) m2_exit=($m2_res.exit_code) m2_err=($m2_res.stderr | str trim)")
  }

  # Check 5: 6/6 Nix-elimination monotonic ratchet (zero headroom)
  let rat_res = (^nu $ratchet_script --repo $root --json | complete)
  let rat_json = (try { $rat_res.stdout | from json } catch { null })
  let rat_ok = (
    ($rat_res.exit_code == 0)
    and ($rat_json != null)
    and ($rat_json.passed == true)
    and ($rat_json.nix_invocations == 0)
    and (($rat_json.failures | length) == 0)
  )
  $checks = ($checks | append {
    name: "nix_elimination_ratchet_6of6"
    passed: $rat_ok
    nix_invocations: (if $rat_json != null { $rat_json.nix_invocations } else { null })
    tools_files_scanned: (if $rat_json != null { $rat_json.ratchets.r5_nix_deploy_tools.tools_files_scanned } else { null })
  })
  if not $rat_ok {
    $failures = ($failures | append $"nix_elimination_ratchet_6of6 failed: exit=($rat_res.exit_code)")
  }

  { checks: $checks, failures: $failures }
}

def main [
  --repo: string  # Path to onix-core repository root
  --json          # Emit structured JSON summary
]: nothing -> nothing {
  let t0 = (date now)
  let root = (resolve-repo-root $repo)
  let verify_script = ($root | path join "onixos/tools/verify-onixos-pure.nu")
  let ratchet_script = ($root | path join "onixos/tools/nix-elimination-ratchet.nu")
  let tmp_dir = ($"/tmp/onixos-mantle-eval-check-(random uuid)")
  mkdir $tmp_dir

  let outcome = (try {
    run-all-checks $root $verify_script $ratchet_script $tmp_dir
  } catch { |err|
    { checks: [], failures: [$"unexpected exception: ($err.msg)"] }
  })
  let checks = $outcome.checks
  let failures = $outcome.failures

  # Unconditional temp cleanup
  if ($tmp_dir | path exists) {
    rm -rf $tmp_dir
  }

  let elapsed_ms = ((((date now) - $t0) / 1ms) | math round --precision 2)
  let passed = ($failures | is-empty)
  let report = {
    schema: "onixos.mantle-eval-ratchet-check.v1"
    passed: $passed
    nix_invocations: 0
    elapsed_ms: $elapsed_ms
    checks_passed: ($checks | where { |c| $c.passed } | length)
    checks_total: ($checks | length)
    checks: $checks
    failures: $failures
  }

  if $json {
    print ($report | to json)
  } else {
    print $"=== OnixOS Mantle Eval Ratchet Check \(($elapsed_ms) ms, nix_invocations=0\) ==="
    for c in $checks {
      print $"  [($c.name)] (if $c.passed { 'PASS' } else { 'FAIL' })"
    }
    if not $passed {
      for f in $failures {
        print $"  FAIL: ($f)"
      }
    }
    print $"VERDICT: (if $passed { 'PASS' } else { 'FAIL' }) \(($report.checks_passed)/($report.checks_total)\)"
  }

  if not $passed {
    exit 1
  }
}
