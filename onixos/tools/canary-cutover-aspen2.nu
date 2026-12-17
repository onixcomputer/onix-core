#!/usr/bin/env nu
# Pure-Nushell fail-closed canary cutover & watchdog probe CLI for `aspen2`.
#
# Enforces 5 explicit fail-closed gates before any generation switch:
#   Gate 1 (host_preflight):       /run/current-system (`prev_gen`), SSH, Tailscale Running,
#                                  Harmonia HTTP 200, and read-only /boot integrity snapshot.
#   Gate 2 (vault_readiness):      aspen-vault.service active, /var/lib/aspen-vault present,
#                                  and `migrate-vars-to-vault.nu --verify-live --json`
#                                  reports `ready_for_cutover == true` (`missing_count == 0`).
#   Gate 3 (creds_agent_readiness): onix-creds-agent.socket active,
#                                  `onix-creds-agent check-config` returns `mappings == 10`
#                                  (configurable via `--expected-mappings`),
#                                  `user-password-<login-user>.service` active (not activating/failed),
#                                  `/etc/shadow` for `<login-user>` unlocked (real `$` hash, metadata-only),
#                                  and ZERO stuck `activating` services (including `LoadCredential=` consumers).
#   Gate 4 (canary_switch_plan):   Under `--dry-run` (default), prints bounded cutover plan
#                                  without mutating the host. Under `--apply`, refuses
#                                  fail-closed unless Gates 1-3 ALL passed AND
#                                  `--expected-generation` is explicitly supplied.
#   Gate 5 (watchdog_health_probe): Emits an exact Kiln Wave 30 `WatchdogHealthProbe` JSON
#                                  payload (`#[serde(deny_unknown_fields)]`-compatible) ready
#                                  to pipe into `POST /v1/fleet/canary-plan` or push directly
#                                  to `POST <URL>/v1/fleet/watchdog-probe` via `--report-kiln-url`,
#                                  and optionally blocks until `kiln-fleet rollout-status --follow
#                                  --host <machine> --until-settled` settles via `--await-kiln-settled`.
#
# Security & safety invariants:
# - Dry-run by default; `--apply` is an explicit fail-closed opt-in.
# - NEVER prints, logs, or writes any secret material (metadata-only probes).
# - NEVER mutates `/boot`, switches generations, or reboots under `--dry-run` or `--probe-only`.
# - Pure Nushell only: zero `.py`/`.sh`, zero POSIX coreutils (`awk`/`sed`/`grep`).

const REQUIRED_WATCHDOG_UNITS = [
  "systemd-networkd.service"
  "sshd.service"
  "onix-creds-agent.socket"
  "aspen-vault.service"
]

const EXPECTED_BOOT_ENTRIES = [
  "EFI"
  "grub"
  "kernels"
  "onixos"
]

const MAX_WATCHDOG_FAILED_UNITS = 64
const MAX_ROLLOUT_TOKEN_BYTES = 256
const MIN_KILN_WAIT_INTERVAL_MS = 50
const MAX_KILN_WAIT_INTERVAL_MS = 60000
const MIN_KILN_WAIT_MAX_POLLS = 1
const MAX_KILN_WAIT_MAX_POLLS = 10000
const SCRIPT_DIR = (path self | path dirname)

# Validate a Nix store generation path strictly (rejects traversal/metacharacters).
def is_valid_store_path [raw: string]: nothing -> bool {
  if ($raw | is-empty) {
    return false
  }
  if ($raw | str contains "..") {
    return false
  }
  if ($raw | str length) > $MAX_ROLLOUT_TOKEN_BYTES {
    return false
  }
  ($raw =~ '^/nix/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$')
}

# Validate a bounded ASCII graphic token matching Kiln's `bounded_token`.
def is_bounded_ascii_token [raw: string]: nothing -> bool {
  if ($raw | is-empty) {
    return false
  }
  if (($raw | into binary | length) > $MAX_ROLLOUT_TOKEN_BYTES) {
    return false
  }
  ($raw =~ '^[!-~]+$')
}

# Parse a JSON body value whether `http get` already decoded it or returned raw text.
def parse_json_value [raw: any]: nothing -> any {
  if ($raw == null) {
    return null
  }
  let kind = ($raw | describe)
  if $kind == "string" {
    let trimmed = ($raw | str trim)
    if ($trimmed | is-empty) {
      return null
    }
    try {
      $trimmed | from json
    } catch {
      null
    }
  } else {
    $raw
  }
}

# Execute a direct, bounded, non-interactive SSH argv command on the target host.
# Never invokes shell pipelines on the remote host.
def run_ssh_argv [
  host: string
  timeout_secs: int
  argv: list<string>
]: nothing -> record {
  let ssh_args = [
    "-o" "BatchMode=yes"
    "-o" $"ConnectTimeout=($timeout_secs)"
    "-o" "ServerAliveInterval=5"
    "-o" "ServerAliveCountMax=2"
    $host
  ] | append $argv

  let res = (do { ^ssh ...$ssh_args } | complete)
  {
    exit_code: $res.exit_code
    stdout: ($res.stdout | str trim)
    stderr: ($res.stderr | str trim)
  }
}

# Query systemd active state for each unit in `$units` via one direct SSH call.
def query_unit_states [
  host: string
  timeout_secs: int
  units: list<string>
]: nothing -> record {
  let res = (run_ssh_argv $host $timeout_secs (["systemctl" "is-active"] | append $units))
  # Note: `systemctl is-active` returns exit code 3 when any unit is inactive/failed,
  # while still printing one status line per unit. Exit code 255 indicates SSH transport failure.
  if $res.exit_code == 255 {
    return {
      ssh_ok: false
      states: {}
      error: (if ($res.stderr | is-not-empty) { $res.stderr } else { "ssh transport failure" })
    }
  }

  let raw_lines = (
    $res.stdout
    | lines
    | each {|l| $l | str trim }
    | where {|l| $l | is-not-empty }
  )
  mut states = {}
  mut idx = 0
  for u in $units {
    let st = if $idx < ($raw_lines | length) {
      $raw_lines | get $idx
    } else {
      "unknown"
    }
    $states = ($states | insert $u $st)
    $idx = $idx + 1
  }

  {
    ssh_ok: true
    states: $states
    error: ""
  }
}

# Query currently failed systemd units on the target host (capped to MAX_WATCHDOG_FAILED_UNITS).
def query_failed_units [
  host: string
  timeout_secs: int
]: nothing -> record {
  let res = (
    run_ssh_argv $host $timeout_secs [
      "systemctl" "list-units" "--state=failed" "--plain" "--no-legend" "--no-pager"
    ]
  )
  if $res.exit_code != 0 {
    return {
      ok: false
      units: []
      error: (if ($res.stderr | is-not-empty) { $res.stderr } else { $"systemctl list-units failed with exit ($res.exit_code)" })
    }
  }

  let parsed = (
    $res.stdout
    | lines
    | each {|line|
        let tokens = ($line | str trim | split row -r '\s+')
        if ($tokens | is-empty) { "" } else { $tokens | first }
      }
    | where {|u| is_bounded_ascii_token $u }
    | uniq
    | sort
    | first $MAX_WATCHDOG_FAILED_UNITS
  )

  {
    ok: true
    units: $parsed
    error: ""
  }
}

# Query services currently in `activating` state and identify stuck/credential-consumer units
# (catches hung `LoadCredential=` units such as `user-password-<user>.service`).
def query_activating_services [
  host: string
  timeout_secs: int
  user_password_unit: string
]: nothing -> record {
  let res = (
    run_ssh_argv $host $timeout_secs [
      "systemctl" "list-units" "--type=service" "--state=activating" "--plain" "--no-legend" "--no-pager"
    ]
  )
  if $res.exit_code != 0 {
    return {
      ok: false
      activating_units: []
      stuck_activating_units: []
      stuck_credential_units: []
      details: []
      error: (if ($res.stderr | is-not-empty) { $res.stderr } else { $"systemctl list-units --state=activating failed with exit ($res.exit_code)" })
    }
  }

  let activating_units = (
    $res.stdout
    | lines
    | each {|line|
        let tokens = ($line | str trim | split row -r '\s+')
        if ($tokens | is-empty) { "" } else { $tokens | first }
      }
    | where {|u| is_bounded_ascii_token $u }
    | uniq
    | sort
    | first $MAX_WATCHDOG_FAILED_UNITS
  )

  if ($activating_units | is-empty) {
    return {
      ok: true
      activating_units: []
      stuck_activating_units: []
      stuck_credential_units: []
      details: []
      error: ""
    }
  }

  let show_args = (
    ["systemctl" "show" "--no-pager" "-p" "Id" "-p" "SubState"]
    | append $activating_units
  )
  let show_res = (run_ssh_argv $host $timeout_secs $show_args)
  if $show_res.exit_code != 0 {
    return {
      ok: false
      activating_units: $activating_units
      stuck_activating_units: $activating_units
      stuck_credential_units: $activating_units
      details: []
      error: (if ($show_res.stderr | is-not-empty) { $show_res.stderr } else { $"systemctl show failed with exit ($show_res.exit_code)" })
    }
  }

  mut sub_states = {}
  mut cur_id = ""
  mut cur_sub = "unknown"

  for line in ($show_res.stdout | lines) {
    let trimmed = ($line | str trim)
    if ($trimmed | is-empty) {
      if ($cur_id | is-not-empty) {
        $sub_states = ($sub_states | insert $cur_id $cur_sub)
      }
      $cur_id = ""
      $cur_sub = "unknown"
    } else if ($trimmed | str starts-with "Id=") {
      $cur_id = ($trimmed | str substring 3..)
    } else if ($trimmed | str starts-with "SubState=") {
      $cur_sub = ($trimmed | str substring 9..)
    }
  }
  if ($cur_id | is-not-empty) {
    $sub_states = ($sub_states | insert $cur_id $cur_sub)
  }

  # Inspect unit definitions via `systemctl cat` (`systemctl show -p LoadCredential` prints
  # `[unprintable]` for every unit in systemd, so `systemctl cat` is required for exact detection).
  mut details = []
  for u in $activating_units {
    let sub = ($sub_states | get -o $u | default "unknown")
    let is_user_pw = ($u == $user_password_unit)
    let is_stuck = (($sub != "auto-restart") or $is_user_pw)
    let cat_res = (run_ssh_argv $host $timeout_secs ["systemctl" "cat" "--no-pager" $u])
    let has_cred = if $is_user_pw {
      true
    } else if $cat_res.exit_code == 0 {
      (
        $cat_res.stdout
        | lines
        | any {|l|
            let t = ($l | str trim)
            (
              ($t | str starts-with "LoadCredential=")
              or ($t | str starts-with "LoadCredentialEncrypted=")
              or ($t | str starts-with "ImportCredential=")
            )
          }
      )
    } else {
      false
    }
    $details = ($details | append {
      unit: $u
      sub_state: $sub
      has_load_credential: $has_cred
      stuck_non_restart: $is_stuck
    })
  }

  let stuck_activating = (
    $details
    | where {|d| $d.stuck_non_restart }
    | each {|d| $d.unit }
    | uniq
    | sort
  )
  let stuck_creds = (
    $details
    | where {|d| $d.has_load_credential and $d.stuck_non_restart }
    | each {|d| $d.unit }
    | uniq
    | sort
  )

  {
    ok: true
    activating_units: $activating_units
    stuck_activating_units: $stuck_activating
    stuck_credential_units: $stuck_creds
    details: $details
    error: ""
  }
}

# Verify `/etc/shadow` for `<login_user>` has a real `$`-prefixed password hash (not `!`, `*`, or empty).
# Metadata-only probe: NEVER returns, logs, or prints any password hash material.
def query_user_shadow_unlocked [
  host: string
  timeout_secs: int
  login_user: string
]: nothing -> record {
  let res = (run_ssh_argv $host $timeout_secs ["getent" "shadow" $login_user])
  if $res.exit_code != 0 {
    return {
      ok: false
      user: $login_user
      entry_found: false
      unlocked: false
      locked: true
      error: (if ($res.stderr | is-not-empty) { $res.stderr } else { $"getent shadow ($login_user) failed with exit ($res.exit_code)" })
    }
  }

  let first_line = ($res.stdout | lines | first | default "" | str trim)
  let prefix = $"($login_user):"
  if not ($first_line | str starts-with $prefix) {
    return {
      ok: false
      user: $login_user
      entry_found: false
      unlocked: false
      locked: true
      error: $"/etc/shadow entry for '($login_user)' not found"
    }
  }

  let fields = ($first_line | split row ":")
  let pw_field = if ($fields | length) > 1 { $fields | get 1 } else { "" }
  let is_locked = (
    ($pw_field | is-empty)
    or ($pw_field | str starts-with "!")
    or ($pw_field == "*")
    or (not ($pw_field | str starts-with "$"))
    or (($pw_field | str length) < 20)
  )
  let unlocked = (not $is_locked)
  {
    ok: $unlocked
    user: $login_user
    entry_found: true
    unlocked: $unlocked
    locked: $is_locked
    error: (if $unlocked { "" } else { $"/etc/shadow entry for '($login_user)' is locked or missing a valid crypt hash" })
  }
}

# Query Tailscale backend state on the target host via `tailscale status --json`.
def query_tailscale_status [
  host: string
  timeout_secs: int
]: nothing -> record {
  let res = (run_ssh_argv $host $timeout_secs ["tailscale" "status" "--json"])
  if $res.exit_code != 0 {
    return {
      ok: false
      running: false
      backend_state: "unreachable"
      tailscale_ips: []
      error: (if ($res.stderr | is-not-empty) { $res.stderr } else { $"tailscale status failed with exit ($res.exit_code)" })
    }
  }
  let parsed = (parse_json_value $res.stdout)
  if ($parsed == null) or (not (($parsed | describe) | str starts-with "record")) {
    return {
      ok: false
      running: false
      backend_state: "invalid_json"
      tailscale_ips: []
      error: "failed to parse tailscale status JSON"
    }
  }
  let backend_state = ($parsed | get -o BackendState | default "unknown" | into string)
  let ips = ($parsed | get -o TailscaleIPs | default [])
  {
    ok: true
    running: ($backend_state == "Running")
    backend_state: $backend_state
    tailscale_ips: $ips
    error: ""
  }
}

# Query live `/run/current-system` target path on the host.
def query_current_system [
  host: string
  timeout_secs: int
]: nothing -> record {
  let res = (run_ssh_argv $host $timeout_secs ["readlink" "-f" "/run/current-system"])
  if $res.exit_code != 0 {
    return {
      ok: false
      path: null
      error: (if ($res.stderr | is-not-empty) { $res.stderr } else { $"readlink failed with exit ($res.exit_code)" })
    }
  }
  let resolved = ($res.stdout | lines | first | default "" | str trim)
  if (is_valid_store_path $resolved) {
    {
      ok: true
      path: $resolved
      error: ""
    }
  } else {
    {
      ok: false
      path: (if ($resolved | is-not-empty) { $resolved } else { null })
      error: $"unexpected /run/current-system target: '($resolved)'"
    }
  }
}

# Capture a strictly read-only `/boot` integrity snapshot on the target host.
def query_boot_snapshot [
  host: string
  timeout_secs: int
]: nothing -> record {
  let res = (run_ssh_argv $host $timeout_secs ["ls" "-1" "/boot"])
  if $res.exit_code != 0 {
    return {
      ok: false
      entries: []
      missing_expected: $EXPECTED_BOOT_ENTRIES
      entry_count: 0
      error: (if ($res.stderr | is-not-empty) { $res.stderr } else { $"failed to inspect /boot with exit ($res.exit_code)" })
    }
  }
  let entries = (
    $res.stdout
    | lines
    | each {|l| $l | str trim }
    | where {|l| $l | is-not-empty }
    | sort
  )
  let missing = ($EXPECTED_BOOT_ENTRIES | where {|req| not ($req in $entries) })
  {
    ok: (($entries | is-not-empty) and ($missing | is-empty))
    entries: $entries
    missing_expected: $missing
    entry_count: ($entries | length)
    error: (if ($missing | is-empty) { "" } else { $"missing /boot entries: ($missing | str join ', ')" })
  }
}

# Check Harmonia HTTP 200 readiness (`/nix-cache-info`).
def query_harmonia_http [harmonia_url: string]: nothing -> record {
  let base = ($harmonia_url | str trim --right --char '/')
  let url = $"($base)/nix-cache-info"
  try {
    let resp = (http get --full --allow-errors --max-time 5sec $url)
    let code = ($resp | get -o status | default 0)
    {
      ok: ($code == 200)
      url: $url
      status: $code
      error: (if $code == 200 { "" } else { $"Harmonia returned HTTP ($code)" })
    }
  } catch {|err|
    {
      ok: false
      url: $url
      status: 0
      error: ($err | get -o msg | default "Harmonia HTTP request failed")
    }
  }
}

# Query Aspen Vault `/v1/secrets/health` (metadata only, zero secrets).
def query_vault_health_http [vault_url: string]: nothing -> record {
  let base = ($vault_url | str trim --right --char '/')
  let url = $"($base)/v1/secrets/health"
  try {
    let resp = (http get --full --allow-errors --max-time 5sec $url)
    let code = ($resp | get -o status | default 0)
    let body = (parse_json_value ($resp | get -o body | default null))
    let is_rec = (($body != null) and (($body | describe) | str starts-with "record"))
    let status_val = if $is_rec { $body | get -o status | default "" | into string } else { "" }
    let sealed_flag = if $is_rec { $body | get -o sealed | default false } else { true }
    let unsealed_ok = (($code == 200) and ($status_val == "ok") and (not $sealed_flag))
    {
      ok: $unsealed_ok
      url: $url
      status: $code
      sealed: $sealed_flag
      error: (if $unsealed_ok { "" } else { $"vault health check failed: HTTP ($code), status='($status_val)', sealed=($sealed_flag)" })
    }
  } catch {|err|
    {
      ok: false
      url: $url
      status: 0
      sealed: true
      error: ($err | get -o msg | default "vault health HTTP request failed")
    }
  }
}

# Redact any occurrences of a bearer token from text before returning or printing.
def redact_secret_token [text: string, token: string]: nothing -> string {
  if ($token | is-empty) {
    $text
  } else {
    $text | str replace --all $token "<redacted>"
  }
}

# Validate an HTTP(S) base URL (bounded ASCII token with http:// or https:// scheme).
def is_valid_http_url [raw: string]: nothing -> bool {
  (is_bounded_ascii_token $raw) and ($raw =~ '^https?://[^/]+')
}

# POST a collected `WatchdogHealthProbe` record to Kiln `<URL>/v1/fleet/watchdog-probe`.
# Resolves optional bearer auth from `--kiln-token` or `$env.KILN_FLEET_TOKEN` and NEVER
# prints or returns the token in any field or error message.
def post_watchdog_probe_to_kiln [
  kiln_url: string
  probe: record
  kiln_token: string
]: nothing -> record {
  let base = ($kiln_url | str trim --right --char '/')
  let url = $"($base)/v1/fleet/watchdog-probe"

  let cli_token = ($kiln_token | str trim)
  let env_token = ($env | get -o KILN_FLEET_TOKEN | default "" | into string | str trim)
  let active_token = if ($cli_token | is-not-empty) { $cli_token } else { $env_token }
  let has_auth = ($active_token | is-not-empty)

  let headers = if $has_auth {
    { "Authorization": $"Bearer ($active_token)" }
  } else {
    {}
  }
  let payload = ($probe | to json --raw)

  try {
    let resp = (
      http post
        --full
        --allow-errors
        --max-time 5sec
        --content-type "application/json"
        --headers $headers
        $url
        $payload
    )
    let code = ($resp | get -o status | default 0 | into int)
    let raw_body = ($resp | get -o body | default null)
    let parsed_json = (parse_json_value $raw_body)
    let response_value = if ($parsed_json != null) {
      if (($parsed_json | describe) == "string") {
        redact_secret_token $parsed_json $active_token
      } else {
        $parsed_json
      }
    } else if ($raw_body != null) and (($raw_body | describe) == "string") {
      let trimmed = ($raw_body | str trim)
      if ($trimmed | is-empty) { null } else { redact_secret_token $trimmed $active_token }
    } else {
      null
    }
    let ok = (($code >= 200) and ($code < 300))
    {
      url: $url
      ok: $ok
      status: $code
      response: $response_value
      error: (if $ok { "" } else { $"Kiln watchdog-probe POST returned HTTP ($code)" })
    }
  } catch {|err|
    let raw_msg = ($err | get -o msg | default "Kiln watchdog-probe HTTP request failed" | into string)
    let safe_msg = (redact_secret_token $raw_msg $active_token)
    {
      url: $url
      ok: false
      status: 0
      response: null
      error: $safe_msg
    }
  }
}

# Wait for Kiln rollout settlement via `kiln-fleet rollout-status --follow --host <machine>
# --until-settled --interval-ms <ms> --max-polls <n> --server <url>`.
# Uses `$env.KILN_FLEET_BIN?` (defaulting to `kiln-fleet`) and passes optional bearer auth via
# `KILN_FLEET_TOKEN` env (never CLI args, never logged or echoed in output).
def await_kiln_rollout_settled [
  kiln_url: string
  machine: string
  kiln_token: string
  interval_ms: int
  max_polls: int
  probe_report_ok: bool
]: nothing -> record {
  let base = ($kiln_url | str trim --right --char '/')
  if not $probe_report_ok {
    return {
      ok: false
      host: $machine
      server: $base
      exit_code: 1
      settled: null
      poll: null
      cursor_seq: null
      schema: null
      lines_emitted: 0
      interval_ms: $interval_ms
      max_polls: $max_polls
      error: "watchdog-probe POST failed; refusing to wait for Kiln rollout settlement"
    }
  }

  let kiln_bin_raw = ($env | get -o KILN_FLEET_BIN | default "" | into string | str trim)
  let kiln_bin = if ($kiln_bin_raw | is-not-empty) { $kiln_bin_raw } else { "kiln-fleet" }

  let cli_token = ($kiln_token | str trim)
  let env_token = ($env | get -o KILN_FLEET_TOKEN | default "" | into string | str trim)
  let active_token = if ($cli_token | is-not-empty) { $cli_token } else { $env_token }

  let args = [
    "rollout-status"
    "--follow"
    "--host" $machine
    "--until-settled"
    "--interval-ms" ($interval_ms | into string)
    "--max-polls" ($max_polls | into string)
    "--server" $base
  ]

  let exec_res = (
    try {
      if ($active_token | is-not-empty) {
        with-env { KILN_FLEET_TOKEN: $active_token } {
          do { ^$kiln_bin ...$args } | complete
        }
      } else {
        do { ^$kiln_bin ...$args } | complete
      }
    } catch {|err|
      let raw_msg = ($err | get -o msg | default $"failed to invoke ($kiln_bin)" | into string)
      {
        exit_code: 127
        stdout: ""
        stderr: (redact_secret_token $raw_msg $active_token)
      }
    }
  )

  let parsed_lines = (
    $exec_res.stdout
    | lines
    | each {|l| $l | str trim }
    | where {|l| $l | is-not-empty }
    | each {|l| parse_json_value $l }
    | where {|v| ($v != null) and (($v | describe) | str starts-with "record") }
  )
  let final_rec = if ($parsed_lines | is-not-empty) {
    $parsed_lines | last
  } else {
    null
  }

  let settled = if ($final_rec != null) { $final_rec | get -o settled | default null } else { null }
  let poll = if ($final_rec != null) { $final_rec | get -o poll | default null } else { null }
  let cursor_seq = if ($final_rec != null) { $final_rec | get -o cursor_seq | default null } else { null }
  let schema = if ($final_rec != null) { $final_rec | get -o schema | default null } else { null }

  let safe_stderr = (redact_secret_token ($exec_res.stderr | str trim) $active_token)
  let ok = (($exec_res.exit_code == 0) and ($settled == "healthy"))
  let error_msg = if $ok {
    ""
  } else if ($safe_stderr | is-not-empty) {
    $safe_stderr
  } else if ($exec_res.exit_code != 0) {
    $"kiln-fleet rollout-status --until-settled exited with code ($exec_res.exit_code)"
  } else {
    $"kiln-fleet rollout-status did not settle healthy \(settled=($settled)\)"
  }

  {
    ok: $ok
    host: $machine
    server: $base
    exit_code: $exec_res.exit_code
    settled: $settled
    poll: $poll
    cursor_seq: $cursor_seq
    schema: $schema
    lines_emitted: ($parsed_lines | length)
    interval_ms: $interval_ms
    max_polls: $max_polls
    error: $error_msg
  }
}

# Resolve path to sibling `migrate-vars-to-vault.nu`.
def resolve_migrate_script []: nothing -> string {
  let sibling = ($SCRIPT_DIR | path join "migrate-vars-to-vault.nu")
  if ($sibling | path exists) {
    $sibling
  } else {
    "onixos/tools/migrate-vars-to-vault.nu"
  }
}

# Gate 1: Host preflight (SSH, prev_gen, Tailscale Running, Harmonia HTTP 200, /boot snapshot).
def run_gate1_host_preflight [
  host: string
  harmonia_url: string
  timeout_secs: int
]: nothing -> record {
  let sys_res = (query_current_system $host $timeout_secs)
  let ssh_reachable = ($sys_res.ok or (not ($sys_res.error | str contains "Connection") and not ($sys_res.error | str contains "timed out") and ($sys_res.path != null)))
  let ts_res = (query_tailscale_status $host $timeout_secs)
  let harmonia_res = (query_harmonia_http $harmonia_url)
  let boot_res = (query_boot_snapshot $host $timeout_secs)

  mut failures = []
  if not $sys_res.ok {
    $failures = ($failures | append $"current_system: ($sys_res.error)")
  }
  if not $ts_res.running {
    $failures = ($failures | append $"tailscale: backend_state=($ts_res.backend_state) ($ts_res.error)")
  }
  if not $harmonia_res.ok {
    $failures = ($failures | append $"harmonia: ($harmonia_res.error)")
  }
  if not $boot_res.ok {
    $failures = ($failures | append $"boot_snapshot: ($boot_res.error)")
  }

  let passed = ($sys_res.ok and $ts_res.running and $harmonia_res.ok and $boot_res.ok)
  {
    gate: "host_preflight"
    passed: $passed
    ssh_reachable: ($sys_res.ok or $ts_res.ok or $boot_res.ok)
    prev_gen: $sys_res.path
    tailscale: {
      running: $ts_res.running
      backend_state: $ts_res.backend_state
      tailscale_ips: $ts_res.tailscale_ips
    }
    harmonia: {
      ok: $harmonia_res.ok
      url: $harmonia_res.url
      http_status: $harmonia_res.status
    }
    boot_snapshot: {
      ok: $boot_res.ok
      entry_count: $boot_res.entry_count
      entries: $boot_res.entries
      missing_expected: $boot_res.missing_expected
    }
    failures: $failures
  }
}

# Gate 2: Aspen Vault readiness (`aspen-vault.service` active, `/var/lib/aspen-vault` exists,
# and `migrate-vars-to-vault.nu --verify-live --json` reports `ready_for_cutover == true`
# with `missing_count == 0`). Fails closed if any required secret is missing.
def run_gate2_vault_readiness [
  host: string
  machine: string
  vault_url: string
  vars_dir: string
  timeout_secs: int
]: nothing -> record {
  let svc_res = (run_ssh_argv $host $timeout_secs ["systemctl" "is-active" "aspen-vault.service"])
  let svc_state = if $svc_res.exit_code == 255 {
    "ssh_error"
  } else {
    $svc_res.stdout | lines | first | default "unknown" | str trim
  }
  let service_active = ($svc_state == "active")

  let dir_res = (run_ssh_argv $host $timeout_secs ["test" "-d" "/var/lib/aspen-vault"])
  let state_dir_exists = ($dir_res.exit_code == 0)

  let migrate_script = (resolve_migrate_script)
  let verify_exec = if ($migrate_script | path exists) and ($vars_dir | path exists) {
    do {
      ^nu $migrate_script --vars-dir $vars_dir --machine $machine --vault-server $vault_url --verify-live --json
    } | complete
  } else {
    {
      exit_code: 1
      stdout: ""
      stderr: $"missing migrate script '($migrate_script)' or vars dir '($vars_dir)'"
    }
  }

  let parsed_report = (parse_json_value $verify_exec.stdout)
  let live_ver = if ($parsed_report != null) and (($parsed_report | describe) | str starts-with "record") {
    $parsed_report | get -o live_verification | default null
  } else {
    null
  }
  let has_ver = (($live_ver != null) and (($live_ver | describe) | str starts-with "record"))
  let vault_healthy = if $has_ver { $live_ver | get -o healthy | default false } else { false }
  let expected_count = if $has_ver { $live_ver | get -o expected_count | default 0 } else { 0 }
  let present_count = if $has_ver { $live_ver | get -o present_count | default 0 } else { 0 }
  let missing_count = if $has_ver { $live_ver | get -o missing_count | default $expected_count } else { -1 }
  let target_revoked = if $has_ver { $live_ver | get -o target_machine_revoked | default false } else { false }
  let migrate_ready = if $has_ver { $live_ver | get -o ready_for_cutover | default false } else { false }
  let verify_error = if $has_ver {
    $live_ver | get -o error | default ""
  } else if ($verify_exec.stderr | is-not-empty) {
    $verify_exec.stderr | str trim
  } else {
    "migrate-vars-to-vault.nu did not return a live_verification payload"
  }

  mut failures = []
  if not $service_active {
    $failures = ($failures | append $"aspen-vault.service is '($svc_state)', expected 'active'")
  }
  if not $state_dir_exists {
    $failures = ($failures | append "/var/lib/aspen-vault directory does not exist on target host")
  }
  if not $has_ver {
    $failures = ($failures | append $"vault verify-live failed: ($verify_error)")
  } else {
    if not $vault_healthy {
      $failures = ($failures | append $"vault HTTP health unhealthy: ($verify_error)")
    }
    if $missing_count != 0 {
      $failures = ($failures | append $"vault missing ($missing_count) of ($expected_count) required secrets")
    }
    if $target_revoked {
      $failures = ($failures | append $"machine '($machine)' is revoked in live vault")
    }
    if not $migrate_ready {
      $failures = ($failures | append "migrate-vars-to-vault.nu reported ready_for_cutover == false")
    }
  }

  let passed = (
    $service_active
    and $state_dir_exists
    and $has_ver
    and $migrate_ready
    and ($missing_count == 0)
    and (not $target_revoked)
  )

  {
    gate: "vault_readiness"
    passed: $passed
    ready_for_cutover: $passed
    aspen_vault_service_state: $svc_state
    aspen_vault_service_active: $service_active
    state_dir_exists: $state_dir_exists
    vault_url: $vault_url
    verify_live: {
      healthy: $vault_healthy
      expected_count: $expected_count
      present_count: $present_count
      missing_count: $missing_count
      target_machine_revoked: $target_revoked
      ready_for_cutover: $migrate_ready
      error: $verify_error
    }
    failures: $failures
  }
}

# Gate 3: `onix-creds-agent` readiness (`onix-creds-agent.socket` active,
# `onix-creds-agent check-config` returns `mappings == <expected_mappings>`,
# `user-password-<login_user>.service` active (not activating/failed),
# `/etc/shadow` for `<login_user>` unlocked with a `$`-prefixed hash, and
# ZERO stuck `activating` services including `LoadCredential=` consumers).
def run_gate3_creds_agent_readiness [
  host: string
  login_user: string
  expected_generation: string
  expected_mappings: int
  timeout_secs: int
]: nothing -> record {
  let user_password_unit = $"user-password-($login_user).service"
  let sock_res = (run_ssh_argv $host $timeout_secs ["systemctl" "is-active" "onix-creds-agent.socket"])
  let sock_state = if $sock_res.exit_code == 255 {
    "ssh_error"
  } else {
    $sock_res.stdout | lines | first | default "unknown" | str trim
  }
  let socket_active = ($sock_state == "active")

  let up_res = (run_ssh_argv $host $timeout_secs ["systemctl" "is-active" $user_password_unit])
  let user_password_state = if $up_res.exit_code == 255 {
    "ssh_error"
  } else {
    $up_res.stdout | lines | first | default "unknown" | str trim
  }
  let user_password_active = ($user_password_state == "active")

  let activating_res = (query_activating_services $host $timeout_secs $user_password_unit)
  let no_stuck_activating = (
    $activating_res.ok
    and ($activating_res.stuck_activating_units | is-empty)
    and ($activating_res.stuck_credential_units | is-empty)
  )

  let shadow_res = (query_user_shadow_unlocked $host $timeout_secs $login_user)

  let closure_root = if ($expected_generation | is-not-empty) {
    $expected_generation
  } else {
    "/run/current-system"
  }
  let agent_bin = $"($closure_root)/sw/bin/onix-creds-agent"
  let config_path = if ($expected_generation | is-not-empty) {
    $"($expected_generation)/etc/onix-creds-agent/config.json"
  } else {
    "/etc/onix-creds-agent/config.json"
  }

  let check_res = (run_ssh_argv $host $timeout_secs [$agent_bin "check-config" "--config" $config_path])
  let parsed_matches = (
    if $check_res.exit_code == 0 {
      try {
        $check_res.stdout | parse --regex 'mappings=(?P<count>[0-9]+)'
      } catch {
        []
      }
    } else {
      []
    }
  )
  let mappings_count = if ($parsed_matches | is-not-empty) {
    ($parsed_matches | first | get count | into int)
  } else {
    null
  }
  let check_config_ok = (($check_res.exit_code == 0) and ($mappings_count == $expected_mappings))

  mut failures = []
  if not $socket_active {
    $failures = ($failures | append $"onix-creds-agent.socket is '($sock_state)', expected 'active'")
  }
  if $check_res.exit_code != 0 {
    let detail = if ($check_res.stderr | is-not-empty) { $check_res.stderr } else { $"exit code ($check_res.exit_code)" }
    $failures = ($failures | append $"onix-creds-agent check-config failed on ($closure_root): ($detail)")
  } else if $mappings_count != $expected_mappings {
    $failures = ($failures | append $"onix-creds-agent check-config mappings=($mappings_count), expected ($expected_mappings)")
  }
  if not $user_password_active {
    $failures = ($failures | append $"($user_password_unit) is '($user_password_state)', expected 'active'")
  }
  if not $activating_res.ok {
    $failures = ($failures | append $"activating-unit probe failed: ($activating_res.error)")
  } else {
    if ($activating_res.stuck_credential_units | is-not-empty) {
      $failures = ($failures | append $"stuck activating LoadCredential units: ($activating_res.stuck_credential_units | str join ', ')")
    }
    if ($activating_res.stuck_activating_units | is-not-empty) {
      $failures = ($failures | append $"stuck activating services: ($activating_res.stuck_activating_units | str join ', ')")
    }
  }
  if not $shadow_res.unlocked {
    $failures = ($failures | append $shadow_res.error)
  }

  let passed = (
    $socket_active
    and $check_config_ok
    and $user_password_active
    and $no_stuck_activating
    and $shadow_res.unlocked
  )
  {
    gate: "creds_agent_readiness"
    passed: $passed
    socket_state: $sock_state
    socket_active: $socket_active
    closure_checked: $closure_root
    agent_bin: $agent_bin
    config_path: $config_path
    check_config_ok: $check_config_ok
    expected_mappings: $expected_mappings
    observed_mappings: $mappings_count
    check_config_output: (if $check_res.exit_code == 0 { $check_res.stdout } else { $check_res.stderr })
    user_password_unit: $user_password_unit
    user_password_state: $user_password_state
    user_password_active: $user_password_active
    shadow_unlocked: $shadow_res.unlocked
    stuck_activating_units: $activating_res.stuck_activating_units
    stuck_credential_units: $activating_res.stuck_credential_units
    failures: $failures
  }
}

# Gate 5: Collect live `WatchdogHealthProbe` matching Kiln Wave 30 `watchdog_gate.rs`
# field-for-field (`#[serde(deny_unknown_fields)]`).
def collect_watchdog_health_probe [
  host: string
  machine: string
  login_user: string
  vault_url: string
  expected_generation: string
  max_probe_age_secs: int
  timeout_secs: int
]: nothing -> record {
  let probe_started = (date now)
  let user_password_unit = $"user-password-($login_user).service"
  let checked_units = ($REQUIRED_WATCHDOG_UNITS | append $user_password_unit)

  let units_res = (query_unit_states $host $timeout_secs $checked_units)
  let failed_res = (query_failed_units $host $timeout_secs)
  let activating_res = (query_activating_services $host $timeout_secs $user_password_unit)
  let shadow_res = (query_user_shadow_unlocked $host $timeout_secs $login_user)
  let ts_res = (query_tailscale_status $host $timeout_secs)
  let sys_res = (query_current_system $host $timeout_secs)
  let vault_http = (query_vault_health_http $vault_url)

  let states = $units_res.states
  let networkd_active = (($states | get -o "systemd-networkd.service" | default "unknown") == "active")
  let sshd_active = (($states | get -o "sshd.service" | default "unknown") == "active")
  let creds_socket_active = (($states | get -o "onix-creds-agent.socket" | default "unknown") == "active")
  let vault_unit_active = (($states | get -o "aspen-vault.service" | default "unknown") == "active")
  let user_password_state = ($states | get -o $user_password_unit | default "unknown")
  let user_password_active = ($user_password_state == "active")

  mut failed_units = $failed_res.units
  for u in $checked_units {
    let st = ($states | get -o $u | default "unknown")
    if ($st == "failed") and (not ($u in $failed_units)) {
      $failed_units = ($failed_units | append $u)
    }
  }
  for u in $activating_res.stuck_activating_units {
    if not ($u in $failed_units) {
      $failed_units = ($failed_units | append $u)
    }
  }
  for u in $activating_res.stuck_credential_units {
    if not ($u in $failed_units) {
      $failed_units = ($failed_units | append $u)
    }
  }
  let clean_failed_units = (
    $failed_units
    | where {|u| is_bounded_ascii_token $u }
    | uniq
    | sort
    | first $MAX_WATCHDOG_FAILED_UNITS
  )

  let no_stuck_activating = (
    $activating_res.ok
    and ($activating_res.stuck_activating_units | is-empty)
    and ($activating_res.stuck_credential_units | is-empty)
  )

  let all_required_active = (
    $units_res.ssh_ok
    and $networkd_active
    and $sshd_active
    and $creds_socket_active
    and $vault_unit_active
    and $user_password_active
    and $no_stuck_activating
    and $shadow_res.unlocked
    and ($clean_failed_units | is-empty)
  )

  # `creds_agent_healthy`: socket active, no failed creds-agent unit, no stuck LoadCredential
  # consumer units, and `user-password-<user>.service` active with unlocked `/etc/shadow`.
  let creds_agent_healthy = (
    $units_res.ssh_ok
    and $creds_socket_active
    and $user_password_active
    and $shadow_res.unlocked
    and $activating_res.ok
    and ($activating_res.stuck_credential_units | is-empty)
    and (not ("onix-creds-agent.service" in $clean_failed_units))
    and (not ("onix-creds-agent.socket" in $clean_failed_units))
  )

  # `vault_unsealed`: aspen-vault.service active AND HTTP /v1/secrets/health unsealed OK.
  let vault_unsealed = ($units_res.ssh_ok and $vault_unit_active and $vault_http.ok)

  # `tailscale_reachable`: tailscale status --json reports BackendState == "Running".
  let tailscale_reachable = $ts_res.running

  let elapsed_ns = (((date now) - $probe_started) | into int)
  let probe_age_secs = if $elapsed_ns < 0 { 0 } else { $elapsed_ns // 1_000_000_000 }

  # Exact Kiln Wave 30 `WatchdogHealthProbe` struct (`#[serde(deny_unknown_fields)]`).
  let base_probe = {
    host: $machine
    systemd_units_active: $all_required_active
    failed_units: $clean_failed_units
    creds_agent_healthy: $creds_agent_healthy
    vault_unsealed: $vault_unsealed
    tailscale_reachable: $tailscale_reachable
    generation_digest: $sys_res.path
    probe_age_secs: $probe_age_secs
    max_probe_age_secs: $max_probe_age_secs
  }
  let probe = if ($expected_generation | is-not-empty) {
    $base_probe | insert expected_generation_digest $expected_generation
  } else {
    $base_probe
  }

  let digest_ok = if ($expected_generation | is-not-empty) {
    ($sys_res.path == $expected_generation)
  } else {
    ($sys_res.path != null)
  }
  let gate_passed = (
    $all_required_active
    and $creds_agent_healthy
    and $vault_unsealed
    and $tailscale_reachable
    and $digest_ok
    and ($probe_age_secs <= $max_probe_age_secs)
  )

  {
    gate: "watchdog_health_probe"
    passed: $gate_passed
    required_unit_states: $states
    user_password_unit: $user_password_unit
    user_password_state: $user_password_state
    shadow_unlocked: $shadow_res.unlocked
    stuck_activating_units: $activating_res.stuck_activating_units
    stuck_credential_units: $activating_res.stuck_credential_units
    vault_http_health: $vault_http
    probe: $probe
  }
}

# Gate 4: Build bounded canary switch plan and enforce fail-closed `--apply` guard.
def run_gate4_canary_switch_plan [
  mode: string
  host: string
  machine: string
  login_user: string
  expected_generation: string
  watchdog_window_secs: int
  timeout_secs: int
  gate1: record
  gate2: record
  gate3: record
]: nothing -> record {
  let user_password_unit = $"user-password-($login_user).service"
  let preflight_ready = ($gate1.passed and $gate2.passed and $gate3.passed)
  let target_supplied = ($expected_generation | is-not-empty)

  mut blocking_reasons = []
  if not $gate1.passed {
    $blocking_reasons = ($blocking_reasons | append "Gate 1 (host_preflight) failed")
  }
  if not $gate2.passed {
    $blocking_reasons = ($blocking_reasons | append "Gate 2 (vault_readiness) failed: ready_for_cutover == false")
  }
  if not $gate3.passed {
    let g3_detail = ($gate3.failures | str join "; ")
    $blocking_reasons = ($blocking_reasons | append $"Gate 3 \(creds_agent_readiness\) failed: ($g3_detail)")
  }
  if ($mode == "apply") and (not $target_supplied) {
    $blocking_reasons = ($blocking_reasons | append "--apply requires explicit --expected-generation <STORE_PATH>")
  }

  let apply_allowed = ($preflight_ready and $target_supplied)
  let plan = {
    machine: $machine
    host: $host
    prev_gen: $gate1.prev_gen
    target_gen: (if $target_supplied { $expected_generation } else { null })
    watchdog_rollback_window_secs: $watchdog_window_secs
    required_healthy_units: ($REQUIRED_WATCHDOG_UNITS | append $user_password_unit)
  }

  if $mode != "apply" {
    return {
      gate: "canary_switch_plan"
      mode: "dry-run"
      passed: $preflight_ready
      ready_for_cutover: $preflight_ready
      apply_allowed: $apply_allowed
      applied: false
      refused: (not $preflight_ready)
      action: (if $preflight_ready { "dry_run_ready_for_apply" } else { "dry_run_blocked_fail_closed" })
      plan: $plan
      blocking_reasons: $blocking_reasons
    }
  }

  # Fail-closed refusal in `--apply` mode: NEVER touch the host unless ALL Gates 1-3 passed
  # AND `--expected-generation` was explicitly provided.
  if not $apply_allowed {
    return {
      gate: "canary_switch_plan"
      mode: "apply"
      passed: false
      ready_for_cutover: $preflight_ready
      apply_allowed: false
      applied: false
      refused: true
      action: "refused_fail_closed"
      plan: $plan
      blocking_reasons: $blocking_reasons
    }
  }

  # Verify the target generation closure exists on the target host before switching.
  let switch_bin = $"($expected_generation)/bin/switch-to-configuration"
  let exists_res = (run_ssh_argv $host $timeout_secs ["test" "-x" $switch_bin])
  if $exists_res.exit_code != 0 {
    return {
      gate: "canary_switch_plan"
      mode: "apply"
      passed: false
      ready_for_cutover: false
      apply_allowed: false
      applied: false
      refused: true
      action: "refused_missing_target_generation"
      plan: $plan
      blocking_reasons: [$"target generation switch script not executable on host: ($switch_bin)"]
    }
  }

  let set_res = (
    run_ssh_argv $host $timeout_secs [
      "nix-env" "-p" "/nix/var/nix/profiles/system" "--set" $expected_generation
    ]
  )
  if $set_res.exit_code != 0 {
    return {
      gate: "canary_switch_plan"
      mode: "apply"
      passed: false
      ready_for_cutover: false
      apply_allowed: true
      applied: false
      refused: false
      action: "failed_set_profile"
      plan: $plan
      blocking_reasons: [$"nix-env --set failed: ($set_res.stderr)"]
    }
  }

  let switch_res = (run_ssh_argv $host $timeout_secs [$switch_bin "switch"])
  if $switch_res.exit_code != 0 {
    # Bounded fail-closed rollback to prev_gen if switch failed.
    let rollback_bin = $"($gate1.prev_gen)/bin/switch-to-configuration"
    let _rb_set = (run_ssh_argv $host $timeout_secs ["nix-env" "-p" "/nix/var/nix/profiles/system" "--set" $gate1.prev_gen])
    let rb_res = (run_ssh_argv $host $timeout_secs [$rollback_bin "switch"])
    return {
      gate: "canary_switch_plan"
      mode: "apply"
      passed: false
      ready_for_cutover: false
      apply_allowed: true
      applied: false
      refused: false
      rolled_back: ($rb_res.exit_code == 0)
      action: "switch_failed_rolled_back"
      plan: $plan
      blocking_reasons: [$"switch-to-configuration failed with exit ($switch_res.exit_code); rolled back to ($gate1.prev_gen)"]
    }
  }

  {
    gate: "canary_switch_plan"
    mode: "apply"
    passed: true
    ready_for_cutover: true
    apply_allowed: true
    applied: true
    refused: false
    action: "applied_pending_watchdog_probe"
    plan: $plan
    blocking_reasons: []
  }
}

# Fail-closed canary cutover orchestrator and Kiln WatchdogHealthProbe emitter for `aspen2`.
def main [
  --host: string = "root@100.82.25.30"               # SSH target for aspen2
  --machine: string = "aspen2"                       # Logical machine name (used in WatchdogHealthProbe.host and vault verify)
  --login-user: string = "brittonr"                  # Primary login user whose `user-password-<user>.service` and `/etc/shadow` are verified
  --vault-url: string = "http://100.82.25.30:8443"   # Aspen Vault HTTP endpoint
  --harmonia-url: string = "http://100.100.103.95:5000" # Harmonia Nix binary cache URL
  --expected-generation: string = ""                 # Target /nix/store/... generation path (required for --apply)
  --vars-dir: string = "vars"                        # Clan vars/ directory passed to migrate-vars-to-vault.nu
  --expected-mappings: int = 10                      # Expected onix-creds-agent mapping count for Gate 3
  --watchdog-window-secs: int = 60                   # Bounded watchdog rollback & probe freshness window (1..=600)
  --ssh-timeout-secs: int = 10                       # Per-probe SSH ConnectTimeout in seconds (1..=60)
  --report-kiln-url: string = ""                     # Optional Kiln base URL to POST WatchdogHealthProbe to <URL>/v1/fleet/watchdog-probe
  --kiln-token: string = ""                          # Optional Kiln bearer token (falls back to $env.KILN_FLEET_TOKEN; never printed)
  --await-kiln-settled                               # After reporting to --report-kiln-url, wait for `kiln-fleet rollout-status --follow --host <machine> --until-settled`
  --kiln-wait-interval-ms: int = 500                 # Poll interval in ms for --await-kiln-settled (50..=60000)
  --kiln-wait-max-polls: int = 20                    # Maximum polls for --await-kiln-settled (1..=10000)
  --dry-run                                          # Fail-closed dry-run (default when neither --apply nor --probe-only is set)
  --apply                                            # Explicit opt-in to execute canary cutover (requires Gates 1-3 PASS + --expected-generation)
  --probe-only                                       # Collect and emit only the Kiln Wave 30 WatchdogHealthProbe
  --json                                             # Emit structured JSON (with --probe-only and no --report-kiln-url, emits exact WatchdogHealthProbe JSON)
] {
  if $dry_run and $apply {
    error make { msg: "cannot combine --dry-run and --apply" }
  }
  if $probe_only and $apply {
    error make { msg: "cannot combine --probe-only and --apply" }
  }
  if not (is_bounded_ascii_token $machine) {
    error make { msg: $"--machine must be a non-empty bounded ASCII token, got '($machine)'" }
  }
  if not (is_bounded_ascii_token $host) {
    error make { msg: $"--host must be a non-empty bounded ASCII token, got '($host)'" }
  }
  if not (is_bounded_ascii_token $login_user) {
    error make { msg: $"--login-user must be a non-empty bounded ASCII token, got '($login_user)'" }
  }
  if ($expected_generation | is-not-empty) and (not (is_valid_store_path $expected_generation)) {
    error make { msg: $"--expected-generation must be a valid /nix/store/<hash>-<name> path without '..', got '($expected_generation)'" }
  }
  if $expected_mappings < 1 {
    error make { msg: $"--expected-mappings must be >= 1, got ($expected_mappings)" }
  }
  if $watchdog_window_secs < 1 or $watchdog_window_secs > 600 {
    error make { msg: $"--watchdog-window-secs must be between 1 and 600, got ($watchdog_window_secs)" }
  }
  if $ssh_timeout_secs < 1 or $ssh_timeout_secs > 60 {
    error make { msg: $"--ssh-timeout-secs must be between 1 and 60, got ($ssh_timeout_secs)" }
  }
  if $kiln_wait_interval_ms < $MIN_KILN_WAIT_INTERVAL_MS or $kiln_wait_interval_ms > $MAX_KILN_WAIT_INTERVAL_MS {
    error make { msg: $"--kiln-wait-interval-ms must be between ($MIN_KILN_WAIT_INTERVAL_MS) and ($MAX_KILN_WAIT_INTERVAL_MS), got ($kiln_wait_interval_ms)" }
  }
  if $kiln_wait_max_polls < $MIN_KILN_WAIT_MAX_POLLS or $kiln_wait_max_polls > $MAX_KILN_WAIT_MAX_POLLS {
    error make { msg: $"--kiln-wait-max-polls must be between ($MIN_KILN_WAIT_MAX_POLLS) and ($MAX_KILN_WAIT_MAX_POLLS), got ($kiln_wait_max_polls)" }
  }
  let clean_kiln_url = ($report_kiln_url | str trim)
  if ($clean_kiln_url | is-not-empty) and (not (is_valid_http_url $clean_kiln_url)) {
    error make { msg: $"--report-kiln-url must be a valid http:// or https:// URL, got '($clean_kiln_url)'" }
  }
  if $await_kiln_settled and ($clean_kiln_url | is-empty) {
    error make { msg: "--await-kiln-settled requires --report-kiln-url <URL>" }
  }

  # Mode 1: `--probe-only` — emit exact Kiln Wave 30 WatchdogHealthProbe JSON
  # (or `{ probe, kiln_report[, kiln_settled] }` when `--report-kiln-url` is supplied).
  if $probe_only {
    let gate5 = (
      collect_watchdog_health_probe $host $machine $login_user $vault_url $expected_generation $watchdog_window_secs $ssh_timeout_secs
    )
    if ($clean_kiln_url | is-not-empty) {
      let kiln_report = (post_watchdog_probe_to_kiln $clean_kiln_url $gate5.probe $kiln_token)
      let kiln_settled = if $await_kiln_settled {
        await_kiln_rollout_settled $clean_kiln_url $machine $kiln_token $kiln_wait_interval_ms $kiln_wait_max_polls $kiln_report.ok
      } else {
        null
      }
      let base_combined = {
        probe: $gate5.probe
        kiln_report: $kiln_report
      }
      let combined = if ($kiln_settled != null) {
        $base_combined | insert kiln_settled $kiln_settled
      } else {
        $base_combined
      }
      if $json {
        $combined | to json --indent 2 | print
      } else {
        print "=== Kiln Wave 30 WatchdogHealthProbe ==="
        print ($gate5.probe | table --expand)
        print ""
        print "=== Kiln Watchdog Probe Push Report ==="
        print ($kiln_report | table --expand)
        if ($kiln_settled != null) {
          print ""
          print "=== Kiln Rollout Settlement Report ==="
          print ($kiln_settled | table --expand)
        }
      }
      if ($kiln_settled != null) and (not $kiln_settled.ok) {
        exit 1
      }
      return
    }
    if $json {
      $gate5.probe | to json --indent 2 | print
    } else {
      print "=== Kiln Wave 30 WatchdogHealthProbe ==="
      print ($gate5.probe | table --expand)
    }
    return
  }

  let mode = if $apply { "apply" } else { "dry-run" }

  # Run Gates 1 -> 2 -> 3 -> 4 -> 5 sequentially and fail-closed.
  let gate1 = (run_gate1_host_preflight $host $harmonia_url $ssh_timeout_secs)
  let gate2 = (run_gate2_vault_readiness $host $machine $vault_url $vars_dir $ssh_timeout_secs)
  let gate3 = (run_gate3_creds_agent_readiness $host $login_user $expected_generation $expected_mappings $ssh_timeout_secs)
  let gate4 = (
    run_gate4_canary_switch_plan $mode $host $machine $login_user $expected_generation $watchdog_window_secs $ssh_timeout_secs $gate1 $gate2 $gate3
  )
  let gate5 = (
    collect_watchdog_health_probe $host $machine $login_user $vault_url $expected_generation $watchdog_window_secs $ssh_timeout_secs
  )

  # Optional Gate 5 push directly to Kiln `POST /v1/fleet/watchdog-probe`.
  let kiln_report = if ($clean_kiln_url | is-not-empty) {
    post_watchdog_probe_to_kiln $clean_kiln_url $gate5.probe $kiln_token
  } else {
    null
  }
  let kiln_settled = if $await_kiln_settled {
    let report_ok = if ($kiln_report != null) { $kiln_report.ok } else { false }
    await_kiln_rollout_settled $clean_kiln_url $machine $kiln_token $kiln_wait_interval_ms $kiln_wait_max_polls $report_ok
  } else {
    null
  }

  # If `--apply` succeeded in switching, verify Gate 5 watchdog health immediately;
  # roll back automatically if Gate 5 fails.
  let post_apply_rollback = if ($mode == "apply") and $gate4.applied and (not $gate5.passed) and ($gate1.prev_gen != null) {
    let rb_bin = $"($gate1.prev_gen)/bin/switch-to-configuration"
    let _rb_set = (run_ssh_argv $host $ssh_timeout_secs ["nix-env" "-p" "/nix/var/nix/profiles/system" "--set" $gate1.prev_gen])
    let rb_res = (run_ssh_argv $host $ssh_timeout_secs [$rb_bin "switch"])
    {
      triggered: true
      target_prev_gen: $gate1.prev_gen
      succeeded: ($rb_res.exit_code == 0)
    }
  } else {
    null
  }

  let base_report = {
    mode: $mode
    machine: $machine
    host: $host
    ready_for_cutover: ($gate1.passed and $gate2.passed and $gate3.passed)
    apply_allowed: $gate4.apply_allowed
    post_apply_rollback: $post_apply_rollback
    gates: {
      gate1_host_preflight: $gate1
      gate2_vault_readiness: $gate2
      gate3_creds_agent_readiness: $gate3
      gate4_canary_switch_plan: $gate4
      gate5_watchdog_health_probe: $gate5
    }
  }
  let report_with_kiln = if ($kiln_report != null) {
    $base_report | insert probe $gate5.probe | insert kiln_report $kiln_report
  } else {
    $base_report
  }
  let report = if ($kiln_settled != null) {
    $report_with_kiln | insert kiln_settled $kiln_settled
  } else {
    $report_with_kiln
  }

  if $json {
    $report | to json --indent 2 | print
  } else {
    print $"=== OnixOS Canary Cutover Gate Report \(($machine) / ($mode)\) ==="
    let summary_rows = [
      { gate: "1. host_preflight", passed: $gate1.passed, detail: (if $gate1.passed { $"prev_gen=($gate1.prev_gen)" } else { $gate1.failures | str join "; " }) }
      { gate: "2. vault_readiness", passed: $gate2.passed, detail: (if $gate2.passed { $"present=($gate2.verify_live.present_count)/($gate2.verify_live.expected_count)" } else { $gate2.failures | str join "; " }) }
      { gate: "3. creds_agent_readiness", passed: $gate3.passed, detail: (if $gate3.passed { $"mappings=($gate3.observed_mappings)" } else { $gate3.failures | str join "; " }) }
      { gate: "4. canary_switch_plan", passed: $gate4.passed, detail: $"action=($gate4.action)" }
      { gate: "5. watchdog_health_probe", passed: $gate5.passed, detail: $"tailscale=($gate5.probe.tailscale_reachable) vault=($gate5.probe.vault_unsealed) creds=($gate5.probe.creds_agent_healthy) units=($gate5.probe.systemd_units_active)" }
    ]
    print ($summary_rows | table --width 160)
    print ""
    print "=== Gate 4 Bounded Cutover Plan ==="
    print ($gate4.plan | table --expand)
    if ($kiln_report != null) {
      print ""
      print "=== Kiln Watchdog Probe Push Report ==="
      print ($kiln_report | table --expand)
    }
    if ($kiln_settled != null) {
      print ""
      print "=== Kiln Rollout Settlement Report ==="
      print ($kiln_settled | table --expand)
    }
    if ($gate4.blocking_reasons | is-not-empty) {
      print ""
      print "Blocking reasons (fail-closed):"
      for r in $gate4.blocking_reasons {
        print $"  - ($r)"
      }
    }
  }

  # Fail closed if `--await-kiln-settled` did not settle healthy.
  if ($kiln_settled != null) and (not $kiln_settled.ok) {
    exit 1
  }

  # In `--apply` mode, exit non-zero on ANY fail-closed refusal or failed post-switch watchdog probe.
  if ($mode == "apply") and ((not $gate4.applied) or (not $gate5.passed)) {
    exit 1
  }
}
