# Canonical path, systemd calendar schedule, and fail-closed Nushell `df -Pk`
# disk-headroom contracts and helpers shared across OnixOS storage/GC modules
# (`onixos-gc.ncl`, `rustfs-celld-kache.ncl`).
#
# Enforces normalized, metacharacter-free absolute paths (rejecting `//`,
# `/./`, `..`, trailing `/`, and shell/systemd metacharacters), single-line
# systemd calendar expressions (rejecting `\` and control characters), bounded
# utilization ceilings, and fail-closed `df -Pk` headroom probes.

let _nu_quote : String -> String = fun s =>
  let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
  "\"%{escaped}\""
in

let _has_path_traversal = fun v =>
  std.is_string v && std.string.is_match "(^|/)\\.\\.(/|$)" v
in

let _is_safe_absolute_path = fun v =>
  std.is_string v
  && std.string.length v > 1
  && std.string.is_match "^/[A-Za-z0-9._/+:-]+$" v
  && !(std.string.is_match "/$" v)
  && !(std.string.is_match "//" v)
  && !(std.string.is_match "(^|/)\\.(/|$)" v)
  && !(_has_path_traversal v)
in

let _parent_dir : String -> String = fun path =>
  let parts = std.string.split "/" path in
  let len = std.array.length parts in
  if len <= 2 then
    "/"
  else
    std.array.slice 0 (len - 1) parts |> std.string.join "/"
in

let _is_positive_int = fun v =>
  std.is_number v && std.number.is_integer v && v >= 1
in

let _is_valid_disk_used_pct_in = fun min_pct max_pct v =>
  std.is_number v && std.number.is_integer v && v >= min_pct && v <= max_pct
in

let _is_valid_schedule = fun v =>
  std.is_string v
  && std.string.length (std.string.trim v) > 0
  && std.string.is_match "^[A-Za-z0-9*,./:@~ +-]+$" v
in

let _SafeAbsolutePath =
  std.contract.custom (fun label value =>
    if _is_safe_absolute_path value then
      'Ok value
    else
      label
      |> std.contract.label.with_message "invalid path '%{std.to_string value}': must match ^/[A-Za-z0-9._/+:-]+$ without '//', '/./', '..' or trailing '/'"
      |> std.contract.blame
  )
in

let _LockFilePath =
  std.contract.custom (fun label value =>
    if _is_safe_absolute_path value && _parent_dir value != "/" then
      'Ok value
    else
      label
      |> std.contract.label.with_message "invalid lock_file '%{std.to_string value}': must be a safe path inside a non-root parent directory"
      |> std.contract.blame
  )
in

let _SystemdCalendar =
  std.contract.custom (fun label value =>
    if _is_valid_schedule value then
      'Ok value
    else
      label
      |> std.contract.label.with_message "invalid systemd calendar schedule '%{std.to_string value}': must match ^[A-Za-z0-9*,./:@~ +-]+$ and be non-empty"
      |> std.contract.blame
  )
in

let _DiskUsedPct = fun field_name min_pct max_pct =>
  std.contract.custom (fun label value =>
    if _is_valid_disk_used_pct_in min_pct max_pct value then
      'Ok value
    else
      label
      |> std.contract.label.with_message "invalid %{field_name} '%{std.to_string value}': must be an integer in %{std.to_string min_pct}..=%{std.to_string max_pct}"
      |> std.contract.blame
  )
in

let _nu_check_df_headroom_fn : String -> String = fun coreutils_path =>
  m%"
    def check_df_headroom [label: string, min_free_gb: int, max_used_pct: int, targets: list<string>] {
      if ($targets | is-empty) {
        print -e $"($label): no filesystem targets supplied"
        exit 1
      }
      let df_res = (^%{coreutils_path}/bin/df -Pk -- ...$targets | complete)
      if $df_res.exit_code != 0 {
        print -e $"($label): df -Pk failed: ($df_res.stderr | str trim)"
        exit 1
      }
      let rows = ($df_res.stdout | lines | skip 1 | where {|line| ($line | str trim | is-not-empty) })
      if ($rows | is-empty) {
        print -e $"($label): df -Pk returned no filesystem rows"
        exit 1
      }
      mut parsed_count = 0
      mut breaches = []
      for row in $rows {
        let parsed = ($row | parse --regex '(?P<avail_kb>\d+)\s+(?P<used_pct>\d+)%\s+(?P<mount>/.*)$')
        if ($parsed | is-empty) {
          print -e $"($label): unparseable df -Pk row: ($row)"
          exit 1
        }
        $parsed_count = $parsed_count + 1
        let entry = ($parsed | first)
        let avail_kb = ($entry.avail_kb | into int)
        let free_gb = ($avail_kb // 1048576)
        let used_pct = ($entry.used_pct | into int)
        let mount = $entry.mount
        if ($free_gb < $min_free_gb) or ($used_pct >= $max_used_pct) {
          $breaches = ($breaches | append $"($mount): free=($free_gb)GiB < ($min_free_gb)GiB or used=($used_pct)% >= ($max_used_pct)%")
        }
      }
      if $parsed_count == 0 {
        print -e $"($label): parsed zero filesystem rows from df -Pk"
        exit 1
      }
      $breaches
    }
  "%
in

{
  # Quoting & path/schedule predicates
  nu_quote = _nu_quote,
  has_path_traversal = _has_path_traversal,
  is_safe_absolute_path = _is_safe_absolute_path,
  parent_dir = _parent_dir,
  is_positive_int = _is_positive_int,
  is_valid_disk_used_pct_in = _is_valid_disk_used_pct_in,
  is_valid_schedule = _is_valid_schedule,

  # Contracts
  SafeAbsolutePath = _SafeAbsolutePath,
  LockFilePath = _LockFilePath,
  SystemdCalendar = _SystemdCalendar,
  DiskUsedPct = _DiskUsedPct,

  # Shared fail-closed Nushell df -Pk headroom probe helper
  nu_check_df_headroom_fn = _nu_check_df_headroom_fn,
}
