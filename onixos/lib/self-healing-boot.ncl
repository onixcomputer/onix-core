# Compile-time self-healing boot & watchdog contracts for headless OnixOS hosts.
#
# Prevents silent unreachable hangs from PID 1 crashes, `systemctl daemon-reexec`
# faults, or kernel panics on headless OnixOS machines (`aspen1`, `aspen2`,
# `britton-mac-pro`) by enforcing at Nickel evaluation time that every headless
# host declares:
#   1. `panic=10` (and zero disabling/conflicting `panic=0` / `panic=<other>`)
#      in `host-base.roles.host.settings.kernel_params` so kernel panics
#      automatically reboot in 10s.
#   2. Atomic `etc-copies` (`mode = "0644"`, `root:root`) systemd manager
#      drop-in `/etc/systemd/system.conf.d/90-onixos-watchdog.conf` with
#      `[Manager]`, `RuntimeWatchdogSec=60s`, `RebootWatchdogSec=2min`, and
#      `KExecWatchdogSec=2min` (matching Gate 11).
#   3. GRUB fallback boot-loader configuration (`kind == 'grub`,
#      `generations >= 2`, `commit.enable == true`) paired with
#      `onixos-boot-bless.service`.

let _required_panic_param = "panic=10" in
let _watchdog_dropin_relpath = "systemd/system.conf.d/90-onixos-watchdog.conf" in

let _is_panic_param = fun p =>
  std.is_string p && std.string.is_match "^panic=" p
in

let _validate_kernel_panic_params = fun params =>
  if !(std.is_array params) then
    'Error { message = "self-healing boot: kernel_params must be an Array String" }
  else if params |> std.array.any (fun p => !(std.is_string p)) then
    'Error { message = "self-healing boot: every kernel_params entry must be a String" }
  else
    let panic_entries = params |> std.array.filter _is_panic_param in
    let conflicting = panic_entries |> std.array.filter (fun p => p != _required_panic_param) in
    if std.array.length conflicting > 0 then
      'Error {
        message = "self-healing boot: kernel_params contains forbidden/conflicting panic setting(s) [%{std.string.join ", " conflicting}]; headless hosts must set only '%{_required_panic_param}'",
      }
    else if !(std.array.elem _required_panic_param panic_entries) then
      'Error {
        message = "self-healing boot: kernel_params is missing required '%{_required_panic_param}' auto-reboot parameter",
      }
    else
      'Ok
in

let _extract_ini_value = fun text key =>
  let lines = std.string.split "\n" text in
  let prefix = "%{key}=" in
  lines
  |> std.array.map std.string.trim
  |> std.array.filter (fun line => std.string.is_match "^%{key}=" line)
  |> std.array.map (fun line =>
    std.string.substring (std.string.length prefix) (std.string.length line) line
    |> std.string.trim
  )
in

let _has_manager_header = fun text =>
  std.string.split "\n" text
  |> std.array.map std.string.trim
  |> std.array.any (fun line => line == "[Manager]")
in

let _is_positive_watchdog_duration = fun val =>
  std.is_string val
  && std.string.is_match "^[1-9][0-9]*(s|sec|m|min|h|hr|d)$" val
in

let _validate_watchdog_directive = fun text key expected =>
  let vals = _extract_ini_value text key in
  if std.array.length vals == 0 then
    'Error {
      message = "self-healing boot: 90-onixos-watchdog.conf is missing required %{key}=%{expected} directive",
    }
  else if vals |> std.array.any (fun v => !(_is_positive_watchdog_duration v)) then
    'Error {
      message = "self-healing boot: 90-onixos-watchdog.conf has disabled or invalid %{key} value(s) [%{std.string.join ", " vals}] (must be positive '%{expected}')",
    }
  else if vals |> std.array.any (fun v => v != expected) then
    'Error {
      message = "self-healing boot: 90-onixos-watchdog.conf %{key} must be '%{expected}' (Gate 11 contract), got [%{std.string.join ", " vals}]",
    }
  else
    'Ok
in

let _validate_watchdog_dropin_file = fun file =>
  if !(std.is_record file) then
    'Error { message = "self-healing boot: 90-onixos-watchdog.conf file entry must be a record" }
  else if !(std.record.has_field "mode" file) || !(std.is_string file.mode) || file.mode != "0644" then
    'Error {
      message = "self-healing boot: 90-onixos-watchdog.conf must set mode = \"0644\" so activation installs an atomic etc-copies regular file",
    }
  else if std.record.has_field "user" file && file.user != "root" then
    'Error {
      message = "self-healing boot: 90-onixos-watchdog.conf owner user must be 'root', got '%{std.to_string file.user}'",
    }
  else if std.record.has_field "group" file && file.group != "root" then
    'Error {
      message = "self-healing boot: 90-onixos-watchdog.conf owner group must be 'root', got '%{std.to_string file.group}'",
    }
  else if !(std.record.has_field "text" file) || !(std.is_string file.text) then
    'Error {
      message = "self-healing boot: 90-onixos-watchdog.conf must provide inline 'text' content",
    }
  else if !(_has_manager_header file.text) then
    'Error {
      message = "self-healing boot: 90-onixos-watchdog.conf is missing required [Manager] section header",
    }
  else
    _validate_watchdog_directive file.text "RuntimeWatchdogSec" "60s"
    |> match {
      'Error e => 'Error e,
      'Ok =>
        _validate_watchdog_directive file.text "RebootWatchdogSec" "2min"
        |> match {
          'Error e => 'Error e,
          'Ok => _validate_watchdog_directive file.text "KExecWatchdogSec" "2min",
        },
    }
in

let _validate_boot_fallback_config = fun boot_loader =>
  if !(std.is_record boot_loader) then
    'Error { message = "self-healing boot: host-base boot_loader must be a record" }
  else if !(std.record.has_field "kind" boot_loader) || boot_loader.kind != 'grub then
    'Error { message = "self-healing boot: headless host boot_loader.kind must be 'grub for fallback boot recovery" }
  else if !(std.record.has_field "generations" boot_loader)
  || !(std.is_number boot_loader.generations)
  || !(std.number.is_integer boot_loader.generations)
  || boot_loader.generations < 2 then
    'Error {
      message = "self-healing boot: boot_loader.generations must be an integer >= 2 so a GRUB fallback generation exists",
    }
  else if !(std.record.has_field "commit" boot_loader)
  || !(std.is_record boot_loader.commit)
  || !(std.record.has_field "enable" boot_loader.commit)
  || boot_loader.commit.enable != true then
    'Error {
      message = "self-healing boot: boot_loader.commit.enable must be true for one-shot trial-boot fallback",
    }
  else
    'Ok
in

let _validate_headless_self_healing_host = fun entry =>
  if !(std.is_record entry) then
    'Error { message = "self-healing boot: host entry must be a record" }
  else if !(std.record.has_field "host_name" entry) || !(std.is_string entry.host_name) then
    'Error { message = "self-healing boot: host entry missing string host_name" }
  else if !(std.record.has_field "inventory" entry) || !(std.is_record entry.inventory) || !(std.record.has_field "instances" entry.inventory) then
    'Error { message = "self-healing boot (%{entry.host_name}): inventory missing instances record" }
  else if !(std.record.has_field "host-base" entry.inventory.instances) then
    'Error { message = "self-healing boot (%{entry.host_name}): inventory missing host-base instance" }
  else if !(std.record.has_field "onixos-boot-bless" entry.inventory.instances) then
    'Error { message = "self-healing boot (%{entry.host_name}): inventory missing onixos-boot-bless instance" }
  else
    let hb_settings = entry.inventory.instances."host-base".roles.host.settings in
    let params =
      if std.record.has_field "kernel_params" hb_settings then
        hb_settings.kernel_params
      else
        []
    in
    _validate_kernel_panic_params params
    |> match {
      'Error e => 'Error { message = "%{entry.host_name}: %{e.message}" },
      'Ok =>
        let bl =
          if std.record.has_field "boot_loader" hb_settings then
            hb_settings.boot_loader
          else
            {}
        in
        _validate_boot_fallback_config bl
        |> match {
          'Error e => 'Error { message = "%{entry.host_name}: %{e.message}" },
          'Ok =>
            if !(std.record.has_field "bless_host_output" entry)
            || !(std.is_record entry.bless_host_output)
            || !(std.record.has_field "files" entry.bless_host_output)
            || !(std.record.has_field _watchdog_dropin_relpath entry.bless_host_output.files) then
              'Error {
                message = "%{entry.host_name}: self-healing boot: missing /etc/%{_watchdog_dropin_relpath} drop-in",
              }
            else if !(std.record.has_field "units" entry.bless_host_output)
            || !(std.record.has_field "onixos-boot-bless.service" entry.bless_host_output.units) then
              'Error {
                message = "%{entry.host_name}: self-healing boot: missing onixos-boot-bless.service unit",
              }
            else
              let wd_file = std.record.get _watchdog_dropin_relpath entry.bless_host_output.files in
              _validate_watchdog_dropin_file wd_file
              |> match {
                'Error e => 'Error { message = "%{entry.host_name}: %{e.message}" },
                'Ok => 'Ok,
              },
        },
    }
in

{
  required_panic_param = _required_panic_param,
  watchdog_dropin_relpath = _watchdog_dropin_relpath,
  validate_kernel_panic_params = _validate_kernel_panic_params,
  validate_watchdog_dropin_file = _validate_watchdog_dropin_file,
  validate_boot_fallback_config = _validate_boot_fallback_config,
  validate_headless_self_healing_host = _validate_headless_self_healing_host,
  KernelPanicAutoRebootParams = std.contract.from_validator _validate_kernel_panic_params,
  WatchdogDropinFile = std.contract.from_validator _validate_watchdog_dropin_file,
  HeadlessSelfHealingBootContract = std.contract.from_validator _validate_headless_self_healing_host,
}
