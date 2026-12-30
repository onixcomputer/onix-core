#!/usr/bin/env nu
# Pure-Nushell Home Manager Cutover Audit & Readiness Tool for `aspen3`.
#
# Audits `aspen3`'s live Home Manager profile against the declarative pure-Nickel
# `modules/onix-home/brittonr.ncl` manifest, runs `mantle home import-hm` (when a
# live HM generation exists) and `mantle home plan --json`, verifies zero remaining
# HM-only critical dotfiles or user units, and emits a structured
# `onixos.hm-cutover-audit.v1` JSON report ready for final `hm-aspen3` removal.
#
# Zero Python, zero POSIX shell scripts, zero Nix binary invocations.

const SCHEMA_VERSION = "onixos.hm-cutover-audit.v1"

const CRITICAL_DOTFILES = [
  ".config/niri/config.kdl"
  ".config/nushell/config.nu"
  ".config/nushell/env.nu"
  ".config/fish/config.fish"
  ".config/helix/config.toml"
  ".config/starship.toml"
  ".config/fuzzel/fuzzel.ini"
  ".config/btop/btop.conf"
  ".config/ghostty/config"
  ".config/jj/config.toml"
]

def fail [msg: string] {
  error make --unspanned { msg: $msg }
}

def normalize-abs-path [raw: string, flag_name: string]: nothing -> string {
  let trimmed = ($raw | str trim)
  if ($trimmed | is-empty) {
    fail $"($flag_name) must be a non-empty absolute path"
  }
  if not ($trimmed | str starts-with "/") {
    fail $"($flag_name) must be an absolute path: ($trimmed)"
  }
  if ($trimmed | str contains "..") {
    fail $"($flag_name) must not contain '..': ($trimmed)"
  }
  let cleaned = ($trimmed | str trim --right --char '/')
  if ($cleaned | is-empty) {
    fail $"($flag_name) cannot be '/': ($trimmed)"
  }
  $cleaned
}

def resolve-repo-root [explicit: string]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    return ($explicit | str trim | path expand)
  }
  let cwd = (pwd)
  if (($cwd | path join "modules/onix-home/brittonr.ncl") | path exists) {
    return $cwd
  }
  let script_dir = ($env.FILE_PWD? | default ($env.CURRENT_FILE? | default "" | path dirname))
  if ($script_dir | is-not-empty) {
    let candidate = ($script_dir | path join "../.." | path expand)
    if (($candidate | path join "modules/onix-home/brittonr.ncl") | path exists) {
      return $candidate
    }
  }
  $cwd
}

def find-tool [name: string, explicit: string, store_patterns: list<string>]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if not ($p | path exists) {
      fail $"explicit --($name)-bin path does not exist: ($p)"
    }
    return $p
  }
  let on_path = (which $name | get -o 0.path | default "")
  if ($on_path | is-not-empty) and ($on_path | path exists) {
    return $on_path
  }
  let sw_bin = $"/run/current-system/sw/bin/($name)"
  if ($sw_bin | path exists) {
    return $sw_bin
  }
  for pat in $store_patterns {
    let hits = (try { glob $pat | sort } catch { [] })
    if ($hits | is-not-empty) {
      return ($hits | last)
    }
  }
  ""
}

def discover-hm-generation [explicit: string, home_dir: string, user: string]: nothing -> string {
  if ($explicit | str trim | is-not-empty) {
    let p = ($explicit | str trim | path expand)
    if not ($p | path exists) {
      fail $"explicit --hm-generation does not exist: ($p)"
    }
    return $p
  }
  let candidates = [
    ($home_dir | path join ".local/state/home-manager/gcroots/current-home")
    ($home_dir | path join ".local/state/nix/profiles/home-manager")
    $"/nix/var/nix/profiles/per-user/($user)/home-manager"
    $"/etc/profiles/per-user/($user)"
  ]
  for cand in $candidates {
    if ($cand | path exists) {
      let resolved = (try { $cand | path expand } catch { $cand })
      if (($resolved | path join "home-files") | path exists) or (($resolved | path join "activate") | path exists) {
        return $resolved
      }
    }
  }
  ""
}

def is-hm-symlink [full_path: string]: nothing -> record<is_hm: bool, target: string> {
  let ptype = (try { $full_path | path type } catch { "" })
  if $ptype != "symlink" {
    return { is_hm: false, target: "" }
  }
  let meta = (try { ls -a --long $full_path | get -o 0 } catch { null })
  let tgt = if $meta != null { ($meta | get -o target | default "") } else { "" }
  let is_hm = (
    ($tgt | str contains "home-manager-files")
    or ($tgt | str contains "home-manager-generation")
    or ($tgt | str contains "/etc/profiles/per-user/")
  )
  { is_hm: $is_hm, target: $tgt }
}

def scan-live-hm-critical [home_dir: string, declared_files: list<string>]: nothing -> list<record<rel_path: string, target: string>> {
  mut uncovered = []
  for rel in $CRITICAL_DOTFILES {
    let full = ($home_dir | path join $rel)
    if not ($full | path exists) {
      continue
    }
    let probe = (is-hm-symlink $full)
    if $probe.is_hm and (not ($rel in $declared_files)) {
      $uncovered = ($uncovered | append { rel_path: $rel, target: $probe.target })
    }
  }
  $uncovered
}

def is-valid-user-unit-name [name: string]: nothing -> bool {
  if ($name | is-empty) or (($name | str length) > 128) {
    return false
  }
  if ($name | str contains "..") or ($name | str contains ":") or ($name | str contains "/") {
    return false
  }
  if ($name =~ '^[.-]') {
    return false
  }
  $name =~ '^[A-Za-z0-9][A-Za-z0-9_@.-]{0,127}\.(service|path|timer|socket|target)$'
}

def is-valid-systemd-user-dropin-path [rel_path: string]: nothing -> bool {
  if ($rel_path | is-empty) or (($rel_path | str length) > 1024) {
    return false
  }
  if ($rel_path | str starts-with "/") or ($rel_path | str contains "//") or ($rel_path | str contains "\\") or ($rel_path | str contains "..") {
    return false
  }
  if ($rel_path =~ '\s') {
    return false
  }
  let segs = ($rel_path | split row "/")
  if ($segs | length) != 5 {
    return false
  }
  if (($segs | get 0) != ".config") or (($segs | get 1) != "systemd") or (($segs | get 2) != "user") {
    return false
  }
  let dir_name = ($segs | get 3)
  let file_name = ($segs | get 4)
  if (not ($dir_name | str ends-with ".d")) or (($dir_name | str length) <= 2) {
    return false
  }
  let unit_name = ($dir_name | str substring 0..<(($dir_name | str length) - 2))
  if not (is-valid-user-unit-name $unit_name) {
    return false
  }
  if (($file_name | str length) > 128) or ($file_name =~ '^[.-]') or ($file_name | str contains "..") or ($file_name | str contains ":") {
    return false
  }
  $file_name =~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,122}\.conf$'
}

def scan-live-hm-user-units [home_dir: string, declared_units: list<string>]: nothing -> list<record<unit: string, target: string>> {
  let unit_dir = ($home_dir | path join ".config/systemd/user")
  if not ($unit_dir | path exists) {
    return []
  }
  let entries = (try { ls -a --long $unit_dir } catch { [] })
  mut uncovered = []
  for entry in $entries {
    if ($entry.type? | default "") != "symlink" {
      continue
    }
    let uname = ($entry.name | path basename)
    if not (is-valid-user-unit-name $uname) {
      continue
    }
    let tgt = ($entry.target? | default "")
    let is_hm = (
      ($tgt | str contains "home-manager-files")
      or ($tgt | str contains "home-manager-generation")
    )
    if $is_hm and (not ($uname in $declared_units)) {
      $uncovered = ($uncovered | append { unit: $uname, target: $tgt })
    }
  }
  $uncovered | sort-by unit
}

def scan-live-hm-user-unit-dropins [home_dir: string, declared_files: list<string>]: nothing -> list<record<rel_path: string, target: string, valid_dropin: bool>> {
  let unit_dir = ($home_dir | path join ".config/systemd/user")
  if not ($unit_dir | path exists) {
    return []
  }
  let entries = (try { ls -a --long $unit_dir } catch { [] })
  mut uncovered = []
  for entry in $entries {
    let dname = ($entry.name | path basename)
    if (not ($dname | str ends-with ".d")) or (($entry.type? | default "") != "dir" and ($entry.type? | default "") != "symlink") {
      continue
    }
    let sub_entries = (try { ls -a --long $entry.name } catch { [] })
    for sub in $sub_entries {
      if ($sub.type? | default "") != "symlink" {
        continue
      }
      let fname = ($sub.name | path basename)
      let rel = $".config/systemd/user/($dname)/($fname)"
      let tgt = ($sub.target? | default "")
      let is_hm = (
        ($tgt | str contains "home-manager-files")
        or ($tgt | str contains "home-manager-generation")
      )
      if $is_hm and (not ($rel in $declared_files)) {
        $uncovered = ($uncovered | append {
          rel_path: $rel
          target: $tgt
          valid_dropin: (is-valid-systemd-user-dropin-path $rel)
        })
      }
    }
  }
  $uncovered | sort-by rel_path
}

def write-atomic-json [dest: string, content: string]: nothing -> nothing {
  let parent = ($dest | path dirname)
  mkdir $parent
  let base = ($dest | path basename)
  let tmp = ($parent | path join $".($base).(random uuid).tmp")
  $content | save -f $tmp
  mv -f $tmp $dest
}

def main [
  --repo: string = ""            # Repository root override (auto-detected if omitted)
  --manifest: string = ""        # Home manifest .ncl or .json (defaults to modules/onix-home/brittonr.ncl)
  --home-dir: string = ""        # Target user home directory to audit (defaults to $env.HOME)
  --user: string = "brittonr"    # Target Unix username
  --hm-generation: string = ""   # Optional explicit Home Manager generation directory
  --mantle-bin: string = ""      # Explicit `mantle` binary path
  --nickel-bin: string = ""      # Explicit `nickel` binary path
  --adopt                        # Plan adopting unmanaged existing files/symlinks
  --verify-import-parity         # Require live `mantle home import-hm` to succeed with `skipped_count == 0` (100% HM parity) before retiring `hm-aspen3`
  --report-out: string = ""      # Optional atomic JSON report output path
  --strict                       # Exit non-zero if ready_for_hm_removal is false
  --json                         # Emit machine-readable JSON report (default output format)
]: nothing -> nothing {
  let _ = $json
  let t0 = (date now)

  if not ($user =~ '^[a-z_][a-z0-9_-]*$') or ($user == "root") {
    fail $"--user must be a valid unprivileged Unix account name (got '($user)')"
  }

  let repo_root = (resolve-repo-root $repo)
  let manifest_path = if ($manifest | str trim | is-not-empty) {
    $manifest | str trim | path expand
  } else {
    $repo_root | path join "modules/onix-home/brittonr.ncl"
  }
  if not ($manifest_path | path exists) {
    fail $"home manifest not found: ($manifest_path)"
  }

  let target_home = if ($home_dir | str trim | is-not-empty) {
    normalize-abs-path ($home_dir | str trim | path expand) "--home-dir"
  } else {
    normalize-abs-path ($env.HOME? | default $"/home/($user)") "--home-dir"
  }

  let nickel = (find-tool "nickel" $nickel_bin [
    "/mantle/store/*-nickel-*/bin/nickel"
    "/nix/store/*-nickel-*/bin/nickel"
  ])
  let mantle = (find-tool "mantle" $mantle_bin [
    "/mantle/store/*-mantle-*/bin/mantle"
    "/nix/store/*-mantle-*/bin/mantle"
  ])

  # 1. Load & validate declarative manifest (modules/onix-home/brittonr.ncl or .json)
  let tmp_dir = $"/tmp/onixos-hm-cutover-(random uuid)"
  mkdir $tmp_dir

  let result = (
    try {
      let exported_manifest_json = ($tmp_dir | path join "declared-manifest.json")
      let declared_manifest = if ($manifest_path | str ends-with ".json") {
        let raw = (open --raw $manifest_path)
        $raw | save -f $exported_manifest_json
        $raw | from json
      } else {
        if ($nickel | is-empty) {
          fail "nickel binary required to export .ncl manifest; pass --nickel-bin <path>"
        }
        let exp = (^$nickel export --format json $manifest_path | complete)
        if $exp.exit_code != 0 {
          fail $"nickel export failed for ($manifest_path): ($exp.stderr | str trim)"
        }
        $exp.stdout | save -f $exported_manifest_json
        $exp.stdout | from json
      }

      if ($declared_manifest.schema? | default "") != "mantle.home-manifest.v1" {
        fail $"unexpected manifest schema: ($declared_manifest.schema? | default '<missing>')"
      }

      let declared_files = ($declared_manifest.files? | default {} | columns | sort)
      let declared_units = ($declared_manifest.user_units? | default {} | columns | sort)
      let declared_enabled_units = ($declared_manifest.enabled_user_units? | default {} | columns | sort)
      let declared_packages = ($declared_manifest.packages? | default [])
      let declared_hooks = ($declared_manifest.reload_hooks? | default {} | columns | sort)

      # 2. Discover & import live Home Manager generation (if present) via `mantle home import-hm`
      let hm_gen = (discover-hm-generation $hm_generation $target_home $user)
      mut hm_import_status = "no_live_hm_generation"
      mut hm_import_error = ""
      mut hm_imported_files: list<string> = []
      mut hm_imported_units: list<string> = []
      mut hm_imported_dropins: list<string> = []
      mut hm_invalid_dropin_paths: list<string> = []
      mut hm_imported_packages_count = 0
      mut hm_import_skipped_count = 0
      mut hm_import_skipped_secrets_count = 0
      mut hm_import_skipped: list<any> = []
      mut hm_import_manifest_blake3 = ""

      if ($hm_gen | is-not-empty) {
        if ($mantle | is-empty) {
          $hm_import_status = "mantle_binary_unavailable"
        } else {
          let hm_out_json = ($tmp_dir | path join "imported-hm.json")
          let imp_res = (
            ^$mantle home import-hm --user $user --format json --out $hm_out_json --json $hm_gen
            | complete
          )
          if $imp_res.exit_code == 0 and ($hm_out_json | path exists) {
            let hm_doc = (open --raw $hm_out_json | from json)
            let imp_payload = (try { $imp_res.stdout | from json } catch { null })
            $hm_import_status = "imported"
            $hm_imported_files = ($hm_doc.files? | default {} | columns | sort)
            $hm_imported_units = ($hm_doc.user_units? | default {} | columns | sort)
            $hm_imported_packages_count = ($hm_doc.packages? | default [] | length)
            let dropin_candidates = (
              $hm_imported_files
              | where { |f| ($f | str starts-with ".config/systemd/user/") and ($f | str contains ".d/") }
            )
            $hm_imported_dropins = ($dropin_candidates | where { |f| is-valid-systemd-user-dropin-path $f } | sort)
            $hm_invalid_dropin_paths = ($dropin_candidates | where { |f| not (is-valid-systemd-user-dropin-path $f) } | sort)
            if $imp_payload != null {
              $hm_import_skipped = ($imp_payload.skipped? | default [])
              $hm_import_skipped_count = ($imp_payload.summary?.skipped_count? | default ($hm_import_skipped | length))
              $hm_import_skipped_secrets_count = ($imp_payload.summary?.skipped_secrets_count? | default 0)
              $hm_import_manifest_blake3 = ($imp_payload.manifest_blake3? | default "")
            }
          } else {
            $hm_import_status = "import_failed"
            $hm_import_error = ($imp_res.stderr | str trim)
          }
        }
      }

      let import_parity_verified = (
        ($hm_import_status == "imported")
        and ($hm_import_skipped_count == 0)
        and ($hm_import_skipped | is-empty)
        and ($hm_invalid_dropin_paths | is-empty)
      )

      # 3. Diff HM-imported files & user units against declarative manifest
      let covered_hm_files = ($hm_imported_files | where { |f| $f in $declared_files })
      let hm_only_files = ($hm_imported_files | where { |f| not ($f in $declared_files) })
      let hm_only_critical_from_import = ($hm_only_files | where { |f| $f in $CRITICAL_DOTFILES })

      let covered_hm_units = ($hm_imported_units | where { |u| $u in $declared_units })
      let hm_only_units_from_import = ($hm_imported_units | where { |u| not ($u in $declared_units) })

      # 4. Scan live home directory for residual HM-owned critical dotfiles, user units & drop-ins
      let live_hm_only_critical = (scan-live-hm-critical $target_home $declared_files)
      let live_hm_only_units = (scan-live-hm-user-units $target_home $declared_units)
      let live_hm_only_dropins = (scan-live-hm-user-unit-dropins $target_home $declared_files)

      let all_hm_only_critical = (
        $hm_only_critical_from_import
        | append ($live_hm_only_critical | each { |r| $r.rel_path })
        | uniq
        | sort
      )
      let all_hm_only_units = (
        $hm_only_units_from_import
        | append ($live_hm_only_units | each { |r| $r.unit })
        | uniq
        | sort
      )
      let all_hm_only_dropins = (
        ($hm_imported_dropins | where { |d| not ($d in $declared_files) })
        | append ($live_hm_only_dropins | each { |r| $r.rel_path })
        | uniq
        | sort
      )

      # 5. Run `mantle home plan --json` against declared manifest
      mut plan_status = "skipped_no_mantle"
      mut plan_ok = false
      mut plan_error = ""
      mut plan_conflicts = 0
      mut plan_file_actions = 0
      mut plan_unit_actions = 0
      mut plan_has_changes = false
      mut plan_manifest_blake3 = ""
      mut plan_raw: any = null

      if ($mantle | is-not-empty) {
        mut plan_args = ["home" "plan" "--home" $target_home "--json"]
        if $adopt {
          $plan_args = ($plan_args | append "--adopt")
        }
        $plan_args = ($plan_args | append $exported_manifest_json)
        let plan_res = (^$mantle ...$plan_args | complete)
        if $plan_res.exit_code == 0 {
          $plan_raw = (try { $plan_res.stdout | from json } catch { null })
          $plan_status = "ok"
          if $plan_raw != null {
            let inner = ($plan_raw.plan? | default $plan_raw)
            $plan_conflicts = ($inner.conflicts? | default [] | length)
            $plan_file_actions = ($inner.files? | default [] | length)
            $plan_unit_actions = ($inner.user_units? | default [] | length)
            $plan_has_changes = ($inner.has_changes? | default false)
            $plan_manifest_blake3 = ($inner.manifest_blake3? | default "")
          }
          $plan_ok = ($plan_conflicts == 0)
        } else {
          $plan_status = "plan_failed"
          $plan_error = ($plan_res.stderr | str trim)
          let parsed_err = (try { $plan_res.stdout | from json } catch { null })
          if $parsed_err != null {
            let inner = ($parsed_err.plan? | default $parsed_err)
            $plan_conflicts = ($inner.conflicts? | default [] | length)
          }
          $plan_ok = false
        }
      }

      let ready_for_hm_removal = (
        $plan_ok
        and ($plan_conflicts == 0)
        and ($all_hm_only_critical | is-empty)
        and ($all_hm_only_units | is-empty)
        and ($hm_invalid_dropin_paths | is-empty)
        and ($hm_import_status != "import_failed")
        and ((not $verify_import_parity) or $import_parity_verified)
      )

      let elapsed_ms = ((((date now) - $t0) / 1ms) | math round --precision 2)
      {
        schema: $SCHEMA_VERSION
        host: "aspen3"
        user: $user
        home_dir: $target_home
        manifest_path: $manifest_path
        adopt_mode: $adopt
        verify_import_parity: $verify_import_parity
        mantle_bin: $mantle
        nickel_bin: $nickel
        nix_invocations: 0
        python_invocations: 0
        elapsed_ms: $elapsed_ms
        declared: {
          schema: $declared_manifest.schema
          file_count: ($declared_files | length)
          user_unit_count: ($declared_units | length)
          enabled_user_unit_count: ($declared_enabled_units | length)
          package_count: ($declared_packages | length)
          reload_hook_count: ($declared_hooks | length)
        }
        home_manager_audit: {
          generation_detected: ($hm_gen | is-not-empty)
          generation_path: $hm_gen
          import_status: $hm_import_status
          import_error: $hm_import_error
          import_manifest_blake3: $hm_import_manifest_blake3
          import_parity_verified: $import_parity_verified
          skipped_count: $hm_import_skipped_count
          skipped_secrets_count: $hm_import_skipped_secrets_count
          skipped_entries: $hm_import_skipped
          imported_file_count: ($hm_imported_files | length)
          imported_user_unit_count: ($hm_imported_units | length)
          imported_dropin_count: ($hm_imported_dropins | length)
          imported_dropins: $hm_imported_dropins
          invalid_dropin_paths: $hm_invalid_dropin_paths
          imported_package_count: $hm_imported_packages_count
          covered_file_count: ($covered_hm_files | length)
          hm_only_file_count: ($hm_only_files | length)
          hm_only_files: $hm_only_files
          covered_user_unit_count: ($covered_hm_units | length)
          hm_only_critical_dotfiles: $all_hm_only_critical
          hm_only_user_units: $all_hm_only_units
          hm_only_user_unit_dropins: $all_hm_only_dropins
          live_hm_only_critical_symlinks: $live_hm_only_critical
          live_hm_only_user_unit_symlinks: $live_hm_only_units
          live_hm_only_user_unit_dropin_symlinks: $live_hm_only_dropins
        }
        mantle_home_plan: {
          status: $plan_status
          ok: $plan_ok
          conflicts_count: $plan_conflicts
          actions_count: ($plan_file_actions + $plan_unit_actions)
          file_actions_count: $plan_file_actions
          user_unit_actions_count: $plan_unit_actions
          has_changes: $plan_has_changes
          manifest_blake3: $plan_manifest_blake3
          error: $plan_error
        }
        ready_for_hm_removal: $ready_for_hm_removal
        next_steps: (
          if $ready_for_hm_removal {
            [
              "Remove `hm-aspen3` from `onixos/host/aspen3-inventory.ncl`."
              "Set `enable_noctalia_sync = true` and `enable_theme_seed = true` on `onix-desktop` in `onixos/host/aspen3-inventory.ncl`."
              "Remove `home-manager-profile-brittonr.service` and `home-manager-brittonr.service` from `mantle-home-aspen3.after_units`."
              "Verify with `mantle home doctor --json` after switching `aspen3`."
            ]
          } else {
            [
              "Resolve any remaining `hm_only_critical_dotfiles`, `hm_only_user_units`, or `mantle_home_plan` conflicts before removing `hm-aspen3`."
              "Re-run `nu onixos/tools/cutover-aspen3-home.nu --adopt --strict` until `ready_for_hm_removal` is true."
            ]
          }
        )
      }
    } catch { |err|
      try { rm -rf $tmp_dir }
      fail $err.msg
    }
  )

  try { rm -rf $tmp_dir }

  let report_json = (($result | to json --indent 2) + "\n")
  if ($report_out | str trim | is-not-empty) {
    write-atomic-json (normalize-abs-path $report_out "--report-out") $report_json
  }
  print $report_json

  if $verify_import_parity and (not $result.home_manager_audit.import_parity_verified) {
    exit 1
  }
  if $strict and (not $result.ready_for_hm_removal) {
    exit 1
  }
}
