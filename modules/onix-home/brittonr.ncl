# OnixOS Zero-Nix User Home Manifest (`mantle.home-manifest.v1`) for `brittonr`.
#
# Pure-Nickel Single Source of Truth (zero Nix expressions, zero POSIX bash/sh,
# zero plaintext secrets). Dynamically imports the canonical design tokens,
# Onix Cockpit command palette, Niri keybindings, and Mantle desktop manifest so
# palettes, menus, and keybinds can never drift across Home Manager, OnixOS, and
# `mantle home`.
#
# Validate and evaluate with:
#   nickel typecheck modules/onix-home/brittonr.ncl
#   nickel export --format json modules/onix-home/brittonr.ncl
#   mantle eval modules/onix-home/brittonr.ncl --json
#   mantle home plan modules/onix-home/brittonr.ncl --json

let design_tokens = import "../../inventory/home-profiles/brittonr/base/design-tokens.ncl" in
let cockpit_manifest = import "../../inventory/home-profiles/brittonr/noctalia/cockpit/onix-cockpit.ncl" in
let niri_keybinds = import "../../inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl" in
let desktop_manifest = import "../onix-desktop/onix-desktop.ncl" in

# --- Primitive validation predicates (strictly aligned with mantle.home-manifest.v1) ---
let has_ctrl = fun s =>
  std.string.is_match "[\\x00-\\x1f\\x7f]" s
in

let is_non_empty_no_ctrl = fun v =>
  std.is_string v && std.string.length v > 0 && !(has_ctrl v)
in

let is_unix_name = fun v =>
  std.is_string v
  && std.string.is_match "^[a-z_][a-z0-9_-]*$" v
  && v != "root"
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

let is_valid_unit_name = fun v =>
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
  std.is_string tok
  && std.string.is_match "(?i)(^|/)(sh|bash|dash|zsh|ash|ksh|csh|tcsh)$" tok
in

let is_multicall_exec = fun tok =>
  std.is_string tok
  && std.string.is_match "(?i)(^|/)(busybox|toybox)$" tok
in

let is_env_exec = fun tok =>
  std.is_string tok
  && std.string.is_match "(?i)(^|/)env$" tok
in

let is_env_split_flag = fun tok =>
  std.is_string tok
  && std.string.is_match "^(-S|--split-string(=|$))" tok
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

let check_path_overlaps = fun paths =>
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
          (fun m anc =>
            if std.record.has_field anc m then m else std.record.insert anc true m
          )
          acc
          (strict_ancestors p)
      )
      {}
      paths
  in
  let parent_child =
    std.array.filter (fun p => std.record.has_field p ancestor_map) paths
  in
  (std.array.map (fun d => "duplicate managed path \"%{d}\"") exact_check.dups)
  @ (std.array.map (fun pc => "overlapping parent/child managed path \"%{pc}\"") parent_child)
in

# --- Contracts for mantle.home-manifest.v1 ---
let SchemaId =
  std.contract.from_validator (match {
    "mantle.home-manifest.v1" => 'Ok,
    v if std.is_string v => 'Error { message = "schema must be \"mantle.home-manifest.v1\", got \"%{v}\"" },
    _ => 'Error { message = "schema must be \"mantle.home-manifest.v1\"" },
  }
  )
in

let SchemaVersion =
  std.contract.from_validator (match {
    1 => 'Ok,
    _ => 'Error { message = "version must be integer 1" },
  }
  )
in

let UnixName =
  std.contract.from_validator (fun v =>
    if is_unix_name v then
      'Ok
    else
      'Error { message = "user must be an unprivileged Unix account name" }
  )
in

let CleanAbsPath =
  std.contract.from_validator (fun v =>
    if is_clean_abs_path v then
      'Ok
    else
      'Error { message = "home_dir must be a clean absolute path without '..'" }
  )
in

let SafeRelPath =
  std.contract.from_validator (fun v =>
    if is_safe_rel_path v then
      'Ok
    else
      'Error { message = "path must be a clean relative path under $HOME without leading '/' or '..'" }
  )
in

let StorePath =
  std.contract.from_validator (fun v =>
    if is_store_path v then
      'Ok
    else
      'Error { message = "store_path must be a clean /mantle/store/... or /nix/store/... path" }
  )
in

let PackageEntry =
  std.contract.custom (fun label value =>
    if std.is_string value then
      if is_store_path value then
        'Ok value
      else
        label
        |> std.contract.label.with_message "bare package entry must be a valid /mantle/store/... or /nix/store/... path"
        |> std.contract.blame
    else if std.is_record value then
      'Ok (
        value
          | {
            name | std.contract.from_predicate is_safe_token,
            store_path | StorePath,
          }
      )
    else
      label
      |> std.contract.label.with_message "package entry must be a store-path string or { name, store_path }"
      |> std.contract.blame
  )
in

let OwnershipMode =
  std.contract.from_validator (match {
    "immutable" => 'Ok,
    "reactive" => 'Ok,
    "seeded" => 'Ok,
    v if std.is_string v => 'Error { message = "invalid file ownership mode \"%{v}\" (expected immutable, reactive, or seeded)" },
    _ => 'Error { message = "file ownership mode must be a string" },
  }
  )
in

let OctalPermissions =
  std.contract.from_validator (fun v =>
    if is_valid_permissions v then
      'Ok
    else
      'Error { message = "permissions must be a non-zero 4-digit octal string (0001..=0777) or integer in 1..=511" }
  )
in

let Blake3Hex =
  std.contract.from_validator (fun v =>
    if is_blake3_hex v then
      'Ok
    else
      'Error { message = "blake3 must be 64 lowercase hex characters" }
  )
in

let SafeToken =
  std.contract.from_validator (fun v =>
    if is_safe_token v then
      'Ok
    else
      'Error { message = "expected safe identifier token without whitespace, '/', '..', or leading '-'" }
  )
in

let VaultScope =
  std.contract.from_validator (fun v =>
    if is_valid_vault_scope v then
      'Ok
    else
      'Error { message = "credential scope must be \"shared\" or \"machine:<host>\" (\"user\" forbidden)" }
  )
in

let VaultSegment =
  std.contract.from_validator (fun v =>
    if is_valid_vault_segment v then
      'Ok
    else
      'Error { message = "expected safe single vault segment ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ without '/' or '..'" }
  )
in

let RuntimeRelPath =
  std.contract.from_validator (fun v =>
    if is_valid_runtime_rel_path v then
      'Ok
    else
      'Error { message = "runtime_rel_path must be a clean relative path without leading '/' or '..' (<= 1024 bytes, <= 32 segments)" }
  )
in

let VaultUnit =
  std.contract.from_validator (fun v =>
    if is_valid_vault_unit v then
      'Ok
    else
      'Error { message = "credential unit must match ^[A-Za-z0-9][A-Za-z0-9._@-]{0,127}$ without '/', ':', or '..'" }
  )
in

let AspenVaultIrohProvider =
  std.contract.from_validator (match {
    "aspen-vault-iroh" => 'Ok,
    v if std.is_string v => 'Error { message = "credential provider must be \"aspen-vault-iroh\", got \"%{v}\" (aspen-vault-socket and HTTP forbidden)" },
    _ => 'Error { message = "credential provider must be \"aspen-vault-iroh\"" },
  }
  )
in

let ReloadHookArgv =
  std.contract.from_validator (fun v =>
    if is_safe_reload_argv v then
      'Ok
    else
      'Error { message = "reload_hook argv must be a non-empty array of clean non-shell arguments (sh -c / bash -c forbidden)" }
  )
in

let PreflightWorkflowPath =
  std.contract.from_validator (fun v =>
    if is_safe_rel_path v && std.string.is_match "\\.ncl$" v then
      'Ok
    else
      'Error { message = "preflight_workflow must be a clean relative .ncl path without '..'" }
  )
in

let HomeFileRecord = {
  mode | OwnershipMode,
  source_path | StorePath | optional,
  content | String | optional,
  permissions | OctalPermissions | optional,
  reload_hook | SafeToken | optional,
  blake3 | Blake3Hex | optional,
}
in

let HomeFileInvariant =
  std.contract.from_validator (fun entry =>
    let has_src = std.record.has_field "source_path" entry in
    let has_content = std.record.has_field "content" entry in
    if has_src == has_content then
      'Error { message = "file entry must define exactly one of source_path or content" }
    else if std.record.has_field "reload_hook" entry && entry.mode != "reactive" then
      'Error { message = "reload_hook is only permitted on reactive files, not mode \"%{entry.mode}\"" }
    else
      'Ok
  )
in

let HomeFile = std.contract.Sequence [HomeFileRecord, HomeFileInvariant] in

let CredentialEntry = {
  provider | AspenVaultIrohProvider,
  unit | VaultUnit,
  scope | VaultScope,
  artifact | VaultSegment,
  file | VaultSegment,
  runtime_rel_path | RuntimeRelPath | optional,
}
in

let HomeManifestRecord = {
  schema | SchemaId,
  version | SchemaVersion,
  user | UnixName,
  home_dir | CleanAbsPath | optional,
  packages | Array PackageEntry,
  files | { _ : HomeFile },
  user_units | { _ : String },
  credentials | { _ : CredentialEntry },
  reload_hooks | { _ : ReloadHookArgv },
  preflight_workflow | PreflightWorkflowPath | optional,
}
in

let HomeManifestInvariant =
  std.contract.from_validator (fun m =>
    let file_keys = std.record.fields m.files in
    let unit_keys = std.record.fields m.user_units in
    let hook_keys = std.record.fields m.reload_hooks in
    let cred_entries = std.record.to_array m.credentials in

    let dup_pkg_names =
      (
        m.packages
        |> std.array.fold_left
          (fun acc pkg =>
            if std.is_record pkg && std.record.has_field "name" pkg && std.is_string pkg.name then
              if std.record.has_field pkg.name acc.seen then
                { seen = acc.seen, dups = acc.dups @ [pkg.name] }
              else
                { seen = std.record.insert pkg.name true acc.seen, dups = acc.dups }
            else
              acc
          )
          { seen = {}, dups = [] }
      ).dups
      |> std.array.map (fun d => "duplicate package name \"%{d}\"")
    in
    let bad_file_keys =
      file_keys
      |> std.array.filter (fun k => !(is_safe_rel_path k))
      |> std.array.map (fun k => "invalid relative file target \"%{k}\"")
    in
    let bad_unit_keys =
      unit_keys
      |> std.array.filter (fun k => !(is_valid_unit_name k))
      |> std.array.map (fun k => "invalid user_units key \"%{k}\"")
    in
    let empty_units =
      std.record.to_array m.user_units
      |> std.array.filter (fun e => std.string.length (std.string.trim e.value) == 0 || std.string.contains "\u{0000}" e.value)
      |> std.array.map (fun e => "user unit \"%{e.field}\" must have non-empty NUL-free unit text")
    in
    let bad_cred_keys =
      cred_entries
      |> std.array.filter (fun e => !(is_safe_token e.field))
      |> std.array.map (fun e => "invalid credentials key \"%{e.field}\"")
    in
    let bad_hook_keys =
      hook_keys
      |> std.array.filter (fun k => !(is_safe_token k))
      |> std.array.map (fun k => "invalid reload_hooks key \"%{k}\"")
    in
    let dangling_hooks =
      std.record.to_array m.files
      |> std.array.flat_map (fun e =>
        if std.record.has_field "reload_hook" e.value
        && !(std.array.elem e.value.reload_hook hook_keys) then
          ["file \"%{e.field}\" references unknown reload_hook \"%{e.value.reload_hook}\""]
        else
          []
      )
    in
    let unit_paths =
      unit_keys |> std.array.map (fun u => ".config/systemd/user/%{u}")
    in
    let cred_runtime_paths =
      cred_entries
      |> std.array.map (fun e =>
        if std.record.has_field "runtime_rel_path" e.value then
          e.value.runtime_rel_path
        else
          "%{e.value.artifact}/%{e.value.file}"
      )
    in
    let overlap_errors =
      (check_path_overlaps (file_keys @ unit_paths))
      @ (check_path_overlaps cred_runtime_paths)
    in
    let errors =
      dup_pkg_names
      @ bad_file_keys
      @ bad_unit_keys
      @ empty_units
      @ bad_cred_keys
      @ bad_hook_keys
      @ dangling_hooks
      @ overlap_errors
    in
    if std.array.length errors > 0 then
      'Error {
        message = "mantle.home-manifest.v1 invariant failed",
        notes = errors,
      }
    else
      'Ok
  )
in

let HomeManifest = std.contract.Sequence [HomeManifestRecord, HomeManifestInvariant] in

# --- Pure-Nickel rendering helpers derived dynamically from the 4 SSOTs ---
let target_user = "brittonr" in
let default_pack_id = design_tokens.defaultPack in
let selected_pack = design_tokens.packs."%{default_pack_id}" in
let terminal_cmd = desktop_manifest.meta.terminal in

let no_hash = fun hex =>
  std.string.substring 1 (std.string.length hex) hex
in

let kdl_quote = fun s =>
  let escaped = s |> std.string.replace "\\" "\\\\" |> std.string.replace "\"" "\\\"" in
  "\"%{escaped}\""
in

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

# Adapt terminal spawns for Rio and replace legacy `sh -c` xcwd wrappers with
# pure Nushell argv so the rendered reactive KDL contains zero `sh -c`.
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

let render_action_line = fun b =>
  let body =
    if std.record.has_field "args" b then
      "%{b.action} %{b.args};"
    else
      "%{b.action};"
  in
  "    %{b.key} { %{body} }"
in

let render_spawn_line = fun brightness_target b =>
  let argv_kdl =
    normalize_spawn_argv brightness_target b.spawn
    |> std.array.map kdl_quote
    |> std.string.join " "
  in
  "    %{b.key} { spawn %{argv_kdl}; }"
in

let render_raw_line = fun b =>
  let raw_kdl = std.string.replace "%%" "%" b.raw in
  "    %{b.key} { %{raw_kdl}; }"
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

let raw_group_names = [
  "resize",
]
in

let all_rendered_groups = action_group_names @ spawn_group_names @ raw_group_names in
let unrendered_groups =
  std.record.fields niri_keybinds
  |> std.array.filter (fun g => !(std.array.elem g all_rendered_groups))
in

let niri_bindings_kdl =
  if std.array.length unrendered_groups > 0 then
    std.fail_with "brittonr.ncl: unrendered niri-keybinds.ncl group(s): %{std.string.join ", " unrendered_groups}"
  else
    let action_lines =
      action_group_names
      |> std.array.flat_map (fun g => std.record.get g niri_keybinds)
      |> std.array.map render_action_line
    in
    let spawn_lines =
      spawn_group_names
      |> std.array.flat_map (fun g => std.record.get g niri_keybinds)
      |> std.array.map (render_spawn_line "eDP-1")
    in
    let raw_lines =
      raw_group_names
      |> std.array.flat_map (fun g => std.record.get g niri_keybinds)
      |> std.array.map render_raw_line
    in
    let all_lines = std.string.join "\n" (action_lines @ spawn_lines @ raw_lines) in
    m%"
      // OnixOS Desktop Niri Bindings — derived dynamically from
      // inventory/home-profiles/brittonr/noctalia/lib/niri-keybinds.ncl
      // (zero duplication, zero POSIX sh -c).
      binds {
      %{all_lines}
      }
    "%
in

let fuzzel_cockpit_ini =
  m%"
    # OnixOS Cockpit Fuzzel Theme — derived from design-tokens.ncl (%{selected_pack.label} / %{selected_pack.id}) & onix-cockpit.ncl
    [main]
    font=%{selected_pack.geometry.fontFamily}:size=%{std.to_string selected_pack.geometry.fontSize}
    prompt=%{cockpit_manifest.prompt}

    [colors]
    background=%{no_hash selected_pack.surface.panel}f2
    text=%{no_hash selected_pack.ink.primary}ff
    prompt=%{no_hash selected_pack.accent.primary}ff
    placeholder=%{no_hash selected_pack.ink.subtle}ff
    input=%{no_hash selected_pack.ink.primary}ff
    match=%{no_hash selected_pack.accent.primary}ff
    selection=%{no_hash selected_pack.surface.selection}ff
    selection-text=%{no_hash selected_pack.ink.primary}ff
    selection-match=%{no_hash selected_pack.accent.primary}ff
    counter=%{no_hash selected_pack.ink.muted}ff
    border=%{no_hash selected_pack.surface.hairline}ff

    [border]
    width=%{std.to_string selected_pack.geometry.borderWidth}
    radius=%{std.to_string selected_pack.geometry.radius}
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

let noctalia_niri_sync_path_unit =
  m%"
    [Unit]
    Description=Watch noctalia.kdl for live colour changes

    [Path]
    PathChanged=%h/.config/niri/noctalia.kdl

    [Install]
    WantedBy=default.target
  "%
in

let noctalia_niri_sync_service_unit =
  m%"
    [Unit]
    Description=Reload Niri configuration after Noctalia colour change
    ConditionEnvironment=NIRI_SOCKET

    [Service]
    Type=oneshot
    ExecStart=/run/current-system/sw/bin/niri msg action load-config-file
  "%
in

let onix_theme_seed_service_unit =
  m%"
    [Unit]
    Description=Seed active OnixOS theme files before graphical session start
    PartOf=graphical-session-pre.target
    Before=graphical-session.target
    ConditionFileIsExecutable=/etc/profiles/per-user/%{target_user}/bin/onix-theme

    [Service]
    Type=oneshot
    RemainAfterExit=yes
    Environment=ONIX_DESKTOP_PROFILE=aspen3
    Environment=ONIX_DESKTOP_DEFAULT_PACK=%{selected_pack.id}
    Environment=ONIX_THEMES_CATALOG=/etc/onix/design-tokens.json
    ExecStart=/etc/profiles/per-user/%{target_user}/bin/onix-theme seed --quiet

    [Install]
    WantedBy=graphical-session-pre.target
  "%
in

# --- Canonical mantle.home-manifest.v1 output ---
{
  schema = "mantle.home-manifest.v1",
  version = 1,
  user = target_user,
  packages = [],

  files = {
    # Tier 1: immutable (declarative SSOT JSON projections, read-only;
    # prefixed with `mantle-` for cockpit-manifest & niri-keybinds so
    # hm-aspen3 and mantle-home-aspen3 own strictly disjoint file sets)
    ".config/onix/mantle-cockpit-manifest.json" = {
      mode = "immutable",
      permissions = "0444",
      content = std.serialize 'Json cockpit_manifest,
    },
    ".config/onix/mantle-niri-keybinds.json" = {
      mode = "immutable",
      permissions = "0444",
      content = std.serialize 'Json niri_keybinds,
    },
    ".config/onix/desktop-manifest.json" = {
      mode = "immutable",
      permissions = "0444",
      content = std.serialize 'Json desktop_manifest,
    },
    ".config/onix/design-tokens-catalog.json" = {
      mode = "immutable",
      permissions = "0444",
      content = std.serialize 'Json design_tokens,
    },

    # Tier 2: reactive (early-cutoff typed reload hooks, zero sh -c)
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
      content = fuzzel_cockpit_ini,
    },
    ".config/helix/onix-theme-meta.json" = {
      mode = "reactive",
      permissions = "0644",
      reload_hook = "onix-theme-seed",
      content = helix_theme_meta_json,
    },

    # Tier 3: seeded (write-once mutable user configs, zero *.hm-bak collisions)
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

  user_units = {
    "noctalia-niri-sync.path" = noctalia_niri_sync_path_unit,
    "noctalia-niri-sync.service" = noctalia_niri_sync_service_unit,
    "onix-theme-seed.service" = onix_theme_seed_service_unit,
  },

  credentials = {
    swarm_news_key = {
      provider = "aspen-vault-iroh",
      unit = "swarm-news.service",
      scope = "machine:aspen3",
      artifact = "swarm-news-client",
      file = "swarm-news.key",
      runtime_rel_path = "swarm-news/swarm-news.key",
    },
    kiln_client_token = {
      provider = "aspen-vault-iroh",
      unit = "kiln-fleet-agent.service",
      scope = "machine:aspen3",
      artifact = "kiln-fleet-client",
      file = "kiln-client.token",
      runtime_rel_path = "kiln-fleet/kiln-client.token",
    },
  },

  reload_hooks = {
    "niri-reload" = ["niri", "msg", "action", "load-config-file"],
    "onix-theme-seed" = ["onix-theme", "seed", "--quiet"],
  },

  preflight_workflow = "workflows/onix-desktop-verify.ncl",
} | HomeManifest
