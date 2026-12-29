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
    && !(std.string.contains "/" v)
    && std.string.is_match "^[A-Za-z0-9_@.-]+\\.(service|path|timer)$" v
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
        let creds_map = if std.record.has_field "credentials" m then m.credentials else {} in
        let hooks_map = if std.record.has_field "reload_hooks" m then m.reload_hooks else {} in
        if !(std.is_array pkgs) then
          'Error { message = "home-manifest: packages must be an array" }
        else if !(std.is_record files_map) then
          'Error { message = "home-manifest: files must be a record" }
        else if !(std.is_record units_map) then
          'Error { message = "home-manifest: user_units must be a record" }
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
                ["user_units.'%{e.field}': unit name must match *.service, *.path, or *.timer"]
              else if !(std.is_string e.value)
              || std.string.length (std.string.trim e.value) == 0
              || std.string.contains "\u{0000}" e.value then
                ["user_units.'%{e.field}': unit text must be a non-empty NUL-free string"]
              else
                []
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
          let all_home_paths =
            (std.record.fields files_map)
            @ (std.record.fields units_map |> std.array.map (fun u => ".config/systemd/user/%{u}"))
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
          let all_errs = pkg_errs @ dup_pkg_errs @ hook_errs @ file_errs @ unit_errs @ cred_errs @ overlap_errs in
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
      let body = std.string.join "\n" (action_lines @ spawn_lines @ raw_lines) in
      m%"
        // OnixOS Desktop Niri Bindings — derived dynamically from
        // inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl
        // (zero duplication, zero POSIX sh -c).
        binds {
        %{body}
        }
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
        credentials = {
          swarm_news_key = {
            provider = "aspen-vault-iroh",
            unit = "swarm-news.service",
            scope = "machine:%{host_profile}",
            artifact = "swarm-news-client",
            file = "swarm-news.key",
            runtime_rel_path = "swarm-news/swarm-news.key",
          },
          kiln_client_token = {
            provider = "aspen-vault-iroh",
            unit = "kiln-fleet-agent.service",
            scope = "machine:%{host_profile}",
            artifact = "kiln-fleet-client",
            file = "kiln-client.token",
            runtime_rel_path = "kiln-fleet/kiln-client.token",
          },
        },
        reload_hooks = {
          "niri-reload" = ["niri", "msg", "action", "load-config-file"],
          "onix-theme-seed" = ["onix-theme", "seed", "--quiet"],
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
