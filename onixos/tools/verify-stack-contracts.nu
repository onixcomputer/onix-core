#!/usr/bin/env nu
# Pure-Nushell static stack contract & Nix<->Nickel parity verifier for OnixOS (`onix-core`).
#
# Performs fast, zero-Python, zero-Bash, zero-Nix contract checks across `onixos/services/*.ncl`,
# `onixos/tools/*.nu`, and `modules/mantle-fleet/default.nix`:
#   1. CLI drift audit (invalid/drifted `mantle` / `onix` flags & raw `/nix/store/` ExecStart leaks)
#   2. Systemd `ExecStart*` binary & flag contract audit across `onixos/services/mantle-*.ncl`
#   3. Nix <-> Nickel parity check between `modules/mantle-fleet/default.nix` and `onixos/services/mantle-fleet.ncl`
#   4. Optional `vein` Nickel structural scorecard check
#   5. Optional `lattice lint --json` workflow check on `onixos/workflows/*.ncl`
#
# Zero Python, zero Bash/POSIX coreutils, zero Nix daemon/evaluator calls.

const SCHEMA = "onixos.stack-contracts.v1"

const MANTLE_GLOBAL_FLAGS = [
  "--state-dir"
  "--store"
  "--store-prefix"
  "--nix-compat"
  "--store-backend"
  "--base-store"
  "--remote-binding-config"
  "--log-level"
  "-v"
  "--verbose"
  "--json"
]

const MANTLE_GLOBAL_VALUE_FLAGS = [
  "--state-dir"
  "--store"
  "--store-prefix"
  "--store-backend"
  "--base-store"
  "--remote-binding-config"
  "--log-level"
]

const MANTLE_SUBCOMMAND_FLAGS = {
  "rust-cache serve": [
    "--policy"
    "--receipt-dir"
    "--once"
    "--json"
    "-v"
    "--verbose"
    "--log-level"
  ]
  "rust-cache cas-serve": [
    "--bind"
    "--store"
    "--iroh-bind"
    "--iroh-secret-key"
    "--peers"
    "--host"
    "--json"
    "-v"
    "--verbose"
    "--log-level"
  ]
  "mount omnibin": [
    "--mountpoint"
    "--index"
    "--mantle-bin"
    "--store-prefix"
    "--threads"
    "--json"
    "-v"
    "--verbose"
    "--log-level"
  ]
  "store lazy-mount": [
    "--mountpoint"
    "--substituter"
    "--trusted-public-key"
    "--threads"
    "--prefetch-background"
    "--json"
    "-v"
    "--verbose"
    "--log-level"
  ]
  "eval-daemon serve": [
    "--listen"
    "--allow-non-loopback"
    "--max-requests"
    "--max-sessions"
    "-I"
    "--import-path"
    "--prewarm"
    "--prewarm-attr"
    "--cache-dir"
    "--json"
    "-v"
    "--verbose"
    "--log-level"
  ]
  "home apply": [
    "--home"
    "--expect-generation"
    "--skip-preflight"
    "--skip-hooks"
    "--skip-credentials"
    "--runtime-dir"
    "--adopt"
    "--json"
    "-v"
    "--verbose"
    "--log-level"
  ]
  "home doctor": [
    "--home"
    "--fix"
    "--json"
    "-v"
    "--verbose"
    "--log-level"
  ]
}

def elapsed-ms [started: datetime]: nothing -> float {
  ((((date now) - $started) / 1ms) | math round --precision 2)
}

def make-check [
  name: string
  status: string
  started: datetime
  summary: string
  details?: record
]: nothing -> record {
  {
    name: $name
    status: $status
    elapsed_ms: (elapsed-ms $started)
    summary: $summary
    details: (if $details == null { {} } else { $details })
  }
}

def find-tool [name: string]: nothing -> string {
  let on_path = (which $name | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let home = ($env.HOME? | default "")
  if ($home | is-not-empty) {
    let local_bin = ($home | path join ".local/bin" $name)
    if ($local_bin | path exists) {
      return $local_bin
    }
  }
  ""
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

def git-has-ref [repo: string, ref_name: string]: nothing -> bool {
  let res = (try { ^git -C $repo rev-parse --verify --quiet $ref_name | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
  $res.exit_code == 0
}

def split-ncl-prod-lines [raw: string]: nothing -> list<record> {
  # Return lines before the unit test block (`tests =` or `tests | not_exported =`).
  mut out = []
  for row in ($raw | lines | enumerate) {
    if ($row.item =~ '^\s*tests(\s*\|\s*not_exported)?\s*=') {
      break
    }
    $out = ($out | append { line: ($row.index + 1), text: $row.item })
  }
  $out
}

def probe-live-cli-contracts []: nothing -> record {
  let mantle_bin = (find-tool "mantle")
  let onix_bin = (find-tool "onix")
  mut violations = []
  mut probed = {}

  if ($mantle_bin | is-not-empty) {
    let add_res = (try { ^$mantle_bin store add-path --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
    let add_help = $"($add_res.stdout)\n($add_res.stderr)"
    let has_export = ($add_help | str contains "--export")
    let has_export_root = ($add_help | str contains "--export-root")
    $probed = ($probed | insert mantle_add_path {
      bin: $mantle_bin
      exit_code: $add_res.exit_code
      has_export: $has_export
      has_export_root: $has_export_root
    })
    if ($add_res.exit_code != 0) or (not $has_export) {
      $violations = ($violations | append "live `mantle store add-path --help` did not advertise expected `--export` flag")
    }
  }

  if ($onix_bin | is-not-empty) {
    let onix_res = (try { ^$onix_bin --help | complete } catch { { exit_code: 1, stdout: "", stderr: "" } })
    let onix_help = $"($onix_res.stdout)\n($onix_res.stderr)"
    let has_deploy = ($onix_help =~ '(?m)^\s+deploy\b')
    let has_activate = ($onix_help =~ '(?m)^\s+activate\b')
    let has_switch_cmd = ($onix_help =~ '(?m)^\s+switch\b')
    let has_top_repo = ($onix_help =~ '(?m)^\s+--repo\b')
    $probed = ($probed | insert onix_cli {
      bin: $onix_bin
      exit_code: $onix_res.exit_code
      has_deploy: $has_deploy
      has_activate: $has_activate
      has_switch_cmd: $has_switch_cmd
      has_top_repo: $has_top_repo
    })
    if ($onix_res.exit_code != 0) or (not $has_deploy) or (not $has_activate) {
      $violations = ($violations | append "live `onix --help` missing expected deploy/activate subcommands")
    }
  }

  {
    probed: $probed
    violations: $violations
  }
}

def check-cli-drift [repo: string]: nothing -> record {
  let t0 = (date now)
  let svc_files = (try { glob ($repo | path join "onixos/services/*.ncl") | sort } catch { [] })
  let tool_files = (
    try { glob ($repo | path join "onixos/tools/*.nu") | sort } catch { [] }
    | where { |p| ($p | path basename) != "verify-stack-contracts.nu" }
  )
  let nix_fleet = ($repo | path join "modules/mantle-fleet/default.nix")
  let all_files = (
    $svc_files
    | append $tool_files
    | append (if ($nix_fleet | path exists) { [$nix_fleet] } else { [] })
  )

  mut violations = []

  for file_path in $all_files {
    let rel = ($file_path | path relative-to $repo)
    let raw = (try { open --raw $file_path } catch { "" })
    let is_ncl = ($rel | str ends-with ".ncl")
    let scan_rows = if $is_ncl {
      (split-ncl-prod-lines $raw)
    } else {
      ($raw | lines | enumerate | each { |r| { line: ($r.index + 1), text: $r.item } })
    }

    for row in $scan_rows {
      let trimmed = ($row.text | str trim)
      if ($trimmed | is-empty) or ($trimmed | str starts-with "#") {
        continue
      }

      if ($trimmed =~ 'add-path[^\n]*--export-root') {
        $violations = ($violations | append {
          path: $rel
          line: $row.line
          rule: "drifted_mantle_add_path_export_root"
          message: "invalid flag `--export-root` on `mantle store add-path` (use `--export` + `--store <DIR>`)"
          snippet: $trimmed
        })
      }

      if ($trimmed =~ '(?:^|[\s`"''(\^$])onix\s+switch\b') {
        $violations = ($violations | append {
          path: $rel
          line: $row.line
          rule: "drifted_onix_switch"
          message: "invalid `onix switch` subcommand (use `onix deploy`, `onix activate`, or `onix onixos-rebuild-switch`)"
          snippet: $trimmed
        })
      }

      if ($trimmed =~ '(?:^|[\s`"''(\^$])onix\s+--repo\b') {
        $violations = ($violations | append {
          path: $rel
          line: $row.line
          rule: "drifted_onix_top_level_repo_flag"
          message: "unsupported top-level `onix --repo` flag (pass subcommand-scoped flags instead)"
          snippet: $trimmed
        })
      }
    }
  }

  # Pure Mantle service unit ExecStart* raw `/nix/store/` leak check.
  let mantle_svcs = (try { glob ($repo | path join "onixos/services/mantle-*.ncl") | sort } catch { [] })
  for svc_path in $mantle_svcs {
    let rel = ($svc_path | path relative-to $repo)
    let raw = (try { open --raw $svc_path } catch { "" })
    let prod_rows = (split-ncl-prod-lines $raw)
    for row in $prod_rows {
      let trimmed = ($row.text | str trim)
      if ($trimmed =~ '^Exec(Start|StartPre|StartPost|Reload|Stop)\s*=\s*"') and ($trimmed | str contains "/nix/store/") {
        $violations = ($violations | append {
          path: $rel
          line: $row.line
          rule: "raw_nix_store_in_mantle_execstart"
          message: "raw `/nix/store/` path leaked in pure Mantle service unit Exec* directive"
          snippet: $trimmed
        })
      }
    }
  }

  let live = (probe-live-cli-contracts)
  for lv in $live.violations {
    $violations = ($violations | append {
      path: "<live-cli>"
      line: 0
      rule: "live_cli_probe"
      message: $lv
      snippet: ""
    })
  }

  let details = {
    files_scanned: ($all_files | length)
    mantle_services_scanned: ($mantle_svcs | length)
    live_cli_probe: $live.probed
    violations: $violations
  }

  if ($violations | is-not-empty) {
    return (make-check "cli_drift_audit" "fail" $t0 $"($violations | length) CLI drift / store-leak violation\(s\) across ($all_files | length) files" $details)
  }

  make-check "cli_drift_audit" "pass" $t0 $"($all_files | length) files clean \(0 drifted CLI flags, 0 raw /nix/store/ ExecStart leaks\)" $details
}

def validate-mantle-tokens [tokens: list<string>]: nothing -> record {
  # Parse optional global flags, then subcommand pair (cmd1 + cmd2), then subcommand flags.
  mut idx = 0
  let n = ($tokens | length)
  mut global_flags = []
  mut violations = []

  while $idx < $n {
    let tok = ($tokens | get $idx)
    if ($tok | str starts-with "-") {
      let flag_name = ($tok | split row "=" | first)
      if not ($flag_name in $MANTLE_GLOBAL_FLAGS) {
        $violations = ($violations | append $"unknown global mantle flag `($flag_name)` before subcommand")
      } else {
        $global_flags = ($global_flags | append $flag_name)
      }
      if ($flag_name in $MANTLE_GLOBAL_VALUE_FLAGS) and (not ($tok | str contains "=")) {
        $idx = $idx + 2
      } else {
        $idx = $idx + 1
      }
    } else {
      break
    }
  }

  if ($idx + 1) >= $n {
    return {
      ok: false
      subcommand: ($tokens | slice $idx.. | str join " ")
      global_flags: $global_flags
      sub_flags: []
      violations: ($violations | append "mantle invocation missing `<command> <subcommand>` pair")
    }
  }

  let cmd1 = ($tokens | get $idx)
  let cmd2 = ($tokens | get ($idx + 1))
  let subcmd = $"($cmd1) ($cmd2)"
  let allowed_sub_flags = ($MANTLE_SUBCOMMAND_FLAGS | get -o $subcmd)

  if $allowed_sub_flags == null {
    return {
      ok: false
      subcommand: $subcmd
      global_flags: $global_flags
      sub_flags: []
      violations: ($violations | append $"unregistered or invalid mantle ExecStart subcommand `mantle ($subcmd)`")
    }
  }

  let valid_after = ($allowed_sub_flags | append $MANTLE_GLOBAL_FLAGS | uniq)
  mut sub_flags = []
  mut j = $idx + 2
  while $j < $n {
    let tok = ($tokens | get $j)
    if ($tok | str starts-with "-") {
      # Skip Nickel template interpolations such as `%{adopt_flag}%{skip_hooks_flag}--json` cleanly.
      let cleaned = if ($tok | str contains "%{") {
        let m = ($tok | parse -r '(?<flag>--[A-Za-z0-9-]+)$')
        if ($m | is-not-empty) { $m.0.flag } else { $tok }
      } else {
        ($tok | split row "=" | first)
      }
      if ($cleaned | str starts-with "-") and (not ($cleaned | str contains "%{")) {
        if not ($cleaned in $valid_after) {
          $violations = ($violations | append $"invalid flag `($cleaned)` for `mantle ($subcmd)`")
        } else {
          $sub_flags = ($sub_flags | append $cleaned)
        }
      }
    } else if ($tok | str contains "%{") and ($tok | str contains "--") {
      # Handle adjacent interpolation + literal flag like `%{adopt_flag}%{skip_hooks_flag}--json`.
      let m = ($tok | parse -r '(?<flag>--[A-Za-z0-9-]+)$')
      if ($m | is-not-empty) {
        let flag = $m.0.flag
        if not ($flag in $valid_after) {
          $violations = ($violations | append $"invalid flag `($flag)` for `mantle ($subcmd)`")
        } else {
          $sub_flags = ($sub_flags | append $flag)
        }
      }
    }
    $j = $j + 1
  }

  {
    ok: ($violations | is-empty)
    subcommand: $subcmd
    global_flags: $global_flags
    sub_flags: $sub_flags
    violations: $violations
  }
}

def check-execstart-contracts [repo: string]: nothing -> record {
  let t0 = (date now)
  let mantle_svcs = (try { glob ($repo | path join "onixos/services/mantle-*.ncl") | sort } catch { [] })
  mut audited = []
  mut violations = []

  for svc_path in $mantle_svcs {
    let rel = ($svc_path | path relative-to $repo)
    let raw = (try { open --raw $svc_path } catch { "" })
    let prod_rows = (split-ncl-prod-lines $raw)

    for row in $prod_rows {
      let trimmed = ($row.text | str trim)
      let m = ($trimmed | parse -r '^(?<directive>Exec(?:Start|StartPre|StartPost|Reload))\s*=\s*"(?<cmd>.*)",?$')
      if ($m | is-empty) {
        continue
      }
      let directive = $m.0.directive
      let cmd = $m.0.cmd

      # Reject direct execution of non-existent standalone binaries `mantle-rust-cache` or `mantle-cas-http`.
      if ($cmd =~ '(?:^|[\s/])mantle-(rust-cache|cas-http)(?:\s|$)') {
        $violations = ($violations | append {
          path: $rel
          line: $row.line
          directive: $directive
          binary: "mantle-standalone-drift"
          message: "standalone `mantle-rust-cache`/`mantle-cas-http` binary does not exist; use `mantle rust-cache serve|cas-serve`"
          cmd: $cmd
        })
        continue
      }

      # Check mantle-rustc-wrapper / mantle-gocache-prog if directly invoked in ExecStart.
      if ($cmd =~ '(?:^|[\s/])(mantle-rustc-wrapper|mantle-gocache-prog)(?:\s|$)') {
        let bm = ($cmd | parse -r '(?<bin>mantle-(?:rustc-wrapper|gocache-prog))(?<rest>.*)$')
        let bin_name = if ($bm | is-not-empty) { $bm.0.bin } else { "mantle-wrapper" }
        let rest = if ($bm | is-not-empty) { ($bm.0.rest | str trim) } else { "" }
        if ($rest | str contains "--export-root") {
          $violations = ($violations | append {
            path: $rel
            line: $row.line
            directive: $directive
            binary: $bin_name
            message: $"invalid `--export-root` flag passed to `($bin_name)`"
            cmd: $cmd
          })
        } else {
          $audited = ($audited | append {
            path: $rel
            line: $row.line
            directive: $directive
            binary: $bin_name
            subcommand: "<wrapper>"
            status: "pass"
          })
        }
        continue
      }

      # Check direct or wrapper-forwarded `mantle` invocations:
      # e.g. `%{p."mantle-bin"}/bin/mantle ...` or `%{mantle_bin} ...` or `/run/current-system/sw/bin/mantle ...`
      let mantle_match = ($cmd | parse -r '(?:/bin/mantle|%\{mantle_bin\})\s+(?<args>.+)$')
      if ($mantle_match | is-not-empty) {
        let arg_tokens = ($mantle_match.0.args | str trim | split row -r '\s+' | where { |t| $t | is-not-empty })
        let res = (validate-mantle-tokens $arg_tokens)
        if $res.ok {
          $audited = ($audited | append {
            path: $rel
            line: $row.line
            directive: $directive
            binary: "mantle"
            subcommand: $res.subcommand
            global_flags: $res.global_flags
            sub_flags: $res.sub_flags
            status: "pass"
          })
        } else {
          for v in $res.violations {
            $violations = ($violations | append {
              path: $rel
              line: $row.line
              directive: $directive
              binary: "mantle"
              subcommand: $res.subcommand
              message: $v
              cmd: $cmd
            })
          }
        }
      } else {
        # Record non-mantle launcher directives (e.g. pure Nushell wrappers) for coverage visibility.
        $audited = ($audited | append {
          path: $rel
          line: $row.line
          directive: $directive
          binary: (if ($cmd | str contains "/nu ") or ($cmd | str contains "%{nu_bin") or ($cmd | str contains "%{nu_bin_path") or ($cmd | str contains "%{cfg.nu_bin") { "nu-launcher" } else { "other" })
          subcommand: null
          status: "pass"
        })
      }
    }
  }

  let mantle_direct_count = ($audited | where binary == "mantle" | length)
  let details = {
    services_scanned: ($mantle_svcs | length)
    directives_audited: ($audited | length)
    mantle_cli_invocations_verified: $mantle_direct_count
    audited: $audited
    violations: $violations
  }

  if ($violations | is-not-empty) {
    return (make-check "execstart_contract_audit" "fail" $t0 $"($violations | length) systemd ExecStart contract violation\(s\) across ($mantle_svcs | length) mantle-*.ncl services" $details)
  }

  make-check "execstart_contract_audit" "pass" $t0 $"($audited | length) ExecStart* directives audited across ($mantle_svcs | length) mantle-*.ncl services \(($mantle_direct_count) mantle CLI contracts verified\)" $details
}

def extract-first-capture [raw: string, pattern: string]: nothing -> any {
  for line in ($raw | lines) {
    let m = ($line | parse -r $pattern)
    if ($m | is-not-empty) {
      return ($m.0 | values | first)
    }
  }
  null
}

def check-nix-nickel-parity [repo: string]: nothing -> record {
  let t0 = (date now)
  let nix_path = ($repo | path join "modules/mantle-fleet/default.nix")
  let ncl_path = ($repo | path join "onixos/services/mantle-fleet.ncl")

  if not ($nix_path | path exists) {
    return (make-check "nix_nickel_parity" "fail" $t0 $"missing ($nix_path)" { nix_path: $nix_path, ncl_path: $ncl_path })
  }
  if not ($ncl_path | path exists) {
    return (make-check "nix_nickel_parity" "fail" $t0 $"missing ($ncl_path)" { nix_path: $nix_path, ncl_path: $ncl_path })
  }

  let nix_raw = (open --raw $nix_path)
  let ncl_raw = (open --raw $ncl_path)
  let ncl_prod = (split-ncl-prod-lines $ncl_raw | each { |r| $r.text } | str join "\n")

  # Extract key env vars and socket/port constants from Nix.
  let nix_async_pub = (extract-first-capture $nix_raw 'MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH\s*=\s*"(?<v>[^"]+)"')
  let nix_fairness = (extract-first-capture $nix_raw 'MANTLE_COMPILE_SLOT_FAIRNESS\s*=\s*"(?<v>[^"]+)"')
  let nix_ucan_file = (extract-first-capture $nix_raw 'MANTLE_CAS_UCAN_TOKEN_FILE\s*=\s*"(?<v>[^"]+)"')
  let nix_http_port = (extract-first-capture $nix_raw '^\s*default\s*=\s*(?<v>7780)\s*;')
  let nix_iroh_port = (extract-first-capture $nix_raw '^\s*default\s*=\s*(?<v>7781)\s*;')
  let nix_rt_dir = (extract-first-capture $nix_raw 'mantleRustCacheRuntimeDirName\s*=\s*"(?<v>[^"]+)"')
  let nix_sock_rel = (extract-first-capture $nix_raw 'mantleRustCacheSocket\s*=\s*"\$\{mantleRustCacheRuntimeDir\}/(?<v>[^"]+)"')
  let nix_socket = if ($nix_rt_dir != null) and ($nix_sock_rel != null) { $"/run/($nix_rt_dir)/($nix_sock_rel)" } else { null }
  let nix_policy = (extract-first-capture $nix_raw 'mantleRustCachePolicyFile\s*=\s*"(?<v>[^"]+)"')
  let nix_has_serve = ($nix_raw | str contains '"rust-cache serve"')
  let nix_has_cas_serve = ($nix_raw | str contains '"rust-cache cas-serve"')

  # Extract matching values from Nickel production section.
  let ncl_async_pub = (extract-first-capture $ncl_prod '"MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH=(?<v>[^"]+)"')
  let ncl_fairness = (extract-first-capture $ncl_prod '"MANTLE_COMPILE_SLOT_FAIRNESS=(?<v>[^"]+)"')
  let ncl_ucan_var = (extract-first-capture $ncl_prod 'let\s+ucan_token_file\s*=\s*"(?<v>[^"]+)"')
  let ncl_ucan_bound = ($ncl_prod | str contains '"MANTLE_CAS_UCAN_TOKEN_FILE=%{ucan_token_file}"')
  let ncl_ucan_file = if $ncl_ucan_bound { $ncl_ucan_var } else { (extract-first-capture $ncl_prod '"MANTLE_CAS_UCAN_TOKEN_FILE=(?<v>[^"]+)"') }
  let ncl_http_port = (extract-first-capture $ncl_prod '^\s*=\s*(?<v>7780)\s*,')
  let ncl_iroh_port = (extract-first-capture $ncl_prod '^\s*=\s*(?<v>7781)\s*,')
  let ncl_rt_dir = (extract-first-capture $ncl_prod 'let\s+runtime_dir_name\s*=\s*"(?<v>[^"]+)"')
  let ncl_sock_rel = (extract-first-capture $ncl_prod 'let\s+cache_socket_path\s*=\s*"%\{runtime_dir\}/(?<v>[^"]+)"')
  let ncl_socket = if ($ncl_rt_dir != null) and ($ncl_sock_rel != null) { $"/run/($ncl_rt_dir)/($ncl_sock_rel)" } else { null }
  let ncl_policy = (extract-first-capture $ncl_prod 'let\s+policy_file\s*=\s*"(?<v>[^"]+)"')
  let ncl_has_serve = ($ncl_prod | str contains "rust-cache serve")
  let ncl_has_cas_serve = ($ncl_prod | str contains "rust-cache cas-serve")

  let pairs = [
    { key: "MANTLE_RUST_CACHE_ASYNC_SHARED_PUBLISH", nix: $nix_async_pub, nickel: $ncl_async_pub }
    { key: "MANTLE_COMPILE_SLOT_FAIRNESS", nix: $nix_fairness, nickel: $ncl_fairness }
    { key: "MANTLE_CAS_UCAN_TOKEN_FILE", nix: $nix_ucan_file, nickel: $ncl_ucan_file }
    { key: "cas_http_port", nix: $nix_http_port, nickel: $ncl_http_port }
    { key: "cas_iroh_port", nix: $nix_iroh_port, nickel: $ncl_iroh_port }
    { key: "rust_cache_socket", nix: $nix_socket, nickel: $ncl_socket }
    { key: "rust_cache_policy_file", nix: $nix_policy, nickel: $ncl_policy }
    { key: "subcommand_rust_cache_serve", nix: $nix_has_serve, nickel: $ncl_has_serve }
    { key: "subcommand_rust_cache_cas_serve", nix: $nix_has_cas_serve, nickel: $ncl_has_cas_serve }
  ]

  mut mismatches = []
  for item in $pairs {
    if ($item.nix == null) or ($item.nickel == null) or ($item.nix != $item.nickel) or ($item.nix == false) {
      $mismatches = ($mismatches | append $item)
    }
  }

  let details = {
    nix_file: "modules/mantle-fleet/default.nix"
    nickel_file: "onixos/services/mantle-fleet.ncl"
    invariants_checked: ($pairs | length)
    pairs: $pairs
    mismatches: $mismatches
  }

  if ($mismatches | is-not-empty) {
    return (make-check "nix_nickel_parity" "fail" $t0 $"($mismatches | length)/($pairs | length) Nix<->Nickel parity mismatch\(es\) between default.nix and mantle-fleet.ncl" $details)
  }

  make-check "nix_nickel_parity" "pass" $t0 $"($pairs | length)/($pairs | length) critical env vars, ports, socket & subcommands match across Nix and Nickel" $details
}

def check-vein-nickel [repo: string, strict: bool]: nothing -> record {
  let t0 = (date now)
  let vein_bin = (find-tool "vein")
  if ($vein_bin | is-empty) {
    let st = if $strict { "fail" } else { "warn" }
    return (make-check "vein_nickel_check" $st $t0 "vein binary not found on PATH" { tool: "vein", installed: false })
  }

  let has_origin_main = (git-has-ref $repo "origin/main")
  mut args = ["--scorecard" "--lang" "nickel"]
  if $has_origin_main {
    $args = ($args | append ["--diff-base" "origin/main"])
  }
  $args = ($args | append [$repo])

  let res = (^$vein_bin ...$args | complete)
  let combined = $"($res.stdout)\n($res.stderr)"
  let m = ($combined | parse -r 'matches=(?<matches>[0-9]+)\s+clusters=(?<clusters>[0-9]+)\s+type_clusters=(?<type_clusters>[0-9]+)')
  let matches = if ($m | is-not-empty) { ($m.0.matches | into int) } else { null }
  let clusters = if ($m | is-not-empty) { ($m.0.clusters | into int) } else { null }

  if $res.exit_code != 0 {
    return (make-check "vein_nickel_check" "fail" $t0 $"vein --lang nickel exited with code ($res.exit_code)" {
      tool: $vein_bin
      exit_code: $res.exit_code
      stderr: ($res.stderr | str trim)
    })
  }

  make-check "vein_nickel_check" "pass" $t0 $"vein Nickel scorecard clean \(matches=($matches | default '?'), clusters=($clusters | default '?')\)" {
    tool: $vein_bin
    diff_base: (if $has_origin_main { "origin/main" } else { null })
    matches: $matches
    clusters: $clusters
  }
}

def check-lattice-workflows [repo: string, strict: bool]: nothing -> record {
  let t0 = (date now)
  let lattice_bin = (find-tool "lattice")
  if ($lattice_bin | is-empty) {
    let st = if $strict { "fail" } else { "warn" }
    return (make-check "lattice_workflow_lint" $st $t0 "lattice binary not found on PATH" { tool: "lattice", installed: false })
  }

  let workflows = (try { glob ($repo | path join "onixos/workflows/*.ncl") | sort } catch { [] })
  if ($workflows | is-empty) {
    return (make-check "lattice_workflow_lint" "pass" $t0 "0 workflow .ncl files under onixos/workflows/" {
      tool: $lattice_bin
      workflows_checked: 0
    })
  }

  mut results = []
  mut failed = []
  mut total_warnings = 0

  for wf in $workflows {
    let rel = ($wf | path relative-to $repo)
    let res = (^$lattice_bin lint --json $wf | complete)
    let parsed = (try { $res.stdout | from json } catch { null })
    let passed = if $parsed != null {
      ($res.exit_code == 0) and (($parsed | get -o passed | default false) == true) and (($parsed | get -o fatal_count | default 1) == 0)
    } else {
      false
    }
    let warn_count = if $parsed != null { ($parsed | get -o warning_count | default 0) } else { 0 }
    let fatal_count = if $parsed != null { ($parsed | get -o fatal_count | default 1) } else { 1 }
    $total_warnings = $total_warnings + $warn_count

    let row = {
      path: $rel
      passed: $passed
      fatal_count: $fatal_count
      warning_count: $warn_count
    }
    $results = ($results | append $row)
    if not $passed {
      $failed = ($failed | append ($row | merge { stderr: ($res.stderr | str trim) }))
    }
  }

  if ($failed | is-not-empty) {
    return (make-check "lattice_workflow_lint" "fail" $t0 $"($failed | length)/($workflows | length) OnixOS Lattice workflow\(s\) failed lint" {
      tool: $lattice_bin
      workflows_checked: ($workflows | length)
      total_warnings: $total_warnings
      failed: $failed
    })
  }

  make-check "lattice_workflow_lint" "pass" $t0 $"($workflows | length)/($workflows | length) OnixOS Lattice workflow\(s\) passed lint \(0 fatal, ($total_warnings) advisory warning\(s\)\)" {
    tool: $lattice_bin
    workflows_checked: ($workflows | length)
    total_warnings: $total_warnings
    workflows: $results
  }
}

def main [
  --repo: string  # Path to onix-core repository root (auto-detected if omitted)
  --json          # Emit machine-readable JSON (schema: onixos.stack-contracts.v1)
  --strict        # Fail if optional shift-left tools (vein, lattice) are missing
]: nothing -> nothing {
  let t_total = (date now)
  let root = (resolve-repo-root $repo)

  let checks = [
    (check-cli-drift $root)
    (check-execstart-contracts $root)
    (check-nix-nickel-parity $root)
    (check-vein-nickel $root $strict)
    (check-lattice-workflows $root $strict)
  ]

  let fail_count = ($checks | where status == "fail" | length)
  let warn_count = ($checks | where status == "warn" | length)
  let pass_count = ($checks | where status == "pass" | length)
  let passed = ($fail_count == 0)
  let verdict = if $passed { "PASS" } else { "FAIL" }

  let report = {
    schema: $SCHEMA
    verdict: $verdict
    passed: $passed
    nix_invocations: 0
    repo: $root
    strict: $strict
    elapsed_ms: (elapsed-ms $t_total)
    summary: {
      total: ($checks | length)
      pass: $pass_count
      warn: $warn_count
      fail: $fail_count
    }
    checks: $checks
  }

  if $json {
    print ($report | to json)
  } else {
    print $"=== OnixOS Stack Contracts & Nix<->Nickel Parity Gate \(nix_invocations=0, strict=($strict)\) ==="
    for c in $checks {
      let badge = ($c.status | str uppercase | fill -a left -w 4)
      print $"  [($badge)] ($c.name | fill -a left -w 26) ($c.elapsed_ms) ms  ($c.summary)"
    }
    print $"VERDICT: ($verdict) \(pass=($pass_count), warn=($warn_count), fail=($fail_count), total=($report.elapsed_ms) ms\)"
  }

  if not $passed {
    exit 1
  }
}
