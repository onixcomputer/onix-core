# Native Zero-Nix, Zero-Home-Manager OnixOS `systemd-host` Mantle Home Service.
#
# Replaces `home-manager-profiles` on pure OnixOS hosts by invoking the Rust
# `mantle` binary directly via systemd oneshot units — ZERO Nix binaries
# (`nix`, `nix-store`, `home-manager`), ZERO bash/sh/Python wrapper scripts,
# ZERO Clan `vars/`, ZERO HTTP vault URLs, ZERO plaintext secrets:
#   - `mantle-home-<username>.service`        (`mantle home apply [--adopt] [--skip-hooks] [--skip-credentials] --json <manifest_path>`)
#   - `mantle-home-doctor-<username>.service` (`mantle home doctor --json`, when `enable_doctor_timer = true`)
#   - `mantle-home-doctor-<username>.timer`   (periodic drift check on `timers.target`)
#   - Vault transport: Aspen Vault over Iroh QUIC ALPN `/onix/secrets/1`
#     (`ASPEN_VAULT_IROH_TRANSPORT_JSON` + optional `ASPEN_VAULT_IROH_ADDR` + optional `LoadCredential=iroh-key:<path>`)
fun onix =>
  let has_ctrl = fun s =>
    std.string.is_match "[\\x00-\\x1f\\x7f]" s
  in
  let has_ws = fun s =>
    std.string.is_match "\\s" s
  in
  let is_unix_name = fun v =>
    std.is_string v && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  in
  let is_unprivileged_unix_name = fun v =>
    is_unix_name v && v != "root"
  in
  let is_clean_abs_path = fun v =>
    std.is_string v
    && std.string.length v > 1
    && !(has_ctrl v)
    && !(has_ws v)
    && std.string.is_match "^/[A-Za-z0-9._+:@/-]+$" v
    && !(std.string.is_match "/$" v)
    && !(std.string.contains "//" v)
    && (
      let rest = std.string.substring 1 (std.string.length v) v in
      std.string.split "/" rest
      |> std.array.all (fun seg => seg != "" && seg != "." && seg != "..")
    )
  in
  let is_tmp_or_secret_path = fun v =>
    v == "/tmp"
    || std.string.is_match "^/tmp/" v
    || v == "/var/tmp"
    || std.string.is_match "^/var/tmp/" v
    || v == "/run/secrets"
    || std.string.is_match "^/run/secrets/" v
  in
  let is_valid_manifest_path = fun v =>
    is_clean_abs_path v && !(is_tmp_or_secret_path v)
  in
  let is_immutable_store_path = fun v =>
    v == "/nix/store"
    || std.string.is_match "^/nix/store/" v
    || v == "/mantle/store"
    || std.string.is_match "^/mantle/store/" v
  in
  let is_valid_iroh_key_file = fun v =>
    is_valid_manifest_path v && !(is_immutable_store_path v)
  in
  let is_valid_user_profile_store_path = fun v =>
    v == null
    || (
      is_clean_abs_path v
      && std.string.is_match "^/(mantle|nix)/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+$" v
    )
  in
  let is_valid_mount_path = fun v =>
    is_clean_abs_path v
    && !(v == "/run/secrets" || std.string.is_match "^/run/secrets/" v)
  in
  let is_forbidden_exec_basename = fun base =>
    std.string.is_match "(?i)^nix" base
    || std.string.is_match "(?i)^home-manager($|[-_.])" base
    || std.string.is_match "(?i)^(sh|bash|dash|zsh|ash|ksh|csh|tcsh|busybox|toybox)$" base
    || std.string.is_match "(?i)^python([0-9.]*)$" base
  in
  let is_forbidden_store_pkg_path = fun v =>
    std.string.is_match "^/(nix|mantle)/store/[A-Za-z0-9]+-nix($|[-_.])" v
    || std.string.is_match "^/(nix|mantle)/store/[A-Za-z0-9]+-home-manager($|[-_.])" v
  in
  let is_valid_mantle_bin = fun v =>
    if !(is_clean_abs_path v) || is_tmp_or_secret_path v || is_forbidden_store_pkg_path v then
      false
    else
      let basename = std.array.last (std.string.split "/" v) in
      !(is_forbidden_exec_basename basename)
  in
  let is_valid_doctor_interval = fun v =>
    std.is_string v && std.string.is_match "^[1-9][0-9]*(s|sec|m|min|h|hr|d)$" v
  in
  let is_valid_iroh_vault_addr = fun v =>
    if !(std.is_string v)
    || has_ctrl v
    || has_ws v
    || std.string.contains ".." v
    || !(std.string.is_match "^iroh://[0-9a-f]{64}@([0-9.]+|\\[[0-9a-fA-F:]+\\]):[1-9][0-9]{0,4}$" v) then
      false
    else
      let port_str = std.array.last (std.string.split ":" v) in
      let port_num = std.string.to_number port_str in
      port_num >= 1 && port_num <= 65535
  in
  let is_valid_systemd_unit_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 255
    && !(has_ctrl v)
    && !(has_ws v)
    && !(std.string.contains ".." v)
    && !(std.string.is_match "^[.-]" v)
    && std.string.is_match "^[A-Za-z0-9._@-]+\\.(service|target|mount|socket|path|timer)$" v
  in
  let is_valid_user_unit_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 128
    && !(has_ctrl v)
    && !(has_ws v)
    && !(std.string.is_match "^[.-]" v)
    && !(std.string.contains ".." v)
    && !(std.string.contains ":" v)
    && !(std.string.contains "/" v)
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9_@.-]{0,127}\\.(service|path|timer|socket|target)$" v
  in
  let is_valid_systemd_target_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 135
    && !(has_ctrl v)
    && !(has_ws v)
    && !(std.string.contains ".." v)
    && !(std.string.contains ":" v)
    && !(std.string.contains "/" v)
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}\\.target$" v
  in
  let is_valid_systemd_user_dropin_path = fun v =>
    if !(std.is_string v)
    || std.string.length v == 0
    || std.string.length v > 1024
    || has_ctrl v
    || has_ws v
    || std.string.substring 0 1 v == "/"
    || std.string.contains "//" v
    || std.string.contains "\\" v then
      false
    else
      let segs = std.string.split "/" v in
      if std.array.length segs != 5
      || !(segs |> std.array.all (fun seg => seg != "" && seg != "." && seg != "..")) then
        false
      else
        let dir_name = std.array.at 3 segs in
        let file_name = std.array.at 4 segs in
        let dir_len = std.string.length dir_name in
        std.array.at 0 segs == ".config"
        && std.array.at 1 segs == "systemd"
        && std.array.at 2 segs == "user"
        && dir_len > 2
        && std.string.substring (dir_len - 2) dir_len dir_name == ".d"
        && is_valid_user_unit_name (std.string.substring 0 (dir_len - 2) dir_name)
        && std.string.length file_name <= 128
        && !(std.string.is_match "^[.-]" file_name)
        && !(std.string.contains ".." file_name)
        && !(std.string.contains ":" file_name)
        && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]{0,122}\\.conf$" file_name
  in
  let is_systemd_user_dropin_candidate = fun v =>
    if !(std.is_string v) then
      false
    else
      let segs = std.string.split "/" v in
      std.array.length segs >= 4
      && std.array.at 0 segs == ".config"
      && std.array.at 1 segs == "systemd"
      && std.array.at 2 segs == "user"
      && std.string.is_match "\\.d$" (std.array.at 3 segs)
  in
  let is_valid_vault_scope = fun v =>
    std.is_string v
    && !(has_ctrl v)
    && !(has_ws v)
    && !(std.string.contains ".." v)
    && (
      v == "shared"
      || std.string.is_match "^machine:[A-Za-z0-9][A-Za-z0-9._-]{0,63}$" v
    )
  in
  let is_valid_vault_segment = fun v =>
    std.is_string v
    && !(has_ctrl v)
    && !(has_ws v)
    && !(std.string.contains "/" v)
    && !(std.string.contains ".." v)
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$" v
  in
  let is_valid_vault_unit = fun v =>
    std.is_string v
    && !(has_ctrl v)
    && !(has_ws v)
    && !(std.string.contains "/" v)
    && !(std.string.contains ".." v)
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}$" v
  in
  let is_safe_rel_path = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 1024
    && !(has_ctrl v)
    && !(has_ws v)
    && std.string.substring 0 1 v != "/"
    && !(std.string.contains "//" v)
    && !(std.string.contains "\\" v)
    && (
      let segs = std.string.split "/" v in
      std.array.length segs <= 32
      && (segs |> std.array.all (fun seg => seg != "" && seg != "." && seg != ".."))
    )
  in
  let is_forbidden_package_name = fun name =>
    name == "nix"
    || name == "nix-store"
    || std.string.is_match "(?i)^nix($|[-_])|[-_]nix$" name
    || std.string.is_match "(?i)^home-manager($|[-_])" name
  in
  let is_safe_package_key = fun name =>
    std.is_string name
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]*$" name
    && !(std.string.contains ".." name)
    && !(has_ctrl name)
    && !(has_ws name)
    && !(is_forbidden_package_name name)
  in
  let dedup = fun arr =>
    std.array.fold_left
      (fun acc item => if std.array.elem item acc then acc else acc @ [item])
      []
      arr
  in

  let forbidden_secret_fields = [
    "private_key",
    "signing_key",
    "secret_key",
    "token",
    "password",
    "cookie",
    "api_key",
  ]
  in
  let allowed_cred_fields = [
    "provider",
    "scope",
    "artifact",
    "file",
    "unit",
    "runtime_rel_path",
  ]
  in

  let UnprivilegedUnixName =
    std.contract.custom (fun label value =>
      if is_unprivileged_unix_name value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: username '%{std.to_string value}' must be a valid unprivileged Unix account name (root forbidden)"
        |> std.contract.blame
    )
  in
  let ManifestPath =
    std.contract.custom (fun label value =>
      if is_valid_manifest_path value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: manifest_path '%{std.to_string value}' must be a clean absolute path without '..', control chars, /tmp, /var/tmp, or /run/secrets"
        |> std.contract.blame
    )
  in
  let MantleBinPath =
    std.contract.custom (fun label value =>
      if is_valid_mantle_bin value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: mantle_bin '%{std.to_string value}' must be a clean absolute non-Nix, non-shell executable path outside /tmp and /var/tmp"
        |> std.contract.blame
    )
  in
  let MountPath =
    std.contract.custom (fun label value =>
      if is_valid_mount_path value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: mount path '%{std.to_string value}' must be a clean absolute path without '..', whitespace, or control chars"
        |> std.contract.blame
    )
  in
  let DoctorInterval =
    std.contract.custom (fun label value =>
      if is_valid_doctor_interval value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: doctor_interval '%{std.to_string value}' must match ^[1-9][0-9]*(s|sec|m|min|h|hr|d)$"
        |> std.contract.blame
    )
  in
  let IrohVaultAddr =
    std.contract.custom (fun label value =>
      if is_valid_iroh_vault_addr value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: aspen_vault_iroh_addr '%{std.to_string value}' must be an Iroh endpoint iroh://<64-hex>@<ip>:<1..65535> (HTTP URLs forbidden)"
        |> std.contract.blame
    )
  in
  let TransportJsonPath =
    std.contract.custom (fun label value =>
      if value == null || is_valid_manifest_path value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: aspen_vault_iroh_transport_json '%{std.to_string value}' must be null or a clean absolute path without '..', control chars, /tmp, /var/tmp, or /run/secrets"
        |> std.contract.blame
    )
  in
  let SystemdTargetName =
    std.contract.custom (fun label value =>
      if is_valid_systemd_target_name value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: enabled_user_units target '%{std.to_string value}' must match ^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}\\.target$ without '..' or ':'"
        |> std.contract.blame
    )
  in
  let IrohKeyFilePath =
    std.contract.custom (fun label value =>
      if is_valid_iroh_key_file value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: aspen_vault_iroh_key_file '%{std.to_string value}' must be a clean absolute path outside /tmp, /var/tmp, /run/secrets, /nix/store, and /mantle/store"
        |> std.contract.blame
    )
  in
  let SystemdUnitName =
    std.contract.custom (fun label value =>
      if is_valid_systemd_unit_name value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: after_units entry '%{std.to_string value}' must match ^[A-Za-z0-9._@-]+\\.(service|target|mount|socket|path|timer)$ without '..'"
        |> std.contract.blame
    )
  in
  let SafePackageKey =
    std.contract.custom (fun label value =>
      if is_safe_package_key value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "mantle-home: package key '%{std.to_string value}' must be a safe zero-Nix package name"
        |> std.contract.blame
    )
  in

  let _validate_credential_spec_impl = fun c =>
    if !(std.is_record c) then
      'Error { message = "mantle-home: credential spec must be a record" }
    else
      let unknown =
        std.record.fields c
        |> std.array.filter (fun k => !(std.array.elem k allowed_cred_fields))
      in
      if std.array.length unknown > 0 then
        'Error { message = "mantle-home: credential spec has unknown field(s): %{std.string.join ", " unknown}" }
      else if !(std.record.has_field "provider" c) || c.provider != "aspen-vault-iroh" then
        'Error { message = "mantle-home: credential provider must be \"aspen-vault-iroh\" (aspen-vault-socket and HTTP URLs forbidden)" }
      else if !(std.record.has_field "scope" c) || !(is_valid_vault_scope c.scope) then
        'Error { message = "mantle-home: credential scope must be \"shared\" or \"machine:<host>\" (\"user\" forbidden)" }
      else if !(std.record.has_field "artifact" c) || !(is_valid_vault_segment c.artifact) then
        'Error { message = "mantle-home: credential artifact must be a safe single segment ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ without '/' or '..'" }
      else if !(std.record.has_field "file" c) || !(is_valid_vault_segment c.file) then
        'Error { message = "mantle-home: credential file must be a safe single vault filename segment ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ without '/' or '..'" }
      else if !(std.record.has_field "unit" c) || !(is_valid_vault_unit c.unit) then
        'Error { message = "mantle-home: credential unit must match ^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}$ without '/', ':', or '..'" }
      else if std.record.has_field "runtime_rel_path" c && !(is_safe_rel_path c.runtime_rel_path) then
        'Error { message = "mantle-home: credential runtime_rel_path must be a clean relative path without leading '/' or '..' (<= 1024 bytes, <= 32 segments)" }
      else
        'Ok
  in
  let CredentialSpec = std.contract.from_validator _validate_credential_spec_impl in

  let _validate_enabled_user_units_impl = fun user_units enabled_map =>
    if !(std.is_record user_units) then
      'Error { message = "mantle-home: user_units must be a record" }
    else if !(std.is_record enabled_map) then
      'Error { message = "mantle-home: enabled_user_units must be a record mapping unit names to target arrays" }
    else
      let unit_name_errs =
        std.record.fields user_units
        |> std.array.flat_map (fun unit =>
          if is_valid_user_unit_name unit then
            []
          else
            ["mantle-home: user_units.'%{unit}' invalid user unit name (must match ^[A-Za-z0-9][A-Za-z0-9_@.-]{0,127}\\.(service|path|timer|socket|target)$ without '..', ':', or '/')"]
        )
      in
      let errs =
        unit_name_errs
        @ (
          std.record.to_array enabled_map
          |> std.array.flat_map (fun e =>
            let unit = e.field in
            let targets = e.value in
            if !(is_valid_user_unit_name unit) then
              ["mantle-home: enabled_user_units.'%{unit}' invalid user unit name (must match ^[A-Za-z0-9][A-Za-z0-9_@.-]{0,127}\\.(service|path|timer|socket|target)$ without '..', ':', or '/')"]
            else if !(std.record.has_field unit user_units) then
              ["mantle-home: enabled_user_units.'%{unit}' must reference a unit declared in user_units"]
            else if !(std.is_array targets) then
              ["mantle-home: enabled_user_units.'%{unit}' must be an array of systemd target names"]
            else if std.array.length targets == 0 then
              ["mantle-home: enabled_user_units.'%{unit}' must be a non-empty array of targets"]
            else if std.array.length targets > 8 then
              ["mantle-home: enabled_user_units.'%{unit}' exceeds maximum of 8 targets"]
            else
              let syntax_errs =
                targets
                |> std.array.flat_map (fun t =>
                  if is_valid_systemd_target_name t then
                    []
                  else
                    ["mantle-home: enabled_user_units.'%{unit}' invalid target '%{std.to_string t}' (must match ^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}\\.target$ without '..' or ':')"]
                )
              in
              let dup_targets =
                (
                  targets
                  |> std.array.fold_left
                    (fun acc t =>
                      if std.is_string t then
                        if std.record.has_field t acc.seen then
                          { seen = acc.seen, dups = acc.dups @ [t] }
                        else
                          { seen = std.record.insert t true acc.seen, dups = acc.dups }
                      else
                        acc
                    )
                    { seen = {}, dups = [] }
                ).dups
                |> std.array.map (fun d => "mantle-home: enabled_user_units.'%{unit}' duplicate target '%{d}'")
              in
              syntax_errs @ dup_targets
          )
        )
      in
      if std.array.length errs > 0 then
        'Error { message = std.string.join "; " errs }
      else
        'Ok
  in
  let _strict_ancestors = fun rel_path =>
    let parts = std.string.split "/" rel_path in
    let count = std.array.length parts in
    if count <= 1 then
      []
    else
      std.array.generate
        (fun idx => parts |> std.array.slice 0 (idx + 1) |> std.string.join "/")
        (count - 1)
  in
  let _validate_enabled_user_units_with_files_impl = fun user_units files_map enabled_map =>
    let base_check = _validate_enabled_user_units_impl user_units enabled_map in
    if base_check != 'Ok then
      base_check
    else if !(std.is_record files_map) then
      'Error { message = "mantle-home: files must be a record" }
    else
      let file_keys = std.record.fields files_map in
      let wants_paths =
        std.record.to_array enabled_map
        |> std.array.flat_map (fun e =>
          e.value |> std.array.map (fun t => ".config/systemd/user/%{t}.wants/%{e.field}")
        )
      in
      let overlap_errs =
        wants_paths
        |> std.array.flat_map (fun wp =>
          let wp_ancs = _strict_ancestors wp in
          file_keys
          |> std.array.flat_map (fun fk =>
            if fk == wp then
              ["mantle-home: files.'%{fk}' overlaps enabled_user_units wants symlink '%{wp}'"]
            else if std.array.elem fk wp_ancs || std.array.elem wp (_strict_ancestors fk) then
              ["mantle-home: files.'%{fk}' overlaps parent/child of enabled_user_units wants symlink '%{wp}'"]
            else
              []
          )
        )
      in
      if std.array.length overlap_errs > 0 then
        'Error { message = std.string.join "; " overlap_errs }
      else
        'Ok
  in
  let _validate_packages_with_files_impl = fun packages files_map =>
    if !(std.is_array packages) then
      'Error { message = "mantle-home: packages must be an array" }
    else if !(std.is_record files_map) then
      'Error { message = "mantle-home: files must be a record" }
    else if std.array.length packages == 0 then
      'Ok
    else
      let profile_path = ".local/share/mantle-home/profile" in
      let profile_ancs = _strict_ancestors profile_path in
      let overlap_errs =
        std.record.fields files_map
        |> std.array.flat_map (fun fk =>
          if fk == profile_path then
            ["mantle-home: files.'%{fk}' overlaps managed packages profile '%{profile_path}'"]
          else if std.array.elem fk profile_ancs || std.array.elem profile_path (_strict_ancestors fk) then
            ["mantle-home: files.'%{fk}' overlaps parent/child of managed packages profile '%{profile_path}'"]
          else
            []
        )
      in
      if std.array.length overlap_errs > 0 then
        'Error { message = std.string.join "; " overlap_errs }
      else
        'Ok
  in
  let _validate_systemd_user_dropin_path_impl = fun path =>
    if is_valid_systemd_user_dropin_path path then
      'Ok
    else
      'Error {
        message = "mantle-home: invalid systemd user unit drop-in path '%{std.to_string path}' (expected .config/systemd/user/<valid-unit>.d/<valid-name>.conf without '..', ':', or nested subdirs)",
      }
  in
  let _validate_files_systemd_dropins_impl = fun files_map =>
    if !(std.is_record files_map) then
      'Error { message = "mantle-home: files must be a record" }
    else
      let dropin_errs =
        std.record.fields files_map
        |> std.array.flat_map (fun fk =>
          if is_systemd_user_dropin_candidate fk && !(is_valid_systemd_user_dropin_path fk) then
            ["mantle-home: files.'%{fk}' invalid systemd user unit drop-in path (expected .config/systemd/user/<valid-unit>.d/<valid-name>.conf without '..', ':', or nested subdirs)"]
          else
            []
        )
      in
      if std.array.length dropin_errs > 0 then
        'Error { message = std.string.join "; " dropin_errs }
      else
        'Ok
  in
  let _validate_manifest_overlaps_impl = fun manifest =>
    if !(std.is_record manifest) then
      'Error { message = "mantle-home: manifest must be a record" }
    else
      let pkgs = if std.record.has_field "packages" manifest then manifest.packages else [] in
      let files_map = if std.record.has_field "files" manifest then manifest.files else {} in
      let user_units = if std.record.has_field "user_units" manifest then manifest.user_units else {} in
      let enabled_map = if std.record.has_field "enabled_user_units" manifest then manifest.enabled_user_units else {} in
      let wants_res = _validate_enabled_user_units_with_files_impl user_units files_map enabled_map in
      if wants_res != 'Ok then
        wants_res
      else
        let dropins_res = _validate_files_systemd_dropins_impl files_map in
        if dropins_res != 'Ok then
          dropins_res
        else
          _validate_packages_with_files_impl pkgs files_map
  in

  let _validate_settings_impl = fun cfg =>
    if !(std.is_record cfg) then
      'Error { message = "mantle-home: settings must be a record" }
    else
      let present_forbidden =
        forbidden_secret_fields
        |> std.array.filter (fun f => std.record.has_field f cfg)
      in
      if std.array.length present_forbidden > 0 then
        'Error { message = "mantle-home: rejects inline secret field(s): %{std.string.join ", " present_forbidden}" }
      else if std.record.has_field "aspen_vault_url" cfg then
        'Error { message = "mantle-home: HTTP aspen_vault_url is forbidden; use aspen_vault_iroh_transport_json / aspen_vault_iroh_addr (Iroh QUIC ALPN /onix/secrets/1)" }
      else if !(std.record.has_field "username" cfg) || !(is_unix_name cfg.username) then
        'Error { message = "mantle-home: username must be a valid Unix account name" }
      else if cfg.username == "root" then
        'Error { message = "mantle-home: username must be an unprivileged account (root forbidden)" }
      else if !(std.record.has_field "manifest_path" cfg) || !(is_valid_manifest_path cfg.manifest_path) then
        'Error { message = "mantle-home: manifest_path must be a clean absolute path rejecting '..', control chars, /tmp, and /var/tmp" }
      else if !(std.record.has_field "mantle_bin" cfg) || !(is_valid_mantle_bin cfg.mantle_bin) then
        'Error { message = "mantle-home: mantle_bin must be a safe absolute executable path rejecting '..', nix*, shells, and /tmp" }
      else if !(std.record.has_field "adopt_existing" cfg) || !(std.is_bool cfg.adopt_existing) then
        'Error { message = "mantle-home: adopt_existing must be a Bool" }
      else if !(std.record.has_field "skip_hooks" cfg) || !(std.is_bool cfg.skip_hooks) then
        'Error { message = "mantle-home: skip_hooks must be a Bool" }
      else if !(std.record.has_field "skip_credentials" cfg) || !(std.is_bool cfg.skip_credentials) then
        'Error { message = "mantle-home: skip_credentials must be a Bool" }
      else if !(std.record.has_field "after_units" cfg)
      || !(std.is_array cfg.after_units)
      || !(std.array.all is_valid_systemd_unit_name cfg.after_units) then
        'Error { message = "mantle-home: after_units must be an array of safe systemd unit names matching ^[A-Za-z0-9._@-]+\\.(service|target|mount|socket|path|timer)$" }
      else if !(std.record.has_field "extra_mounts" cfg)
      || !(std.is_array cfg.extra_mounts)
      || !(std.array.all is_valid_mount_path cfg.extra_mounts) then
        'Error { message = "mantle-home: extra_mounts must be an array of clean absolute paths without '..' or systemd metacharacters" }
      else if !(std.record.has_field "enable_doctor_timer" cfg) || !(std.is_bool cfg.enable_doctor_timer) then
        'Error { message = "mantle-home: enable_doctor_timer must be a Bool" }
      else if std.record.has_field "enable_session_service" cfg && !(std.is_bool cfg.enable_session_service) then
        'Error { message = "mantle-home: enable_session_service must be a Bool" }
      else if std.record.has_field "session_skip_credentials" cfg && !(std.is_bool cfg.session_skip_credentials) then
        'Error { message = "mantle-home: session_skip_credentials must be a Bool" }
      else if !(std.record.has_field "doctor_interval" cfg) || !(is_valid_doctor_interval cfg.doctor_interval) then
        'Error { message = "mantle-home: doctor_interval must match ^[1-9][0-9]*(s|sec|m|min|h|hr|d)$" }
      else if std.record.has_field "aspen_vault_iroh_transport_json" cfg
      && cfg.aspen_vault_iroh_transport_json != null
      && !(is_valid_manifest_path cfg.aspen_vault_iroh_transport_json) then
        'Error { message = "mantle-home: aspen_vault_iroh_transport_json must be null or a clean absolute path without '..', control chars, /tmp, /var/tmp, or /run/secrets" }
      else if std.record.has_field "aspen_vault_iroh_addr" cfg
      && !(is_valid_iroh_vault_addr cfg.aspen_vault_iroh_addr) then
        'Error { message = "mantle-home: aspen_vault_iroh_addr must match ^iroh://[0-9a-f]{64}@([0-9.]+|\\[[0-9a-fA-F:]+\\]):[1-9][0-9]{0,4}$ with port 1..=65535 (HTTP URLs forbidden)" }
      else if std.record.has_field "aspen_vault_iroh_key_file" cfg
      && !(is_valid_iroh_key_file cfg.aspen_vault_iroh_key_file) then
        'Error { message = "mantle-home: aspen_vault_iroh_key_file must be a clean absolute path outside /tmp, /var/tmp, /run/secrets, /nix/store, and /mantle/store" }
      else if std.record.has_field "user_profile_store_path" cfg
      && !(is_valid_user_profile_store_path cfg.user_profile_store_path) then
        'Error { message = "mantle-home: user_profile_store_path must be null or a top-level /(mantle|nix)/store/<32-char-hash>-<name> store path" }
      else if !(std.record.has_field "extra_system_packages" cfg)
      || !(std.is_array cfg.extra_system_packages)
      || !(std.array.all is_safe_package_key cfg.extra_system_packages) then
        'Error { message = "mantle-home: extra_system_packages must be an array of safe zero-Nix package keys (nix/nix-store forbidden)" }
      else
        'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  ({
    _validate_settings | not_exported = _validate_settings_impl,
    _validate_credential_spec | not_exported = _validate_credential_spec_impl,
    _validate_enabled_user_units | not_exported = _validate_enabled_user_units_impl,
    _validate_enabled_user_units_with_files | not_exported = _validate_enabled_user_units_with_files_impl,
    _validate_packages_with_files | not_exported = _validate_packages_with_files_impl,
    _validate_systemd_user_dropin_path | not_exported = _validate_systemd_user_dropin_path_impl,
    _validate_files_systemd_dropins | not_exported = _validate_files_systemd_dropins_impl,
    _validate_manifest_overlaps | not_exported = _validate_manifest_overlaps_impl,
    CredentialSpec | not_exported = CredentialSpec,
    SystemdTargetName | not_exported = SystemdTargetName,

    interface = {
      manifest = {
        name = "onix-core/mantle-home",
        description = "Native zero-Nix, zero-Home-Manager OnixOS home environment service invoking `mantle home apply` and periodic `mantle home doctor` directly over Iroh QUIC ALPN `/onix/secrets/1` without shell wrappers or HTTP.",
        categories = ["system", "home", "mantle", "onixos"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS systemd oneshot apply and periodic doctor units invoking `mantle home` directly.",
          },
        ],
      },
      packages = ["mantle-bin"],
      roles.host =
        {
          username
            | doc "Unprivileged Unix user receiving the Mantle home environment (root forbidden)."
            | UnprivilegedUnixName
            | default
            = "brittonr",
          manifest_path
            | doc "Clean absolute path to the `mantle.home-manifest.v1` JSON manifest (rejects '..', control chars, /tmp, /var/tmp)."
            | ManifestPath
            | default
            = "/etc/onix-desktop/home-manifest.json",
          mantle_bin
            | doc "Safe absolute path to the `mantle` binary (rejects '..', nix*, shells, Python, /tmp, /var/tmp)."
            | MantleBinPath
            | default
            = "/run/current-system/sw/bin/mantle",
          adopt_existing
            | doc "Pass `--adopt` to `mantle home apply` for clean cutover from Home Manager."
            | Bool
            | default
            = true,
          skip_hooks
            | doc "Pass `--skip-hooks` to boot-time `mantle home apply` so Wayland/Niri reactive reload hooks do not fail and roll back before a graphical session exists."
            | Bool
            | default
            = true,
          skip_credentials
            | doc "Pass `--skip-credentials` to boot-time `mantle home apply` when running before an interactive `/run/user/<uid>` tmpfs session exists."
            | Bool
            | default
            = false,
          after_units
            | doc "Additional safe systemd unit names appended to `Unit.After` on `mantle-home-<username>.service` (e.g. `home-manager-profile-<user>.service`, `home-manager-<user>.service`)."
            | Array SystemdUnitName
            | default
            = [],
          extra_mounts
            | doc "Additional clean absolute mount paths appended to RequiresMountsFor (always includes /home/<user>, /home/<user>/.config, /home/<user>/.local/state, /home/<user>/.cache, /home/<user>/.claude, /home/<user>/.gemini, /home/<user>/.omp, and /nix/store)."
            | Array MountPath
            | default
            = [],
          enable_doctor_timer
            | doc "Emit periodic `mantle-home-doctor-<username>.service` and `.timer` units."
            | Bool
            | default
            = true,
          enable_session_service
            | doc "Emit system-installed user unit `/etc/systemd/user/mantle-home-session-<username>.service` (`ConditionUser=<username>`, `PartOf=graphical-session-pre.target`, `Before=graphical-session.target`) + `.wants` link so interactive login flushes `pending_hooks`, `pending_units`, and (when `session_skip_credentials = false`) Iroh tmpfs credentials once `/run/user/<uid>` and user D-Bus are live."
            | Bool
            | default
            = false,
          session_skip_credentials
            | doc "Pass `--skip-credentials` to `mantle-home-session-<username>.service` (default true until a per-user Ed25519 key is enrolled in `aspen-vault.extra_peers` and provisioned so login activation still flushes `pending_units` and `pending_hooks` without aborting)."
            | Bool
            | default
            = true,
          doctor_interval
            | doc "Systemd OnUnitActiveSec duration for `mantle home doctor` (matches ^[1-9][0-9]*(s|sec|m|min|h|hr|d)$)."
            | DoctorInterval
            | default
            = "6h",
          aspen_vault_iroh_addr
            | doc "Optional explicit Aspen Vault Iroh QUIC endpoint (`iroh://<64-hex>@<ip>:<port>`) exported as ASPEN_VAULT_IROH_ADDR (HTTP URLs forbidden)."
            | IrohVaultAddr
            | optional,
          aspen_vault_iroh_transport_json
            | doc "Optional clean absolute path to Aspen Vault Iroh transport discovery JSON exported as ASPEN_VAULT_IROH_TRANSPORT_JSON (default null so mantle auto-discovers /run/aspen-vault/iroh-transport.json -> /etc/aspen-vault/iroh-transport.json)."
            | TransportJsonPath
            | default
            = null,
          aspen_vault_iroh_key_file
            | doc "Optional clean absolute path to Iroh client private key file wired via systemd `LoadCredential=iroh-key:<path>` and `ReadOnlyPaths=<path>` so systemd delivers it strictly via `%d/iroh-key` tmpfs."
            | IrohKeyFilePath
            | optional,
          extra_system_packages
            | doc "Optional catalog package keys merged into /run/current-system/sw/bin alongside Mantle home activation (forbids nix/nix-store)."
            | Array SafePackageKey
            | default
            = [],
          user_profile_store_path
            | doc "Optional top-level /(mantle|nix)/store/<hash>-<name> user profile tree linked declaratively at /etc/profiles/per-user/<username> when replacing home-manager-profiles."
            | default
            = null,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let cfg = args.settings | SettingsConsistent in
      let user_name = "%{cfg.username}" in
      let manifest_path = "%{cfg.manifest_path}" in
      let mantle_bin = "%{cfg.mantle_bin}" in
      let doctor_interval = "%{cfg.doctor_interval}" in
      let has_iroh_transport_json =
        std.record.has_field "aspen_vault_iroh_transport_json" cfg
        && cfg.aspen_vault_iroh_transport_json != null
      in
      let has_iroh_addr = std.record.has_field "aspen_vault_iroh_addr" cfg in
      let has_iroh_key = std.record.has_field "aspen_vault_iroh_key_file" cfg in
      let adopt_flag = if cfg.adopt_existing then "--adopt " else "" in
      let skip_hooks_flag = if cfg.skip_hooks then "--skip-hooks " else "" in
      let skip_credentials_flag = if cfg.skip_credentials then "--skip-credentials " else "" in
      let default_mounts =
        [
          "/home/%{user_name}",
          "/home/%{user_name}/.config",
          "/home/%{user_name}/.local/state",
          "/home/%{user_name}/.cache",
          "/home/%{user_name}/.claude",
          "/home/%{user_name}/.gemini",
          "/home/%{user_name}/.omp",
          "/nix/store",
        ]
        @ (
          if std.string.is_match "^/mantle/store/" mantle_bin
          || (
            std.record.has_field "user_profile_store_path" cfg
            && cfg.user_profile_store_path != null
            && std.string.is_match "^/mantle/store/" cfg.user_profile_store_path
          ) then
            ["/mantle/store"]
          else
            []
        )
      in
      let all_mounts = dedup (default_mounts @ cfg.extra_mounts) in
      let requires_mounts_for = std.string.join " " all_mounts in
      let apply_after = dedup (["local-fs.target", "aspen-vault.service"] @ cfg.after_units) in
      let iroh_env =
        (
          if has_iroh_transport_json then
            ["ASPEN_VAULT_IROH_TRANSPORT_JSON=%{cfg.aspen_vault_iroh_transport_json}"]
          else
            []
        )
        @ (
          if has_iroh_addr then
            ["ASPEN_VAULT_IROH_ADDR=%{cfg.aspen_vault_iroh_addr}"]
          else
            []
        )
      in
      let unit_env =
        [
          "HOME=/home/%{user_name}",
          "PATH=/etc/profiles/per-user/%{user_name}/bin:/run/current-system/sw/bin",
        ]
        @ iroh_env
      in
      let doctor_env =
        [
          "HOME=/home/%{user_name}",
          "PATH=/etc/profiles/per-user/%{user_name}/bin:/run/current-system/sw/bin",
          "XDG_RUNTIME_DIR=/run/user/%U",
        ]
        @ iroh_env
      in
      let iroh_key_service_fields =
        if has_iroh_key then
          let key_file = "%{cfg.aspen_vault_iroh_key_file}" in
          {
            LoadCredential = ["iroh-key:%{key_file}"],
            ReadOnlyPaths = [key_file],
          }
        else
          {}
      in
      let base_packages =
        if std.record.has_field "mantle-bin" args.package_paths then
          [args.package_paths."mantle-bin"]
        else
          []
      in
      let extra_host_packages =
        cfg.extra_system_packages
        |> std.array.map (fun name =>
          if std.record.has_field name args.package_paths then
            std.record.get name args.package_paths
          else
            "__onix_package:%{name}"
        )
      in
      let resolved_packages = dedup (base_packages @ extra_host_packages) in
      let apply_units = {
        "mantle-home-%{user_name}.service" = {
          sections = {
            Unit = {
              Description = "Apply Mantle declarative home environment for %{user_name}",
              After = apply_after,
              Wants = ["aspen-vault.service"],
              Before = "systemd-user-sessions.service",
              RequiresMountsFor = requires_mounts_for,
            },
            Service =
              {
                Type = "oneshot",
                RemainAfterExit = "yes",
                User = user_name,
                Environment = unit_env,
                ExecStart = "%{mantle_bin} home apply %{adopt_flag}%{skip_hooks_flag}%{skip_credentials_flag}--json %{manifest_path}",
                SyslogIdentifier = "mantle-home-%{user_name}",
                TimeoutStartSec = "120",
                X-StopIfChanged = "false",
              }
              & iroh_key_service_fields,
          },
          wanted_by = ["multi-user.target"],
        },
      }
      in
      let doctor_units =
        if cfg.enable_doctor_timer then
          {
            "mantle-home-doctor-%{user_name}.service" = {
              sections = {
                Unit = {
                  Description = "Verify Mantle home environment health for %{user_name}",
                  After = ["mantle-home-%{user_name}.service"],
                  RequiresMountsFor = requires_mounts_for,
                },
                Service =
                  {
                    Type = "oneshot",
                    User = user_name,
                    Environment = doctor_env,
                    ExecStart = "%{mantle_bin} home doctor --json",
                    SyslogIdentifier = "mantle-home-doctor-%{user_name}",
                  }
                  & iroh_key_service_fields,
              },
            },
            "mantle-home-doctor-%{user_name}.timer" = {
              sections = {
                Unit = {
                  Description = "Periodic Mantle home drift check for %{user_name}",
                },
                Timer = {
                  OnBootSec = "5m",
                  OnUnitActiveSec = doctor_interval,
                  Persistent = "true",
                },
              },
              wanted_by = ["timers.target"],
            },
          }
        else
          {}
      in
      let session_skip_credentials_flag =
        if cfg.session_skip_credentials then "--skip-credentials " else ""
      in
      let session_env =
        [
          "PATH=/home/%{user_name}/.local/share/mantle-home/profile/bin:/etc/profiles/per-user/%{user_name}/bin:/run/current-system/sw/bin",
        ]
        @ iroh_env
      in
      let session_user_units =
        if cfg.enable_session_service then
          {
            "mantle-home-session-%{user_name}.service" = {
              sections = {
                Unit = {
                  Description = "Apply Mantle declarative home environment in user session for %{user_name}",
                  ConditionUser = user_name,
                  PartOf = "graphical-session-pre.target",
                  Before = "graphical-session.target",
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "yes",
                  Environment = session_env,
                  ExecStart = "%{mantle_bin} home apply %{adopt_flag}%{session_skip_credentials_flag}--json %{manifest_path}",
                  SyslogIdentifier = "mantle-home-session-%{user_name}",
                  TimeoutStartSec = "120",
                },
              },
              wanted_by = ["graphical-session-pre.target"],
            },
          }
        else
          {}
      in
      let has_user_profile =
        std.record.has_field "user_profile_store_path" cfg
        && cfg.user_profile_store_path != null
      in
      let profile_files =
        if has_user_profile then
          {
            "profiles/per-user/%{user_name}".link = "%{cfg.user_profile_store_path}",
          }
        else
          {}
      in
      {
        output.host = {
          packages = resolved_packages,
          files = profile_files,
          units = apply_units & doctor_units,
          user_units = session_user_units,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_pkgs = {
        "mantle-bin" = "/nix/store/00000000000000000000000000000000-mantle-bin",
      }
      in
      let run_with_pkgs = fun overrides pkgs =>
        (
          impl (
            onix.testing.mock_args {
              service = "mantle-home",
              role_name = 'host,
              instance_name = "mantle-home",
              machine_name = "aspen3",
              settings = defaults & overrides,
              packages = pkgs,
            }
          )
        ).output.host
      in
      let default_out = (run_with_pkgs {} mock_pkgs) | onix.host.HostOutput in
      let no_adopt_no_doc =
        (
          run_with_pkgs
            {
              adopt_existing | force = false,
              skip_hooks | force = false,
              enable_doctor_timer | force = false,
            }
            mock_pkgs
        ) | onix.host.HostOutput
      in
      let iroh_full_out =
        (
          run_with_pkgs
            {
              skip_credentials | force = true,
              after_units | force = [
                "home-manager-profile-brittonr.service",
                "home-manager-brittonr.service",
              ],
              aspen_vault_iroh_transport_json | force = "/etc/aspen-vault/iroh-transport.json",
              aspen_vault_iroh_addr = "iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:8444",
              aspen_vault_iroh_key_file = "/var/lib/aspen-vault/client-iroh.key",
            }
            mock_pkgs
        ) | onix.host.HostOutput
      in
      let with_extra_pkgs_resolved =
        (
          run_with_pkgs
            { extra_system_packages | force = ["gawk"] }
            (mock_pkgs & { gawk = "/nix/store/00000000000000000000000000000000-gawk" })
        ) | onix.host.HostOutput
      in
      let session_svc_out =
        (
          run_with_pkgs
            {
              enable_session_service | force = true,
              mantle_bin | force = "/mantle/store/00000000000000000000000000000000-mantle-bin/bin/mantle",
            }
            mock_pkgs
        ) | onix.host.HostOutput
      in
      let session_svc_with_creds_out =
        (
          run_with_pkgs
            {
              enable_session_service | force = true,
              session_skip_credentials | force = false,
            }
            mock_pkgs
        ) | onix.host.HostOutput
      in
      let plain_cfg = {
        username = "brittonr",
        manifest_path = "/etc/onix-desktop/home-manifest.json",
        mantle_bin = "/run/current-system/sw/bin/mantle",
        adopt_existing = true,
        skip_hooks = true,
        skip_credentials = false,
        after_units = [],
        extra_mounts = [],
        enable_doctor_timer = true,
        doctor_interval = "6h",
        aspen_vault_iroh_transport_json = null,
        extra_system_packages = [],
      }
      in
      let valid_cred = {
        provider = "aspen-vault-iroh",
        scope = "machine:aspen3",
        artifact = "swarm-news-client",
        file = "swarm-news.key",
        unit = "swarm-news.service",
        runtime_rel_path = "swarm-news/swarm-news.key",
      }
      in
      let sample_user_units = {
        "noctalia-niri-sync.path" = "[Unit]\nDescription=watch\n",
        "onix-theme-seed.service" = "[Unit]\nDescription=seed\n",
      }
      in
      let has_nix_pkg = fun pkg_name =>
        pkg_name == "nix"
        || pkg_name == "nix-store"
        || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
      in
      [
        !(std.array.any has_nix_pkg interface.packages),
        default_out.packages == [mock_pkgs."mantle-bin"],
        default_out.files == {},
        default_out.units."mantle-home-brittonr.service".sections.Service.ExecStart
          == "/run/current-system/sw/bin/mantle home apply --adopt --skip-hooks --json /etc/onix-desktop/home-manifest.json",
        default_out.units."mantle-home-brittonr.service".sections.Service.Environment
          == [
            "HOME=/home/brittonr",
            "PATH=/etc/profiles/per-user/brittonr/bin:/run/current-system/sw/bin",
          ],
        default_out.units."mantle-home-brittonr.service".sections.Unit.RequiresMountsFor
          == "/home/brittonr /home/brittonr/.config /home/brittonr/.local/state /home/brittonr/.cache /home/brittonr/.claude /home/brittonr/.gemini /home/brittonr/.omp /nix/store",
        default_out.units."mantle-home-brittonr.service".wanted_by == ["multi-user.target"],
        default_out.units."mantle-home-doctor-brittonr.service".sections.Unit.RequiresMountsFor
          == "/home/brittonr /home/brittonr/.config /home/brittonr/.local/state /home/brittonr/.cache /home/brittonr/.claude /home/brittonr/.gemini /home/brittonr/.omp /nix/store",
        default_out.units."mantle-home-doctor-brittonr.service".sections.Service.Environment
          == [
            "HOME=/home/brittonr",
            "PATH=/etc/profiles/per-user/brittonr/bin:/run/current-system/sw/bin",
            "XDG_RUNTIME_DIR=/run/user/%U",
          ],
        default_out.units."mantle-home-doctor-brittonr.service".sections.Service.ExecStart
          == "/run/current-system/sw/bin/mantle home doctor --json",
        default_out.units."mantle-home-doctor-brittonr.timer".sections.Timer.OnUnitActiveSec == "6h",
        default_out.units."mantle-home-doctor-brittonr.timer".wanted_by == ["timers.target"],
        !(std.record.has_field "LoadCredential" default_out.units."mantle-home-brittonr.service".sections.Service),
        iroh_full_out.units."mantle-home-brittonr.service".sections.Service.ExecStart
          == "/run/current-system/sw/bin/mantle home apply --adopt --skip-hooks --skip-credentials --json /etc/onix-desktop/home-manifest.json",
        iroh_full_out.units."mantle-home-brittonr.service".sections.Unit.After
          == [
            "local-fs.target",
            "aspen-vault.service",
            "home-manager-profile-brittonr.service",
            "home-manager-brittonr.service",
          ],
        iroh_full_out.units."mantle-home-brittonr.service".sections.Service.LoadCredential
          == ["iroh-key:/var/lib/aspen-vault/client-iroh.key"],
        iroh_full_out.units."mantle-home-brittonr.service".sections.Service.ReadOnlyPaths
          == ["/var/lib/aspen-vault/client-iroh.key"],
        iroh_full_out.units."mantle-home-doctor-brittonr.service".sections.Service.LoadCredential
          == ["iroh-key:/var/lib/aspen-vault/client-iroh.key"],
        iroh_full_out.units."mantle-home-doctor-brittonr.service".sections.Service.ReadOnlyPaths
          == ["/var/lib/aspen-vault/client-iroh.key"],
        std.array.elem
          "ASPEN_VAULT_IROH_TRANSPORT_JSON=/etc/aspen-vault/iroh-transport.json"
          iroh_full_out.units."mantle-home-brittonr.service".sections.Service.Environment,
        std.array.elem
          "ASPEN_VAULT_IROH_ADDR=iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:8444"
          iroh_full_out.units."mantle-home-brittonr.service".sections.Service.Environment,
        std.array.elem
          "ASPEN_VAULT_IROH_ADDR=iroh://3e0e5afd9d07a21907ebe6e5701727c8258943026ada068d30295916186cf85b@192.168.1.132:8444"
          iroh_full_out.units."mantle-home-doctor-brittonr.service".sections.Service.Environment,
        no_adopt_no_doc.units."mantle-home-brittonr.service".sections.Service.ExecStart
          == "/run/current-system/sw/bin/mantle home apply --json /etc/onix-desktop/home-manifest.json",
        !(std.record.has_field "mantle-home-doctor-brittonr.service" no_adopt_no_doc.units),
        !(std.record.has_field "mantle-home-doctor-brittonr.timer" no_adopt_no_doc.units),
        with_extra_pkgs_resolved.packages
          == [mock_pkgs."mantle-bin", "/nix/store/00000000000000000000000000000000-gawk"],
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_ok (_validate_settings_impl (plain_cfg & { aspen_vault_iroh_transport_json | force = "/run/aspen-vault/iroh-transport.json" })),
        onix.testing.assert_error_contains (_validate_settings_impl (plain_cfg & { aspen_vault_url = "http://127.0.0.1:8443" })) "aspen_vault_url",
        onix.testing.assert_error_contains (_validate_settings_impl (plain_cfg & { aspen_vault_iroh_addr = "http://127.0.0.1:8443" })) "aspen_vault_iroh_addr",
        onix.testing.assert_error_contains (_validate_settings_impl (plain_cfg & { username | force = "root" })) "root forbidden",
        onix.testing.assert_error_contains (_validate_settings_impl (plain_cfg & { manifest_path | force = "/etc/../etc/shadow" })) "manifest_path",
        onix.testing.assert_error_contains (_validate_settings_impl (plain_cfg & { manifest_path | force = "/etc/%n/home.json" })) "manifest_path",
        onix.testing.assert_error_contains (_validate_settings_impl (plain_cfg & { mantle_bin | force = "/run/current-system/sw/bin/nix" })) "mantle_bin",
        onix.testing.assert_error_contains (_validate_settings_impl (plain_cfg & { doctor_interval | force = "1w" })) "doctor_interval",
        onix.testing.assert_error_contains (_validate_settings_impl (plain_cfg & { extra_system_packages | force = ["nix"] })) "extra_system_packages",
        onix.testing.assert_ok (_validate_settings_impl (plain_cfg & { user_profile_store_path | force = "/mantle/store/5a6w1l4q79l7kffy7axjf4rl2dxiiqlc-user-environment" })),
        onix.testing.assert_error_contains (_validate_settings_impl (plain_cfg & { user_profile_store_path | force = "/tmp/evil" })) "user_profile_store_path",
        onix.testing.assert_error_contains (_validate_settings_impl (plain_cfg & { user_profile_store_path | force = "/mantle/store/../etc/passwd" })) "user_profile_store_path",
        (run_with_pkgs { user_profile_store_path | force = "/mantle/store/5a6w1l4q79l7kffy7axjf4rl2dxiiqlc-user-environment" } mock_pkgs).files."profiles/per-user/brittonr".link
          == "/mantle/store/5a6w1l4q79l7kffy7axjf4rl2dxiiqlc-user-environment",
        onix.testing.assert_ok (_validate_credential_spec_impl valid_cred),
        onix.testing.assert_error_contains (_validate_credential_spec_impl (valid_cred & { provider | force = "aspen-vault-socket" })) "aspen-vault-iroh",
        onix.testing.assert_error_contains (_validate_credential_spec_impl (valid_cred & { scope | force = "user" })) "scope",
        onix.testing.assert_ok (
          _validate_enabled_user_units_impl
            sample_user_units
            {
              "noctalia-niri-sync.path" = ["default.target"],
              "onix-theme-seed.service" = ["graphical-session-pre.target"],
            }
        ),
        onix.testing.assert_error_contains
          (_validate_enabled_user_units_impl sample_user_units { "missing.service" = ["default.target"] })
          "declared in user_units",
        onix.testing.assert_error_contains
          (_validate_enabled_user_units_impl sample_user_units { "noctalia-niri-sync.path" = [] })
          "non-empty",
        onix.testing.assert_error_contains
          (_validate_enabled_user_units_impl sample_user_units { "noctalia-niri-sync.path" = ["bad:foo.target"] })
          "invalid target",
        onix.testing.assert_error_contains
          (_validate_enabled_user_units_impl sample_user_units { "noctalia-niri-sync.path" = ["default.target", "default.target"] })
          "duplicate target",
        onix.testing.assert_error_contains
          (
            _validate_enabled_user_units_with_files_impl
              sample_user_units
              { ".config/systemd/user/default.target.wants/noctalia-niri-sync.path" = { mode = "immutable", content = "x" } }
              { "noctalia-niri-sync.path" = ["default.target"] }
          )
          "overlaps enabled_user_units wants symlink",
        # LOW-A: .local/share/mantle-home/profile overlap parity when packages is non-empty
        onix.testing.assert_ok (
          _validate_packages_with_files_impl
            []
            { ".local/share/mantle-home/profile" = { mode = "immutable", content = "x" } }
        ),
        onix.testing.assert_error_contains
          (
            _validate_packages_with_files_impl
              ["/mantle/store/aaa-niri"]
              { ".local/share/mantle-home/profile" = { mode = "immutable", content = "x" } }
          )
          "overlaps managed packages profile",
        onix.testing.assert_error_contains
          (
            _validate_packages_with_files_impl
              ["/mantle/store/aaa-niri"]
              { ".local/share/mantle-home" = { mode = "immutable", content = "x" } }
          )
          "overlaps parent/child of managed packages profile",
        onix.testing.assert_error_contains
          (
            _validate_packages_with_files_impl
              ["/mantle/store/aaa-niri"]
              { ".local/share/mantle-home/profile/bin/niri" = { mode = "immutable", content = "x" } }
          )
          "overlaps parent/child of managed packages profile",
        # Phase 1: enable_session_service (parameterized per-user + session_skip_credentials) + Phase 2: /mantle/store mantle_bin support
        default_out.user_units == {},
        std.record.has_field "mantle-home-session-brittonr.service" session_svc_out.user_units,
        session_svc_out.user_units."mantle-home-session-brittonr.service".sections.Unit.ConditionUser == "brittonr",
        session_svc_out.user_units."mantle-home-session-brittonr.service".sections.Unit.PartOf == "graphical-session-pre.target",
        session_svc_out.user_units."mantle-home-session-brittonr.service".sections.Unit.Before == "graphical-session.target",
        session_svc_out.user_units."mantle-home-session-brittonr.service".wanted_by == ["graphical-session-pre.target"],
        session_svc_out.user_units."mantle-home-session-brittonr.service".sections.Service.Environment
          == [
            "PATH=/home/brittonr/.local/share/mantle-home/profile/bin:/etc/profiles/per-user/brittonr/bin:/run/current-system/sw/bin",
          ],
        session_svc_out.user_units."mantle-home-session-brittonr.service".sections.Service.ExecStart
          == "/mantle/store/00000000000000000000000000000000-mantle-bin/bin/mantle home apply --adopt --skip-credentials --json /etc/onix-desktop/home-manifest.json",
        session_svc_with_creds_out.user_units."mantle-home-session-brittonr.service".sections.Service.ExecStart
          == "/run/current-system/sw/bin/mantle home apply --adopt --json /etc/onix-desktop/home-manifest.json",
        std.string.contains "/mantle/store" session_svc_out.units."mantle-home-brittonr.service".sections.Unit.RequiresMountsFor,
        # Systemd user unit drop-in parity (.config/systemd/user/<valid-unit>.d/<valid-name>.conf)
        onix.testing.assert_ok (_validate_systemd_user_dropin_path_impl ".config/systemd/user/graphical-session.target.d/50-ssh-clipboard.conf"),
        onix.testing.assert_ok (_validate_systemd_user_dropin_path_impl ".config/systemd/user/ssh-clipboard.service.d/50-onix-session.conf"),
        onix.testing.assert_error_contains
          (_validate_systemd_user_dropin_path_impl ".config/systemd/user/bad.mount.d/50.conf")
          "invalid systemd user unit drop-in path",
        onix.testing.assert_error_contains
          (_validate_systemd_user_dropin_path_impl ".config/systemd/user/ssh-clipboard.service.d/sub/50.conf")
          "invalid systemd user unit drop-in path",
        onix.testing.assert_error_contains
          (_validate_systemd_user_dropin_path_impl ".config/systemd/user/ssh-clipboard.service.d/../evil.conf")
          "invalid systemd user unit drop-in path",
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
