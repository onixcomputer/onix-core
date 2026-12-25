# Autonomous OnixOS boot-blessing, systemd hardware watchdog, and bounded
# rollback protection.
#
# Prevents silent boot regressions and unattended bricking on pure-OnixOS hosts:
#   1. Emits `/etc/systemd/system.conf.d/90-onixos-watchdog.conf` configuring
#      hardware watchdog timeouts (`RuntimeWatchdogSec=60s`,
#      `RebootWatchdogSec=2min`, `KExecWatchdogSec=2min`).
#   2. Runs `onixos-boot-bless.service` (Oneshot, pure Nushell — zero Python,
#      zero bash) after `network-online.target` and `multi-user.target` to
#      fail-closed verify:
#        (a) `/run/current-system` exists inside `/nix/store/` and `root` (must
#            be interactive) plus every UID in `min_human_uid..=max_human_uid`
#            in `/etc/passwd` has a login shell resolving through <= 40 symlink
#            hops to a regular executable file inside `/nix/store/` (valid
#            `/nix/store/.../nologin` or `/false` binaries on locked non-root
#            accounts are accepted),
#        (b) all required fleet reachability units (`sshd.service` plus any
#            configured `iroh`/`tailscaled` units) are active,
#        (c) `/` satisfies `min_free_mb` and `< critical_used_pct` via
#            `onixos/lib/disk-headroom.ncl`.
#   3. On PASS: atomically writes `/var/lib/onixos-boot/blessed-generation`
#      (strict `onix.boot-blessed-generation.v1` JSON with generation path and
#      SHA-256 hash) and clears any one-shot GRUB `next_entry` / systemd-boot
#      oneshot entry. When `promote_default_on_bless == true`, also promotes
#      the blessed entry via `grub-editenv set saved_entry=<id>` or
#      `bootctl set-default <id>`; when `false` (default), GRUB default entry 0
#      remains unchanged until explicitly promoted.
#   4. On FAIL: when `auto_rollback_on_failure == true` and the booted
#      generation differs from the last blessed generation, enforces a
#      persistent boot-loop guard in `/var/lib/onixos-boot/rollback-attempts`
#      (capped at 1 attempt per generation by default) and triggers a clean
#      rollback reboot ONLY if a concrete GRUB or systemd-boot entry matching
#      the last blessed generation is found and staged with exit code 0.
#
# Zero `nix`/`nix-store` packages, zero Clan vars, pure Nickel + Nushell.
fun onix =>
  let disk_headroom = import "../lib/disk-headroom.ncl" in
  let fleet_contracts = import "../lib/fleet-contracts.ncl" in
  let is_valid_unit_name = fun v =>
    std.is_string v
    && !(std.string.is_match "^-" v)
    && std.string.is_match "^[A-Za-z0-9@._:-]+\\.(service|socket|target)$" v
  in
  let is_valid_state_dir = fun v =>
    disk_headroom.is_safe_absolute_path v
    && disk_headroom.parent_dir v != "/"
    && !(v == "/nix/store" || std.string.is_match "^/nix/store/" v)
  in
  let is_valid_rollback_cap = fun v =>
    std.is_number v && std.number.is_integer v && v >= 1 && v <= 3
  in
  let is_valid_settle_timeout = fun v =>
    std.is_number v && std.number.is_integer v && v >= 1 && v <= 120
  in
  let ExactWatchdogValue = fun field_name expected =>
    std.contract.custom (fun label value =>
      if std.is_string value && value == expected then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid %{field_name} '%{std.to_string value}': Gate 11 contract requires exact value '%{expected}'"
        |> std.contract.blame
    )
  in
  let SystemdUnitName =
    std.contract.custom (fun label value =>
      if is_valid_unit_name value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid systemd unit name '%{std.to_string value}': expected <name>.(service|socket|target) without leading '-'"
        |> std.contract.blame
    )
  in
  let StateDirPath =
    std.contract.custom (fun label value =>
      if is_valid_state_dir value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid state_dir '%{std.to_string value}': must be a safe non-root absolute path outside /nix/store"
        |> std.contract.blame
    )
  in
  let RollbackAttemptCap =
    std.contract.custom (fun label value =>
      if is_valid_rollback_cap value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid max_rollback_attempts '%{std.to_string value}': must be an integer in 1..=3"
        |> std.contract.blame
    )
  in
  let SettleTimeoutSecs =
    std.contract.custom (fun label value =>
      if is_valid_settle_timeout value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "invalid settle_timeout_secs '%{std.to_string value}': must be an integer in 1..=120"
        |> std.contract.blame
    )
  in
  let _validate_settings_impl = fun cfg =>
    let bad_units =
      cfg.required_units |> std.array.filter (fun u => !(is_valid_unit_name u))
    in
    if !(std.is_string cfg.runtime_watchdog_sec && cfg.runtime_watchdog_sec == "60s") then
      'Error { message = "onixos-boot-bless: runtime_watchdog_sec must be '60s' (Gate 11 contract)" }
    else if !(std.is_string cfg.reboot_watchdog_sec && cfg.reboot_watchdog_sec == "2min") then
      'Error { message = "onixos-boot-bless: reboot_watchdog_sec must be '2min' (Gate 11 contract)" }
    else if !(std.is_string cfg.kexec_watchdog_sec && cfg.kexec_watchdog_sec == "2min") then
      'Error { message = "onixos-boot-bless: kexec_watchdog_sec must be '2min' (Gate 11 contract)" }
    else if std.array.length cfg.required_units == 0 then
      'Error { message = "onixos-boot-bless: required_units must contain at least one fleet reachability unit (e.g. sshd.service)" }
    else if std.array.length bad_units > 0 then
      'Error { message = "onixos-boot-bless: required_units contains invalid systemd unit name(s)" }
    else if fleet_contracts.has_duplicates cfg.required_units then
      'Error { message = "onixos-boot-bless: required_units must not contain duplicate unit names" }
    else if !(disk_headroom.is_positive_int cfg.min_free_mb) then
      'Error { message = "onixos-boot-bless: min_free_mb must be a positive integer (>= 1)" }
    else if !(disk_headroom.is_valid_disk_used_pct_in 50 99 cfg.critical_used_pct) then
      'Error { message = "onixos-boot-bless: critical_used_pct must be an integer in 50..=99" }
    else if !(is_valid_state_dir cfg.state_dir) then
      'Error { message = "onixos-boot-bless: state_dir must be a safe non-root absolute path outside /nix/store" }
    else if !(disk_headroom.is_safe_absolute_path cfg.boot_dir) then
      'Error { message = "onixos-boot-bless: boot_dir must be a safe non-root absolute path without '..' or metacharacters" }
    else if !(disk_headroom.is_safe_absolute_path cfg.grub_dir) then
      'Error { message = "onixos-boot-bless: grub_dir must be a safe non-root absolute path without '..' or metacharacters" }
    else if !(is_valid_rollback_cap cfg.max_rollback_attempts) then
      'Error { message = "onixos-boot-bless: max_rollback_attempts must be an integer in 1..=3" }
    else if !(is_valid_settle_timeout cfg.settle_timeout_secs) then
      'Error { message = "onixos-boot-bless: settle_timeout_secs must be an integer in 1..=120" }
    else if !(std.is_number cfg.min_human_uid && std.number.is_integer cfg.min_human_uid && cfg.min_human_uid >= 1 && cfg.min_human_uid < 65534) then
      'Error { message = "onixos-boot-bless: min_human_uid must be an integer in 1..=65533" }
    else if !(std.is_number cfg.max_human_uid && std.number.is_integer cfg.max_human_uid && cfg.max_human_uid >= cfg.min_human_uid && cfg.max_human_uid < 65534) then
      'Error { message = "onixos-boot-bless: max_human_uid must be an integer in min_human_uid..=65533" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in
  ({
    _validate_settings | not_exported = _validate_settings_impl,

    interface = {
      manifest = {
        name = "onix-core/onixos-boot-bless",
        description = "Autonomous OnixOS boot-blessing health gate, systemd hardware watchdog drop-in, and boot-loop-guarded automatic rollback reboot.",
        categories = ["onixos", "boot", "reliability"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits /etc/systemd/system.conf.d/90-onixos-watchdog.conf, onixos-boot-bless.service, tmpfiles, and pure Nushell boot-blessing script for native OnixOS hosts.",
          },
        ],
      },
      packages = [
        "coreutils",
        "nushell",
        "systemd",
      ],
      roles.host =
        {
          runtime_watchdog_sec
            | doc "Systemd RuntimeWatchdogSec hardware watchdog interval (locked to '60s' by Gate 11 contract)."
            | (ExactWatchdogValue "runtime_watchdog_sec" "60s")
            | default
            = "60s",
          reboot_watchdog_sec
            | doc "Systemd RebootWatchdogSec hardware watchdog timeout during reboot (locked to '2min' by Gate 11 contract)."
            | (ExactWatchdogValue "reboot_watchdog_sec" "2min")
            | default
            = "2min",
          kexec_watchdog_sec
            | doc "Systemd KExecWatchdogSec hardware watchdog timeout during kexec (locked to '2min' by Gate 11 contract)."
            | (ExactWatchdogValue "kexec_watchdog_sec" "2min")
            | default
            = "2min",
          required_units
            | doc "Required fleet reachability systemd units that must be active before blessing the booted generation (e.g. sshd.service, kiln-fleet.service, tailscaled.service)."
            | Array SystemdUnitName
            | default
            = ["sshd.service"],
          min_free_mb
            | doc "Minimum free MiB required on '/' for boot blessing to pass."
            | onix.PositiveInteger
            | default
            = 1024,
          critical_used_pct
            | doc "Critical disk utilization ceiling percentage (50..=99); '/' must be strictly below this value."
            | (disk_headroom.DiskUsedPct "critical_used_pct" 50 99)
            | default
            = 95,
          state_dir
            | doc "Persistent state directory outside /nix/store storing blessed-generation and rollback-attempts."
            | StateDirPath
            | default
            = "/var/lib/onixos-boot",
          boot_dir
            | doc "Boot mount directory passed to grub-reboot when staging rollback boot entries."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/boot",
          grub_dir
            | doc "GRUB configuration directory containing grubenv and onixos.d/*.cfg drop-ins."
            | disk_headroom.SafeAbsolutePath
            | default
            = "/boot/grub",
          auto_rollback_on_failure
            | doc "Trigger a boot-loop-guarded rollback reboot to the last blessed generation when boot-blessing checks fail."
            | Bool
            | default
            = true,
          promote_default_on_bless
            | doc "Promote the blessed generation to default boot entry on PASS via grub-editenv saved_entry or bootctl set-default (default false preserves GRUB default=0 until promoted)."
            | Bool
            | default
            = false,
          max_rollback_attempts
            | doc "Maximum persistent rollback reboot attempts permitted per generation (1..=3, default 1) to prevent infinite rollback loops."
            | RollbackAttemptCap
            | default
            = 1,
          settle_timeout_secs
            | doc "Bounded seconds to wait for required units that are still activating before failing closed."
            | SettleTimeoutSecs
            | default
            = 15,
          min_human_uid
            | doc "Minimum numeric UID checked in /etc/passwd (root UID 0 is always checked as interactive)."
            | onix.PositiveInteger
            | default
            = 1000,
          max_human_uid
            | doc "Maximum numeric UID checked in /etc/passwd (< 65534 to exclude nobody)."
            | onix.PositiveInteger
            | default
            = 60000,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in
      let host_name = args.machine_name in
      let required_units_nu =
        cfg.required_units
        |> std.array.map disk_headroom.nu_quote
        |> std.string.join ", "
      in
      let auto_rollback_nu = if cfg.auto_rollback_on_failure then "true" else "false" in
      let promote_default_nu = if cfg.promote_default_on_bless then "true" else "false" in
      let watchdog_conf = m%"
        [Manager]
        RuntimeWatchdogSec=%{cfg.runtime_watchdog_sec}
        RebootWatchdogSec=%{cfg.reboot_watchdog_sec}
        KExecWatchdogSec=%{cfg.kexec_watchdog_sec}
      "% in
      let policy_json =
        std.serialize 'Json {
          schema = "onix.boot-bless-policy.v1",
          host = host_name,
          watchdog = {
            runtime_watchdog_sec = cfg.runtime_watchdog_sec,
            reboot_watchdog_sec = cfg.reboot_watchdog_sec,
            kexec_watchdog_sec = cfg.kexec_watchdog_sec,
          },
          required_units = cfg.required_units,
          min_free_mb = cfg.min_free_mb,
          critical_used_pct = cfg.critical_used_pct,
          state_dir = cfg.state_dir,
          blessed_generation_file = "%{cfg.state_dir}/blessed-generation",
          rollback_attempts_file = "%{cfg.state_dir}/rollback-attempts",
          boot_dir = cfg.boot_dir,
          grub_dir = cfg.grub_dir,
          auto_rollback_on_failure = cfg.auto_rollback_on_failure,
          promote_default_on_bless = cfg.promote_default_on_bless,
          max_rollback_attempts = cfg.max_rollback_attempts,
          settle_timeout_secs = cfg.settle_timeout_secs,
          min_human_uid = cfg.min_human_uid,
          max_human_uid = cfg.max_human_uid,
        }
        ++ "\n"
      in
      let boot_bless_nu = m%"
        #!%{p.nushell}/bin/nu
        # Fail-closed OnixOS autonomous boot-blessing and bounded rollback guard.
        let host_name = %{disk_headroom.nu_quote host_name}
        let state_dir = %{disk_headroom.nu_quote cfg.state_dir}
        let blessed_file = ($state_dir | path join "blessed-generation")
        let rollback_attempts_file = ($state_dir | path join "rollback-attempts")
        let boot_dir = %{disk_headroom.nu_quote cfg.boot_dir}
        let grub_dir = %{disk_headroom.nu_quote cfg.grub_dir}
        let required_units: list<string> = [%{required_units_nu}]
        let min_free_mb = %{std.to_string cfg.min_free_mb}
        let critical_used_pct = %{std.to_string cfg.critical_used_pct}
        let auto_rollback_on_failure = %{auto_rollback_nu}
        let promote_default_on_bless = %{promote_default_nu}
        let max_rollback_attempts = %{std.to_string cfg.max_rollback_attempts}
        let settle_timeout_secs = %{std.to_string cfg.settle_timeout_secs}
        let min_human_uid = %{std.to_string cfg.min_human_uid}
        let max_human_uid = %{std.to_string cfg.max_human_uid}

        %{disk_headroom.nu_check_df_headroom_mb_fn p.coreutils}

        def atomic_write [target_path: string, content: string] {
          let parent = ($target_path | path dirname)
          mkdir $parent
          let tmp_path = $"($target_path).tmp.($nu.pid)"
          ^%{p.coreutils}/bin/rm -f -- $tmp_path | complete | ignore
          $content | save --force $tmp_path
          ^%{p.coreutils}/bin/sync $tmp_path | complete | ignore
          let mv_res = (^%{p.coreutils}/bin/mv -Tf -- $tmp_path $target_path | complete)
          if $mv_res.exit_code != 0 {
            ^%{p.coreutils}/bin/rm -f -- $tmp_path | complete | ignore
            error make { msg: $"atomic rename failed for ($target_path): ($mv_res.stderr | str trim)" }
          }
          ^%{p.coreutils}/bin/sync -f $parent | complete | ignore
        }

        def discover_bin [name: string] {
          let sw_cand = $"/run/current-system/sw/bin/($name)"
          let sw_check = (^%{p.coreutils}/bin/test -x $sw_cand | complete)
          if $sw_check.exit_code == 0 {
            return $sw_cand
          }
          let found = (which $name)
          if ($found | is-not-empty) {
            return ($found | first | get path)
          }
          ""
        }

        def verify_login_shell [uname: string, shell_path: string, require_interactive: bool] {
          if ($shell_path | is-empty) {
            return $"($uname): empty login shell"
          }
          if not ($shell_path | str starts-with "/") {
            return $"($uname): non-absolute login shell ($shell_path)"
          }
          if ($shell_path != "/") and ($shell_path | str ends-with "/") {
            return $"($uname): trailing slash on login shell ($shell_path)"
          }
          if ($shell_path =~ '(^|/)\.\.(/|$)') {
            return $"($uname): path traversal in login shell ($shell_path)"
          }
          if $require_interactive and (($shell_path | str ends-with "/nologin") or ($shell_path | str ends-with "/false")) {
            return $"($uname): non-interactive login shell ($shell_path)"
          }
          mut cur = $shell_path
          mut hops = 0
          loop {
            let ltest = (^%{p.coreutils}/bin/test -L $cur | complete)
            if $ltest.exit_code != 0 {
              break
            }
            $hops = $hops + 1
            if $hops > 40 {
              return $"($uname): login shell exceeded 40 symlink hops ($shell_path)"
            }
            let rl = (^%{p.coreutils}/bin/readlink -- $cur | complete)
            if $rl.exit_code != 0 {
              return $"($uname): readlink failed on ($cur)"
            }
            let target = ($rl.stdout | str trim)
            if ($target | is-empty) {
              return $"($uname): empty symlink target for ($cur)"
            }
            if ($target | str starts-with "/") {
              $cur = $target
            } else {
              $cur = (($cur | path dirname) | path join $target)
            }
          }
          let canon = (^%{p.coreutils}/bin/readlink -e -- $shell_path | complete)
          if $canon.exit_code != 0 {
            return $"($uname): login shell target missing or broken symlink ($shell_path)"
          }
          let resolved = ($canon.stdout | str trim)
          if not ($resolved =~ '^/(nix|mantle)/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+/.+') {
            return $"($uname): login shell resolves outside /nix/store or /mantle/store \(($resolved)\)"
          }
          let ftest = (^%{p.coreutils}/bin/test -f $resolved | complete)
          if $ftest.exit_code != 0 {
            return $"($uname): resolved login shell is not a regular file ($resolved)"
          }
          let xtest = (^%{p.coreutils}/bin/test -x $resolved | complete)
          if $xtest.exit_code != 0 {
            return $"($uname): resolved login shell is not executable ($resolved)"
          }
          ""
        }

        def compute_generation_hash [gen_path: string] {
          mut lines = [$"generation=($gen_path)"]
          for rel in ["onixos-host.json", "init", "activate", "configuration-revision"] {
            let full = ($gen_path | path join $rel)
            let ftest = (^%{p.coreutils}/bin/test -f $full | complete)
            if $ftest.exit_code == 0 {
              let h = (^%{p.coreutils}/bin/sha256sum -- $full | complete)
              if $h.exit_code == 0 {
                let digest = ($h.stdout | str trim | split row " " | first)
                $lines = ($lines | append $"file:($rel)=($digest)")
              }
            }
          }
          let manifest = (($lines | str join "\n") + "\n")
          let sum_res = ($manifest | ^%{p.coreutils}/bin/sha256sum | complete)
          if $sum_res.exit_code != 0 {
            error make { msg: "failed to compute generation sha256 digest" }
          }
          $sum_res.stdout | str trim | split row " " | first
        }

        def read_blessed_generation [path: string] {
          let link_res = (^%{p.coreutils}/bin/test -L $path | complete)
          if $link_res.exit_code == 0 {
            print -e $"onixos-boot-bless: blessed-generation file ($path) is a symlink; refusing"
            return ""
          }
          let exists_res = (^%{p.coreutils}/bin/test -f $path | complete)
          if $exists_res.exit_code != 0 {
            print -e $"onixos-boot-bless: blessed-generation file ($path) does not exist"
            return ""
          }
          let raw = (
            try {
              open --raw $path | str trim
            } catch {|err|
              print -e $"onixos-boot-bless: failed to read ($path): ($err.msg)"
              ""
            }
          )
          if ($raw | is-empty) {
            return ""
          }
          let parsed = (
            try {
              $raw | from json
            } catch {|err|
              print -e $"onixos-boot-bless: failed to parse JSON in ($path): ($err.msg)"
              null
            }
          )
          if ($parsed == null) or (not (($parsed | describe) | str starts-with "record")) {
            print -e $"onixos-boot-bless: blessed-generation ($path) is not a valid JSON object"
            return ""
          }
          let schema = ($parsed | get -o schema | default "")
          if $schema != "onix.boot-blessed-generation.v1" {
            print -e $"onixos-boot-bless: blessed-generation ($path) has unexpected schema '($schema)'"
            return ""
          }
          let candidate = ($parsed | get -o generation | default "" | str trim)
          if not ($candidate =~ '^/(nix|mantle)/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+$') {
            print -e $"onixos-boot-bless: blessed-generation ($path) has invalid store path '($candidate)'"
            return ""
          }
          let dtest = (^%{p.coreutils}/bin/test -d $candidate | complete)
          if $dtest.exit_code != 0 {
            print -e $"onixos-boot-bless: blessed generation directory missing on disk: ($candidate)"
            return ""
          }
          $candidate
        }

        def find_grub_entry_id [gdir: string, target_gen: string] {
          let dropin_dir = ($gdir | path join "onixos.d")
          let dtest = (^%{p.coreutils}/bin/test -d $dropin_dir | complete)
          if $dtest.exit_code != 0 {
            return ""
          }
          let cfg_files = (
            try {
              ls $dropin_dir | where type == "file" | get name | where {|f| $f | str ends-with ".cfg" }
            } catch {|err|
              print -e $"onixos-boot-bless: failed to list GRUB drop-ins in ($dropin_dir): ($err.msg)"
              []
            }
          )
          let marker = $"# generation=($target_gen)"
          for f in $cfg_files {
            let text = (
              try {
                open --raw $f
              } catch {|err|
                print -e $"onixos-boot-bless: failed to read GRUB drop-in ($f): ($err.msg)"
                ""
              }
            )
            let has_gen = ($text | lines | any {|l| ($l | str trim) == $marker })
            if $has_gen {
              let id_match = ($text | parse --regex "--id\\s+'(?P<id>[A-Za-z0-9][A-Za-z0-9._-]*)'")
              if ($id_match | is-not-empty) {
                return ($id_match | first | get id)
              }
            }
          }
          ""
        }

        def find_bootctl_entry_id [target_gen: string] {
          let efi_check = (^%{p.coreutils}/bin/test -d /sys/firmware/efi | complete)
          if $efi_check.exit_code != 0 {
            return ""
          }
          let bc_res = (^%{p.systemd}/bin/bootctl list --json=short | complete)
          if $bc_res.exit_code != 0 {
            return ""
          }
          let entries = (
            try {
              $bc_res.stdout | from json
            } catch {|err|
              print -e $"onixos-boot-bless: failed to parse bootctl list JSON: ($err.msg)"
              []
            }
          )
          let entries_type = if $entries == null { "nothing" } else { $entries | describe }
          if not (($entries_type | str starts-with "list") or ($entries_type | str starts-with "table")) {
            print -e $"onixos-boot-bless: bootctl list JSON is not an array \(got ($entries_type)\)"
            return ""
          }
          let init_needle = $"init=($target_gen)/init"
          for entry in $entries {
            if not (($entry | describe) | str starts-with "record") {
              continue
            }
            let opts = ($entry | get -o options | default "")
            let opts_str = if (($opts | describe) | str starts-with "list") {
              $opts | str join " "
            } else {
              $opts | into string
            }
            let tokens = ($opts_str | str replace --all --regex '\s+' ' ' | str trim | split row ' ')
            if ($tokens | any {|t| $t == $init_needle }) {
              let eid = ($entry | get -o id | default "" | into string | str trim)
              if ($eid =~ '^[A-Za-z0-9][A-Za-z0-9._-]*$') {
                return $eid
              }
            }
          }
          ""
        }

        mut failures: list<string> = []

        # (a) Verify /run/current-system exists in /nix/store and root/human login shells resolve inside /nix/store
        let cur_res = (^%{p.coreutils}/bin/readlink -e -- /run/current-system | complete)
        let current_gen = if $cur_res.exit_code == 0 {
          $cur_res.stdout | str trim
        } else {
          ""
        }
        if ($current_gen | is-empty) {
          $failures = ($failures | append "/run/current-system does not exist or cannot be resolved")
        } else {
          let dtest = (^%{p.coreutils}/bin/test -d $current_gen | complete)
          if $dtest.exit_code != 0 {
            $failures = ($failures | append $"/run/current-system target is not a directory: ($current_gen)")
          } else if not ($current_gen =~ '^/(nix|mantle)/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+$') {
            $failures = ($failures | append $"/run/current-system resolves outside /nix/store or /mantle/store: ($current_gen)")
          }
        }

        let passwd_res = (
          try {
            { ok: true, content: (open --raw /etc/passwd), err: "" }
          } catch {|err|
            { ok: false, content: "", err: $err.msg }
          }
        )
        if not $passwd_res.ok {
          $failures = ($failures | append $"failed to read /etc/passwd: ($passwd_res.err)")
        }
        let passwd_raw = $passwd_res.content
        if $passwd_res.ok and ($passwd_raw | str trim | is-empty) {
          $failures = ($failures | append "/etc/passwd is missing or empty")
        } else if $passwd_res.ok {
          mut checked_users = 0
          mut saw_root = false
          mut line_no = 0
          for raw_line in ($passwd_raw | lines) {
            $line_no = $line_no + 1
            let line = ($raw_line | str trim)
            if ($line | is-empty) or ($line | str starts-with "#") {
              continue
            }
            let parts = ($line | split row ":")
            if ($parts | length) < 7 {
              $failures = ($failures | append $"/etc/passwd line ($line_no): malformed entry \(fewer than 7 fields\)")
              continue
            }
            let uname = ($parts | get 0 | str trim)
            let uid_str = ($parts | get 2 | str trim)
            let sh_path = ($parts | get 6 | str trim)
            if not ($uid_str =~ '^[0-9]+$') {
              $failures = ($failures | append $"/etc/passwd line ($line_no) \(($uname)\): non-numeric uid '($uid_str)'")
              continue
            }
            let uid = ($uid_str | into int)
            if ($uid == 0) or (($uid >= $min_human_uid) and ($uid <= $max_human_uid)) {
              $checked_users = $checked_users + 1
              let is_root = ($uid == 0)
              if $uname == "root" {
                $saw_root = true
              }
              let sh_err = (verify_login_shell $uname $sh_path $is_root)
              if ($sh_err | is-not-empty) {
                $failures = ($failures | append $sh_err)
              }
            }
          }
          if $checked_users == 0 {
            $failures = ($failures | append "/etc/passwd yielded zero root/human accounts to verify")
          }
          if not $saw_root {
            $failures = ($failures | append "/etc/passwd is missing root account")
          }
        }

        # (b) Verify required fleet reachability units are active (with bounded activating settle wait)
        mut waited = 0
        loop {
          let pending = (
            $required_units | where {|unit|
              let st = (^%{p.systemd}/bin/systemctl show -p ActiveState --value -- $unit | complete)
              let val = if $st.exit_code == 0 { $st.stdout | str trim } else { "" }
              ($val == "activating") or ($val == "reloading")
            }
          )
          if ($pending | is-empty) or ($waited >= $settle_timeout_secs) {
            break
          }
          sleep 1sec
          $waited = $waited + 1
        }
        for unit in $required_units {
          let active_res = (^%{p.systemd}/bin/systemctl is-active --quiet -- $unit | complete)
          if $active_res.exit_code != 0 {
            let st_res = (^%{p.systemd}/bin/systemctl show -p ActiveState --value -- $unit | complete)
            let state = if $st_res.exit_code == 0 { $st_res.stdout | str trim } else { "unknown" }
            $failures = ($failures | append $"required unit ($unit) is not active \(state=($state)\)")
          }
        }

        # (c) Verify '/' disk headroom >= min_free_mb and < critical_used_pct
        let disk_breaches = (check_df_headroom_mb "onixos-boot-bless" $min_free_mb $critical_used_pct ["/"])
        for b in $disk_breaches {
          $failures = ($failures | append $b)
        }

        # PASS path: atomically bless generation + clear one-shot boot entry (+ optional default promotion)
        if ($failures | is-empty) {
          let gen_base = ($current_gen | path basename)
          let short_hash = ($gen_base | str substring 0..<12)
          let store_hash = ($gen_base | str substring 0..<32)
          let gen_sha256 = (compute_generation_hash $current_gen)
          let blessed_at = (^%{p.coreutils}/bin/date -u +%Y-%m-%dT%H:%M:%SZ | str trim)
          let record = {
            schema: "onix.boot-blessed-generation.v1"
            host: $host_name
            generation: $current_gen
            short_hash: $short_hash
            store_hash: $store_hash
            generation_sha256: $gen_sha256
            blessed_at_utc: $blessed_at
          }
          atomic_write $blessed_file (($record | to json --indent 2) + "\n")

          let grubenv = ($grub_dir | path join "grubenv")
          let has_grubenv = (^%{p.coreutils}/bin/test -f $grubenv | complete)
          if $has_grubenv.exit_code == 0 {
            let grub_editenv = (discover_bin "grub-editenv")
            if ($grub_editenv | is-not-empty) {
              let unset_res = (^$grub_editenv $grubenv unset next_entry | complete)
              if $unset_res.exit_code != 0 {
                print -e $"onixos-boot-bless: warning: failed to unset GRUB next_entry: ($unset_res.stderr | str trim)"
              }
              if $promote_default_on_bless {
                let cur_grub_id = (find_grub_entry_id $grub_dir $current_gen)
                if ($cur_grub_id | is-not-empty) {
                  let set_res = (^$grub_editenv $grubenv set $"saved_entry=($cur_grub_id)" | complete)
                  if $set_res.exit_code != 0 {
                    print -e $"onixos-boot-bless: warning: failed to promote GRUB saved_entry=($cur_grub_id): ($set_res.stderr | str trim)"
                  }
                }
              }
            }
          }
          let efi_check = (^%{p.coreutils}/bin/test -d /sys/firmware/efi | complete)
          if $efi_check.exit_code == 0 {
            ^%{p.systemd}/bin/bootctl set-oneshot "" | complete | ignore
            if $promote_default_on_bless {
              let cur_bc_id = (find_bootctl_entry_id $current_gen)
              if ($cur_bc_id | is-not-empty) {
                let sd_res = (^%{p.systemd}/bin/bootctl set-default $cur_bc_id | complete)
                if $sd_res.exit_code != 0 {
                  print -e $"onixos-boot-bless: warning: failed to promote systemd-boot default=($cur_bc_id): ($sd_res.stderr | str trim)"
                }
              }
            }
          }
          print $"onixos-boot-bless: PASS blessed=($current_gen) sha256=($gen_sha256) promote_default=($promote_default_on_bless)"
          exit 0
        }

        # FAIL path: log reasons and perform boot-loop-guarded, fail-closed rollback if configured
        print -e $"onixos-boot-bless: FAIL \(($failures | str join '; ')\)"
        if not $auto_rollback_on_failure {
          print -e "onixos-boot-bless: auto_rollback_on_failure=false; leaving host booted without rollback"
          exit 1
        }
        if ($current_gen | is-empty) {
          print -e "onixos-boot-bless: cannot determine current generation; refusing blind rollback"
          exit 1
        }
        let blessed_gen = (read_blessed_generation $blessed_file)
        if ($blessed_gen | is-empty) {
          print -e $"onixos-boot-bless: no valid prior blessed generation in ($blessed_file); skipping rollback"
          exit 1
        }
        if $current_gen == $blessed_gen {
          print -e $"onixos-boot-bless: current generation equals last blessed generation \(($blessed_gen)\); skipping rollback"
          exit 1
        }

        # Persistent boot-loop guard (fail-closed on symlink or unreadable/corrupt counter file!)
        mut attempts_map = {}
        let attempts_is_link = (^%{p.coreutils}/bin/test -L $rollback_attempts_file | complete)
        if $attempts_is_link.exit_code == 0 {
          print -e $"onixos-boot-bless: boot-loop guard file ($rollback_attempts_file) is a symlink; refusing rollback"
          exit 1
        }
        let has_attempts = (^%{p.coreutils}/bin/test -f $rollback_attempts_file | complete)
        if $has_attempts.exit_code == 0 {
          let raw_attempts = (try { open --raw $rollback_attempts_file | from json } catch { null })
          if ($raw_attempts == null) or (not (($raw_attempts | describe) | str starts-with "record")) {
            print -e $"onixos-boot-bless: boot-loop guard file ($rollback_attempts_file) is corrupt; refusing rollback to prevent boot loop"
            exit 1
          }
          $attempts_map = $raw_attempts
        }
        let prior_attempts = (try { $attempts_map | get -o $current_gen | default 0 | into int } catch { $max_rollback_attempts })
        if $prior_attempts >= $max_rollback_attempts {
          print -e $"onixos-boot-bless: boot-loop guard tripped for ($current_gen) \(attempts=($prior_attempts) >= cap=($max_rollback_attempts)\); halting rollback"
          exit 1
        }

        # Fail-closed target resolution BEFORE recording attempt or rebooting:
        # refuse to reboot unless a concrete GRUB or systemd-boot target for blessed_gen exists!
        let blessed_grub_id = (find_grub_entry_id $grub_dir $blessed_gen)
        let blessed_bootctl_id = if ($blessed_grub_id | is-empty) {
          find_bootctl_entry_id $blessed_gen
        } else {
          ""
        }
        if ($blessed_grub_id | is-empty) and ($blessed_bootctl_id | is-empty) {
          print -e $"onixos-boot-bless: no matching GRUB or systemd-boot entry found for blessed generation ($blessed_gen); refusing to reboot"
          exit 1
        }

        let updated_attempts = ($attempts_map | upsert $current_gen ($prior_attempts + 1))
        try {
          atomic_write $rollback_attempts_file (($updated_attempts | to json --indent 2) + "\n")
        } catch {|err|
          print -e $"onixos-boot-bless: failed to persist boot-loop guard ($rollback_attempts_file): ($err.msg); aborting rollback"
          exit 1
        }

        # Stage the concrete rollback entry and verify exit code 0 before rebooting
        mut staged_ok = false
        mut staged_target = ""
        if ($blessed_grub_id | is-not-empty) {
          let grub_reboot = (discover_bin "grub-reboot")
          let grub_editenv = (discover_bin "grub-editenv")
          let grubenv = ($grub_dir | path join "grubenv")
          let has_grubenv = (^%{p.coreutils}/bin/test -f $grubenv | complete)
          if ($grub_reboot | is-not-empty) {
            let gr_res = (^$grub_reboot $"--boot-directory=($boot_dir)" $blessed_grub_id | complete)
            if $gr_res.exit_code == 0 {
              $staged_ok = true
              $staged_target = $"grub:($blessed_grub_id)"
            } else {
              print -e $"onixos-boot-bless: grub-reboot failed for ($blessed_grub_id): ($gr_res.stderr | str trim)"
            }
          } else if ($grub_editenv | is-not-empty) and ($has_grubenv.exit_code == 0) {
            let ge_res = (^$grub_editenv $grubenv set $"next_entry=($blessed_grub_id)" | complete)
            if $ge_res.exit_code == 0 {
              $staged_ok = true
              $staged_target = $"grubenv:($blessed_grub_id)"
            } else {
              print -e $"onixos-boot-bless: grub-editenv failed for ($blessed_grub_id): ($ge_res.stderr | str trim)"
            }
          } else {
            print -e $"onixos-boot-bless: neither grub-reboot nor grub-editenv/grubenv available to stage ($blessed_grub_id)"
          }
        } else if ($blessed_bootctl_id | is-not-empty) {
          let bc_res = (^%{p.systemd}/bin/bootctl set-oneshot $blessed_bootctl_id | complete)
          if $bc_res.exit_code == 0 {
            $staged_ok = true
            $staged_target = $"bootctl:($blessed_bootctl_id)"
          } else {
            print -e $"onixos-boot-bless: bootctl set-oneshot failed for ($blessed_bootctl_id): ($bc_res.stderr | str trim)"
          }
        }

        if not $staged_ok {
          print -e $"onixos-boot-bless: rollback target staging failed for ($blessed_gen); refusing to reboot"
          exit 1
        }

        print -e $"onixos-boot-bless: triggering rollback reboot from ($current_gen) to blessed generation ($blessed_gen) via ($staged_target) \(attempt ($prior_attempts + 1)/($max_rollback_attempts)\)"
        ^%{p.coreutils}/bin/sync | complete | ignore
        ^%{p.systemd}/bin/systemctl --no-block reboot | complete | ignore
        exit 1
      "% in
      let rw_paths =
        fleet_contracts.dedup_strings [
          cfg.state_dir,
          "-%{cfg.boot_dir}",
          "-%{cfg.grub_dir}",
          "-/boot/efi",
        ]
      in
      {
        output.host = {
          tmpfiles = [
            "d %{cfg.state_dir} 0755 root root -",
          ],
          files = {
            "systemd/system.conf.d/90-onixos-watchdog.conf" = {
              text = watchdog_conf,
              mode = "0644",
            },
            "onix/boot-bless-policy.json".text = policy_json,
            "onix/bin/onixos-boot-bless.nu" = {
              text = boot_bless_nu,
              mode = "0755",
            },
          },
          units = {
            "onixos-boot-bless.service" = {
              sections = {
                Unit = {
                  Description = "OnixOS autonomous boot-blessing health gate and watchdog rollback",
                  ConditionPathExists = "!/etc/initrd-release",
                  After = ["network-online.target", "multi-user.target"],
                  Wants = ["network-online.target"],
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "yes",
                  ExecStart = "%{p.nushell}/bin/nu --no-config-file /etc/onix/bin/onixos-boot-bless.nu",
                  TimeoutStartSec = "2min",
                  NoNewPrivileges = "true",
                  PrivateTmp = "true",
                  ProtectHome = "true",
                  ProtectKernelModules = "true",
                  ProtectControlGroups = "true",
                  ProtectSystem = "strict",
                  ReadWritePaths = rw_paths,
                  RestrictSUIDSGID = "true",
                  LockPersonality = "true",
                },
              },
              wanted_by = ["multi-user.target"],
            },
          },
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        coreutils = "/nix/store/00000000000000000000000000000000-coreutils",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
        systemd = "/nix/store/00000000000000000000000000000000-systemd",
      }
      in
      let run = fun overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "onixos-boot-bless",
              role_name = 'host,
              instance_name = "onixos-boot-bless",
              machine_name = "aspen1",
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let sample = run {} in
      let custom =
        run {
          required_units | force = ["sshd.service", "kiln-fleet.service", "tailscaled.service"],
          min_free_mb | force = 2048,
          critical_used_pct | force = 90,
          auto_rollback_on_failure | force = false,
          promote_default_on_bless | force = true,
          max_rollback_attempts | force = 2,
        }
      in
      let watchdog_text = sample.files."systemd/system.conf.d/90-onixos-watchdog.conf".text in
      let custom_watchdog = custom.files."systemd/system.conf.d/90-onixos-watchdog.conf".text in
      let policy = std.deserialize 'Json sample.files."onix/boot-bless-policy.json".text in
      let custom_policy = std.deserialize 'Json custom.files."onix/boot-bless-policy.json".text in
      let bless_script = sample.files."onix/bin/onixos-boot-bless.nu".text in
      let custom_script = custom.files."onix/bin/onixos-boot-bless.nu".text in
      let bless_unit = sample.units."onixos-boot-bless.service" in
      let plain_defaults = std.deserialize 'Json (std.serialize 'Json defaults) in
      let has_nix_pkg = fun pkg => pkg == "nix" || pkg == "nix-store" || std.string.is_match "^nix($|[-_])" pkg in
      [
        # Defaults JSON-serializable and zero-Nix package list
        std.is_string (std.serialize 'Json defaults),
        !(std.array.any has_nix_pkg interface.packages),

        # Systemd hardware watchdog drop-in locked strictly to 60s/2min/2min (Gate 11 contract)
        # and installed as an atomic etc-copies 0644 root:root regular file
        sample.files."systemd/system.conf.d/90-onixos-watchdog.conf".mode == "0644",
        sample.files."systemd/system.conf.d/90-onixos-watchdog.conf".user == "root",
        sample.files."systemd/system.conf.d/90-onixos-watchdog.conf".group == "root",
        std.string.contains "[Manager]" watchdog_text,
        std.string.contains "RuntimeWatchdogSec=60s" watchdog_text,
        std.string.contains "RebootWatchdogSec=2min" watchdog_text,
        std.string.contains "KExecWatchdogSec=2min" watchdog_text,
        std.string.contains "RuntimeWatchdogSec=60s" custom_watchdog,
        std.string.contains "RebootWatchdogSec=2min" custom_watchdog,
        std.string.contains "KExecWatchdogSec=2min" custom_watchdog,

        # Policy JSON schema & fields
        policy.schema == "onix.boot-bless-policy.v1",
        policy.host == "aspen1",
        policy.watchdog.runtime_watchdog_sec == "60s",
        policy.watchdog.reboot_watchdog_sec == "2min",
        policy.watchdog.kexec_watchdog_sec == "2min",
        policy.required_units == ["sshd.service"],
        policy.min_free_mb == 1024,
        policy.critical_used_pct == 95,
        policy.state_dir == "/var/lib/onixos-boot",
        policy.blessed_generation_file == "/var/lib/onixos-boot/blessed-generation",
        policy.rollback_attempts_file == "/var/lib/onixos-boot/rollback-attempts",
        policy.auto_rollback_on_failure == true,
        policy.promote_default_on_bless == false,
        policy.max_rollback_attempts == 1,
        custom_policy.required_units == ["sshd.service", "kiln-fleet.service", "tailscaled.service"],
        custom_policy.min_free_mb == 2048,
        custom_policy.critical_used_pct == 90,
        custom_policy.auto_rollback_on_failure == false,
        custom_policy.promote_default_on_bless == true,
        custom_policy.max_rollback_attempts == 2,

        # tmpfiles & systemd unit structure
        std.array.elem "d /var/lib/onixos-boot 0755 root root -" sample.tmpfiles,
        bless_unit.wanted_by == ["multi-user.target"],
        bless_unit.sections.Unit.After == ["network-online.target", "multi-user.target"],
        bless_unit.sections.Service.Type == "oneshot",
        bless_unit.sections.Service.ProtectSystem == "strict",
        std.array.elem "/var/lib/onixos-boot" bless_unit.sections.Service.ReadWritePaths,
        std.string.contains "/etc/onix/bin/onixos-boot-bless.nu" bless_unit.sections.Service.ExecStart,
        sample.files."onix/bin/onixos-boot-bless.nu".mode == "0755",

        # Pure Nushell boot-bless script invariants (zero Python/bash, fail-closed rollback staging, boot-loop guard)
        std.string.contains "#!/nix/store/00000000000000000000000000000000-nushell/bin/nu" bless_script,
        !(std.string.contains "python3" bless_script),
        !(std.string.contains "/bin/bash" bless_script),
        std.string.contains "check_df_headroom_mb \"onixos-boot-bless\" $min_free_mb $critical_used_pct [\"/\"]" bless_script,
        std.string.contains "verify_login_shell" bless_script,
        std.string.contains "require_interactive: bool" bless_script,
        std.string.contains "exceeded 40 symlink hops" bless_script,
        std.string.contains "blessed-generation" bless_script,
        std.string.contains "rollback-attempts" bless_script,
        std.string.contains "unset next_entry" bless_script,
        std.string.contains "find_bootctl_entry_id" bless_script,
        std.string.contains "bootctl set-oneshot $blessed_bootctl_id" bless_script,
        std.string.contains "rollback target staging failed" bless_script,
        std.string.contains "no matching GRUB or systemd-boot entry found" bless_script,
        std.string.contains "boot-loop guard tripped" bless_script,
        std.string.contains "systemctl --no-block reboot" bless_script,
        std.string.contains "let auto_rollback_on_failure = true" bless_script,
        std.string.contains "let auto_rollback_on_failure = false" custom_script,
        std.string.contains "let promote_default_on_bless = true" custom_script,
        std.string.contains "kiln-fleet.service" custom_script,
        std.string.contains "tailscaled.service" custom_script,

        # Positive & negative contract validation
        onix.testing.assert_ok (_validate_settings_impl plain_defaults),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { runtime_watchdog_sec | force = "0s" }))
          "runtime_watchdog_sec",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { runtime_watchdog_sec | force = "45s" }))
          "60s",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { reboot_watchdog_sec | force = "3min" }))
          "2min",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { reboot_watchdog_sec | force = "2min\nExecStart=/bin/sh" }))
          "reboot_watchdog_sec",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { kexec_watchdog_sec | force = "90s" }))
          "2min",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { kexec_watchdog_sec | force = "off" }))
          "kexec_watchdog_sec",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { required_units | force = [] }))
          "at least one fleet reachability unit",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { required_units | force = ["-bad.service"] }))
          "invalid systemd unit name",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { required_units | force = ["sshd.service", "sshd.service"] }))
          "duplicate",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { min_free_mb | force = 0 }))
          "min_free_mb",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { critical_used_pct | force = 49 }))
          "50..=99",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { critical_used_pct | force = 100 }))
          "50..=99",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_dir | force = "/nix/store/bad" }))
          "outside /nix/store",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_dir | force = "/onixos-boot" }))
          "non-root absolute path",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { state_dir | force = "/var/lib/../etc" }))
          "state_dir",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { max_rollback_attempts | force = 0 }))
          "1..=3",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_defaults & { max_rollback_attempts | force = 4 }))
          "1..=3",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
