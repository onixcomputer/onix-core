# Native Zero-Nix, Zero-Home-Manager OnixOS `systemd-host` Desktop Service Module.
#
# Publishes the pure-Nickel desktop single sources of truth directly onto OnixOS
# hosts without Nix expressions, Home Manager, or POSIX shell scripts:
#   - `/etc/onix/cockpit-manifest.json`   (serialized `onix-cockpit.ncl`: 7 categories, 52 actions)
#   - `/etc/onix/niri-keybinds.json`      (serialized `niri-keybinds.ncl`: 19 groups, 129 bindings)
#   - `/etc/onix/design-tokens.json`      (serialized `design-tokens.ncl`: 11 WCAG-verified packs)
#   - `/etc/onix-desktop/home-manifest.json` (valid `mantle.home-manifest.v1` projection for `session_user`)
#   - `noctalia-niri-sync.path` & `noctalia-niri-sync.service` user units
#     (`ConditionEnvironment=NIRI_SOCKET`, watching `%h/.config/niri/noctalia.kdl`)
#   - `onix-theme-seed.service` user unit (oneshot seeding active theme files on `graphical-session-pre.target`)
#
# Zero Nix packages, zero bash/Python scripts, zero `..` path escapes.
fun onix =>
  let design_tokens = import "../../inventory/home-profiles/brittonr/base/design-tokens.ncl" in
  let cockpit_manifest = import "../../inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl" in
  let niri_keybinds = import "../../inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl" in
  let desktop_manifest = import "../../modules/onix-desktop/onix-desktop.ncl" in
  let shell_config = import "../../inventory/home-profiles/brittonr/base/shell-config.ncl" in
  let window_rules = import "../../inventory/home-profiles/brittonr/base/window-rules.ncl" in
  let apps = import "../../inventory/home-profiles/brittonr/base/apps.ncl" in
  let keymap = import "../../inventory/home-profiles/brittonr/base/keymap.ncl" in

  let valid_host_profiles = ["aspen3", "britton-desktop"] in
  let valid_pack_ids = design_tokens.packOrder in

  let has_ctrl = fun s =>
    std.string.is_match "[\\x00-\\x1f\\x7f]" s
  in
  let is_non_empty_no_ctrl = fun v =>
    std.is_string v && std.string.length v > 0 && !(has_ctrl v)
  in
  let is_unix_name = fun v =>
    std.is_string v && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  in
  let is_unprivileged_unix_name = fun v =>
    is_unix_name v && v != "root"
  in
  let is_valid_pack_id = fun v =>
    std.is_string v && std.array.elem v valid_pack_ids
  in
  let is_valid_host_profile = fun v =>
    std.is_string v && std.array.elem v valid_host_profiles
  in
  let is_safe_rel_path = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(has_ctrl v)
    && std.string.substring 0 1 v != "/"
    && !(std.string.contains "//" v)
    && !(std.string.contains "\\" v)
    && (
      std.string.split "/" v
      |> std.array.all (fun seg => seg != "" && seg != "." && seg != "..")
    )
  in
  let is_clean_abs_path = fun v =>
    std.is_string v
    && std.string.length v > 1
    && !(has_ctrl v)
    && std.string.substring 0 1 v == "/"
    && !(std.string.contains "//" v)
    && !(std.string.contains "\\" v)
    && (
      let rest = std.string.substring 1 (std.string.length v) v in
      std.string.split "/" rest
      |> std.array.all (fun seg => seg != "" && seg != "." && seg != "..")
    )
  in
  let is_store_path = fun v =>
    std.is_string v
    && !(has_ctrl v)
    && !(std.string.contains "//" v)
    && !(std.string.contains ".." v)
    && (
      std.string.is_match "^/mantle/store/[A-Za-z0-9._+-]+(/[A-Za-z0-9._+@-]+)*$" v
      || std.string.is_match "^/nix/store/[A-Za-z0-9._+-]+(/[A-Za-z0-9._+@-]+)*$" v
    )
  in
  let is_package_placeholder = fun v =>
    std.is_string v
    && std.string.is_match "^__onix_package:[A-Za-z0-9][A-Za-z0-9._+-]*$" v
    && !(std.string.contains ".." v)
  in
  let is_valid_permissions = fun v =>
    (std.is_string v && std.string.is_match "^0[0-7]{3}$" v && v != "0000")
    || (std.is_number v && v % 1 == 0 && v >= 1 && v <= 511)
  in
  let is_blake3_hex = fun v =>
    std.is_string v && std.string.is_match "^[0-9a-f]{64}$" v
  in
  let is_valid_runtime_rel_path = fun v =>
    is_safe_rel_path v
    && std.string.length v <= 1024
    && std.array.length (std.string.split "/" v) <= 32
  in
  let is_valid_user_unit_name = fun v =>
    std.is_string v
    && std.string.length v > 0
    && std.string.length v <= 128
    && !(has_ctrl v)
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
    && !(std.string.is_match "\\s" v)
    && !(std.string.contains ".." v)
    && !(std.string.contains ":" v)
    && !(std.string.contains "/" v)
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}\\.target$" v
  in
  let is_safe_token = fun v =>
    std.is_string v
    && std.string.length v > 0
    && !(has_ctrl v)
    && !(std.string.is_match "^-" v)
    && !(std.string.contains ".." v)
    && std.string.is_match "^[A-Za-z0-9_][A-Za-z0-9._-]*$" v
  in
  let is_valid_vault_scope = fun v =>
    std.is_string v
    && !(has_ctrl v)
    && !(std.string.is_match "\\s" v)
    && !(std.string.contains ".." v)
    && (
      v == "shared"
      || std.string.is_match "^machine:[A-Za-z0-9][A-Za-z0-9._-]{0,63}$" v
    )
  in
  let is_valid_vault_segment = fun v =>
    std.is_string v
    && !(has_ctrl v)
    && !(std.string.is_match "\\s" v)
    && !(std.string.contains "/" v)
    && !(std.string.contains ".." v)
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$" v
  in
  let is_valid_vault_unit = fun v =>
    std.is_string v
    && !(has_ctrl v)
    && !(std.string.is_match "\\s" v)
    && !(std.string.contains "/" v)
    && !(std.string.contains ".." v)
    && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}$" v
  in
  let is_shell_exec = fun tok =>
    std.is_string tok && std.string.is_match "(?i)(^|/)(sh|bash|dash|zsh|ash|ksh|csh|tcsh)$" tok
  in
  let is_multicall_exec = fun tok =>
    std.is_string tok && std.string.is_match "(?i)(^|/)(busybox|toybox)$" tok
  in
  let is_env_exec = fun tok =>
    std.is_string tok && std.string.is_match "(?i)(^|/)env$" tok
  in
  let is_env_split_flag = fun tok =>
    std.is_string tok && std.string.is_match "^(-S|--split-string(=|$))" tok
  in
  let is_shell_c_flag = fun tok =>
    std.is_string tok
    && (
      std.string.is_match "^-[A-Za-z0-9]*c[A-Za-z0-9]*$" tok
      || std.string.is_match "^--command(=|$)" tok
    )
  in
  let is_safe_reload_argv = fun argv =>
    if !(std.is_array argv) || std.array.length argv == 0 then
      false
    else if !(std.array.all is_non_empty_no_ctrl argv) then
      false
    else
      let scan =
        std.array.fold_left
          (fun acc tok =>
            let tok_is_shell = is_shell_exec tok in
            let tok_is_multicall = is_multicall_exec tok in
            let tok_is_env = is_env_exec tok in
            {
              seen_shell = acc.seen_shell || tok_is_shell,
              seen_multicall = acc.seen_multicall || tok_is_multicall,
              seen_env = acc.seen_env || tok_is_env,
              bad =
                acc.bad
                || (acc.seen_shell && is_shell_c_flag tok)
                || (acc.seen_multicall && tok_is_shell)
                || (
                  acc.seen_env
                  && (tok_is_shell || tok_is_multicall || tok_is_env || is_env_split_flag tok)
                ),
            }
          )
          { seen_shell = false, seen_multicall = false, seen_env = false, bad = false }
          argv
      in
      let first_tok = std.array.first argv in
      let has_env_target =
        if is_env_exec first_tok then
          std.array.slice 1 (std.array.length argv) argv
          |> std.array.any (fun tok => !(std.string.is_match "^-" tok) && !(std.string.contains "=" tok))
        else
          true
      in
      !(scan.bad)
      && !(is_shell_exec first_tok)
      && !(is_multicall_exec first_tok)
      && has_env_target
  in

  let strict_ancestors = fun rel_path =>
    let parts = std.string.split "/" rel_path in
    let count = std.array.length parts in
    if count <= 1 then
      []
    else
      std.array.generate
        (fun idx =>
          parts
          |> std.array.slice 0 (idx + 1)
          |> std.string.join "/"
        )
        (count - 1)
  in
  let find_path_overlaps = fun paths =>
    let exact_check =
      std.array.fold_left
        (fun acc p =>
          if std.record.has_field p acc.seen then
            { seen = acc.seen, dups = acc.dups @ [p] }
          else
            { seen = std.record.insert p true acc.seen, dups = acc.dups }
        )
        { seen = {}, dups = [] }
        paths
    in
    let ancestor_map =
      std.array.fold_left
        (fun acc p =>
          std.array.fold_left
            (fun m anc => if std.record.has_field anc m then m else std.record.insert anc true m)
            acc
            (strict_ancestors p)
        )
        {}
        paths
    in
    let parent_child = std.array.filter (fun p => std.record.has_field p ancestor_map) paths in
    (std.array.map (fun d => "duplicate managed path '%{d}'") exact_check.dups)
    @ (std.array.map (fun pc => "overlapping parent/child managed path '%{pc}'") parent_child)
  in

  let ValidPackId = std.contract.from_predicate is_valid_pack_id in
  let HostProfile = std.contract.from_predicate is_valid_host_profile in
  let SessionUser = std.contract.from_predicate is_unprivileged_unix_name in
  let VaultCredentialScope = std.contract.from_predicate is_valid_vault_scope in

  let _validate_settings_impl = fun cfg =>
    if !(std.is_record cfg) then
      'Error { message = "onix-desktop: settings must be a record" }
    else if !(is_unix_name cfg.session_user) then
      'Error { message = "onix-desktop: session_user must be a valid Unix account name" }
    else if cfg.session_user == "root" then
      'Error { message = "onix-desktop: session_user must be an unprivileged account (root forbidden)" }
    else if !(is_valid_pack_id cfg.default_pack) then
      'Error { message = "onix-desktop: default_pack must be one of the 11 packs declared in design-tokens.ncl" }
    else if !(is_valid_host_profile cfg.host_profile) then
      'Error { message = "onix-desktop: host_profile must be 'aspen3' or 'britton-desktop'" }
    else if !(std.is_bool cfg.enable_theme_seed) then
      'Error { message = "onix-desktop: enable_theme_seed must be a Bool" }
    else if !(std.is_bool cfg.enable_noctalia_sync) then
      'Error { message = "onix-desktop: enable_noctalia_sync must be a Bool" }
    else if std.record.has_field "vault_credential_scope" cfg
    && !(is_valid_vault_scope cfg.vault_credential_scope) then
      'Error { message = "onix-desktop: vault_credential_scope must be 'shared' or 'machine:<peer-slug>' ('user' forbidden)" }
    else
      'Ok
  in
  let SettingsConsistent = std.contract.from_validator _validate_settings_impl in

  # Standalone validator for `mantle.home-manifest.v1` payloads (mirrors `mantle-home-core`).
  let allowed_manifest_keys = [
    "schema",
    "version",
    "user",
    "home_dir",
    "packages",
    "files",
    "user_units",
    "enabled_user_units",
    "credentials",
    "reload_hooks",
    "preflight_workflow",
  ]
  in
  let allowed_file_keys = [
    "mode",
    "source_path",
    "content",
    "permissions",
    "reload_hook",
    "blake3",
  ]
  in
  let allowed_cred_keys = ["provider", "unit", "scope", "artifact", "file", "runtime_rel_path"] in
  let allowed_modes = ["immutable", "reactive", "seeded"] in

  let is_valid_systemd_user_dropin_path = fun v =>
    if !(is_safe_rel_path v) || std.string.is_match "\\s" v then
      false
    else
      let segs = std.string.split "/" v in
      if std.array.length segs != 5 then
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

  let _validate_home_manifest_impl = fun m =>
    if !(std.is_record m) then
      'Error { message = "home-manifest: expected a record" }
    else
      let unknown_top =
        std.record.fields m
        |> std.array.filter (fun k => !(std.array.elem k allowed_manifest_keys))
      in
      if std.array.length unknown_top > 0 then
        'Error { message = "home-manifest: unknown top-level field(s): %{std.string.join ", " unknown_top}" }
      else if !(std.record.has_field "schema" m) || m.schema != "mantle.home-manifest.v1" then
        'Error { message = "home-manifest: schema must be 'mantle.home-manifest.v1'" }
      else if !(std.record.has_field "version" m) || m.version != 1 then
        'Error { message = "home-manifest: version must be 1" }
      else if !(std.record.has_field "user" m) || !(is_unprivileged_unix_name m.user) then
        'Error { message = "home-manifest: user must be an unprivileged Unix account name" }
      else if std.record.has_field "home_dir" m && !(is_clean_abs_path m.home_dir) then
        'Error { message = "home-manifest: home_dir must be a clean absolute path without '..'" }
      else if std.record.has_field "preflight_workflow" m
      && (!(is_safe_rel_path m.preflight_workflow) || !(std.string.is_match "\\.ncl$" m.preflight_workflow)) then
        'Error { message = "home-manifest: preflight_workflow must be a clean relative .ncl path" }
      else
        let pkgs = if std.record.has_field "packages" m then m.packages else [] in
        let files_map = if std.record.has_field "files" m then m.files else {} in
        let units_map = if std.record.has_field "user_units" m then m.user_units else {} in
        let enabled_units_map = if std.record.has_field "enabled_user_units" m then m.enabled_user_units else {} in
        let creds_map = if std.record.has_field "credentials" m then m.credentials else {} in
        let hooks_map = if std.record.has_field "reload_hooks" m then m.reload_hooks else {} in
        if !(std.is_array pkgs) then
          'Error { message = "home-manifest: packages must be an array" }
        else if !(std.is_record files_map) then
          'Error { message = "home-manifest: files must be a record" }
        else if !(std.is_record units_map) then
          'Error { message = "home-manifest: user_units must be a record" }
        else if !(std.is_record enabled_units_map) then
          'Error { message = "home-manifest: enabled_user_units must be a record" }
        else if !(std.is_record creds_map) then
          'Error { message = "home-manifest: credentials must be a record" }
        else if !(std.is_record hooks_map) then
          'Error { message = "home-manifest: reload_hooks must be a record" }
        else
          let pkg_errs =
            pkgs
            |> std.array.flat_map (fun pkg =>
              if std.is_string pkg then
                if is_store_path pkg then [] else ["packages: invalid store path '%{pkg}'"]
              else if std.is_record pkg then
                let bad_keys =
                  std.record.fields pkg
                  |> std.array.filter (fun k => k != "name" && k != "store_path")
                in
                if std.array.length bad_keys > 0 then
                  ["packages: unknown key(s): %{std.string.join ", " bad_keys}"]
                else if !(std.record.has_field "name" pkg) || !(is_safe_token pkg.name) then
                  ["packages: invalid package name"]
                else if !(std.record.has_field "store_path" pkg) || !(is_store_path pkg.store_path) then
                  ["packages: invalid store_path for '%{pkg.name}'"]
                else
                  []
              else
                ["packages: entry must be store path string or { name, store_path }"]
            )
          in
          let dup_pkg_errs =
            (
              pkgs
              |> std.array.fold_left
                (fun acc pkg =>
                  if std.is_record pkg && std.record.has_field "name" pkg && is_safe_token pkg.name then
                    if std.record.has_field pkg.name acc.seen then
                      { seen = acc.seen, dups = acc.dups @ [pkg.name] }
                    else
                      { seen = std.record.insert pkg.name true acc.seen, dups = acc.dups }
                  else
                    acc
                )
                { seen = {}, dups = [] }
            ).dups
            |> std.array.map (fun d => "packages: duplicate package name '%{d}'")
          in
          let hook_keys = std.record.fields hooks_map in
          let hook_errs =
            std.record.to_array hooks_map
            |> std.array.flat_map (fun e =>
              if !(is_safe_token e.field) then
                ["reload_hooks: invalid hook name '%{e.field}'"]
              else if !(is_safe_reload_argv e.value) then
                ["reload_hooks.'%{e.field}': argv must be non-empty non-shell vector (sh -c/bash -c forbidden)"]
              else
                []
            )
          in
          let file_errs =
            std.record.to_array files_map
            |> std.array.flat_map (fun e =>
              let path = e.field in
              let f = e.value in
              if !(is_safe_rel_path path) then
                ["files.'%{path}': target must be a clean relative path without leading '/' or '..'"]
              else if is_systemd_user_dropin_candidate path && !(is_valid_systemd_user_dropin_path path) then
                ["files.'%{path}': invalid systemd user unit drop-in path (expected .config/systemd/user/<valid-unit>.d/<valid-name>.conf without '..', ':', or nested subdirs)"]
              else if !(std.is_record f) then
                ["files.'%{path}': entry must be a record"]
              else
                let bad_keys =
                  std.record.fields f
                  |> std.array.filter (fun k => !(std.array.elem k allowed_file_keys))
                in
                let has_src = std.record.has_field "source_path" f in
                let has_content = std.record.has_field "content" f in
                if std.array.length bad_keys > 0 then
                  ["files.'%{path}': unknown field(s): %{std.string.join ", " bad_keys}"]
                else if !(std.record.has_field "mode" f) || !(std.is_string f.mode) || !(std.array.elem f.mode allowed_modes) then
                  ["files.'%{path}': mode must be immutable, reactive, or seeded"]
                else if has_src == has_content then
                  ["files.'%{path}': must specify exactly one of source_path or content"]
                else if has_src && !(is_store_path f.source_path) then
                  ["files.'%{path}': source_path must be a valid /mantle/store/... or /nix/store/... path"]
                else if has_content && !(std.is_string f.content) then
                  ["files.'%{path}': content must be a string"]
                else if std.record.has_field "permissions" f && !(is_valid_permissions f.permissions) then
                  ["files.'%{path}': invalid permissions (must be 0001..=0777 octal string or 1..=511 int)"]
                else if std.record.has_field "blake3" f && !(is_blake3_hex f.blake3) then
                  ["files.'%{path}': blake3 must be 64 lowercase hex chars"]
                else if std.record.has_field "reload_hook" f && f.mode != "reactive" then
                  ["files.'%{path}': reload_hook is only allowed on reactive files"]
                else if std.record.has_field "reload_hook" f
                && (!(std.is_string f.reload_hook) || !(std.array.elem f.reload_hook hook_keys)) then
                  ["files.'%{path}': unknown reload_hook '%{std.to_string f.reload_hook}'"]
                else
                  []
            )
          in
          let unit_errs =
            std.record.to_array units_map
            |> std.array.flat_map (fun e =>
              if !(is_valid_user_unit_name e.field) then
                ["user_units.'%{e.field}': unit name must match *.service, *.path, *.timer, *.socket, or *.target"]
              else if !(std.is_string e.value)
              || std.string.length (std.string.trim e.value) == 0
              || std.string.contains "\u{0000}" e.value then
                ["user_units.'%{e.field}': unit text must be a non-empty NUL-free string"]
              else
                []
            )
          in
          let enabled_unit_errs =
            std.record.to_array enabled_units_map
            |> std.array.flat_map (fun e =>
              let unit = e.field in
              let targets = e.value in
              if !(std.record.has_field unit units_map) then
                ["enabled_user_units.'%{unit}': unit is not declared in user_units"]
              else if !(std.is_array targets) then
                ["enabled_user_units.'%{unit}': targets must be an array"]
              else if std.array.length targets == 0 then
                ["enabled_user_units.'%{unit}': targets must be non-empty"]
              else if std.array.length targets > 8 then
                ["enabled_user_units.'%{unit}': exceeds maximum of 8 targets"]
              else
                let syntax_errs =
                  targets
                  |> std.array.flat_map (fun t =>
                    if is_valid_systemd_target_name t then
                      []
                    else
                      ["enabled_user_units.'%{unit}': invalid target '%{std.to_string t}' (must match ^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}\\.target$ without '..' or ':')"]
                  )
                in
                let dup_errs =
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
                  |> std.array.map (fun d => "enabled_user_units.'%{unit}': duplicate target '%{d}'")
                in
                syntax_errs @ dup_errs
            )
          in
          let cred_errs =
            std.record.to_array creds_map
            |> std.array.flat_map (fun e =>
              let c = e.value in
              if !(is_safe_token e.field) then
                ["credentials.'%{e.field}': invalid credential id"]
              else if !(std.is_record c) then
                ["credentials.'%{e.field}': entry must be a record"]
              else
                let bad_keys =
                  std.record.fields c
                  |> std.array.filter (fun k => !(std.array.elem k allowed_cred_keys))
                in
                if std.array.length bad_keys > 0 then
                  ["credentials.'%{e.field}': unknown field(s): %{std.string.join ", " bad_keys}"]
                else if !(std.record.has_field "provider" c) || c.provider != "aspen-vault-iroh" then
                  ["credentials.'%{e.field}': provider must be 'aspen-vault-iroh' (aspen-vault-socket and HTTP forbidden)"]
                else if !(std.record.has_field "unit" c) || !(is_valid_vault_unit c.unit) then
                  ["credentials.'%{e.field}': unit must match ^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}$ without '/', ':', or '..'"]
                else if !(std.record.has_field "scope" c) || !(is_valid_vault_scope c.scope) then
                  ["credentials.'%{e.field}': scope must be 'shared' or 'machine:<host>' ('user' forbidden)"]
                else if !(std.record.has_field "artifact" c) || !(is_valid_vault_segment c.artifact) then
                  ["credentials.'%{e.field}': artifact must be a safe single segment without '/' or '..'"]
                else if !(std.record.has_field "file" c) || !(is_valid_vault_segment c.file) then
                  ["credentials.'%{e.field}': file must be a safe single vault filename segment without '/' or '..'"]
                else if std.record.has_field "runtime_rel_path" c && !(is_valid_runtime_rel_path c.runtime_rel_path) then
                  ["credentials.'%{e.field}': runtime_rel_path must be a clean relative path without leading '/' or '..' (<= 1024 bytes, <= 32 segments)"]
                else
                  []
            )
          in
          let wants_paths =
            std.record.to_array enabled_units_map
            |> std.array.flat_map (fun e =>
              if std.is_array e.value then
                e.value
                |> std.array.filter is_valid_systemd_target_name
                |> std.array.map (fun t => ".config/systemd/user/%{t}.wants/%{e.field}")
              else
                []
            )
          in
          let profile_paths =
            if std.array.length pkgs > 0 then
              [".local/share/mantle-home/profile"]
            else
              []
          in
          let all_home_paths =
            (std.record.fields files_map)
            @ (std.record.fields units_map |> std.array.map (fun u => ".config/systemd/user/%{u}"))
            @ wants_paths
            @ profile_paths
          in
          let cred_runtime_paths =
            std.record.values creds_map
            |> std.array.filter_map (fun c =>
              if std.is_record c then
                if std.record.has_field "runtime_rel_path" c && is_valid_runtime_rel_path c.runtime_rel_path then
                  'Some c.runtime_rel_path
                else if std.record.has_field "artifact" c
                && is_valid_vault_segment c.artifact
                && std.record.has_field "file" c
                && is_valid_vault_segment c.file then
                  'Some "%{c.artifact}/%{c.file}"
                else
                  'None
              else
                'None
            )
          in
          let overlap_errs = (find_path_overlaps all_home_paths) @ (find_path_overlaps cred_runtime_paths) in
          let all_errs = pkg_errs @ dup_pkg_errs @ hook_errs @ file_errs @ unit_errs @ enabled_unit_errs @ cred_errs @ overlap_errs in
          if std.array.length all_errs > 0 then
            'Error { message = std.string.join "; " all_errs }
          else
            'Ok
  in
  let HomeManifestValid = std.contract.from_validator _validate_home_manifest_impl in

  # --- Pure-Nickel rendering helpers derived dynamically from the 3 SSOTs ---
  let no_hash = fun hex => std.string.substring 1 (std.string.length hex) hex in
  let kdl_quote = fun s =>
    let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
    "\"%{escaped}\""
  in
  let terminal_cmd = desktop_manifest.meta.terminal in

  let expand_keybind_token = fun brightness_target tok =>
    tok
    |> std.string.replace "@terminal@" terminal_cmd
    |> std.string.replace "@browser@" "librewolf"
    |> std.string.replace "@fileManager@" "yazi"
    |> std.string.replace "@sysmon@" "btop"
    |> std.string.replace "@xcwd@" "xcwd"
    |> std.string.replace "@noctalia-shell@" "noctalia"
    |> std.string.replace "@brightness-target@" brightness_target
    |> std.string.replace "@earwig@" "earwig"
  in

  let normalize_spawn_argv = fun brightness_target raw_argv =>
    let len = std.array.length raw_argv in
    if len == 3
    && std.array.at 0 raw_argv == "sh"
    && std.array.at 1 raw_argv == "-c"
    && std.string.contains "@terminal@ --directory $(@xcwd@)" (std.array.at 2 raw_argv) then
      let cmd = std.array.at 2 raw_argv in
      if std.string.contains "@fileManager@" cmd then
        ["nu", "--no-config-file", "-c", "%{terminal_cmd} --working-dir (^xcwd | str trim) -e yazi"]
      else
        ["nu", "--no-config-file", "-c", "%{terminal_cmd} --working-dir (^xcwd | str trim)"]
    else
      let adapted =
        if terminal_cmd == "rio"
        && len > 1
        && std.array.at 0 raw_argv == "@terminal@"
        && std.array.at 1 raw_argv != "-e"
        && std.array.at 1 raw_argv != "--command" then
          [std.array.at 0 raw_argv, "-e"] @ (std.array.slice 1 len raw_argv)
        else
          raw_argv
      in
      std.array.map (expand_keybind_token brightness_target) adapted
  in

  let action_group_names = [
    "windowManagement",
    "focusNav",
    "moveNav",
    "monitorNav",
    "monitorMove",
    "columns",
    "workspaceFocus",
    "workspaceMove",
    "captureActions",
  ]
  in
  let spawn_group_names = [
    "windowManagementSpawn",
    "applications",
    "noctalia",
    "media",
    "capture",
    "cockpit",
    "rex",
    "continuity",
    "dictation",
  ]
  in
  let raw_group_names = ["resize"] in

  let render_niri_bindings_kdl = fun brightness_target =>
    let rendered_groups = action_group_names @ spawn_group_names @ raw_group_names in
    let unrendered =
      std.record.fields niri_keybinds
      |> std.array.filter (fun g => !(std.array.elem g rendered_groups))
    in
    if std.array.length unrendered > 0 then
      std.fail_with "onix-desktop: unrendered niri-keybinds.ncl group(s): %{std.string.join ", " unrendered}"
    else
      let action_lines =
        action_group_names
        |> std.array.flat_map (fun g => std.record.get g niri_keybinds)
        |> std.array.map (fun b =>
          let body = if std.record.has_field "args" b then "%{b.action} %{b.args};" else "%{b.action};" in
          "    %{b.key} { %{body} }"
        )
      in
      let spawn_lines =
        spawn_group_names
        |> std.array.flat_map (fun g => std.record.get g niri_keybinds)
        |> std.array.map (fun b =>
          let argv_kdl =
            normalize_spawn_argv brightness_target b.spawn
            |> std.array.map kdl_quote
            |> std.string.join " "
          in
          "    %{b.key} { spawn %{argv_kdl}; }"
        )
      in
      let raw_lines =
        raw_group_names
        |> std.array.flat_map (fun g => std.record.get g niri_keybinds)
        |> std.array.map (fun b =>
          let raw_kdl = std.string.replace "%%" "%" b.raw in
          "    %{b.key} { %{raw_kdl}; }"
        )
      in
      let omni_lines = [
        "    %{keymap.modifiers.wm}+%{keymap.modifiers.secondary}+O { spawn \"/etc/onix-desktop/bin/onix-omni.nu\"; }",
      ]
      in
      let body = std.string.join "\n" (action_lines @ spawn_lines @ raw_lines @ omni_lines) in
      m%"
        // OnixOS Desktop Niri Bindings — derived dynamically from
        // inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl
        // (zero duplication, zero POSIX sh -c).
        binds {
        %{body}
        }
      "%
  in

  let resolve_window_rule_title = fun raw_title =>
    raw_title |> std.string.replace "@sysmon-title@" "^%{apps.sysmon.name}$"
  in

  let render_assignment_rule = fun rule =>
    let max_line =
      if std.record.has_field "maximized" rule && rule.maximized then
        "\n    open-maximized true"
      else
        ""
    in
    "window-rule {\n    match app-id=r#\"%{rule.appId}$\"#\n    open-on-workspace \"%{rule.workspace}\"%{max_line}\n}"
  in

  let render_title_override_rule = fun rule =>
    let resolved_title = resolve_window_rule_title rule.title in
    let ws_line =
      if std.record.has_field "workspace" rule then
        "\n    open-on-workspace \"%{rule.workspace}\""
      else
        ""
    in
    let max_line =
      if std.record.has_field "maximized" rule && rule.maximized then
        "\n    open-maximized true"
      else
        ""
    in
    let float_line =
      if std.record.has_field "floating" rule && rule.floating then
        "\n    open-floating true"
      else
        ""
    in
    "window-rule {\n    match app-id=r#\"%{rule.appId}$\"# title=%{kdl_quote resolved_title}%{ws_line}%{max_line}%{float_line}\n}"
  in

  let render_niri_window_rules_kdl =
    let assign_blocks = window_rules.assignments |> std.array.map render_assignment_rule in
    let override_blocks = window_rules.titleOverrides |> std.array.map render_title_override_rule in
    let body = std.string.join "\n\n" (assign_blocks @ override_blocks) in
    m%"
      // OnixOS Desktop Niri Window Rules — derived dynamically from
      // inventory/home-profiles/brittonr/base/window-rules.ncl & apps.ncl
      // (zero duplication, disjoint from Home Manager).
      %{body}
    "%
  in

  let render_starship_onix_toml = fun pack =>
    m%"
      # OnixOS Starship Prompt — derived from design-tokens.ncl (%{pack.label} / %{pack.id}) & shell-config.ncl
      palette = "onix"
      add_newline = false
      command_timeout = 500

      format = "$username$hostname$directory$git_branch$git_status$cmd_duration$status$character"

      [palettes.onix]
      canvas = "%{pack.surface.canvas}"
      panel = "%{pack.surface.panel}"
      elevated = "%{pack.surface.elevated}"
      hairline = "%{pack.surface.hairline}"
      ink_primary = "%{pack.ink.primary}"
      ink_muted = "%{pack.ink.muted}"
      ink_subtle = "%{pack.ink.subtle}"
      accent_primary = "%{pack.accent.primary}"
      accent_secondary = "%{pack.accent.secondary}"
      accent_tertiary = "%{pack.accent.tertiary}"
      ok = "%{pack.accent.ok}"
      warn = "%{pack.accent.warn}"
      err = "%{pack.accent.err}"

      [username]
      style_user = "bold accent_primary"
      style_root = "bold err"
      show_always = false

      [hostname]
      ssh_only = true
      style = "bold accent_secondary"
      format = "[@$hostname]($style) "

      [directory]
      style = "bold accent_secondary"
      truncation_length = %{std.to_string shell_config.starship.truncationLength}
      truncate_to_repo = true

      [git_branch]
      style = "bold accent_tertiary"
      format = "[$symbol$branch]($style) "

      [git_status]
      style = "warn"

      [cmd_duration]
      min_time = %{std.to_string shell_config.starship.cmdDurationMinTime}
      style = "ink_muted"

      [status]
      disabled = false
      style = "bold err"

      [character]
      success_symbol = "[>](bold ok)"
      error_symbol = "[>](bold err)"
      vimcmd_symbol = "[<](bold accent_primary)"
    "%
  in

  let onix_mantle_nu =
    m%"
      # OnixOS Mantle Nushell Integration — pure Nushell (zero Nix, zero POSIX sh).
      # Prepends ~/.local/share/mantle-home/profile/bin and appends ~/.local/share/mantle/omnibin,
      # activates sub-5ms `mantle direnv`, and exposes structured fleet/desktop commands.

      let _onix_home = ($env.HOME? | default "")
      if ($_onix_home | is-not-empty) {
        let profile_bin = ($_onix_home | path join ".local/share/mantle-home/profile/bin")
        let omnibin_dir = ($_onix_home | path join ".local/share/mantle/omnibin")
        let cleaned = ($env.PATH | where {|d| $d != $profile_bin and $d != $omnibin_dir })
        $env.PATH = ([$profile_bin] | append $cleaned | append [$omnibin_dir])
      }

      if (which mantle | is-not-empty) {
        let mantle_direnv_hook = {
          code: {|before, after|
            let active_dir = ($env._MANTLE_DIRENV_ACTIVE_DIR? | default "")
            if ($active_dir != "") and ($active_dir != $after) {
              let prev_env = ($env._MANTLE_DIRENV_PREV_ENV? | default {})
              let added_keys = ($env._MANTLE_DIRENV_ADDED_KEYS? | default [])
              for k in $added_keys {
                if ($k in $env) { hide-env $k }
              }
              if not ($prev_env | is-empty) {
                load-env $prev_env
              }
              if ("_MANTLE_DIRENV_PREV_PATH" in $env) {
                $env.PATH = $env._MANTLE_DIRENV_PREV_PATH
                hide-env _MANTLE_DIRENV_PREV_PATH
              }
              hide-env _MANTLE_DIRENV_ACTIVE_DIR
              if ("_MANTLE_DIRENV_PREV_ENV" in $env) { hide-env _MANTLE_DIRENV_PREV_ENV }
              if ("_MANTLE_DIRENV_ADDED_KEYS" in $env) { hide-env _MANTLE_DIRENV_ADDED_KEYS }
            }

            let has_marker = (
              (($after | path join "crunch.ncl") | path exists)
              or (($after | path join "mantle-project.ncl") | path exists)
              or (($after | path join ".mantle" "devshell-lock") | path exists)
              or (($after | path join "flake.lock") | path exists)
              or (($after | path join "devenv.nix") | path exists)
              or (($after | path join ".devenv" "profile") | path exists)
            )
            if $has_marker {
              let res = (do { ^mantle direnv export --format json } | complete)
              if ($res.exit_code == 0) and (not ($res.stdout | str trim | is-empty)) {
                let payload = (try { $res.stdout | from json } catch { {} })
                let env_map = ($payload.env? | default {} | reject --optional PATH)
                let prev_env = (
                  $env_map
                  | columns
                  | reduce -f {} {|k, acc|
                      if ($k in $env) {
                        $acc | insert $k ($env | get $k)
                      } else {
                        $acc
                      }
                    }
                )
                let added_keys = ($env_map | columns | where {|k| not ($k in $env) })
                $env._MANTLE_DIRENV_PREV_PATH = $env.PATH
                $env._MANTLE_DIRENV_PREV_ENV = $prev_env
                $env._MANTLE_DIRENV_ADDED_KEYS = $added_keys
                $env._MANTLE_DIRENV_ACTIVE_DIR = $after
                if not ($env_map | is-empty) {
                  load-env $env_map
                }
                let path_entries = ($payload.path_entries? | default [])
                if not ($path_entries | is-empty) {
                  $env.PATH = ($path_entries | append $env.PATH | uniq)
                }
              }
            }
          }
        }
        let existing_pwd = ($env.config.hooks.env_change.PWD? | default [])
        $env.config = ($env.config | upsert hooks.env_change.PWD ($existing_pwd | append $mantle_direnv_hook))
      }

      # Structured Mantle home status
      def mhome [] {
        ^mantle home status --json | from json
      }

      # Structured Mantle home doctor report
      def mdoctor [] {
        ^mantle home doctor --json | from json
      }

      # Structured Mantle home doctor --fix repair report
      def mfix [] {
        ^mantle home doctor --fix --json | from json
      }

      # Structured Mantle home generation rollback
      def mrollback [] {
        ^mantle home rollback --json | from json
      }

      # List available WCAG design-token packs or apply & live-broadcast a pack
      def mtheme [pack?: string] {
        let catalog_path = ($env.ONIX_THEMES_CATALOG? | default "/etc/onix/design-tokens.json")
        if $pack == null {
          if ($catalog_path | path exists) {
            let doc = (open $catalog_path)
            $doc.packOrder | each {|pid|
              let p = ($doc.packs | get $pid)
              {
                id: $p.id
                label: $p.label
                mode: $p.mode
                pair: $p.pair
                canvas: $p.surface.canvas
                accent: $p.accent.primary
              }
            }
          } else {
            []
          }
        } else {
          if (which onix-theme | is-not-empty) {
            ^onix-theme apply $pack | complete | ignore
          }
          let broadcaster = "/etc/onix-desktop/bin/onix-theme-broadcast.nu"
          if ($broadcaster | path exists) {
            ^$broadcaster $pack | complete | ignore
          }
          { pack: $pack, broadcasted: true }
        }
      }

      # Instant Mantle package / OmniBin search returning structured results
      def msearch [query: string] {
        ^mantle search $query --json | from json
      }

      # Inspect (default), verify, build, or run sealed Mantle wrappers
      def mwrap [arg1: string, arg2?: string, --out: string = "", ...extra: string] {
        if $arg2 == null {
          ^mantle wrap inspect --json $arg1 | from json
        } else {
          match $arg1 {
            "inspect" => { ^mantle wrap inspect --json $arg2 | from json }
            "verify" => { ^mantle wrap verify --json $arg2 | from json }
            "build" => {
              if ($out | is-not-empty) {
                ^mantle wrap build --out $out --json $arg2 | from json
              } else {
                ^mantle wrap build --json $arg2 | from json
              }
            }
            "run" => {
              if ($extra | is-not-empty) {
                ^mantle wrap run $arg2 -- ...$extra
              } else {
                ^mantle wrap run $arg2
              }
            }
            _ => {
              error make { msg: $"mwrap: unknown subcommand '($arg1)' (expected inspect, verify, build, or run)" }
            }
          }
        }
      }

      # Structured fleet status table aggregating rex-niri / kiln-fleet
      def mfleet [] {
        if (which rex-niri | is-not-empty) {
          let res = (try { ^rex-niri status --json | complete } catch { { exit_code: 1, stdout: "" } })
          if $res.exit_code == 0 and ($res.stdout | str trim | is-not-empty) {
            let data = (try { $res.stdout | from json } catch { null })
            if $data != null {
              return $data
            }
          }
        }
        if (which kiln-fleet | is-not-empty) {
          let res = (try { ^kiln-fleet status --json | complete } catch { { exit_code: 1, stdout: "" } })
          if $res.exit_code == 0 and ($res.stdout | str trim | is-not-empty) {
            let data = (try { $res.stdout | from json } catch { null })
            if $data != null {
              return $data
            }
          }
        }
        []
      }
    "%
  in

  let onix_mantle_fish =
    m%"
      # OnixOS Mantle Fish Integration — pure Fish (replaces legacy nfu/ncg Nix aliases).
      fish_add_path --prepend "$HOME/.local/share/mantle-home/profile/bin"
      fish_add_path --append "$HOME/.local/share/mantle/omnibin"

      if type -q mantle
          mantle direnv hook fish | source
      end

      abbr -a mhome 'mantle home status'
      abbr -a mdoctor 'mantle home doctor'
      abbr -a mfix 'mantle home doctor --fix'
      abbr -a mrollback 'mantle home rollback'
      abbr -a mapply 'mantle home apply --json /etc/onix-desktop/home-manifest.json'
      abbr -a msearch 'mantle search'
      abbr -a mwrap 'mantle wrap'
      abbr -a mgc 'mantle store gc'
      abbr -a mtheme '/etc/onix-desktop/bin/onix-theme-broadcast.nu'
      abbr -a mfleet 'rex-niri status --json'
    "%
  in

  let render_fuzzel_cockpit_ini = fun pack =>
    m%"
      # OnixOS Cockpit Fuzzel Theme — derived from design-tokens.ncl (%{pack.label} / %{pack.id}) & onix-cockpit.ncl
      [main]
      font=%{pack.geometry.fontFamily}:size=%{std.to_string pack.geometry.fontSize}
      prompt=%{cockpit_manifest.prompt}

      [colors]
      background=%{no_hash pack.surface.panel}f2
      text=%{no_hash pack.ink.primary}ff
      prompt=%{no_hash pack.accent.primary}ff
      placeholder=%{no_hash pack.ink.subtle}ff
      input=%{no_hash pack.ink.primary}ff
      match=%{no_hash pack.accent.primary}ff
      selection=%{no_hash pack.surface.selection}ff
      selection-text=%{no_hash pack.ink.primary}ff
      selection-match=%{no_hash pack.accent.primary}ff
      counter=%{no_hash pack.ink.muted}ff
      border=%{no_hash pack.surface.hairline}ff

      [border]
      width=%{std.to_string pack.geometry.borderWidth}
      radius=%{std.to_string pack.geometry.radius}
    "%
  in

  ({
    _validate_settings | not_exported = _validate_settings_impl,
    _validate_home_manifest | not_exported = _validate_home_manifest_impl,

    interface = {
      manifest = {
        name = "onix-core/onix-desktop",
        description = "Native zero-Nix, zero-Home-Manager OnixOS desktop module: publishes design tokens, Cockpit command palette, Niri keybinds, Mantle home-manifest.v1 projection, Noctalia Niri sync path/service units, and onix-theme-seed user unit.",
        categories = ["desktop", "wayland", "mantle", "onixos"],
      },
      portability = {
        status = 'platform_specific,
        platform_leaves = [
          {
            namespace = "host",
            targets = ["onixos"],
            rationale = "Emits native zero-Nix OnixOS /etc/onix/* SSOT JSON files, /etc/onix-desktop/home-manifest.json (mantle.home-manifest.v1), and systemd user units for Noctalia Niri reload and theme seeding.",
          },
        ],
      },
      packages = [
        "jq",
        "niri",
        "nushell",
      ],
      roles.host =
        {
          session_user
            | doc "Primary interactive workstation user receiving the Onix desktop home manifest and theme seeding (root forbidden)."
            | SessionUser
            | default
            = "brittonr",
          default_pack
            | doc "Default WCAG-verified Onix design-token pack ID from design-tokens.ncl."
            | ValidPackId
            | default
            = design_tokens.defaultPack,
          host_profile
            | doc "Workstation hardware/package profile selector (aspen3 or britton-desktop)."
            | HostProfile
            | default
            = "aspen3",
          enable_theme_seed
            | doc "Emit onix-theme-seed.service user unit to idempotently seed active theme files on graphical-session-pre.target."
            | Bool
            | default
            = true,
          enable_noctalia_sync
            | doc "Emit noctalia-niri-sync.path and noctalia-niri-sync.service user units watching %h/.config/niri/noctalia.kdl."
            | Bool
            | default
            = true,
          vault_credential_scope
            | doc "Optional Aspen Vault credential ACL scope (`shared` or `machine:<peer-slug>`, defaulting to `machine:<session_user>-<host_profile>`, e.g. `machine:brittonr-aspen3`) matching per-user `aspen-vault.extra_peers` enrollment without granting root host identity."
            | VaultCredentialScope
            | optional,
        } | SettingsConsistent,
    },

    impl = fun args =>
      let p = args.package_paths in
      let cfg = args.settings | SettingsConsistent in

      # Copy primitive fields to plain values before JSON serialization to avoid
      # contract-chain recursion when invoked through the WASM shim.
      let session_user = "%{cfg.session_user}" in
      let default_pack = "%{cfg.default_pack}" in
      let host_profile = "%{cfg.host_profile}" in
      let vault_credential_scope =
        if std.record.has_field "vault_credential_scope" cfg then
          "%{cfg.vault_credential_scope}"
        else
          "machine:%{session_user}-%{host_profile}"
      in
      let niri_pkg = "%{p.niri}" in
      let nushell_pkg = "%{p.nushell}" in
      let jq_pkg = "%{p.jq}" in
      let brightness_target = if host_profile == "aspen3" then "eDP-1" else "current" in
      let selected_pack = design_tokens.packs."%{default_pack}" in

      let effective_design_tokens = {
        version = design_tokens.version,
        defaultPack = default_pack,
        packOrder = design_tokens.packOrder,
        packs = design_tokens.packs,
      }
      in

      let cockpit_json = std.serialize 'Json cockpit_manifest in
      let keybinds_json = std.serialize 'Json niri_keybinds in
      let tokens_json = std.serialize 'Json effective_design_tokens in
      let desktop_json = std.serialize 'Json desktop_manifest in

      let niri_bindings_kdl = render_niri_bindings_kdl brightness_target in
      let fuzzel_ini = render_fuzzel_cockpit_ini selected_pack in
      let starship_onix_toml = render_starship_onix_toml selected_pack in
      let niri_window_rules_kdl = render_niri_window_rules_kdl in

      let theme_broadcast_nu =
        "#!%{nushell_pkg}/bin/nu\n"
        ++ m%"
          # OnixOS Atomic Live Theme Broadcaster — pure Nushell (zero bash/Python).
          # Reads active design-token pack, broadcasts OSC 10/11/12/4 sequences to
          # user-owned active PTYs (/dev/pts/*), signals user-owned `hx` editors
          # with SIGUSR1, and triggers `onix-theme seed --quiet` + Niri reload.

          def current-uid []: nothing -> string {
            let status_path = "/proc/self/status"
            if ($status_path | path exists) {
              let line = (
                open --raw $status_path
                | lines
                | where {|l| $l | str starts-with "Uid:" }
                | first
              )
              let cols = ($line | str trim | split row -r '\s+')
              if ($cols | length) >= 3 {
                return ($cols | get 2)
              }
            }
            let id_res = (try { ^id -u | complete } catch { { exit_code: 1, stdout: "" } })
            if $id_res.exit_code == 0 {
              $id_res.stdout | str trim
            } else {
              ""
            }
          }

          def pty-owner-uid [pty_path: string]: nothing -> string {
            if (which stat | is-not-empty) {
              let res = (try { ^stat -c '%u' -- $pty_path | complete } catch { { exit_code: 1, stdout: "" } })
              if $res.exit_code == 0 {
                return ($res.stdout | str trim)
              }
            }
            let entry = (try { ls -l $pty_path | first } catch { null })
            if $entry != null {
              let u = ($entry.user? | default "")
              if ($u | describe) == "int" {
                return ($u | into string)
              }
            }
            ""
          }

          def build-osc-payload [pack: record]: nothing -> string {
            let esc = (char -u "1b")
            let st = $"($esc)\\"
            let a = $pack.ansi16
            let ansi_list = [
              $a.black,
              $a.red,
              $a.green,
              $a.yellow,
              $a.blue,
              $a.magenta,
              $a.cyan,
              $a.white,
              $a.lightBlack,
              $a.lightRed,
              $a.lightGreen,
              $a.lightYellow,
              $a.lightBlue,
              $a.lightMagenta,
              $a.lightCyan,
              $a.lightWhite,
            ]
            mut seqs: list<string> = [
              $"($esc)]10;($pack.ink.primary)($st)"
              $"($esc)]11;($pack.surface.canvas)($st)"
              $"($esc)]12;($a.cursor)($st)"
            ]
            mut idx = 0
            for color in $ansi_list {
              $seqs = ($seqs | append $"($esc)]4;($idx);($color)($st)")
              $idx = $idx + 1
            }
            $seqs | str join ""
          }

          def write-pty-nonblock [pty_path: string, payload: string]: nothing -> bool {
            if (which dd | is-not-empty) {
              let res = (try { $payload | ^dd $"of=($pty_path)" oflag=nonblock conv=nocreat,notrunc status=none | complete } catch { { exit_code: 1 } })
              return ($res.exit_code == 0)
            }
            try {
              $payload | save --raw --append $pty_path
              true
            } catch {
              false
            }
          }

          def user-owned-hx-pids [my_uid: string]: nothing -> list<int> {
            let proc_dirs = (try { glob "/proc/*" } catch { [] })
            mut pids: list<int> = []
            for d in $proc_dirs {
              let base = ($d | path basename)
              if not ($base =~ '^[0-9]+$') {
                continue
              }
              let comm_path = ($d | path join "comm")
              let comm = (try { open --raw $comm_path | str trim } catch { "" })
              if $comm != "hx" {
                continue
              }
              let status_path = ($d | path join "status")
              let uid_line = (
                try {
                  open --raw $status_path
                  | lines
                  | where {|l| $l | str starts-with "Uid:" }
                  | get -o 0
                } catch { null }
              )
              if $uid_line == null {
                continue
              }
              let cols = ($uid_line | str trim | split row -r '\s+')
              if ($cols | length) >= 3 and (($cols | get 2) == $my_uid) {
                $pids = ($pids | append ($base | into int))
              }
            }
            $pids
          }

          def main [
            pack_arg?: string   # Explicit design-token pack id override
            --dry-run           # Compute targets without writing PTYs or signaling processes
            --json              # Emit structured JSON summary
          ] {
            let catalog_path = ($env.ONIX_THEMES_CATALOG? | default "/etc/onix/design-tokens.json")
            if not ($catalog_path | path exists) {
              error make { msg: $"design-tokens catalog not found: ($catalog_path)" }
            }
            let catalog = (open $catalog_path)
            let home_dir = ($env.HOME? | default "")
            let state_json_pack = if ($home_dir | is-not-empty) {
              let p = ($home_dir | path join ".local/state/onix-theme/state.json")
              if ($p | path exists) {
                try {
                  let s = (open $p)
                  let v = ($s.pack? | default ($s.active_pack? | default ($s.theme? | default "")))
                  $v | into string | str trim
                } catch { "" }
              } else { "" }
            } else { "" }
            let current_file_pack = if ($home_dir | is-not-empty) {
              let p = ($home_dir | path join ".config/onix-theme/current")
              if ($p | path exists) {
                try { open --raw $p | lines | get -o 0 | default "" | str trim } catch { "" }
              } else { "" }
            } else { "" }
            let prefs_pack = if ($home_dir | is-not-empty) {
              let p = ($home_dir | path join ".config/onix-theme/preferences.json")
              if ($p | path exists) {
                try { ((open $p).pack? | default "") | into string | str trim } catch { "" }
              } else { "" }
            } else { "" }
            let active_pack_id = if ($pack_arg != null) and (($pack_arg | str trim) | is-not-empty) {
              $pack_arg | str trim
            } else if ($state_json_pack | is-not-empty) {
              $state_json_pack
            } else if ($current_file_pack | is-not-empty) {
              $current_file_pack
            } else if ($prefs_pack | is-not-empty) {
              $prefs_pack
            } else {
              $catalog.defaultPack
            }

            if not ($active_pack_id in ($catalog.packs | columns)) {
              error make { msg: $"unknown design-token pack: ($active_pack_id)" }
            }
            let pack = ($catalog.packs | get $active_pack_id)
            let form_factor = if ("/run/onix-hw/form-factor.json" | path exists) {
              try { open "/run/onix-hw/form-factor.json" } catch { null }
            } else {
              null
            }

            let payload = (build-osc-payload $pack)
            let my_uid = (current-uid)

            let pts_entries = (try { glob "/dev/pts/*" } catch { [] })
            mut ptys_updated: list<string> = []
            for pty in $pts_entries {
              let base = ($pty | path basename)
              if not ($base =~ '^[0-9]+$') {
                continue
              }
              let owner_uid = (pty-owner-uid $pty)
              if ($my_uid | is-empty) or ($owner_uid != $my_uid) {
                continue
              }
              if $dry_run {
                $ptys_updated = ($ptys_updated | append $pty)
              } else {
                if (write-pty-nonblock $pty $payload) {
                  $ptys_updated = ($ptys_updated | append $pty)
                }
              }
            }

            let hx_pids = if ($my_uid | is-not-empty) { user-owned-hx-pids $my_uid } else { [] }
            mut hx_signaled: list<int> = []
            for pid in $hx_pids {
              if $dry_run {
                $hx_signaled = ($hx_signaled | append $pid)
              } else {
                let ok = (try { kill -q -s 10 $pid; true } catch { false })
                if $ok {
                  $hx_signaled = ($hx_signaled | append $pid)
                }
              }
            }

            mut seeded = false
            if not $dry_run {
              if (which onix-theme | is-not-empty) {
                let res = (try { ^onix-theme seed --quiet | complete } catch { { exit_code: 1 } })
                $seeded = ($res.exit_code == 0)
              }
            }

            mut niri_reloaded = false
            let niri_sock = ($env.NIRI_SOCKET? | default "" | str trim)
            if (not $dry_run) and ($niri_sock | is-not-empty) {
              let niri_bin = if ("%{niri_pkg}/bin/niri" | path exists) {
                "%{niri_pkg}/bin/niri"
              } else if (which niri | is-not-empty) {
                (which niri | first | get path)
              } else {
                ""
              }
              if ($niri_bin | is-not-empty) {
                let res = (try { ^$niri_bin msg action load-config-file | complete } catch { { exit_code: 1 } })
                $niri_reloaded = ($res.exit_code == 0)
              }
            }

            let summary = {
              pack: $active_pack_id
              mode: $pack.mode
              dry_run: $dry_run
              ptys_updated: ($ptys_updated | length)
              hx_signaled: ($hx_signaled | length)
              seeded: $seeded
              niri_reloaded: $niri_reloaded
              form_factor: $form_factor
            }
            if $json {
              print ($summary | to json)
            }
          }
        "%
      in

      let omni_launcher_nu =
        "#!%{nushell_pkg}/bin/nu\n"
        ++ m%"
          # OnixOS Unified Fuzzel Fleet Command Palette — pure Nushell (zero bash/Python).
          # Aggregates:
          #   1. onix-menu desktop cockpit actions
          #   2. Live Niri windows (`niri msg --json windows`)
          #   3. `mantle home` instant actions (status, doctor, doctor --fix, rollback, theme switch)
          #   4. `mantle search` / `omnibin` instant package lookup
          #   5. Live `rex` / `rex-niri` sessions (when installed)

          def sanitize-label [raw: string]: nothing -> string {
            $raw
            | str replace --all --regex '[\x00-\x1f\x7f]+' ' '
            | str replace --all --regex '\s+' ' '
            | str trim
          }

          def is-safe-rex-arg [v: string]: nothing -> bool {
            let trimmed = ($v | str trim)
            (
              ($trimmed | is-not-empty)
              and ($trimmed == $v)
              and (not ($v | str starts-with "-"))
              and (not ($v =~ '[\x00-\x1f\x7f]'))
              and (not ($v =~ '\s'))
            )
          }

          def collect-cockpit-entries []: nothing -> list<record> {
            let home_dir = ($env.HOME? | default "")
            let candidates = [
              (if ($home_dir | is-not-empty) { $home_dir | path join ".config/onix/mantle-cockpit-manifest.json" } else { "" })
              "/etc/onix-desktop/cockpit-manifest.json"
              "/etc/onix/cockpit-manifest.json"
            ]
            let manifest_path = ($candidates | where {|p| ($p | is-not-empty) and ($p | path exists) } | get -o 0)
            if $manifest_path == null {
              return []
            }
            let doc = (try { open $manifest_path } catch { null })
            if $doc == null {
              return []
            }
            mut rows: list<record> = []
            for cat in ($doc.categories? | default []) {
              let cat_label = (sanitize-label ($cat.label? | default ($cat.id? | default "menu")))
              for act in ($cat.actions? | default []) {
                let act_id = ($act.id? | default "")
                let act_label = (sanitize-label ($act.label? | default $act_id))
                let desc = (sanitize-label ($act.description? | default ""))
                $rows = ($rows | append {
                  kind: "cockpit"
                  label: (sanitize-label $"[cockpit:($cat_label)] ($act_label)")
                  detail: $desc
                  action: "cockpit"
                  target: $act_id
                  host: ""
                  session: ""
                })
              }
            }
            $rows
          }

          def collect-niri-windows []: nothing -> list<record> {
            if ($env.NIRI_SOCKET? | default "" | str trim | is-empty) {
              return []
            }
            let niri_bin = if ("%{niri_pkg}/bin/niri" | path exists) {
              "%{niri_pkg}/bin/niri"
            } else if (which niri | is-not-empty) {
              (which niri | first | get path)
            } else {
              ""
            }
            if ($niri_bin | is-empty) {
              return []
            }
            let res = (try { ^$niri_bin msg --json windows | complete } catch { { exit_code: 1, stdout: "" } })
            if $res.exit_code != 0 or ($res.stdout | str trim | is-empty) {
              return []
            }
            let wins = (try { $res.stdout | from json } catch { [] })
            $wins | each {|w|
              let wid = ($w.id? | default 0 | into string)
              let app = (sanitize-label ($w.app_id? | default "window" | into string))
              let title = (sanitize-label ($w.title? | default $app | into string))
              {
                kind: "window"
                label: (sanitize-label $"[win] ($app): ($title)")
                detail: $"id=($wid)"
                action: "niri-focus"
                target: $wid
                host: ""
                session: ""
              }
            }
          }

          def collect-mantle-actions []: nothing -> list<record> {
            [
              { kind: "mantle", label: "[mantle] home status", detail: "Show active Mantle home generation", action: "mantle-home", target: "status", host: "", session: "" }
              { kind: "mantle", label: "[mantle] home doctor", detail: "Audit home drift & Iroh vault", action: "mantle-home", target: "doctor", host: "", session: "" }
              { kind: "mantle", label: "[mantle] home doctor --fix", detail: "Repair drifted home paths & hooks", action: "mantle-home", target: "doctor-fix", host: "", session: "" }
              { kind: "mantle", label: "[mantle] home rollback", detail: "Roll back to previous home generation", action: "mantle-home", target: "rollback", host: "", session: "" }
              { kind: "mantle", label: "[mantle] theme switch", detail: "Pick & live-broadcast WCAG theme pack", action: "theme-switch", target: "pick", host: "", session: "" }
              { kind: "mantle", label: "[mantle] search packages / omnibin", detail: "Instant package lookup via mantle search", action: "mantle-search", target: "", host: "", session: "" }
            ]
          }

          def collect-omnibin-entries []: nothing -> list<record> {
            let home_dir = ($env.HOME? | default "")
            if ($home_dir | is-empty) {
              return []
            }
            let omnibin_dir = ($home_dir | path join ".local/share/mantle/omnibin")
            if not ($omnibin_dir | path exists) {
              return []
            }
            let bins = (try { ls $omnibin_dir | get name | each {|p| $p | path basename } | sort | first 64 } catch { [] })
            $bins | each {|b|
              let clean_b = (sanitize-label $b)
              {
                kind: "omnibin"
                label: (sanitize-label $"[omnibin] ($clean_b)")
                detail: "Launch from Mantle OmniBin"
                action: "omnibin-run"
                target: $b
                host: ""
                session: ""
              }
            }
          }

          def collect-rex-sessions []: nothing -> list<record> {
            if (which rex-niri | is-not-empty) {
              let res = (try { ^rex-niri status --json | complete } catch { { exit_code: 1, stdout: "" } })
              if $res.exit_code == 0 and ($res.stdout | str trim | is-not-empty) {
                let parsed = (try { $res.stdout | from json } catch { null })
                let sessions = if ($parsed | describe | str starts-with "record") {
                  $parsed.sessions? | default []
                } else if ($parsed | describe | str starts-with "table") or ($parsed | describe | str starts-with "list") {
                  $parsed
                } else {
                  []
                }
                return ($sessions | each {|s|
                  let host = ($s.host? | default "local" | into string)
                  let name = ($s.name? | default ($s.id? | default "session") | into string)
                  let clean_host = (sanitize-label $host)
                  let clean_name = (sanitize-label $name)
                  {
                    kind: "rex"
                    label: (sanitize-label $"[rex] ($clean_host)/($clean_name)")
                    detail: (sanitize-label ($s.status? | default "active" | into string))
                    action: "rex-open"
                    target: ""
                    host: $host
                    session: $name
                  }
                })
              }
            }
            if (which rex | is-not-empty) {
              let res = (try { ^rex list --json | complete } catch { { exit_code: 1, stdout: "" } })
              if $res.exit_code == 0 and ($res.stdout | str trim | is-not-empty) {
                let sessions = (try { $res.stdout | from json } catch { [] })
                return ($sessions | each {|s|
                  let name = ($s.name? | default ($s.id? | default "session") | into string)
                  let clean_name = (sanitize-label $name)
                  {
                    kind: "rex"
                    label: (sanitize-label $"[rex] local/($clean_name)")
                    detail: (sanitize-label ($s.status? | default "active" | into string))
                    action: "rex-open"
                    target: ""
                    host: "local"
                    session: $name
                  }
                })
              }
            }
            []
          }

          def fuzzel-pick-index [lines: list<string>, prompt: string]: nothing -> int {
            if (which fuzzel | is-empty) or ($lines | is-empty) {
              return (-1)
            }
            let home_dir = ($env.HOME? | default "")
            let cfg_path = if ($home_dir | is-not-empty) { $home_dir | path join ".config/fuzzel/onix-cockpit.ini" } else { "" }
            let clean_lines = ($lines | each {|l| sanitize-label $l })
            let input_text = ($clean_lines | str join "\n")
            let res = if ($cfg_path | is-not-empty) and ($cfg_path | path exists) {
              try { $input_text | ^fuzzel --dmenu --index --config $cfg_path --prompt $prompt | complete } catch { { exit_code: 1, stdout: "" } }
            } else {
              try { $input_text | ^fuzzel --dmenu --index --prompt $prompt | complete } catch { { exit_code: 1, stdout: "" } }
            }
            if $res.exit_code == 0 {
              let raw_idx = ($res.stdout | str trim)
              if ($raw_idx =~ '^[0-9]+$') {
                $raw_idx | into int
              } else {
                -1
              }
            } else {
              -1
            }
          }

          def fuzzel-prompt-text [prompt: string]: nothing -> string {
            if (which fuzzel | is-empty) {
              return ""
            }
            let home_dir = ($env.HOME? | default "")
            let cfg_path = if ($home_dir | is-not-empty) { $home_dir | path join ".config/fuzzel/onix-cockpit.ini" } else { "" }
            let res = if ($cfg_path | is-not-empty) and ($cfg_path | path exists) {
              try { "" | ^fuzzel --dmenu --config $cfg_path --prompt $prompt | complete } catch { { exit_code: 1, stdout: "" } }
            } else {
              try { "" | ^fuzzel --dmenu --prompt $prompt | complete } catch { { exit_code: 1, stdout: "" } }
            }
            if $res.exit_code == 0 {
              $res.stdout | str trim
            } else {
              ""
            }
          }

          def display-result [title: string, body: string]: nothing -> nothing {
            let trimmed = ($body | str trim)
            let output_lines = if ($trimmed | is-empty) {
              ["(no output)"]
            } else {
              $trimmed | lines | each {|l| sanitize-label $l } | where {|l| $l | is-not-empty }
            }
            if (which fuzzel | is-not-empty) {
              let _ = (fuzzel-pick-index $output_lines $"($title)> ")
              return
            }
            if (which notify-send | is-not-empty) {
              let summary = ($output_lines | first 8 | str join "\n")
              ^notify-send $title $summary | complete | ignore
              return
            }
            print $trimmed
          }

          def dispatch-entry [entry: record]: nothing -> nothing {
            match $entry.action {
              "cockpit" => {
                if (which onix-menu | is-not-empty) {
                  ^onix-menu run $entry.target | complete | ignore
                }
              }
              "niri-focus" => {
                let niri_bin = if ("%{niri_pkg}/bin/niri" | path exists) { "%{niri_pkg}/bin/niri" } else { "niri" }
                ^$niri_bin msg action focus-window --id $entry.target | complete | ignore
              }
              "mantle-home" => {
                let res = match $entry.target {
                  "status" => { try { ^mantle home status --json | complete } catch { { exit_code: 1, stdout: "", stderr: "mantle unavailable" } } }
                  "doctor" => { try { ^mantle home doctor --json | complete } catch { { exit_code: 1, stdout: "", stderr: "mantle unavailable" } } }
                  "doctor-fix" => { try { ^mantle home doctor --fix --json | complete } catch { { exit_code: 1, stdout: "", stderr: "mantle unavailable" } } }
                  "rollback" => { try { ^mantle home rollback --json | complete } catch { { exit_code: 1, stdout: "", stderr: "mantle unavailable" } } }
                  _ => { { exit_code: 1, stdout: "", stderr: "unknown mantle-home target" } }
                }
                let text = if ($res.stdout | str trim | is-not-empty) { $res.stdout } else { $res.stderr }
                display-result $"mantle home ($entry.target)" $text
              }
              "theme-switch" => {
                let catalog_path = ($env.ONIX_THEMES_CATALOG? | default "/etc/onix/design-tokens.json")
                if ($catalog_path | path exists) {
                  let doc = (open $catalog_path)
                  let idx = (fuzzel-pick-index $doc.packOrder "theme> ")
                  if $idx >= 0 {
                    let picked = ($doc.packOrder | get -o $idx | default "")
                    if ($picked | is-not-empty) {
                      if (which onix-theme | is-not-empty) {
                        ^onix-theme apply $picked | complete | ignore
                      }
                      let broadcaster = "/etc/onix-desktop/bin/onix-theme-broadcast.nu"
                      if ($broadcaster | path exists) {
                        ^$broadcaster $picked | complete | ignore
                      }
                    }
                  }
                }
              }
              "mantle-search" => {
                let query = (fuzzel-prompt-text "mantle search> ")
                if ($query | is-not-empty) and (which mantle | is-not-empty) {
                  let res = (try { ^mantle search $query --json | complete } catch { { exit_code: 1, stdout: "", stderr: "mantle search failed" } })
                  let text = if ($res.stdout | str trim | is-not-empty) { $res.stdout } else { $res.stderr }
                  display-result $"mantle search: ($query)" $text
                }
              }
              "omnibin-run" => {
                let home_dir = ($env.HOME? | default "")
                let bin_path = ($home_dir | path join ".local/share/mantle/omnibin" $entry.target)
                if ($bin_path | path exists) {
                  ^$bin_path | complete | ignore
                }
              }
              "rex-open" => {
                let host = ($entry.host? | default "" | into string)
                let sess = ($entry.session? | default "" | into string)
                if (not (is-safe-rex-arg $host)) {
                  return
                }
                if ($sess | is-not-empty) and (not (is-safe-rex-arg $sess)) {
                  return
                }
                if (which rex-niri | is-not-empty) {
                  if ($sess | is-not-empty) {
                    ^rex-niri open -- $host $sess | complete | ignore
                  } else {
                    ^rex-niri open -- $host | complete | ignore
                  }
                }
              }
              _ => {}
            }
          }

          def main [
            --list    # Print aggregated launcher entries instead of invoking fuzzel
            --json    # Print aggregated launcher entries as JSON
          ] {
            let entries = (
              (collect-niri-windows)
              | append (collect-mantle-actions)
              | append (collect-rex-sessions)
              | append (collect-cockpit-entries)
              | append (collect-omnibin-entries)
            )
            if $json {
              print ($entries | to json)
              return
            }
            let labels = ($entries | get label)
            if $list {
              $labels | str join "\n" | print
              return
            }
            let idx = (fuzzel-pick-index $labels "omni> ")
            if $idx < 0 {
              return
            }
            let matched = ($entries | get -o $idx)
            if $matched != null {
              dispatch-entry $matched
            }
          }
        "%
      in
      let helix_theme_meta_json =
        std.serialize
          'Json
          {
            schema = "onix.helix-theme-meta.v1",
            active_pack = selected_pack.id,
            label = selected_pack.label,
            mode = selected_pack.mode,
            pair = selected_pack.pair,
            theme_name = "onix-current",
            surface = selected_pack.surface,
            ink = selected_pack.ink,
            accent = selected_pack.accent,
            available_packs = design_tokens.packOrder,
          }
      in
      let seeded_preferences_json =
        std.serialize
          'Json
          {
            pack = selected_pack.id,
            mode = selected_pack.mode,
            density = "studio",
            shader = "none",
            source = "mantle-home-seed",
          }
      in
      let seeded_local_overrides_kdl =
        m%"
          // OnixOS local Niri overrides (seeded write-once by `mantle home apply`).
          // Safe to customize locally without *.hm-bak collisions; subsequent applies
          // preserve this file via `mode = "seeded"`.
        "%
      in

      let noctalia_host_units =
        if cfg.enable_noctalia_sync then
          {
            "noctalia-niri-sync.path" = {
              sections = {
                Unit = {
                  Description = "Watch noctalia.kdl for live colour changes",
                },
                Path = {
                  PathChanged = "%h/.config/niri/noctalia.kdl",
                },
              },
              wanted_by = ["default.target"],
            },
            "noctalia-niri-sync.service" = {
              sections = {
                Unit = {
                  Description = "Reload Niri configuration after Noctalia colour change",
                  ConditionEnvironment = "NIRI_SOCKET",
                },
                Service = {
                  Type = "oneshot",
                  ExecStart = "%{niri_pkg}/bin/niri msg action load-config-file",
                },
              },
            },
          }
        else
          {}
      in

      let theme_seed_host_units =
        if cfg.enable_theme_seed then
          {
            "onix-theme-seed.service" = {
              sections = {
                Unit = {
                  Description = "Seed active OnixOS theme files before graphical session start",
                  PartOf = "graphical-session-pre.target",
                  Before = "graphical-session.target",
                  ConditionFileIsExecutable = "/etc/profiles/per-user/%{session_user}/bin/onix-theme",
                },
                Service = {
                  Type = "oneshot",
                  RemainAfterExit = "yes",
                  Environment = [
                    "ONIX_DESKTOP_PROFILE=%{host_profile}",
                    "ONIX_DESKTOP_DEFAULT_PACK=%{default_pack}",
                    "ONIX_THEMES_CATALOG=/etc/onix/design-tokens.json",
                  ],
                  ExecStart = "/etc/profiles/per-user/%{session_user}/bin/onix-theme seed --quiet",
                },
              },
              wanted_by = ["graphical-session-pre.target"],
            },
          }
        else
          {}
      in

      let home_manifest_units =
        (
          if cfg.enable_noctalia_sync then
            {
              "noctalia-niri-sync.path" = m%"
                [Unit]
                Description=Watch noctalia.kdl for live colour changes

                [Path]
                PathChanged=%h/.config/niri/noctalia.kdl

                [Install]
                WantedBy=default.target
              "%,
              "noctalia-niri-sync.service" = m%"
                [Unit]
                Description=Reload Niri configuration after Noctalia colour change
                ConditionEnvironment=NIRI_SOCKET

                [Service]
                Type=oneshot
                ExecStart=%{niri_pkg}/bin/niri msg action load-config-file
              "%,
            }
          else
            {}
        )
        & (
          if cfg.enable_theme_seed then
            {
              "onix-theme-seed.service" = m%"
                [Unit]
                Description=Seed active OnixOS theme files before graphical session start
                PartOf=graphical-session-pre.target
                Before=graphical-session.target
                ConditionFileIsExecutable=/etc/profiles/per-user/%{session_user}/bin/onix-theme

                [Service]
                Type=oneshot
                RemainAfterExit=yes
                Environment=ONIX_DESKTOP_PROFILE=%{host_profile}
                Environment=ONIX_DESKTOP_DEFAULT_PACK=%{default_pack}
                Environment=ONIX_THEMES_CATALOG=/etc/onix/design-tokens.json
                ExecStart=/etc/profiles/per-user/%{session_user}/bin/onix-theme seed --quiet

                [Install]
                WantedBy=graphical-session-pre.target
              "%,
            }
          else
            {}
        )
        & {
          "mantle-omnibin.service" = m%"
            [Unit]
            Description=Mount Mantle OmniBin zero-install CLI namespace via FUSE
            ConditionFileIsExecutable=/run/current-system/sw/bin/mantle
            ConditionPathExists=/dev/fuse

            [Service]
            Type=simple
            ExecStartPre=/run/current-system/sw/bin/mkdir -p %h/.local/share/mantle/omnibin
            ExecStart=/run/current-system/sw/bin/mantle mount omnibin --mountpoint %h/.local/share/mantle/omnibin
            Restart=on-failure
            RestartSec=5s

            [Install]
            WantedBy=default.target
          "%,
        }
      in

      let home_manifest_enabled_units =
        (if cfg.enable_noctalia_sync then { "noctalia-niri-sync.path" = ["default.target"] } else {})
        & (if cfg.enable_theme_seed then { "onix-theme-seed.service" = ["graphical-session-pre.target"] } else {})
      in

      let pkg_for_validation = fun v =>
        if is_package_placeholder v then
          "/nix/store/00000000000000000000000000000000-placeholder"
        else
          v
      in
      let home_manifest_base = {
        schema = "mantle.home-manifest.v1",
        version = 1,
        user = session_user,
        files = {
          ".config/onix/mantle-cockpit-manifest.json" = {
            mode = "immutable",
            permissions = "0444",
            content = cockpit_json,
          },
          ".config/onix/mantle-niri-keybinds.json" = {
            mode = "immutable",
            permissions = "0444",
            content = keybinds_json,
          },
          ".config/onix/desktop-manifest.json" = {
            mode = "immutable",
            permissions = "0444",
            content = desktop_json,
          },
          ".config/onix/design-tokens-catalog.json" = {
            mode = "immutable",
            permissions = "0444",
            content = tokens_json,
          },
          ".config/niri/onix-desktop-bindings.kdl" = {
            mode = "reactive",
            permissions = "0644",
            reload_hook = "niri-reload",
            content = niri_bindings_kdl,
          },
          ".config/niri/onix-window-rules.kdl" = {
            mode = "reactive",
            permissions = "0644",
            reload_hook = "niri-reload",
            content = niri_window_rules_kdl,
          },
          ".config/fuzzel/onix-cockpit.ini" = {
            mode = "reactive",
            permissions = "0644",
            reload_hook = "onix-theme-seed",
            content = fuzzel_ini,
          },
          ".config/helix/onix-theme-meta.json" = {
            mode = "reactive",
            permissions = "0644",
            reload_hook = "onix-theme-seed",
            content = helix_theme_meta_json,
          },
          ".config/starship-onix.toml" = {
            mode = "reactive",
            permissions = "0644",
            reload_hook = "onix-theme-broadcast",
            content = starship_onix_toml,
          },
          ".config/nushell/onix-mantle.nu" = {
            mode = "reactive",
            permissions = "0644",
            content = onix_mantle_nu,
          },
          ".config/fish/conf.d/90-onix-mantle.fish" = {
            mode = "reactive",
            permissions = "0644",
            content = onix_mantle_fish,
          },
          ".config/onix-theme/preferences.json" = {
            mode = "seeded",
            permissions = "0644",
            content = seeded_preferences_json,
          },
          ".config/onix/local-overrides.kdl" = {
            mode = "seeded",
            permissions = "0644",
            content = seeded_local_overrides_kdl,
          },
        },
        user_units = home_manifest_units,
        enabled_user_units = home_manifest_enabled_units,
        credentials = {
          swarm_news_key = {
            provider = "aspen-vault-iroh",
            unit = "swarm-news.service",
            scope = vault_credential_scope,
            artifact = "swarm-news-client",
            file = "swarm-news.key",
            runtime_rel_path = "swarm-news/swarm-news.key",
          },
          kiln_client_token = {
            provider = "aspen-vault-iroh",
            unit = "kiln-fleet-agent.service",
            scope = vault_credential_scope,
            artifact = "kiln-fleet-client",
            file = "kiln-client.token",
            runtime_rel_path = "kiln-fleet/kiln-client.token",
          },
        },
        reload_hooks = {
          "niri-reload" = ["niri", "msg", "action", "load-config-file"],
          "onix-theme-seed" = ["onix-theme", "seed", "--quiet"],
          "onix-theme-broadcast" = ["/etc/onix-desktop/bin/onix-theme-broadcast.nu"],
        },
        # Omit `preflight_workflow` from the host-built `/etc/onix-desktop/home-manifest.json`
        # projection so `mantle home apply /etc/onix-desktop/home-manifest.json` works cleanly
        # on deployed hosts without an `onix-core` repo checkout.
      }
      in
      # Validate eagerly with resolved store-path stand-ins when `onix build` lowers
      # `args.package_paths.*` as `__onix_package:<name>` placeholders (which
      # `onixos_host::resolve_text` substitutes with pinned catalog store paths).
      let _validated_home_manifest =
        (
          home_manifest_base
          & {
            packages = [
              { name = "niri", store_path = pkg_for_validation niri_pkg },
              { name = "nushell", store_path = pkg_for_validation nushell_pkg },
              { name = "jq", store_path = pkg_for_validation jq_pkg },
            ],
          }
        ) | HomeManifestValid
      in
      let home_manifest_projection =
        std.seq
          _validated_home_manifest
          (
            home_manifest_base
            & {
              packages = [
                { name = "niri", store_path = niri_pkg },
                { name = "nushell", store_path = nushell_pkg },
                { name = "jq", store_path = jq_pkg },
              ],
            }
          )
      in

      {
        output.host = {
          packages = [
            p.niri,
            p.nushell,
            p.jq,
          ],
          environment = {
            ONIX_DESKTOP_PROFILE = host_profile,
            ONIX_DESKTOP_DEFAULT_PACK = default_pack,
            ONIX_HOME_MANIFEST = "/etc/onix-desktop/home-manifest.json",
          },
          files = {
            "onix/cockpit-manifest.json".text = cockpit_json,
            "onix/niri-keybinds.json".text = keybinds_json,
            "onix/design-tokens.json".text = tokens_json,
            "onix-desktop/home-manifest.json".text = std.serialize 'Json home_manifest_projection,
            "onix-desktop/bin/onix-theme-broadcast.nu" = {
              text = theme_broadcast_nu,
              mode = "0755",
            },
            "onix-desktop/bin/onix-omni.nu" = {
              text = omni_launcher_nu,
              mode = "0755",
            },
          },
          user_units = noctalia_host_units & theme_seed_host_units,
        },
      },

    tests | not_exported =
      let defaults = interface.roles.host in
      let mock_packages = {
        jq = "/nix/store/00000000000000000000000000000000-jq",
        niri = "/nix/store/00000000000000000000000000000000-niri",
        nushell = "/nix/store/00000000000000000000000000000000-nushell",
      }
      in
      let run = fun machine overrides =>
        (
          impl (
            onix.testing.mock_args {
              service = "onix-desktop",
              role_name = 'host,
              instance_name = "onix-desktop",
              machine_name = machine,
              settings = defaults & overrides,
              packages = mock_packages,
            }
          )
        ).output.host
        | onix.host.HostOutput
      in
      let aspen3_out = run "aspen3" {} in
      let desktop_out =
        run
          "britton-desktop"
          {
            host_profile | force = "britton-desktop",
            default_pack | force = "kanagawa",
            enable_theme_seed | force = false,
            enable_noctalia_sync | force = false,
          }
      in
      let parsed_cockpit = std.deserialize 'Json aspen3_out.files."onix/cockpit-manifest.json".text in
      let parsed_tokens = std.deserialize 'Json aspen3_out.files."onix/design-tokens.json".text in
      let parsed_keybinds = std.deserialize 'Json aspen3_out.files."onix/niri-keybinds.json".text in
      let parsed_home = std.deserialize 'Json aspen3_out.files."onix-desktop/home-manifest.json".text in
      let action_count =
        std.array.fold_left (fun acc c => acc + std.array.length c.actions) 0 parsed_cockpit.categories
      in
      let has_nix_pkg = fun pkg_name =>
        pkg_name == "nix"
        || pkg_name == "nix-store"
        || std.string.is_match "^nix($|[-_])|[-_]nix$" pkg_name
      in
      let plain_cfg = {
        session_user = "brittonr",
        default_pack = "op-xy",
        host_profile = "aspen3",
        enable_theme_seed = true,
        enable_noctalia_sync = true,
      }
      in
      [
        # Zero Nix packages & valid HostOutput
        !(std.array.any has_nix_pkg interface.packages),
        std.array.elem mock_packages.niri aspen3_out.packages,
        std.array.elem mock_packages.nushell aspen3_out.packages,
        std.array.elem mock_packages.jq aspen3_out.packages,

        # Zero-drift SSOT JSON files
        parsed_cockpit.schema == "onix.cockpit.manifest.v1",
        action_count == 52,
        std.array.length parsed_tokens.packOrder == 11,
        parsed_tokens.defaultPack == "op-xy",
        std.record.has_field "cockpit" parsed_keybinds,
        std.array.any (fun b => b.key == "Mod+Alt+Space" && b.spawn == ["onix-menu"]) parsed_keybinds.cockpit,

        # Valid mantle.home-manifest.v1 projection (omits repo-only preflight_workflow on deployed hosts)
        onix.testing.assert_ok (_validate_home_manifest_impl parsed_home),
        parsed_home.schema == "mantle.home-manifest.v1",
        parsed_home.version == 1,
        parsed_home.user == "brittonr",
        !(std.record.has_field "preflight_workflow" parsed_home),

        # Systemd user units
        aspen3_out.user_units."noctalia-niri-sync.path".sections.Path.PathChanged == "%h/.config/niri/noctalia.kdl",
        aspen3_out.user_units."noctalia-niri-sync.service".sections.Unit.ConditionEnvironment == "NIRI_SOCKET",
        aspen3_out.user_units."onix-theme-seed.service".sections.Service.Type == "oneshot",
        aspen3_out.user_units."onix-theme-seed.service".wanted_by == ["graphical-session-pre.target"],

        # Feature gates on britton-desktop profile
        !(std.record.has_field "noctalia-niri-sync.path" desktop_out.user_units),
        !(std.record.has_field "noctalia-niri-sync.service" desktop_out.user_units),
        !(std.record.has_field "onix-theme-seed.service" desktop_out.user_units),
        (std.deserialize 'Json desktop_out.files."onix/design-tokens.json".text).defaultPack == "kanagawa",

        # Negative fail-closed settings validation
        onix.testing.assert_ok (_validate_settings_impl plain_cfg),
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { session_user | force = "root" }))
          "unprivileged account",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { session_user | force = "../evil" }))
          "valid Unix account name",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { default_pack | force = "nonexistent-pack" }))
          "default_pack",
        onix.testing.assert_error_contains
          (_validate_settings_impl (plain_cfg & { host_profile | force = "aspen1" }))
          "host_profile",

        # Lowering package placeholder guard (NIT-3)
        is_package_placeholder "__onix_package:niri",
        is_package_placeholder "__onix_package:mantle-bin",
        !(is_package_placeholder "__onix_package:.."),
        !(is_package_placeholder "__onix_package:foo..bar"),
        !(is_package_placeholder "__onix_package:-leading-dash"),
      ]
      |> std.test.assert_all,
  }
  ) | onix.ServiceModule
