#!/usr/bin/env nu
# Pure-Nushell static stack contract & Nix<->Nickel parity verifier for OnixOS (`onix-core`).
#
# Performs fast, zero-Python, zero-Bash, zero-Nix contract checks across `onixos/services/*.ncl`,
# `onixos/tools/*.nu`, and `modules/mantle-fleet/default.nix`:
#   1. CLI drift audit (invalid/drifted `mantle` / `onix` flags & raw `/nix/store/` Exec* / script leaks)
#   2. Systemd `ExecStart*` / `ExecReload` / `ExecStop*` & embedded `.nu` launcher script contract audit
#      across `onixos/services/mantle-*.ncl` (single-line, multi-line, and embedded Nushell invocations)
#   3. Shift-left FUSE systemd unit contract audit across `onixos/services/mantle-*.ncl`
#      (setuid `/run/wrappers/bin` before `/run/current-system/sw/bin` in `PATH` + `ExecStopPost` `fusermount3 -uz`)
#   4. Dynamic, symmetric Nix <-> Nickel parity check between `modules/mantle-fleet/default.nix` and
#      `onixos/services/mantle-fleet.ncl` (LoadCredential, MANTLE_* env vars, After/Wants units, ports, sockets)
#   5. Fail-closed `vein` Nickel structural scorecard check (`--json`, fails on `total_matches > 0`)
#   6. `lattice lint --json` workflow check on `onixos/workflows/*.ncl`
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
  "-h"
  "--help"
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

const MANTLE_TOP_LEVEL_COMMANDS = [
  "ca-store"
  "eval-daemon"
  "home"
  "hyperstore"
  "mount"
  "receipt"
  "root"
  "rust-cache"
  "serve"
  "store"
  "tree"
  "ucan"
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
    "-h"
    "--help"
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
    "-h"
    "--help"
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
    "-h"
    "--help"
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
    "-h"
    "--help"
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
    "-h"
    "--help"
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
    "-h"
    "--help"
  ]
  "home doctor": [
    "--home"
    "--fix"
    "--json"
    "-v"
    "--verbose"
    "--log-level"
    "-h"
    "--help"
  ]
  "compat install": [
    "--bin-dir"
    "--mode"
    "--force"
    "--json"
    "-v"
    "--verbose"
    "--log-level"
    "-h"
    "--help"
  ]
  "ucan keygen": [
    "--out-dir"
    "--json"
    "-h"
    "--help"
  ]
  "ucan mint": [
    "--signing-key"
    "--audience"
    "--cap"
    "--ttl-secs"
    "--resource"
    "--json"
    "-h"
    "--help"
  ]
  "ucan verify": [
    "--verifying-key"
    "--cap"
    "--resource"
    "--token"
    "--json"
    "-h"
    "--help"
  ]
  "tree snapshot": [
    "--cas-url"
    "--push"
    "--include-vcs"
    "--json"
    "-h"
    "--help"
  ]
  "tree materialize": [
    "--cas-url"
    "--peers-file"
    "--host"
    "--json"
    "-h"
    "--help"
  ]
  "tree verify": [
    "--cas-url"
    "--peers-file"
    "--host"
    "--json"
    "-h"
    "--help"
  ]
  "tree eval": [
    "--cas-url"
    "--cache-dir"
    "--peers-file"
    "--host"
    "--field"
    "--json"
    "-h"
    "--help"
  ]
  "root set": [
    "--name"
    "--root"
    "--host"
    "--fence"
    "--cas-url"
    "--json"
    "-h"
    "--help"
  ]
  "root get": [
    "--name"
    "--cas-url"
    "--json"
    "-h"
    "--help"
  ]
  "root sync": [
    "--name"
    "--cas-url"
    "--peer-url"
    "--peers-file"
    "--json"
    "-h"
    "--help"
  ]
  "ca-store status": [
    "--state-dir"
    "--cas-url"
    "--json"
    "-h"
    "--help"
  ]
  "ca-store unify-blobs": [
    "--state-dir"
    "--cas-dir"
    "--json"
    "-h"
    "--help"
  ]
  "ca-store put-large": [
    "--cas-url"
    "--chunk-bytes"
    "--hardlink-cas-dir"
    "--cas-root-name"
    "--name"
    "--json"
    "-h"
    "--help"
  ]
  "ca-store sync-dir": [
    "--cas-url"
    "--manifest-key"
    "--cas-root-name"
    "--json"
    "-h"
    "--help"
  ]
  "hyperstore stats": [
    "--cas-url"
    "--json"
    "-h"
    "--help"
  ]
  "receipt append": [
    "--kind"
    "--host"
    "--payload-file"
    "--summary"
    "--chain-file"
    "--cas-url"
    "--json"
    "-h"
    "--help"
  ]
  "serve daemon": [
    "--socket"
    "--emit-systemd-user"
    "--json"
    "-v"
    "--verbose"
    "--log-level"
    "-h"
    "--help"
  ]
}

# OnixOS CA-plane service env vars intentionally present only on OnixOS (not NixOS) for mantle-rust-cache.
const ONIXOS_ONLY_RUST_CACHE_MANTLE_ENV = [
  "MANTLE_CAS_PEERS"
  "MANTLE_CAS_PEER_TIMEOUT_MS"
  "MANTLE_ACTION_RESULT_TRUST_POLICY"
]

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

def extract-exec-directives [prod_rows: list<record>]: nothing -> list<record> {
  # Extract single-line AND multi-line ExecStart / ExecStartPre / ExecStartPost / ExecReload / ExecStop / ExecStopPost directives.
  let n = ($prod_rows | length)
  mut out = []
  mut i = 0

  while $i < $n {
    let row = ($prod_rows | get $i)
    let trimmed = ($row.text | str trim)
    let m = ($trimmed | parse -r '^(?<directive>Exec(?:Start|StartPre|StartPost|Reload|Stop|StopPost))\s*=\s*(?<rhs>.*)$')
    if ($m | is-empty) {
      $i = $i + 1
      continue
    }
    let directive = $m.0.directive
    let rhs = ($m.0.rhs | str trim)
    let start_line = $row.line

    # Case 1: Single-line quoted string `"..."` (optionally followed by `,`).
    let single_m = ($rhs | parse -r '^"(?<cmd>.*)",?$')
    if ($single_m | is-not-empty) {
      $out = ($out | append {
        directive: $directive
        line: $start_line
        cmd: $single_m.0.cmd
        multiline: false
      })
      $i = $i + 1
      continue
    }

    # Case 2: Nickel multiline string `m%"..."%` or `m%%"..."%%`.
    let ml_m = ($rhs | parse -r '^m(?<pct>%+)"(?<rest>.*)$')
    if ($ml_m | is-not-empty) {
      let close_tok = $'"($ml_m.0.pct)'
      mut chunks = []
      if ($ml_m.0.rest | str trim | is-not-empty) {
        $chunks = ($chunks | append ($ml_m.0.rest | str trim))
      }
      $i = $i + 1
      while $i < $n {
        let line_txt = ($prod_rows | get $i | get text)
        if ($line_txt | str contains $close_tok) {
          let before_close = ($line_txt | split row $close_tok | first | str trim)
          if ($before_close | is-not-empty) {
            $chunks = ($chunks | append $before_close)
          }
          $i = $i + 1
          break
        }
        let t = ($line_txt | str trim)
        if ($t | is-not-empty) {
          $chunks = ($chunks | append $t)
        }
        $i = $i + 1
      }
      $out = ($out | append {
        directive: $directive
        line: $start_line
        cmd: ($chunks | str join " ")
        multiline: true
      })
      continue
    }

    # Case 3: Multi-line string concatenation or next-line RHS expression (collect until trailing `,` or `}`).
    mut expr_lines = []
    if ($rhs | is-not-empty) {
      $expr_lines = ($expr_lines | append $rhs)
    }
    let ended_same_line = ($rhs | str ends-with ",")
    $i = $i + 1
    if not $ended_same_line {
      while $i < $n {
        let next_t = ($prod_rows | get $i | get text | str trim)
        $expr_lines = ($expr_lines | append $next_t)
        $i = $i + 1
        if ($next_t | str ends-with ",") or ($next_t == "}") or ($next_t == "},") {
          break
        }
      }
    }
    let joined = ($expr_lines | str join " ")
    # Extract all quoted fragments inside the multiline expression.
    let quoted = ($joined | parse -r '"(?<seg>[^"]*)"' | get -o seg | default [])
    let cmd_str = if ($quoted | is-not-empty) { ($quoted | str join "") } else { $joined }
    $out = ($out | append {
      directive: $directive
      line: $start_line
      cmd: $cmd_str
      multiline: true
    })
  }

  $out
}

def extract-embedded-nu-blocks [prod_rows: list<record>]: nothing -> list<record> {
  # Extract all Nickel multiline blocks (`m%"..."%` / `m%%"..."%%`) that contain embedded Nushell scripts.
  let n = ($prod_rows | length)
  mut blocks = []
  mut i = 0

  while $i < $n {
    let row = ($prod_rows | get $i)
    let trimmed = ($row.text | str trim)
    let open_m = ($trimmed | parse -r 'm(?<pct>%+)"$')
    if ($open_m | is-empty) {
      $i = $i + 1
      continue
    }
    let close_tok = $'"($open_m.0.pct)'
    let start_line = $row.line
    mut body_rows = []
    $i = $i + 1
    while $i < $n {
      let cur = ($prod_rows | get $i)
      let cur_trim = ($cur.text | str trim)
      if ($cur_trim == $close_tok) or ($cur_trim == $"($close_tok),") or ($cur_trim == $"($close_tok) in") {
        $i = $i + 1
        break
      }
      $body_rows = ($body_rows | append $cur)
      $i = $i + 1
    }

    let body_text = ($body_rows | each { |r| $r.text } | str join "\n")
    let first_non_empty = (
      $body_rows
      | each { |r| $r.text | str trim }
      | where { |l| $l | is-not-empty }
      | get -o 0
      | default ""
    )
    let is_nu_script = (
      (($first_non_empty | str starts-with "#!") and ($first_non_empty =~ '(?:nu|nu_bin|nushell)'))
      or ($body_text | str contains "^$mantle_bin")
      or ($body_text | str contains "def main")
      or ($body_text | str contains "export-env {")
    )
    if $is_nu_script {
      $blocks = ($blocks | append {
        start_line: $start_line
        rows: $body_rows
        text: $body_text
      })
    }
  }

  $blocks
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

  # Pure Mantle service unit Exec* (single-line AND multi-line) + embedded .nu script raw `/nix/store/` leak check.
  let mantle_svcs = (try { glob ($repo | path join "onixos/services/mantle-*.ncl") | sort } catch { [] })
  for svc_path in $mantle_svcs {
    let rel = ($svc_path | path relative-to $repo)
    let raw = (try { open --raw $svc_path } catch { "" })
    let prod_rows = (split-ncl-prod-lines $raw)

    for ex in (extract-exec-directives $prod_rows) {
      if ($ex.cmd | str contains "/nix/store/") {
        $violations = ($violations | append {
          path: $rel
          line: $ex.line
          rule: "raw_nix_store_in_mantle_execstart"
          message: $"raw `/nix/store/` path leaked in pure Mantle service unit ($ex.directive) directive"
          snippet: $ex.cmd
        })
      }
    }

    for block in (extract-embedded-nu-blocks $prod_rows) {
      for row in $block.rows {
        let trimmed = ($row.text | str trim)
        if ($trimmed | is-empty) or ($trimmed | str starts-with "#") {
          continue
        }
        # Flag hardcoded `/nix/store/<hash>-...` paths or direct `^/nix/store/...` execution inside embedded .nu scripts.
        if ($trimmed =~ '/nix/store/[a-z0-9]{16,}-') or ($trimmed =~ '\^/nix/store/') {
          $violations = ($violations | append {
            path: $rel
            line: $row.line
            rule: "raw_nix_store_in_embedded_nu_script"
            message: "hardcoded `/nix/store/` path leaked inside embedded Nushell launcher script"
            snippet: $trimmed
          })
        }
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

  make-check "cli_drift_audit" "pass" $t0 $"($all_files | length) files clean \(0 drifted CLI flags, 0 raw /nix/store/ Exec*/script leaks\)" $details
}

def validate-mantle-tokens [tokens: list<string>]: nothing -> record {
  # Parse optional global flags, then subcommand pair (cmd1 + cmd2) or `<cmd1> --help`, then subcommand flags.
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

  if $idx >= $n {
    return {
      ok: false
      subcommand: ""
      global_flags: $global_flags
      sub_flags: []
      violations: ($violations | append "mantle invocation missing subcommand")
    }
  }

  let cmd1 = ($tokens | get $idx)

  # Allow top-level help probes like `mantle ucan --help`.
  if (($idx + 1) < $n) and ((($tokens | get ($idx + 1)) == "--help") or (($tokens | get ($idx + 1)) == "-h")) {
    if ($cmd1 in $MANTLE_TOP_LEVEL_COMMANDS) {
      return {
        ok: ($violations | is-empty)
        subcommand: $"($cmd1) --help"
        global_flags: $global_flags
        sub_flags: ["--help"]
        violations: $violations
      }
    }
    return {
      ok: false
      subcommand: $cmd1
      global_flags: $global_flags
      sub_flags: []
      violations: ($violations | append $"unregistered top-level mantle command `mantle ($cmd1)`")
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

  let cmd2 = ($tokens | get ($idx + 1))
  let subcmd = $"($cmd1) ($cmd2)"
  let allowed_sub_flags = ($MANTLE_SUBCOMMAND_FLAGS | get -o $subcmd)

  if $allowed_sub_flags == null {
    return {
      ok: false
      subcommand: $subcmd
      global_flags: $global_flags
      sub_flags: []
      violations: ($violations | append $"unregistered or invalid mantle subcommand `mantle ($subcmd)`")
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

def extract-nu-array-tokens [rows: list<record>, var_name: string, up_to_idx: int]: nothing -> list<string> {
  # Reconstruct literal string/variable tokens from `mut <var> = [ ... ]` and `$<var> = ($<var> | append [...])`
  # preceding a `^$mantle_bin ...$<var>` invocation inside an embedded Nushell script.
  let start_scan = if ($up_to_idx - 30) > 0 { ($up_to_idx - 30) } else { 0 }
  mut tokens = []
  mut k = $start_scan
  let init_re = ('^\s*(?:mut|let)\s+' + $var_name + '\s*=\s*\[')
  let app_re = ('\$' + $var_name + '\s*=\s*\(\$' + $var_name + '\s*\|\s*append\s+(?<rhs>.*)\)\s*$')

  while $k < $up_to_idx {
    let t = ($rows | get $k | get text | str trim)
    if ($t =~ $init_re) {
      # Reset tokens on latest declaration of var_name in scope.
      $tokens = []
      mut buf = ($t | split row "[" | slice 1.. | str join "[")
      mut m_idx = $k
      while (not ($buf | str contains "]")) and (($m_idx + 1) < $up_to_idx) {
        $m_idx = $m_idx + 1
        $buf = $"($buf) (($rows | get $m_idx | get text | str trim))"
      }
      let inner = ($buf | split row "]" | first)
      # Parse quoted strings and $var placeholders in order.
      let items = ($inner | str replace -a "," " " | str trim | split row -r '\s+' | where { |x| $x | is-not-empty })
      for it in $items {
        let clean = ($it | str trim -c '"' | str trim -c "'")
        if ($clean | is-not-empty) {
          $tokens = ($tokens | append $clean)
        }
      }
      $k = $m_idx + 1
      continue
    }

    let am = ($t | parse -r $app_re)
    if ($am | is-not-empty) {
      let rhs = ($am.0.rhs | str trim | str trim -c "[" | str trim -c "]")
      let items = ($rhs | str replace -a "," " " | str trim | split row -r '\s+' | where { |x| $x | is-not-empty })
      for it in $items {
        let clean = ($it | str trim -c '"' | str trim -c "'")
        if ($clean | is-not-empty) {
          $tokens = ($tokens | append $clean)
        }
      }
    }
    $k = $k + 1
  }

  $tokens
}

def audit-embedded-nu-block [rel: string, block: record]: nothing -> record {
  # Inspect every `^$mantle_bin ...` and direct mantle binary invocation inside an embedded `.nu` script.
  let rows = $block.rows
  let n = ($rows | length)
  mut audited = []
  mut violations = []
  mut i = 0

  while $i < $n {
    let row = ($rows | get $i)
    let trimmed = ($row.text | str trim)
    if ($trimmed | is-empty) or ($trimmed | str starts-with "#") {
      $i = $i + 1
      continue
    }

    # Reject non-existent standalone `mantle-rust-cache` / `mantle-cas-http` execution inside embedded scripts.
    if ($trimmed =~ '\^[^\n#|]*mantle-(rust-cache|cas-http)(?:\s|$)') {
      $violations = ($violations | append {
        path: $rel
        line: $row.line
        directive: "embedded-nu"
        binary: "mantle-standalone-drift"
        message: "standalone `mantle-rust-cache`/`mantle-cas-http` binary does not exist; use `mantle rust-cache serve|cas-serve`"
        cmd: $trimmed
      })
      $i = $i + 1
      continue
    }

    # Look for `^$mantle_bin ...` invocations (direct, multiline, or splatted `...$args`).
    let m = ($trimmed | parse -r '\^\$mantle_bin\s+(?<rest>.+)$')
    if ($m | is-empty) {
      $i = $i + 1
      continue
    }

    let is_guarded_try = ($trimmed | str contains "try {")
    let raw_rest = ($m.0.rest | str trim)

    # Case 1: Splatted arg list `^$mantle_bin ...$var_name`
    let splat_m = ($raw_rest | parse -r '^\.\.\.\$(?<var>[A-Za-z_][A-Za-z0-9_]*)')
    if ($splat_m | is-not-empty) {
      let var_name = $splat_m.0.var
      let arr_tokens = (extract-nu-array-tokens $rows $var_name $i)
      if ($arr_tokens | is-empty) {
        # Purely parameterized helper such as `def probe-subcommand [mantle_bin, subcmds]` (`...$subcmds --help`).
        $audited = ($audited | append {
          path: $rel
          line: $row.line
          directive: "embedded-nu"
          binary: "mantle-helper-splat"
          subcommand: $"...$($var_name)"
          status: "pass"
        })
      } else {
        let res = (validate-mantle-tokens $arr_tokens)
        if $res.ok {
          $audited = ($audited | append {
            path: $rel
            line: $row.line
            directive: "embedded-nu"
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
              directive: "embedded-nu"
              binary: "mantle"
              subcommand: $res.subcommand
              message: $v
              cmd: ($arr_tokens | str join " ")
            })
          }
        }
      }
      $i = $i + 1
      continue
    }

    # Case 2: Direct single-line or multi-line `^$mantle_bin <cmd> <subcmd> [flags...]`
    mut cmd_text = ($raw_rest | split row "|" | first | split row "}" | first | split row ")" | first | str trim)
    let continued_on_next = (not ($raw_rest | str contains "|")) and (not ($raw_rest | str contains ")")) and (not ($raw_rest | str contains "}"))
    mut next_i = $i + 1
    if $continued_on_next {
      while $next_i < $n {
        let nt = ($rows | get $next_i | get text | str trim)
        if ($nt | is-empty) or ($nt | str starts-with "|") or ($nt | str starts-with ")") or ($nt | str starts-with "}") {
          break
        }
        let seg = ($nt | split row "|" | first | split row ")" | first | split row "}" | first | str trim)
        if ($seg | is-not-empty) {
          $cmd_text = $"($cmd_text) ($seg)"
        }
        $next_i = $next_i + 1
        if ($nt | str contains "|") or ($nt | str contains ")") or ($nt | str contains "}") {
          break
        }
      }
    }

    # Strip trailing/inner parenthesized sub-expressions like `($cbytes | into string)` to single placeholder token.
    let normalized = ($cmd_text | str replace -a -r '\([^)]*\)' '<expr>' | str replace -a '"' '' | str trim)
    let tokens = ($normalized | split row -r '\s+' | where { |t| $t | is-not-empty })
    let res = (validate-mantle-tokens $tokens)

    if $res.ok {
      $audited = ($audited | append {
        path: $rel
        line: $row.line
        directive: "embedded-nu"
        binary: "mantle"
        subcommand: $res.subcommand
        global_flags: $res.global_flags
        sub_flags: $res.sub_flags
        status: "pass"
      })
    } else if $is_guarded_try and (($tokens | length) >= 2) and (($tokens | get 1) | str starts-with "-") and (not ("--export-root" in $tokens)) {
      # Guarded `try { ... ^$mantle_bin <legacy-single-cmd> --flag ... } catch` fallback (e.g. b3sum fallback).
      $audited = ($audited | append {
        path: $rel
        line: $row.line
        directive: "embedded-nu"
        binary: "mantle-guarded-fallback"
        subcommand: ($tokens | str join " ")
        status: "pass"
      })
    } else {
      for v in $res.violations {
        $violations = ($violations | append {
          path: $rel
          line: $row.line
          directive: "embedded-nu"
          binary: "mantle"
          subcommand: $res.subcommand
          message: $v
          cmd: $cmd_text
        })
      }
    }

    $i = $next_i
  }

  {
    audited: $audited
    violations: $violations
  }
}

def check-execstart-contracts [repo: string]: nothing -> record {
  let t0 = (date now)
  let mantle_svcs = (try { glob ($repo | path join "onixos/services/mantle-*.ncl") | sort } catch { [] })
  mut audited = []
  mut violations = []
  mut embedded_scripts_scanned = 0
  mut embedded_mantle_verified = 0

  for svc_path in $mantle_svcs {
    let rel = ($svc_path | path relative-to $repo)
    let raw = (try { open --raw $svc_path } catch { "" })
    let prod_rows = (split-ncl-prod-lines $raw)

    # 1. Audit embedded Nushell scripts inside this mantle-*.ncl service first so nu-launcher directives
    #    are verified against actual embedded script contents rather than blind-passed.
    let nu_blocks = (extract-embedded-nu-blocks $prod_rows)
    mut svc_embedded_mantle = 0
    for blk in $nu_blocks {
      $embedded_scripts_scanned = $embedded_scripts_scanned + 1
      let nu_res = (audit-embedded-nu-block $rel $blk)
      for a in $nu_res.audited {
        $audited = ($audited | append $a)
        if $a.binary == "mantle" {
          $svc_embedded_mantle = $svc_embedded_mantle + 1
          $embedded_mantle_verified = $embedded_mantle_verified + 1
        }
      }
      for v in $nu_res.violations {
        $violations = ($violations | append $v)
      }
    }

    # 2. Audit all single-line and multi-line ExecStart / ExecStartPre / ExecStartPost / ExecReload / ExecStop directives.
    for ex in (extract-exec-directives $prod_rows) {
      let directive = $ex.directive
      let cmd = $ex.cmd

      # Reject direct execution of non-existent standalone binaries `mantle-rust-cache` or `mantle-cas-http`.
      if ($cmd =~ '(?:^|[\s/])mantle-(rust-cache|cas-http)(?:\s|$)') {
        $violations = ($violations | append {
          path: $rel
          line: $ex.line
          directive: $directive
          binary: "mantle-standalone-drift"
          message: "standalone `mantle-rust-cache`/`mantle-cas-http` binary does not exist; use `mantle rust-cache serve|cas-serve`"
          cmd: $cmd
        })
        continue
      }

      # Check mantle-rustc-wrapper / mantle-gocache-prog if directly invoked in Exec*.
      if ($cmd =~ '(?:^|[\s/])(mantle-rustc-wrapper|mantle-gocache-prog)(?:\s|$)') {
        let bm = ($cmd | parse -r '(?<bin>mantle-(?:rustc-wrapper|gocache-prog))(?<rest>.*)$')
        let bin_name = if ($bm | is-not-empty) { $bm.0.bin } else { "mantle-wrapper" }
        let rest = if ($bm | is-not-empty) { ($bm.0.rest | str trim) } else { "" }
        if ($rest | str contains "--export-root") {
          $violations = ($violations | append {
            path: $rel
            line: $ex.line
            directive: $directive
            binary: $bin_name
            message: $"invalid `--export-root` flag passed to `($bin_name)`"
            cmd: $cmd
          })
        } else {
          $audited = ($audited | append {
            path: $rel
            line: $ex.line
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
            line: $ex.line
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
              line: $ex.line
              directive: $directive
              binary: "mantle"
              subcommand: $res.subcommand
              message: $v
              cmd: $cmd
            })
          }
        }
        continue
      }

      # Check Nushell launcher directives: verify the service actually defines an embedded `.nu` script
      # or inline `-c` script (never blind-pass an uninspected launcher!).
      let is_nu_launcher = (
        ($cmd | str contains "/nu ")
        or ($cmd | str contains "%{nu_bin")
        or ($cmd | str contains "%{nu_bin_path")
        or ($cmd | str contains "%{cfg.nu_bin")
      )
      if $is_nu_launcher {
        let is_inline_nu = ($cmd | str contains " -c ")
        if (not $is_inline_nu) and ($nu_blocks | is-empty) {
          $violations = ($violations | append {
            path: $rel
            line: $ex.line
            directive: $directive
            binary: "nu-launcher"
            message: "nu-launcher directive references external script without any auditable embedded Nushell script block in service module"
            cmd: $cmd
          })
        } else {
          $audited = ($audited | append {
            path: $rel
            line: $ex.line
            directive: $directive
            binary: "nu-launcher-audited"
            embedded_nu_blocks: ($nu_blocks | length)
            embedded_mantle_calls: $svc_embedded_mantle
            subcommand: null
            status: "pass"
          })
        }
      } else {
        $audited = ($audited | append {
          path: $rel
          line: $ex.line
          directive: $directive
          binary: "other"
          subcommand: null
          status: "pass"
        })
      }
    }
  }

  let mantle_direct_count = ($audited | where { |a| ($a.binary == "mantle") and ($a.directive != "embedded-nu") } | length)
  let total_mantle_verified = ($audited | where binary == "mantle" | length)
  let details = {
    services_scanned: ($mantle_svcs | length)
    embedded_nu_scripts_scanned: $embedded_scripts_scanned
    directives_and_calls_audited: ($audited | length)
    direct_exec_mantle_verified: $mantle_direct_count
    embedded_nu_mantle_verified: $embedded_mantle_verified
    mantle_cli_invocations_verified: $total_mantle_verified
    audited: $audited
    violations: $violations
  }

  if ($violations | is-not-empty) {
    return (make-check "execstart_contract_audit" "fail" $t0 $"($violations | length) systemd Exec*/embedded-nu contract violation\(s\) across ($mantle_svcs | length) mantle-*.ncl services" $details)
  }

  make-check "execstart_contract_audit" "pass" $t0 $"($total_mantle_verified) mantle CLI contracts verified \(($mantle_direct_count) Exec* + ($embedded_mantle_verified) embedded .nu across ($embedded_scripts_scanned) scripts in ($mantle_svcs | length) services\)" $details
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

def extract-brace-block [raw: string, start_regex: string]: nothing -> string {
  # Extract the brace-balanced `{ ... }` block starting at the first line matching `start_regex`.
  let lines_list = ($raw | lines)
  let n = ($lines_list | length)
  mut start_idx = -1
  mut i = 0
  while $i < $n {
    if (($lines_list | get $i) =~ $start_regex) {
      $start_idx = $i
      break
    }
    $i = $i + 1
  }
  if $start_idx < 0 {
    return ""
  }

  mut depth = 0
  mut seen_open = false
  mut out = []
  mut j = $start_idx
  while $j < $n {
    let line = ($lines_list | get $j)
    $out = ($out | append $line)
    # Count literal `{` and `}` characters outside `${...}` / `%{...}` interpolations by replacing them first.
    let stripped = ($line | str replace -a -r '[\$%]\{[^}]*\}' '')
    let opens = ($stripped | split chars | where { |c| $c == "{" } | length)
    let closes = ($stripped | split chars | where { |c| $c == "}" } | length)
    if $opens > 0 {
      $seen_open = true
    }
    $depth = $depth + $opens - $closes
    if $seen_open and $depth <= 0 {
      break
    }
    $j = $j + 1
  }

  $out | str join "\n"
}

def extract-nix-statement [block: string, field_name: string]: nothing -> string {
  # Extract a Nix attribute assignment `<field_name> = ... ;` spanning one or more lines.
  let lines_list = ($block | lines)
  let n = ($lines_list | length)
  let start_re = ('^\s*' + $field_name + '\s*=')
  mut i = 0
  while $i < $n {
    if (($lines_list | get $i) =~ $start_re) {
      mut out = []
      mut brace_depth = 0
      mut bracket_depth = 0
      mut j = $i
      while $j < $n {
        let line = ($lines_list | get $j)
        $out = ($out | append $line)
        let stripped = ($line | str replace -a -r '\$\{[^}]*\}' '')
        $brace_depth = $brace_depth + ($stripped | split chars | where { |c| $c == "{" } | length) - ($stripped | split chars | where { |c| $c == "}" } | length)
        $bracket_depth = $bracket_depth + ($stripped | split chars | where { |c| $c == "[" } | length) - ($stripped | split chars | where { |c| $c == "]" } | length)
        if ($brace_depth <= 0) and ($bracket_depth <= 0) and (($line | str trim) | str ends-with ";") {
          break
        }
        $j = $j + 1
      }
      return ($out | str join "\n")
    }
    $i = $i + 1
  }
  ""
}

def extract-ncl-field-expr [block: string, field_name: string]: nothing -> string {
  # Extract a Nickel record field `<field_name> = ...` (including single-line `{ <field_name> = ... }`)
  # up to its top-level `,` or closing `}`.
  let lines_list = ($block | lines)
  let n = ($lines_list | length)
  let start_re = ('(?:^\s*|\{\s*)' + $field_name + '\s*=')
  mut i = 0
  while $i < $n {
    if (($lines_list | get $i) =~ $start_re) {
      mut out = []
      mut brace_depth = 0
      mut bracket_depth = 0
      mut paren_depth = 0
      mut j = $i
      while $j < $n {
        let line = ($lines_list | get $j)
        $out = ($out | append $line)
        let stripped = ($line | str replace -a -r '%\{[^}]*\}' '')
        $brace_depth = $brace_depth + ($stripped | split chars | where { |c| $c == "{" } | length) - ($stripped | split chars | where { |c| $c == "}" } | length)
        $bracket_depth = $bracket_depth + ($stripped | split chars | where { |c| $c == "[" } | length) - ($stripped | split chars | where { |c| $c == "]" } | length)
        $paren_depth = $paren_depth + ($stripped | split chars | where { |c| $c == "(" } | length) - ($stripped | split chars | where { |c| $c == ")" } | length)
        let trimmed = ($line | str trim)
        if ($brace_depth <= 0) and ($bracket_depth <= 0) and ($paren_depth <= 0) and (($trimmed | str ends-with ",") or ($trimmed == "}") or ($trimmed == "},")) {
          break
        }
        $j = $j + 1
      }
      return ($out | str join "\n")
    }
    $i = $i + 1
  }
  ""
}

def extract-ncl-let-binding [prod: string, var_name: string]: nothing -> string {
  # Extract `let <var_name> = ... in` from Nickel production code.
  let lines_list = ($prod | lines)
  let n = ($lines_list | length)
  let start_re = ('^\s*let\s+' + $var_name + '\s*=')
  mut i = 0
  while $i < $n {
    if (($lines_list | get $i) =~ $start_re) {
      mut out = []
      mut j = $i
      while $j < $n {
        let line = ($lines_list | get $j)
        $out = ($out | append $line)
        if (($line | str trim) == "in") or (($line | str trim) | str ends-with " in") {
          break
        }
        $j = $j + 1
      }
      return ($out | str join "\n")
    }
    $i = $i + 1
  }
  ""
}

def extract-unit-names [expr: string]: nothing -> list<string> {
  # Extract unique sorted systemd unit names (`*.service`, `*.target`, `*.socket`, `*.timer`, `*.mount`)
  # from a Nix or Nickel After/Wants expression (stopping before `else` branch in Nickel `if ... then ... else`).
  if ($expr | str trim | is-empty) {
    return []
  }
  let active_expr = ($expr | split row -r '\belse\b' | first)
  let matches = ($active_expr | parse -r '"(?<u>[A-Za-z0-9@._-]+\.(?:service|target|socket|timer|mount))"')
  if ($matches | is-empty) {
    return []
  }
  $matches | get u | uniq | sort
}

def resolve-vars [text: string, vars: record, prefix: string]: nothing -> string {
  # Iteratively expand `${var}` (prefix="$") or `%{var}` (prefix="%") placeholders using `vars`.
  mut cur = $text
  for _pass in 0..4 {
    for kv in ($vars | transpose key val) {
      if $kv.val != null {
        let needle = $"($prefix){($kv.key)}"
        if ($cur | str contains $needle) {
          $cur = ($cur | str replace -a $needle ($kv.val | into string))
        }
      }
    }
  }
  $cur
}

def extract-nix-option-default [nix_raw: string, opt_name: string]: nothing -> any {
  # Extract `default = ...;` inside `<opt_name> = lib.mkOption { ... };`.
  let block = (extract-brace-block $nix_raw ('^\s*' + $opt_name + '\s*=\s*lib\.mkOption\s*\{'))
  if ($block | is-empty) {
    return null
  }
  let str_m = (extract-first-capture $block '^\s*default\s*=\s*"(?<v>[^"]+)"\s*;')
  if $str_m != null {
    return $str_m
  }
  let int_m = (extract-first-capture $block '^\s*default\s*=\s*(?<v>[0-9]+)\s*;')
  if $int_m != null {
    return $int_m
  }
  null
}

def extract-ncl-role-default [ncl_prod: string, field_name: string, creds_default_sock: string]: nothing -> any {
  # Extract default value for a field in `roles.host = { ... }` in Nickel.
  let roles_block = (extract-brace-block $ncl_prod '^\s*roles\.host\s*=\s*\{')
  if ($roles_block | is-empty) {
    return null
  }
  let lines_list = ($roles_block | lines)
  let n = ($lines_list | length)
  let start_re = ('^\s*' + $field_name + '\s*$')
  let pipe_re = ('^\s*' + $field_name + '\s*\|')
  mut i = 0
  while $i < $n {
    let cur = ($lines_list | get $i)
    if ($cur =~ $start_re) or ($cur =~ $pipe_re) {
      mut j = $i
      while ($j < $n) and ($j <= ($i + 12)) {
        let ln = ($lines_list | get $j | str trim)
        let str_m = ($ln | parse -r '^=\s*"(?<v>[^"]+)"\s*,?$')
        if ($str_m | is-not-empty) {
          return $str_m.0.v
        }
        let int_m = ($ln | parse -r '^=\s*(?<v>[0-9]+)\s*,?$')
        if ($int_m | is-not-empty) {
          return $int_m.0.v
        }
        let bool_m = ($ln | parse -r '^=\s*(?<v>true|false)\s*,?$')
        if ($bool_m | is-not-empty) {
          return ($bool_m.0.v == "true")
        }
        if ($ln =~ '^=\s*credentials\.default_socket_path\s*,?$') {
          return $creds_default_sock
        }
        $j = $j + 1
      }
      break
    }
    $i = $i + 1
  }
  null
}

def extract-load-credentials [expr: string, vars: record, prefix: string]: nothing -> list<string> {
  if ($expr | str trim | is-empty) {
    return []
  }
  let resolved = (resolve-vars $expr $vars $prefix)
  let matches = ($resolved | parse -r '"(?<entry>[A-Za-z0-9._-]+:/[^"]+)"')
  if ($matches | is-empty) {
    return []
  }
  $matches | get entry | uniq | sort
}

def extract-nix-mantle-env [env_expr: string, vars: record]: nothing -> record {
  mut out = {}
  if ($env_expr | str trim | is-empty) {
    return $out
  }
  let resolved = (resolve-vars $env_expr $vars "$")
  for line in ($resolved | lines) {
    let m = ($line | str trim | parse -r '^(?<k>MANTLE_[A-Z0-9_]+)\s*=\s*"(?<v>[^"]*)"\s*;')
    if ($m | is-not-empty) {
      $out = ($out | upsert $m.0.k $m.0.v)
    }
  }
  # Return deterministic key-sorted record.
  mut sorted = {}
  for k in ($out | columns | sort) {
    $sorted = ($sorted | insert $k ($out | get $k))
  }
  $sorted
}

def extract-ncl-mantle-env [env_expr: string, vars: record, exclude_keys: list<string>]: nothing -> record {
  mut out = {}
  if ($env_expr | str trim | is-empty) {
    return $out
  }
  let resolved = (resolve-vars $env_expr $vars "%")
  for line in ($resolved | lines) {
    let m = ($line | parse -r '"(?<k>MANTLE_[A-Z0-9_]+)=(?<v>[^"]*)"')
    if ($m | is-not-empty) {
      let key = $m.0.k
      if not ($key in $exclude_keys) {
        $out = ($out | upsert $key $m.0.v)
      }
    }
  }
  mut sorted = {}
  for k in ($out | columns | sort) {
    $sorted = ($sorted | insert $k ($out | get $k))
  }
  $sorted
}

def extract-ncl-service-unit-blocks [prod_rows: list<record>]: nothing -> list<record> {
  # Extract every brace-balanced systemd `.service` unit block in production Nickel code.
  let n = ($prod_rows | length)
  mut out = []
  mut i = 0

  while $i < $n {
    let row = ($prod_rows | get $i)
    let m = ($row.text | parse -r '(?:^\s*|units\.)"(?<unit>[A-Za-z0-9@._-]+\.service)"\s*=\s*\{')
    if ($m | is-empty) {
      $i = $i + 1
      continue
    }
    let unit_name = $m.0.unit
    let start_line = $row.line
    mut depth = 0
    mut seen_open = false
    mut lines_buf = []
    mut j = $i
    while $j < $n {
      let cur_text = ($prod_rows | get $j | get text)
      $lines_buf = ($lines_buf | append $cur_text)
      let stripped = ($cur_text | str replace -a -r '[\$%]\{[^}]*\}' '')
      let opens = ($stripped | split chars | where { |c| $c == "{" } | length)
      let closes = ($stripped | split chars | where { |c| $c == "}" } | length)
      if $opens > 0 {
        $seen_open = true
      }
      $depth = $depth + $opens - $closes
      if $seen_open and $depth <= 0 {
        break
      }
      $j = $j + 1
    }
    $out = ($out | append {
      unit: $unit_name
      line: $start_line
      block: ($lines_buf | str join "\n")
    })
    $i = $j + 1
  }

  $out
}

def check-fuse-unit-contracts [repo: string]: nothing -> record {
  # Shift-left audit of every FUSE-invoking systemd service unit in `onixos/services/mantle-*.ncl`:
  #   a) `PATH` in `Service.Environment` puts `/run/wrappers/bin` FIRST and BEFORE `/run/current-system/sw/bin`
  #      so non-root services invoke setuid-root `/run/wrappers/bin/fusermount3`.
  #   b) `Service.ExecStopPost` unmounts cleanly via `/run/wrappers/bin/fusermount3 -uz`.
  #   c) `Service.ExecStartPre` runs privileged (`+`) pure-Nushell stale-FUSE cleanup
  #      (zero POSIX/sh/bash, zero `/nix/store/` paths) to unmount stale/ENOTCONN mounts and ensure
  #      mountpoint directory existence + ownership before FUSE startup.
  let t0 = (date now)
  let mantle_svcs = (try { glob ($repo | path join "onixos/services/mantle-*.ncl") | sort } catch { [] })
  mut audited = []
  mut violations = []

  for svc_path in $mantle_svcs {
    let rel = ($svc_path | path relative-to $repo)
    let raw = (try { open --raw $svc_path } catch { "" })
    let prod_rows = (split-ncl-prod-lines $raw)
    let prod_text = ($prod_rows | each { |r| $r.text } | str join "\n")
    let nu_blocks = (extract-embedded-nu-blocks $prod_rows)
    let embedded_nu_text = ($nu_blocks | each { |b| $b.text } | str join "\n")

    let module_invokes_fuse = (
      ($prod_text =~ '(?:lazy-mount|omnibin-mount|mount\s+omnibin)')
      or ($embedded_nu_text =~ '(?:lazy-mount|omnibin-mount|mount\s+omnibin)')
    )

    let units = (extract-ncl-service-unit-blocks $prod_rows)
    mut fuse_units_in_file = 0

    for u in $units {
      let block = $u.block
      let unit_invokes_fuse = (
        ($block =~ '(?:lazy-mount|omnibin-mount|mount\s+omnibin|fusermount3|/dev/fuse)')
        or ($module_invokes_fuse and ($u.unit =~ '(?:lazy-store|omnibin)'))
      )
      if not $unit_invokes_fuse {
        continue
      }

      $fuse_units_in_file = $fuse_units_in_file + 1
      let svc_block = (extract-brace-block $block '^\s*Service\s*=')
      let env_expr = (extract-ncl-field-expr $svc_block "Environment")
      let start_pre_expr = (extract-ncl-field-expr $svc_block "ExecStartPre")
      let stop_post_expr = (extract-ncl-field-expr $svc_block "ExecStopPost")
      mut unit_violations = []

      # (a) Verify PATH includes `/run/wrappers/bin` before `/run/current-system/sw/bin`.
      let path_matches = ($env_expr | parse -r '"PATH=(?<val>[^"]+)"')
      let path_val = if ($path_matches | is-not-empty) { $path_matches.0.val } else { "" }
      if ($path_val | is-empty) {
        $unit_violations = ($unit_violations | append {
          path: $rel
          unit: $u.unit
          line: $u.line
          rule: "fuse_unit_missing_path"
          message: $"FUSE unit `($u.unit)` Service.Environment is missing `PATH=/run/wrappers/bin:/run/current-system/sw/bin:...`"
        })
      } else {
        let entries = ($path_val | split row ":")
        let wrappers_hits = ($entries | enumerate | where { |e| $e.item == "/run/wrappers/bin" } | get index)
        let sw_hits = ($entries | enumerate | where { |e| $e.item == "/run/current-system/sw/bin" } | get index)
        let wrappers_idx = if ($wrappers_hits | is-not-empty) { $wrappers_hits.0 } else { -1 }
        let sw_idx = if ($sw_hits | is-not-empty) { $sw_hits.0 } else { -1 }

        if $wrappers_idx < 0 {
          $unit_violations = ($unit_violations | append {
            path: $rel
            unit: $u.unit
            line: $u.line
            rule: "fuse_unit_missing_wrappers_bin"
            message: $"FUSE unit `($u.unit)` PATH=`($path_val)` lacks `/run/wrappers/bin` \(non-root FUSE requires setuid `/run/wrappers/bin/fusermount3`\)"
          })
        } else if ($sw_idx >= 0) and ($wrappers_idx >= $sw_idx) {
          $unit_violations = ($unit_violations | append {
            path: $rel
            unit: $u.unit
            line: $u.line
            rule: "fuse_unit_wrappers_after_sw_bin"
            message: $"FUSE unit `($u.unit)` PATH=`($path_val)` must list `/run/wrappers/bin` BEFORE `/run/current-system/sw/bin`"
          })
        } else if $wrappers_idx != 0 {
          $unit_violations = ($unit_violations | append {
            path: $rel
            unit: $u.unit
            line: $u.line
            rule: "fuse_unit_wrappers_not_first"
            message: $"FUSE unit `($u.unit)` PATH=`($path_val)` must list `/run/wrappers/bin` FIRST"
          })
        }
      }

      # (b) Verify ExecStopPost unmounts cleanly with `/run/wrappers/bin/fusermount3 -uz`.
      if ($stop_post_expr | str trim | is-empty) {
        $unit_violations = ($unit_violations | append {
          path: $rel
          unit: $u.unit
          line: $u.line
          rule: "fuse_unit_missing_exec_stop_post"
          message: $"FUSE unit `($u.unit)` is missing `ExecStopPost` with `/run/wrappers/bin/fusermount3 -uz`"
        })
      } else if not ($stop_post_expr =~ '/run/wrappers/bin/fusermount3\s+-uz\b') {
        $unit_violations = ($unit_violations | append {
          path: $rel
          unit: $u.unit
          line: $u.line
          rule: "fuse_unit_invalid_exec_stop_post"
          message: $"FUSE unit `($u.unit)` ExecStopPost must unmount cleanly with `/run/wrappers/bin/fusermount3 -uz` \(got: ($stop_post_expr | str trim)\)"
        })
      }

      # (c) Verify privileged (+) pure-Nushell ExecStartPre stale-FUSE cleanup (zero POSIX/sh/bash, zero /nix/store/).
      let start_pre_trimmed = ($start_pre_expr | str trim)
      if ($start_pre_trimmed | is-empty) {
        $unit_violations = ($unit_violations | append {
          path: $rel
          unit: $u.unit
          line: $u.line
          rule: "fuse_unit_missing_exec_start_pre"
          message: $"FUSE unit `($u.unit)` is missing privileged `ExecStartPre` stale-FUSE cleanup"
        })
      } else {
        if not ($start_pre_trimmed =~ '"\+') {
          $unit_violations = ($unit_violations | append {
            path: $rel
            unit: $u.unit
            line: $u.line
            rule: "fuse_unit_unprivileged_exec_start_pre"
            message: $"FUSE unit `($u.unit)` ExecStartPre must use `+` privileged prefix to unmount stale/ENOTCONN FUSE mounts and chown mountpoint"
          })
        }
        if not ($start_pre_trimmed =~ '(?:/nu\b|%\{(?:cfg\.)?nu_bin\}|%\{p\.nushell\}/bin/nu)') {
          $unit_violations = ($unit_violations | append {
            path: $rel
            unit: $u.unit
            line: $u.line
            rule: "fuse_unit_non_nushell_exec_start_pre"
            message: $"FUSE unit `($u.unit)` ExecStartPre must use pure Nushell (`nu`), not POSIX shell"
          })
        }
        if ($start_pre_trimmed =~ '(?:/bin/sh|/bin/bash|\bsh\s+-c|\bbash\s+-c)') {
          $unit_violations = ($unit_violations | append {
            path: $rel
            unit: $u.unit
            line: $u.line
            rule: "fuse_unit_posix_shell_exec_start_pre"
            message: $"FUSE unit `($u.unit)` ExecStartPre must not invoke POSIX sh/bash"
          })
        }
        if ($start_pre_trimmed | str contains "/nix/store/") {
          $unit_violations = ($unit_violations | append {
            path: $rel
            unit: $u.unit
            line: $u.line
            rule: "fuse_unit_nix_store_in_exec_start_pre"
            message: $"FUSE unit `($u.unit)` ExecStartPre must not contain raw `/nix/store/` paths"
          })
        }
        if (not ($start_pre_trimmed | str contains "fusermount3")) or (not ($start_pre_trimmed =~ 'umount\s+-l')) or (not ($start_pre_trimmed | str contains "mkdir")) or (not ($start_pre_trimmed | str contains "chown")) {
          $unit_violations = ($unit_violations | append {
            path: $rel
            unit: $u.unit
            line: $u.line
            rule: "fuse_unit_incomplete_stale_fuse_cleanup"
            message: $"FUSE unit `($u.unit)` ExecStartPre must unmount stale FUSE (`fusermount3` + `umount -l`), `mkdir`, and `chown` mountpoint"
          })
        }
      }

      for uv in $unit_violations {
        $violations = ($violations | append $uv)
      }
      $audited = ($audited | append {
        path: $rel
        unit: $u.unit
        line: $u.line
        path_env: $path_val
        exec_start_pre: $start_pre_trimmed
        exec_stop_post: ($stop_post_expr | str trim)
        status: (if ($unit_violations | is-empty) { "pass" } else { "fail" })
      })
    }

    if $module_invokes_fuse and ($fuse_units_in_file == 0) {
      $violations = ($violations | append {
        path: $rel
        unit: "<unmatched>"
        line: 0
        rule: "fuse_module_untracked_unit"
        message: $"module `($rel)` invokes FUSE (`lazy-mount`/`omnibin-mount`/`mount omnibin`) but no FUSE systemd service unit block was detected"
      })
    }
  }

  if ($audited | is-empty) {
    $violations = ($violations | append {
      path: "onixos/services/mantle-*.ncl"
      unit: "<none>"
      line: 0
      rule: "zero_fuse_units_audited"
      message: "expected at least 1 FUSE systemd service unit across onixos/services/mantle-*.ncl"
    })
  }

  let details = {
    services_scanned: ($mantle_svcs | length)
    fuse_units_audited: ($audited | length)
    audited: $audited
    violations: $violations
  }

  if ($violations | is-not-empty) {
    return (make-check "fuse_unit_contract_audit" "fail" $t0 $"($violations | length) FUSE unit contract violation\(s\) across ($audited | length) FUSE unit\(s\)" $details)
  }

  make-check "fuse_unit_contract_audit" "pass" $t0 $"($audited | length) FUSE unit\(s\) verified \(/run/wrappers/bin first in PATH + privileged nu ExecStartPre stale-FUSE cleanup + ExecStopPost fusermount3 -uz\)" $details
}

def check-nix-nickel-parity [repo: string]: nothing -> record {
  let t0 = (date now)
  let nix_path = ($repo | path join "modules/mantle-fleet/default.nix")
  let ncl_path = ($repo | path join "onixos/services/mantle-fleet.ncl")
  let creds_lib_path = ($repo | path join "onixos/lib/credentials.ncl")

  if not ($nix_path | path exists) {
    return (make-check "nix_nickel_parity" "fail" $t0 $"missing ($nix_path)" { nix_path: $nix_path, ncl_path: $ncl_path })
  }
  if not ($ncl_path | path exists) {
    return (make-check "nix_nickel_parity" "fail" $t0 $"missing ($ncl_path)" { nix_path: $nix_path, ncl_path: $ncl_path })
  }

  let nix_raw = (open --raw $nix_path)
  let ncl_raw = (open --raw $ncl_path)
  let ncl_prod = (split-ncl-prod-lines $ncl_raw | each { |r| $r.text } | str join "\n")
  let creds_raw = (try { open --raw $creds_lib_path } catch { "" })
  let creds_default_sock = (extract-first-capture $creds_raw '_default_socket_path\s*:\s*String\s*=\s*"(?<v>[^"]+)"' | default "/run/onix-creds/socket")

  # 1. Build dynamic Nix variable table from let-bindings and option defaults.
  let nix_creds_sock = (extract-nix-option-default $nix_raw "credentialsSocket")
  mut nix_vars = {
    "config.onix.mantleFleet.credentialsSocket": $nix_creds_sock
  }
  for line in ($nix_raw | lines) {
    let m = ($line | parse -r '^\s*(?<k>mantle[A-Za-z0-9_]+|storePrefix|kilnShip[A-Za-z0-9_]+)\s*=\s*"(?<v>[^"]+)"\s*;')
    if ($m | is-not-empty) {
      $nix_vars = ($nix_vars | upsert $m.0.k $m.0.v)
    }
  }
  # Resolve nested `${...}` inside nix_vars.
  for _pass in 0..4 {
    mut updated = $nix_vars
    for kv in ($nix_vars | transpose key val) {
      if $kv.val != null {
        $updated = ($updated | upsert $kv.key (resolve-vars ($kv.val | into string) $nix_vars "$"))
      }
    }
    $nix_vars = $updated
  }

  # 2. Build dynamic Nickel variable table from roles.host defaults and let-bindings.
  let ncl_state_root = (extract-ncl-role-default $ncl_prod "state_root" $creds_default_sock)
  let ncl_store_prefix = (extract-ncl-role-default $ncl_prod "store_prefix" $creds_default_sock)
  let ncl_creds_sock = (extract-ncl-role-default $ncl_prod "credentials_socket" $creds_default_sock)
  mut ncl_vars = {
    "cfg.state_root": $ncl_state_root
    "cfg.store_prefix": $ncl_store_prefix
    "cfg.credentials_socket": $ncl_creds_sock
  }
  for line in ($ncl_prod | lines) {
    let m = ($line | parse -r '^\s*let\s+(?<k>[a-z_][a-z0-9_]*)(?:\s*\|[^=]+)?\s*=\s*"(?<v>[^"]+)"\s+in\s*$')
    if ($m | is-not-empty) {
      $ncl_vars = ($ncl_vars | upsert $m.0.k $m.0.v)
    }
  }
  for _pass in 0..4 {
    mut updated = $ncl_vars
    for kv in ($ncl_vars | transpose key val) {
      if $kv.val != null {
        $updated = ($updated | upsert $kv.key (resolve-vars ($kv.val | into string) $ncl_vars "%"))
      }
    }
    $ncl_vars = $updated
  }

  # 3. Extract service blocks dynamically from both Nix and Nickel.
  let nix_rust_cache_blk = (extract-brace-block $nix_raw '^\s*systemd\.services\.mantle-rust-cache\s*=\s*\{')
  let nix_cas_http_blk = (extract-brace-block $nix_raw '^\s*systemd\.services\.mantle-cas-http\s*=')
  let ncl_rust_cache_blk = (extract-brace-block $ncl_prod '^\s*"mantle-rust-cache\.service"\s*=\s*\{')
  let ncl_cas_http_blk = (extract-brace-block $ncl_prod '^\s*"mantle-cas-http\.service"\s*=\s*\{')

  # 4. Dynamic symmetric After / Wants service unit sets.
  let nix_rc_after = (extract-unit-names (extract-nix-statement $nix_rust_cache_blk "after"))
  let ncl_rc_after = (extract-unit-names (extract-ncl-field-expr $ncl_rust_cache_blk "After"))

  let nix_rc_wants = (extract-unit-names (extract-nix-statement $nix_rust_cache_blk "wants"))
  let ncl_rc_wants = (extract-unit-names (extract-ncl-field-expr $ncl_rust_cache_blk "Wants"))

  let nix_cas_after = (extract-unit-names (extract-nix-statement $nix_cas_http_blk "after"))
  let ncl_cas_after = (extract-unit-names (extract-ncl-field-expr $ncl_cas_http_blk "After"))

  let nix_cas_wants = (extract-unit-names (extract-nix-statement $nix_cas_http_blk "wants"))
  let ncl_cas_wants = (extract-unit-names (extract-ncl-field-expr $ncl_cas_http_blk "Wants"))

  # 5. Dynamic symmetric LoadCredential entries on mantle-rust-cache.service.
  let nix_lc_expr = (extract-nix-statement $nix_rust_cache_blk "LoadCredential")
  let nix_load_creds = (extract-load-credentials $nix_lc_expr $nix_vars "$")

  let ncl_lc_inline = (extract-ncl-field-expr $ncl_rust_cache_blk "LoadCredential")
  let ncl_lc_expr = if ($ncl_lc_inline | str contains "rust_cache_load_credentials") {
    (extract-ncl-let-binding $ncl_prod "rust_cache_load_credentials")
  } else {
    $ncl_lc_inline
  }
  let ncl_load_creds = (extract-load-credentials $ncl_lc_expr $ncl_vars "%")

  # 6. Dynamic symmetric MANTLE_* env vars on mantle-rust-cache.service.
  let nix_rc_env_expr = (extract-nix-statement $nix_rust_cache_blk "environment")
  let nix_rc_mantle_env = (extract-nix-mantle-env $nix_rc_env_expr $nix_vars)

  let ncl_rc_env_inline = (extract-ncl-field-expr $ncl_rust_cache_blk "Environment")
  let ncl_rc_env_expr = if ($ncl_rc_env_inline | str contains "rust_cache_env") {
    (extract-ncl-let-binding $ncl_prod "rust_cache_env")
  } else {
    $ncl_rc_env_inline
  }
  let ncl_rc_mantle_env = (extract-ncl-mantle-env $ncl_rc_env_expr $ncl_vars $ONIXOS_ONLY_RUST_CACHE_MANTLE_ENV)

  # 7. Dynamic ports (no hardcoded port numbers in regex!).
  let nix_cas_opts = (extract-brace-block $nix_raw '^\s*casHttp\s*=\s*\{')
  let nix_http_port = (extract-nix-option-default $nix_cas_opts "port")
  let nix_iroh_port = (extract-nix-option-default $nix_cas_opts "irohPort")
  let ncl_http_port = (extract-ncl-role-default $ncl_prod "cas_port" $creds_default_sock)
  let ncl_iroh_port = (extract-ncl-role-default $ncl_prod "cas_iroh_port" $creds_default_sock)

  # 8. Dynamic socket paths, policy file, and subcommands.
  let nix_socket = ($nix_vars | get -o mantleRustCacheSocket | default null)
  let ncl_socket = ($ncl_vars | get -o cache_socket_path | default null)
  let nix_policy = ($nix_vars | get -o mantleRustCachePolicyFile | default null)
  let ncl_policy = ($ncl_vars | get -o policy_file | default null)
  let nix_store_prefix = ($nix_vars | get -o storePrefix | default null)
  let ncl_store_prefix_val = ($ncl_vars | get -o "cfg.store_prefix" | default null)
  let nix_has_serve = ($nix_rust_cache_blk | str contains '"rust-cache serve"')
  let ncl_has_serve = ($ncl_rust_cache_blk | str contains "rust-cache serve")
  let nix_has_cas_serve = ($nix_cas_http_blk | str contains '"rust-cache cas-serve"')
  let ncl_has_cas_serve = ($ncl_cas_http_blk | str contains "rust-cache cas-serve")

  let pairs = [
    { key: "mantle_rust_cache_load_credentials", nix: $nix_load_creds, nickel: $ncl_load_creds, allow_null_both: false }
    { key: "mantle_rust_cache_mantle_env", nix: $nix_rc_mantle_env, nickel: $ncl_rc_mantle_env, allow_null_both: false }
    { key: "mantle_rust_cache_after", nix: $nix_rc_after, nickel: $ncl_rc_after, allow_null_both: false }
    { key: "mantle_rust_cache_wants", nix: $nix_rc_wants, nickel: $ncl_rc_wants, allow_null_both: false }
    { key: "mantle_cas_http_after", nix: $nix_cas_after, nickel: $ncl_cas_after, allow_null_both: false }
    { key: "mantle_cas_http_wants", nix: $nix_cas_wants, nickel: $ncl_cas_wants, allow_null_both: false }
    { key: "cas_http_port", nix: $nix_http_port, nickel: $ncl_http_port, allow_null_both: false }
    { key: "cas_iroh_port", nix: $nix_iroh_port, nickel: $ncl_iroh_port, allow_null_both: false }
    { key: "rust_cache_socket", nix: $nix_socket, nickel: $ncl_socket, allow_null_both: false }
    { key: "credentials_socket", nix: $nix_creds_sock, nickel: $ncl_creds_sock, allow_null_both: true }
    { key: "rust_cache_policy_file", nix: $nix_policy, nickel: $ncl_policy, allow_null_both: false }
    { key: "store_prefix", nix: $nix_store_prefix, nickel: $ncl_store_prefix_val, allow_null_both: false }
    { key: "subcommand_rust_cache_serve", nix: $nix_has_serve, nickel: $ncl_has_serve, allow_null_both: false }
    { key: "subcommand_rust_cache_cas_serve", nix: $nix_has_cas_serve, nickel: $ncl_has_cas_serve, allow_null_both: false }
  ]

  mut mismatches = []
  for item in $pairs {
    let both_null = ($item.nix == null) and ($item.nickel == null)
    let is_empty_env = ($item.key == "mantle_rust_cache_mantle_env") and (($item.nix | columns | is-empty) or ($item.nickel | columns | is-empty))
    let is_empty_after = (($item.key == "mantle_rust_cache_after") or ($item.key == "mantle_cas_http_after")) and (($item.nix | is-empty) or ($item.nickel | is-empty))
    if $both_null and $item.allow_null_both {
      continue
    }
    if ($item.nix == null) or ($item.nickel == null) or ($item.nix != $item.nickel) or ($item.nix == false) or $is_empty_env or $is_empty_after {
      $mismatches = ($mismatches | append {
        key: $item.key
        nix: $item.nix
        nickel: $item.nickel
      })
    }
  }

  let report_pairs = ($pairs | each { |p| { key: $p.key, nix: $p.nix, nickel: $p.nickel } })
  let details = {
    nix_file: "modules/mantle-fleet/default.nix"
    nickel_file: "onixos/services/mantle-fleet.ncl"
    invariants_checked: ($pairs | length)
    onixos_only_env_excluded: $ONIXOS_ONLY_RUST_CACHE_MANTLE_ENV
    pairs: $report_pairs
    mismatches: $mismatches
  }

  if ($mismatches | is-not-empty) {
    return (make-check "nix_nickel_parity" "fail" $t0 $"($mismatches | length)/($pairs | length) Nix<->Nickel parity mismatch\(es\) between default.nix and mantle-fleet.ncl" $details)
  }

  make-check "nix_nickel_parity" "pass" $t0 $"($pairs | length)/($pairs | length) symmetric Nix<->Nickel parity invariants match \(LoadCredential, MANTLE_* env, After/Wants, ports, sockets, subcommands\)" $details
}

def check-vein-nickel [repo: string, strict: bool]: nothing -> record {
  let t0 = (date now)
  let vein_bin = (find-tool "vein")
  if ($vein_bin | is-empty) {
    let st = if $strict { "fail" } else { "warn" }
    return (make-check "vein_nickel_check" $st $t0 "vein binary not found on PATH" { tool: "vein", installed: false })
  }

  let has_origin_main = (git-has-ref $repo "origin/main")
  mut args = ["--scorecard" "--lang" "nickel" "--json"]
  if $has_origin_main {
    $args = ($args | append ["--diff-base" "origin/main"])
  }
  $args = ($args | append [$repo])

  let res = (^$vein_bin ...$args | complete)
  let parsed = (try { $res.stdout | from json } catch { null })
  let valid_json = ($parsed != null) and (($parsed | describe) =~ '^record')

  if ($res.exit_code != 0) or (not $valid_json) {
    return (make-check "vein_nickel_check" "fail" $t0 $"vein --scorecard --lang nickel --json failed \(exit=($res.exit_code), valid_json=($valid_json)\)" {
      tool: $vein_bin
      args: $args
      exit_code: $res.exit_code
      valid_json: $valid_json
      stderr: ($res.stderr | str trim)
    })
  }

  let matches = ($parsed | get -o total_matches | default (-1))
  let clusters = ($parsed | get -o total_clusters | default (-1))
  let type_clusters = ($parsed | get -o total_type_clusters | default (-1))
  let line_packing_violations = ($parsed | get -o line_packing_violations | default 0)

  # Fail closed on ANY duplication matches or line-packing violations (never trust exit code 0 alone).
  if ($matches < 0) or ($matches > 0) or ($line_packing_violations > 0) {
    return (make-check "vein_nickel_check" "fail" $t0 $"vein Nickel scorecard failed closed \(matches=($matches), clusters=($clusters), line_packing_violations=($line_packing_violations)\)" {
      tool: $vein_bin
      diff_base: (if $has_origin_main { "origin/main" } else { null })
      matches: $matches
      clusters: $clusters
      type_clusters: $type_clusters
      line_packing_violations: $line_packing_violations
      next_target: ($parsed | get -o next_target | default null)
    })
  }

  make-check "vein_nickel_check" "pass" $t0 $"vein Nickel scorecard clean \(matches=($matches), clusters=($clusters), type_clusters=($type_clusters)\)" {
    tool: $vein_bin
    diff_base: (if $has_origin_main { "origin/main" } else { null })
    matches: $matches
    clusters: $clusters
    type_clusters: $type_clusters
    line_packing_violations: $line_packing_violations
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

def check-jobserver-live-perms-contracts [repo: string]: nothing -> record {
  # Shift-left audit of live-switch jobserver runtime directory & FIFO permission convergence:
  #   a) `onixos/lib/compute-budget.ncl` defines paired `d` + `z` setgid `2775` directory rules,
  #      `z ... 0660` FIFO convergence rule, and privileged `+` `systemd-tmpfiles --create --prefix=` helper.
  #   b) `onixos/services/mantle-daemon.ncl` wires `jobserver_daemon_tmpfiles_entries`,
  #      `SupplementaryGroups = [eff_jobserver_group]`, and privileged `ExecStartPre = "+/run/current-system/sw/bin/systemd-tmpfiles --create --prefix=..."`.
  #   c) `onixos/services/aspen-compute-agent.ncl` wires `jobserver_tmpfiles_entries_with_group` (`d` + `z`)
  #      when `manage_jobserver_dir` is enabled, defaults `join_jobserver_group = true`, and orders `After` `mantle-daemon.service`.
  #   d) Host instances (`onixos/host/instances.ncl` + `onixos/host/*inventory*.ncl`) enabling `aspen-compute-agent`
  #      alongside `mantle-daemon` never disable `join_jobserver_group`.
  let t0 = (date now)
  let cb_path = ($repo | path join "onixos/lib/compute-budget.ncl")
  let md_path = ($repo | path join "onixos/services/mantle-daemon.ncl")
  let ca_path = ($repo | path join "onixos/services/aspen-compute-agent.ncl")
  let inst_path = ($repo | path join "onixos/host/instances.ncl")
  let inv_path = ($repo | path join "onixos/host/inventory.ncl")
  let host_inventories = (try { glob ($repo | path join "onixos/host/*inventory*.ncl") | sort } catch { [] })

  mut violations = []

  if not ($cb_path | path exists) {
    $violations = ($violations | append { path: "onixos/lib/compute-budget.ncl", rule: "missing_file", message: "missing onixos/lib/compute-budget.ncl" })
  } else {
    let cb_prod = (split-ncl-prod-lines (open --raw $cb_path) | each { |r| $r.text } | str join "\n")
    if not ($cb_prod | str contains '_jobserver_dir_tmpfiles_line "d"') {
      $violations = ($violations | append { path: "onixos/lib/compute-budget.ncl", rule: "missing_jobserver_d_rule", message: "missing `d` setgid 2775 tmpfiles rule helper" })
    }
    if not ($cb_prod | str contains '_jobserver_dir_tmpfiles_line "z"') {
      $violations = ($violations | append { path: "onixos/lib/compute-budget.ncl", rule: "missing_jobserver_z_rule", message: "missing companion `z` setgid 2775 tmpfiles rule helper for live switches" })
    }
    if not ($cb_prod =~ 'z\s+%\{checked_fifo\}\s+0660\s+%\{usr\}\s+%\{grp\}\s+-') {
      $violations = ($violations | append { path: "onixos/lib/compute-budget.ncl", rule: "missing_jobserver_fifo_z_rule", message: "missing `z <fifo> 0660 <owner> <group> -` tmpfiles convergence helper" })
    }
    if not ($cb_prod | str contains "+/run/current-system/sw/bin/systemd-tmpfiles --create --prefix=%{dir}") {
      $violations = ($violations | append { path: "onixos/lib/compute-budget.ncl", rule: "missing_jobserver_exec_start_pre_helper", message: "missing privileged `+/run/current-system/sw/bin/systemd-tmpfiles --create --prefix=` helper" })
    }
  }

  if not ($md_path | path exists) {
    $violations = ($violations | append { path: "onixos/services/mantle-daemon.ncl", rule: "missing_file", message: "missing onixos/services/mantle-daemon.ncl" })
  } else {
    let md_prod = (split-ncl-prod-lines (open --raw $md_path) | each { |r| $r.text } | str join "\n")
    if not ($md_prod | str contains "compute_budget.jobserver_daemon_tmpfiles_entries") {
      $violations = ($violations | append { path: "onixos/services/mantle-daemon.ncl", rule: "missing_daemon_tmpfiles_entries", message: "mantle-daemon.ncl must emit paired `d` + `z` jobserver directory and `z` FIFO tmpfiles rules" })
    }
    if not ($md_prod =~ 'SupplementaryGroups\s*=\s*\[eff_jobserver_group\]') {
      $violations = ($violations | append { path: "onixos/services/mantle-daemon.ncl", rule: "missing_jobserver_supplementary_group", message: "mantle-daemon.service must include `SupplementaryGroups = [eff_jobserver_group]` for setgid directory write access" })
    }
    if not ($md_prod | str contains 'ExecStartPre = "+/run/current-system/sw/bin/systemd-tmpfiles --create --prefix=%{jobserver_dir}"') {
      $violations = ($violations | append { path: "onixos/services/mantle-daemon.ncl", rule: "missing_jobserver_exec_start_pre", message: "mantle-daemon.service must run privileged `ExecStartPre = \"+/run/current-system/sw/bin/systemd-tmpfiles --create --prefix=%{jobserver_dir}\"` for live-switch convergence" })
    }
  }

  if not ($ca_path | path exists) {
    $violations = ($violations | append { path: "onixos/services/aspen-compute-agent.ncl", rule: "missing_file", message: "missing onixos/services/aspen-compute-agent.ncl" })
  } else {
    let ca_prod = (split-ncl-prod-lines (open --raw $ca_path) | each { |r| $r.text } | str join "\n")
    if not ($ca_prod | str contains "compute_budget.jobserver_tmpfiles_entries_with_group") {
      $violations = ($violations | append { path: "onixos/services/aspen-compute-agent.ncl", rule: "missing_compute_agent_z_tmpfiles", message: "aspen-compute-agent.ncl must emit paired `d` + `z` tmpfiles rules via `compute_budget.jobserver_tmpfiles_entries_with_group` when `manage_jobserver_dir` is enabled" })
    }
    if not ($ca_prod | str contains '"mantle-daemon.service"') {
      $violations = ($violations | append { path: "onixos/services/aspen-compute-agent.ncl", rule: "missing_after_mantle_daemon", message: "aspen-compute-agent.service Unit.After must include `mantle-daemon.service`" })
    }
    if (extract-ncl-role-default $ca_prod "join_jobserver_group" "") != true {
      $violations = ($violations | append { path: "onixos/services/aspen-compute-agent.ncl", rule: "join_jobserver_group_default_disabled", message: "aspen-compute-agent.ncl `roles.host.join_jobserver_group` must default to `true` so hosts never silently hit EACCES on jobserver.fifo" })
    }
    let ca_eff_join = (extract-ncl-let-binding $ca_prod "eff_join_jobserver_group")
    if not ($ca_eff_join =~ '\belse\s+true\b') {
      $violations = ($violations | append { path: "onixos/services/aspen-compute-agent.ncl", rule: "eff_join_jobserver_group_fallback_disabled", message: "aspen-compute-agent.ncl `eff_join_jobserver_group` fallback must default to `true`" })
    }
  }

  mut checked_host_files = [
    "onixos/lib/compute-budget.ncl"
    "onixos/services/mantle-daemon.ncl"
    "onixos/services/aspen-compute-agent.ncl"
  ]

  if not ($inst_path | path exists) {
    $violations = ($violations | append { path: "onixos/host/instances.ncl", rule: "missing_file", message: "missing onixos/host/instances.ncl" })
  } else {
    $checked_host_files = ($checked_host_files | append "onixos/host/instances.ncl")
    let inst_prod = (split-ncl-prod-lines (open --raw $inst_path) | each { |r| $r.text } | str join "\n")
    let inv_prod = if ($inv_path | path exists) {
      (split-ncl-prod-lines (open --raw $inv_path) | each { |r| $r.text } | str join "\n")
    } else {
      ""
    }
    let inst_ca_blk = (extract-brace-block $inst_prod '^\s*aspen-compute-agent\s*=\s*\{')
    let inst_has_md = ($inst_prod =~ '^\s*mantle-daemon\s*=\s*\{') or ($inv_prod =~ '^\s*mantle-daemon\s*=\s*\{')
    if ($inst_ca_blk | is-not-empty) and $inst_has_md {
      if ($inst_ca_blk =~ 'join_jobserver_group\s*(?:\|[^=]+)?=\s*false\b') {
        $violations = ($violations | append {
          path: "onixos/host/instances.ncl"
          rule: "host_instance_disables_join_jobserver_group"
          message: "onixos/host/instances.ncl enables `aspen-compute-agent` alongside `mantle-daemon` and must NOT disable `join_jobserver_group`"
        })
      }
    }
  }

  for inv_file in $host_inventories {
    let rel_inv = ($inv_file | path relative-to $repo)
    $checked_host_files = ($checked_host_files | append $rel_inv)
    let inv_raw_prod = (split-ncl-prod-lines (open --raw $inv_file) | each { |r| $r.text } | str join "\n")
    let inv_ca_blk = (extract-brace-block $inv_raw_prod '^\s*aspen-compute-agent\s*=\s*\{')
    let inv_has_md = ($inv_raw_prod =~ '^\s*mantle-daemon\s*=\s*\{')
    if ($inv_ca_blk | is-not-empty) and $inv_has_md {
      if ($inv_ca_blk =~ 'join_jobserver_group\s*(?:\|[^=]+)?=\s*false\b') {
        $violations = ($violations | append {
          path: $rel_inv
          rule: "host_inventory_disables_join_jobserver_group"
          message: $"($rel_inv) enables `aspen-compute-agent` alongside `mantle-daemon` and must NOT disable `join_jobserver_group`"
        })
      }
    }
  }

  let details = {
    files_checked: ($checked_host_files | uniq)
    violations: $violations
  }

  if ($violations | is-not-empty) {
    return (make-check "jobserver_live_perms_audit" "fail" $t0 $"($violations | length) jobserver live-switch permission contract violation\(s\)" $details)
  }

  make-check "jobserver_live_perms_audit" "pass" $t0 $"($checked_host_files | uniq | length)/($checked_host_files | uniq | length) files enforce paired d+z setgid 2775 tmpfiles, 0660 FIFO group convergence, join_jobserver_group enabled alongside mantle-daemon, and privileged ExecStartPre live-switch sync" $details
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
    (check-fuse-unit-contracts $root)
    (check-jobserver-live-perms-contracts $root)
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
