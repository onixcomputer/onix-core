#!/usr/bin/env nu
# Pure-Nickel + Nushell replacement for `.#checks.x86_64-linux.onixos-services` (Ratchet #4).
#
# Evaluates `onixos/tests.ncl` directly via embedded in-process `mantle eval`
# (with persistent BLAKE3 disk cache, optional `--parallel` Rayon field evaluation,
# and optional Aspen Iroh QUIC fleet eval cache — zero `nickel` subprocesses,
# zero `nix` invocations!) or seamlessly falls back to `nickel export --format json`
# when an embedded `mantle eval` binary is unavailable. Then runs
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

def probe-mantle-eval [bin_path: string]: nothing -> record {
  if not ($bin_path | path exists) {
    return {
      ok: false
      path: $bin_path
      supports_fields: false
      supports_peers: false
      reason: $"mantle binary does not exist: ($bin_path)"
    }
  }
  let res = (try { ^$bin_path eval --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
  let help = $"($res.stdout)\n($res.stderr)"
  let has_receipt = ($help | str contains "--receipt")
  let has_cache_dir = ($help | str contains "--cache-dir")
  let ok = ($res.exit_code == 0) and $has_receipt and $has_cache_dir
  {
    ok: $ok
    path: $bin_path
    supports_fields: ($help | str contains "--fields")
    supports_peers: (($help | str contains "--peers") and ($help | str contains "--host"))
    reason: (if $ok { "" } else { $"mantle binary does not support pure-Nickel 'mantle eval --receipt --cache-dir': ($bin_path)" })
  }
}

def find-mantle-eval [explicit?: string]: nothing -> record {
  if ($explicit != null) and (($explicit | str trim) | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if not ($p | path exists) {
      return {
        found: false
        explicit_missing: true
        path: $p
        probe: null
        reason: $"explicit --mantle path does not exist: ($p)"
      }
    }
    let probe = (probe-mantle-eval $p)
    return {
      found: $probe.ok
      explicit_missing: false
      path: $p
      probe: $probe
      reason: $probe.reason
    }
  }

  mut candidates = []
  let env_bin = ($env.MANTLE_BIN? | default "" | str trim)
  if ($env_bin | is-not-empty) {
    $candidates = ($candidates | append $env_bin)
  }
  let on_path = (which mantle | get -o 0.path | default "")
  if ($on_path | is-not-empty) {
    $candidates = ($candidates | append $on_path)
  }
  let mantle_store_hits = (try { glob "/mantle/store/*-mantle-*/bin/mantle" | sort | reverse } catch { [] })
  let nix_store_hits = (try { glob "/nix/store/*-mantle-*/bin/mantle" | sort | reverse } catch { [] })
  $candidates = ($candidates | append $mantle_store_hits | append $nix_store_hits)

  mut seen = []
  for cand in $candidates {
    let resolved = (try { $cand | path expand } catch { $cand })
    if ($resolved in $seen) {
      continue
    }
    $seen = ($seen | append $resolved)
    let probe = (probe-mantle-eval $resolved)
    if $probe.ok {
      return {
        found: true
        explicit_missing: false
        path: $resolved
        probe: $probe
        reason: ""
      }
    }
  }

  {
    found: false
    explicit_missing: false
    path: null
    probe: null
    reason: "no mantle binary supporting 'mantle eval --receipt --cache-dir' found on PATH, /mantle/store, or /nix/store"
  }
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

def discover-tests-top-level-fields [tests_ncl: string]: nothing -> list<string> {
  let raw_lines = (open --raw $tests_ncl | lines)
  let non_empty = (
    $raw_lines
    | enumerate
    | where { |r| ($r.item | str trim | is-not-empty) }
  )
  if ($non_empty | is-empty) {
    return []
  }
  let last_row = ($non_empty | last)
  let close_idx = $last_row.index
  let close_match = ($last_row.item | parse -r '^(?<indent>\s*)\}\s*$')
  if ($close_match | is-empty) {
    return []
  }
  let brace_indent = $close_match.0.indent
  let open_line = $"($brace_indent){"
  let open_candidates = (
    $raw_lines
    | enumerate
    | where { |r| ($r.index < $close_idx) and ($r.item == $open_line) }
  )
  if ($open_candidates | is-empty) {
    return []
  }
  let open_idx = ($open_candidates | last | get index)
  let field_indent = $"($brace_indent)  "
  let field_regex = ($"^($field_indent)" + '(?<key>[A-Za-z_][A-Za-z0-9_-]*)\s*=')
  $raw_lines
  | slice ($open_idx + 1)..($close_idx - 1)
  | each { |line|
      let m = ($line | parse -r $field_regex)
      if ($m | is-not-empty) { $m.0.key } else { null }
    }
  | compact
}

def resolve-default-cache-dir []: nothing -> string {
  let xdg = ($env.XDG_CACHE_HOME? | default "" | str trim)
  if ($xdg | is-not-empty) {
    return ($xdg | path expand | path join "mantle/nickel-eval-v1")
  }
  let home = ($env.HOME? | default "" | str trim)
  if ($home | is-not-empty) {
    return ($home | path expand | path join ".cache/mantle/nickel-eval-v1")
  }
  "/tmp/mantle-nickel-eval-cache"
}

def emit-failure [
  as_json: bool
  stage: string
  evaluator: string
  nickel_subprocesses: int
  msg: string
  extra?: record
]: nothing -> nothing {
  let base = {
    schema: "onixos.verify-pure.v1"
    passed: false
    stage: $stage
    evaluator: $evaluator
    nix_invocations: 0
    nickel_subprocesses: $nickel_subprocesses
    cache_status: "unavailable"
    fleet_cache_hit: false
    error: $msg
  }
  let out = if ($extra != null) { $base | merge $extra } else { $base }
  if $as_json {
    print ($out | to json)
  } else {
    print $"FAIL [($stage)]: ($msg)"
    let stderr_txt = ($out | get -o stderr | default "")
    if ($stderr_txt | is-not-empty) {
      print $stderr_txt
    }
  }
  exit 1
}

def main [
  --repo: string               # Path to onix-core repository root (auto-detected if omitted)
  --onixos-lib: string         # Path to OnixOS repo or lib/ directory containing onix.ncl
  --nickel: string             # Explicit path to nickel binary
  --evaluator: string = "auto" # Evaluator backend: auto, mantle, or nickel
  --mantle: string             # Explicit path to mantle binary supporting pure-Nickel eval
  --cache-dir: string          # Persistent BLAKE3 Nickel eval cache dir for mantle eval
  --peers: string              # Aspen Iroh QUIC fleet peers JSON for mantle eval
  --host: string               # Local host name for Aspen Iroh QUIC fleet eval cache
  --parallel                   # Evaluate top-level test fields in parallel via mantle eval --fields
  --skip-stack-contracts       # Skip onixos/tools/verify-stack-contracts.nu (default: enabled)
  --json                       # Emit structured JSON summary
]: nothing -> nothing {
  let t_total = (date now)
  let eval_mode = ($evaluator | str trim | str lowercase)
  if not ($eval_mode in ["auto", "mantle", "nickel"]) {
    emit-failure $json "args" $eval_mode 0 $"invalid --evaluator '($evaluator)'; expected auto, mantle, or nickel"
  }

  let root = (resolve-repo-root $repo)
  let lib_dir = (resolve-onixos-lib-dir $onixos_lib)
  let onix_ncl = ($lib_dir | path join "onix.ncl")
  let tests_ncl = ($root | path join "onixos/tests.ncl")

  if not ($tests_ncl | path exists) {
    emit-failure $json "preflight" $eval_mode 0 $"missing onixos/tests.ncl at ($tests_ncl)"
  }

  # Select evaluator backend:
  # - "auto"   : prefer embedded `mantle eval` (nickel_subprocesses=0), else fall back to `nickel export`
  # - "mantle" : require embedded `mantle eval` (fail closed if unavailable)
  # - "nickel" : always use `nickel export --format json`
  mut chosen_evaluator = "nickel"
  mut mantle_bin: any = null
  mut mantle_probe: any = null
  mut nickel_bin: any = null

  if $eval_mode == "mantle" {
    let found = (find-mantle-eval $mantle)
    if not $found.found {
      emit-failure $json "evaluator_discovery" "mantle" 0 $found.reason {
        repo: $root
        onixos_lib: $lib_dir
      }
    }
    $chosen_evaluator = "mantle"
    $mantle_bin = $found.path
    $mantle_probe = $found.probe
  } else if $eval_mode == "auto" {
    let found = (find-mantle-eval $mantle)
    if $found.explicit_missing {
      emit-failure $json "evaluator_discovery" "auto" 0 $found.reason {
        repo: $root
        onixos_lib: $lib_dir
      }
    }
    if $found.found {
      $chosen_evaluator = "mantle"
      $mantle_bin = $found.path
      $mantle_probe = $found.probe
    } else {
      $chosen_evaluator = "nickel"
    }
  } else {
    $chosen_evaluator = "nickel"
  }

  # 1. Pure-Nickel strict evaluation of onixos/tests.ncl (exact parity with flake onixos-services check).
  mut exported: any = null
  mut nickel_elapsed_ms = 0.0
  mut nickel_subprocesses = 0
  mut cache_status = "none"
  mut fleet_cache_hit = false
  mut used_parallel = false
  mut effective_cache_dir: any = null
  mut closure_blake3: any = null

  if $chosen_evaluator == "mantle" {
    let peers_trimmed = ($peers | default "" | str trim)
    let host_trimmed = ($host | default "" | str trim)

    if $parallel and (not $mantle_probe.supports_fields) {
      if $eval_mode == "mantle" {
        emit-failure $json "mantle_eval" "mantle" 0 $"--parallel requires 'mantle eval --fields' support on ($mantle_bin)" {
          repo: $root
          mantle_bin: $mantle_bin
          onixos_lib: $lib_dir
        }
      }
    }
    if ($peers_trimmed | is-not-empty) and (not $mantle_probe.supports_peers) {
      if $eval_mode == "mantle" {
        emit-failure $json "mantle_eval" "mantle" 0 $"--peers requires 'mantle eval --peers/--host' support on ($mantle_bin)" {
          repo: $root
          mantle_bin: $mantle_bin
          onixos_lib: $lib_dir
        }
      }
    }

    let raw_cache_dir = ($cache_dir | default "" | str trim)
    let resolved_cache_dir = if ($raw_cache_dir | is-not-empty) {
      ($raw_cache_dir | path expand)
    } else {
      (resolve-default-cache-dir)
    }
    mkdir $resolved_cache_dir
    $effective_cache_dir = $resolved_cache_dir

    # Deterministic driver path inside cache_dir ensures IncrementalEvalCache gets
    # a 100% BLAKE3 HitDisk on repeat runs; atomic temp+mv keeps concurrent runs race-free.
    let driver_key = ($"($lib_dir)\n($root)" | hash sha256 | str substring 0..16)
    let driver_path = ($resolved_cache_dir | path join $"onixos-verify-driver-($driver_key).ncl")
    let driver_content = "let onix = import \"onix.ncl\" in\n(import \"onixos/tests.ncl\") onix\n"
    let existing_driver = (try { open --raw $driver_path } catch { "" })
    if $existing_driver != $driver_content {
      let tmp_driver = ($resolved_cache_dir | path join $".onixos-verify-driver-($driver_key)-(random uuid).tmp")
      $driver_content | save -f $tmp_driver
      mv -f $tmp_driver $driver_path
    }

    mut mantle_args = [
      "eval"
      $driver_path
      "--import-path" $lib_dir
      "--import-path" $root
      "--cache-dir" $resolved_cache_dir
    ]

    if ($peers_trimmed | is-not-empty) and $mantle_probe.supports_peers {
      let peers_path = ($peers_trimmed | path expand)
      if not ($peers_path | path exists) {
        emit-failure $json "mantle_eval" "mantle" 0 $"--peers file does not exist: ($peers_path)" {
          repo: $root
          mantle_bin: $mantle_bin
          onixos_lib: $lib_dir
        }
      }
      let effective_host = if ($host_trimmed | is-not-empty) {
        $host_trimmed
      } else {
        (try { sys host | get hostname } catch { "" })
      }
      if ($effective_host | is-empty) {
        emit-failure $json "mantle_eval" "mantle" 0 "--peers was set but --host could not be determined" {
          repo: $root
          mantle_bin: $mantle_bin
          onixos_lib: $lib_dir
        }
      }
      $mantle_args = ($mantle_args | append ["--peers" $peers_path "--host" $effective_host])
    }

    if $parallel and $mantle_probe.supports_fields {
      let discovered_fields = (discover-tests-top-level-fields $tests_ncl)
      if ($discovered_fields | is-not-empty) and ("services" in $discovered_fields) and ("nix_elimination_ratchet" in $discovered_fields) {
        $mantle_args = ($mantle_args | append ["--fields" ($discovered_fields | str join ",")])
        $used_parallel = true
      } else if $eval_mode == "mantle" {
        emit-failure $json "mantle_eval" "mantle" 0 $"failed to discover top-level fields from ($tests_ncl) for --parallel" {
          repo: $root
          mantle_bin: $mantle_bin
          onixos_lib: $lib_dir
        }
      }
    }

    $mantle_args = ($mantle_args | append ["--receipt"])

    let t_ncl = (date now)
    let eval_res = (^$mantle_bin ...$mantle_args | complete)
    $nickel_elapsed_ms = ((((date now) - $t_ncl) / 1ms) | math round --precision 2)
    $nickel_subprocesses = 0

    if $eval_res.exit_code != 0 {
      emit-failure $json "mantle_eval" "mantle" 0 $"embedded mantle eval failed in ($nickel_elapsed_ms) ms" {
        repo: $root
        mantle_bin: $mantle_bin
        nickel_bin: null
        onixos_lib: $lib_dir
        nickel_elapsed_ms: $nickel_elapsed_ms
        stderr: ($eval_res.stderr | str trim)
      }
    }

    let receipt = (try { $eval_res.stdout | from json } catch { null })
    if ($receipt == null) or (($receipt | describe) !~ '^record') {
      emit-failure $json "mantle_eval" "mantle" 0 "mantle eval --receipt did not return a JSON object" {
        repo: $root
        mantle_bin: $mantle_bin
        nickel_bin: null
        onixos_lib: $lib_dir
        nickel_elapsed_ms: $nickel_elapsed_ms
        stderr: ($eval_res.stderr | str trim)
      }
    }

    let receipt_status = ($receipt | get -o status | default "ok")
    if $receipt_status != "ok" {
      emit-failure $json "mantle_eval" "mantle" 0 $"mantle eval receipt reported non-ok status: ($receipt_status)" {
        repo: $root
        mantle_bin: $mantle_bin
        nickel_bin: null
        onixos_lib: $lib_dir
        nickel_elapsed_ms: $nickel_elapsed_ms
      }
    }

    let receipt_nix = ($receipt | get -o nix_invocations | default 0)
    let receipt_ncl = ($receipt | get -o nickel_subprocesses | default 0)
    if ($receipt_nix != 0) or ($receipt_ncl != 0) {
      emit-failure $json "mantle_eval" "mantle" $receipt_ncl $"mantle eval receipt violated zero-subprocess invariant \(nix_invocations=($receipt_nix), nickel_subprocesses=($receipt_ncl)\)" {
        repo: $root
        mantle_bin: $mantle_bin
        onixos_lib: $lib_dir
      }
    }

    $exported = ($receipt | get -o value)
    if $exported == null {
      emit-failure $json "mantle_eval" "mantle" 0 "mantle eval --receipt missing 'value' payload" {
        repo: $root
        mantle_bin: $mantle_bin
        onixos_lib: $lib_dir
      }
    }
    $cache_status = ($receipt | get -o cache_status | default "unknown")
    $fleet_cache_hit = ($receipt | get -o fleet_cache_hit | default false)
    $closure_blake3 = ($receipt | get -o closure_blake3)
  } else {
    $nickel_bin = (find-nickel $nickel)
    let expr = $"let onix = import \"($onix_ncl)\" in \(import \"($tests_ncl)\"\) onix"
    let t_ncl = (date now)
    let ncl_res = ($expr | ^$nickel_bin export --format json | complete)
    $nickel_elapsed_ms = ((((date now) - $t_ncl) / 1ms) | math round --precision 2)
    $nickel_subprocesses = 1
    $cache_status = "none"
    $fleet_cache_hit = false

    if $ncl_res.exit_code != 0 {
      emit-failure $json "nickel_eval" "nickel" 1 $"pure-Nickel evaluation of onixos/tests.ncl failed in ($nickel_elapsed_ms) ms" {
        repo: $root
        nickel_bin: $nickel_bin
        mantle_bin: null
        onixos_lib: $lib_dir
        nickel_elapsed_ms: $nickel_elapsed_ms
        cache_status: "none"
        stderr: ($ncl_res.stderr | str trim)
      }
    }

    $exported = ($ncl_res.stdout | from json)
  }

  let top_keys = ($exported | columns)
  let services_tested = ($exported.services | length)
  let ratchet_in_ncl = ($exported | get -o nix_elimination_ratchet | default false)
  if not $ratchet_in_ncl {
    emit-failure $json "nickel_ratchet" $chosen_evaluator $nickel_subprocesses "onixos/tests.ncl exported nix_elimination_ratchet != true" {
      repo: $root
      nickel_bin: $nickel_bin
      mantle_bin: $mantle_bin
      onixos_lib: $lib_dir
    }
  }

  # 2. Run pure-Nushell 6-ratchet enforcement gate (zero Nix).
  let ratchet_script = ($root | path join "onixos/tools/nix-elimination-ratchet.nu")
  let t_rat = (date now)
  let rat_res = (^nu $ratchet_script --repo $root --json | complete)
  let ratchet_elapsed_ms = ((((date now) - $t_rat) / 1ms) | math round --precision 2)

  let ratchet_parsed = (try { $rat_res.stdout | from json } catch { null })
  let ratchet_ok = ($rat_res.exit_code == 0) and ($ratchet_parsed != null) and ($ratchet_parsed.passed == true)

  # 3. Run pure-Nushell stack contract & Nix<->Nickel parity gate (zero Nix, enabled by default).
  let stack_contracts_script = ($root | path join "onixos/tools/verify-stack-contracts.nu")
  mut stack_contracts_elapsed_ms = 0.0
  mut stack_contracts_parsed: any = null
  mut stack_contracts_ok = true
  mut stack_contracts_stdout = ""
  mut stack_contracts_stderr = ""

  if not $skip_stack_contracts {
    if not ($stack_contracts_script | path exists) {
      $stack_contracts_ok = false
      $stack_contracts_stderr = $"missing stack contracts gate: ($stack_contracts_script)"
    } else {
      let t_sc = (date now)
      let sc_res = (^nu $stack_contracts_script --repo $root --json | complete)
      $stack_contracts_elapsed_ms = ((((date now) - $t_sc) / 1ms) | math round --precision 2)
      $stack_contracts_stdout = $sc_res.stdout
      $stack_contracts_stderr = $sc_res.stderr
      $stack_contracts_parsed = (try { $sc_res.stdout | from json } catch { null })
      let sc_zero_nix = if $stack_contracts_parsed != null {
        (($stack_contracts_parsed | get -o nix_invocations | default 1) == 0)
      } else {
        false
      }
      $stack_contracts_ok = (
        ($sc_res.exit_code == 0)
        and ($stack_contracts_parsed != null)
        and (($stack_contracts_parsed | get -o passed | default false) == true)
        and $sc_zero_nix
      )
    }
  }

  let total_elapsed_ms = ((((date now) - $t_total) / 1ms) | math round --precision 2)
  let passed = ($ratchet_ok and $stack_contracts_ok)

  let report = {
    schema: "onixos.verify-pure.v1"
    passed: $passed
    evaluator: $chosen_evaluator
    nix_invocations: 0
    nickel_subprocesses: $nickel_subprocesses
    cache_status: $cache_status
    fleet_cache_hit: $fleet_cache_hit
    parallel: $used_parallel
    repo: $root
    nickel_bin: $nickel_bin
    mantle_bin: $mantle_bin
    cache_dir: $effective_cache_dir
    closure_blake3: $closure_blake3
    onixos_lib: $lib_dir
    nickel_elapsed_ms: $nickel_elapsed_ms
    ratchet_elapsed_ms: $ratchet_elapsed_ms
    stack_contracts_elapsed_ms: $stack_contracts_elapsed_ms
    total_elapsed_ms: $total_elapsed_ms
    exported_fields: ($top_keys | length)
    services_tested: $services_tested
    nickel_ratchet_passed: $ratchet_in_ncl
    ratchet_passed: $ratchet_ok
    ratchet: $ratchet_parsed
    stack_contracts_skipped: $skip_stack_contracts
    stack_contracts_passed: $stack_contracts_ok
    stack_contracts: $stack_contracts_parsed
  }

  if $json {
    print ($report | to json)
  } else {
    let active_bin = if $chosen_evaluator == "mantle" { $mantle_bin } else { $nickel_bin }
    let sc_summary = if $skip_stack_contracts {
      "SKIPPED (--skip-stack-contracts)"
    } else if $stack_contracts_ok {
      let sc_pass = ($stack_contracts_parsed | get -o summary.pass | default 0)
      let sc_total = ($stack_contracts_parsed | get -o summary.total | default 0)
      $"PASS \(($stack_contracts_elapsed_ms) ms, ($sc_pass)/($sc_total) checks\)"
    } else {
      $"FAIL \(($stack_contracts_elapsed_ms) ms\)"
    }
    print $"=== Pure-Nickel OnixOS Verification \(nix_invocations=0, nickel_subprocesses=($nickel_subprocesses)\) ==="
    print $"  evaluator       : ($chosen_evaluator) \(($active_bin)\)"
    print $"  cache_status    : ($cache_status) \(fleet_cache_hit=($fleet_cache_hit), parallel=($used_parallel)\)"
    print $"  onixos_lib      : ($lib_dir)"
    print $"  onixos/tests.ncl: PASS \(($nickel_elapsed_ms) ms, ($top_keys | length) suites/audits, ($services_tested) tested services\)"
    print $"  ratchet gate    : (if $ratchet_ok { 'PASS' } else { 'FAIL' }) \(($ratchet_elapsed_ms) ms\)"
    print $"  stack contracts : ($sc_summary)"
    print $"  total wall time : ($total_elapsed_ms) ms"
    if not $ratchet_ok {
      print $rat_res.stdout
      print $rat_res.stderr
    }
    if (not $skip_stack_contracts) and (not $stack_contracts_ok) {
      print $stack_contracts_stdout
      print $stack_contracts_stderr
    }
    print $"VERDICT: (if $passed { 'PASS' } else { 'FAIL' })"
  }

  if not $passed {
    exit 1
  }
}
