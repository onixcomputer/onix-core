# Typed Nickel `WrapperModule` library for `mantle.wrapper.v1`.
#
# Replaces `nix-wrapper-modules` (`wlib.wrapPackage` + `evalPackage` + `.override`/`.overrideAttrs`)
# with statically typed, fail-closed, pure-Nickel wrapper specs that compile directly to
# BLAKE3-sealed zero-shell executables via `mantle wrap build`.
#
# Exports:
#   - `WrapperSpec`           : contract enforcing full `mantle.wrapper.v1` schema + DAG invariants
#   - `_validate_wrapper_spec`: pure fail-closed validator returning `'Ok | 'Error { message, notes }`
#   - `wrap`                  : `fun spec => (defaults & spec) | WrapperSpec`
#   - `compose`               : algebraic composer `fun base override => ... | WrapperSpec`
#   - `flag`                  : `fun id args => { id, args, before = ["user-args"], after = [] }`
#   - `after_flag`            : `fun id after_ids args => { id, args, before = [], after = after_ids }`
#   - `vault_cred`            : `fun scope artifact file unit env_var => { provider = "aspen-vault-iroh", ... }`
#   - `FlagNode`, `ConfigFile`, `Credential`, `defaults`

let max_config_file_bytes = 2 * 1024 * 1024 in
let max_token_bytes = 128 in
let max_rel_path_bytes = 1024 in
let max_path_depth = 32 in

let allowed_spec_fields = [
  "schema",
  "version",
  "name",
  "bin_name",
  "executable",
  "argv0",
  "clean_env",
  "env_keep",
  "env_unset",
  "env",
  "env_default",
  "chdir",
  "path_prepend",
  "path_append",
  "flags",
  "config_files",
  "credentials",
]
in

let allowed_flag_fields = ["id", "args", "before", "after"] in
let allowed_config_file_fields = ["content", "permissions"] in
let allowed_cred_fields = ["provider", "scope", "artifact", "file", "unit", "env_var"] in

let forbidden_secret_fields = [
  "secret",
  "secrets",
  "token",
  "password",
  "passwd",
  "api_key",
  "private_key",
  "secret_key",
  "signing_key",
  "cookie",
  "plaintext",
  "value",
]
in

let has_nul = fun s =>
  std.string.is_match "\\x00" s
in

let has_ctrl = fun s =>
  std.string.is_match "[\\x00-\\x1f\\x7f]" s
in

let is_valid_name = fun v =>
  std.is_string v
  && std.string.length v >= 1
  && std.string.length v <= 128
  && !(has_ctrl v)
  && !(std.string.contains ".." v)
  && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]*$" v
in

let is_valid_bin_name = fun v =>
  std.is_string v
  && std.string.length v >= 1
  && std.string.length v <= 128
  && !(has_ctrl v)
  && !(std.string.contains "/" v)
  && !(std.string.contains ".." v)
  && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._+-]*$" v
in

let is_valid_executable = fun v =>
  std.is_string v
  && std.string.length v > 1
  && !(has_ctrl v)
  && !(std.string.contains "//" v)
  && !(std.string.contains "\\" v)
  && std.string.is_match "^/[A-Za-z0-9._+:@/-]+$" v
  && (
    let rest = std.string.substring 1 (std.string.length v) v in
    std.string.split "/" rest
    |> std.array.all (fun seg => seg != "" && seg != "." && seg != "..")
  )
in

let is_safe_token = fun v =>
  std.is_string v
  && std.string.length v >= 1
  && std.string.length v <= max_token_bytes
  && !(has_ctrl v)
  && !(std.string.contains ".." v)
  && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]*$" v
in

let is_valid_env_name = fun v =>
  std.is_string v
  && std.string.length v >= 1
  && std.string.length v <= max_token_bytes
  && !(has_ctrl v)
  && std.string.is_match "^[A-Za-z_][A-Za-z0-9_]*$" v
in

let is_valid_env_value = fun v =>
  std.is_string v && !(has_nul v)
in

let is_valid_path_dir = fun v =>
  std.is_string v
  && std.string.length v > 1
  && !(has_ctrl v)
  && !(std.string.contains ":" v)
  && !(std.string.contains "//" v)
  && !(std.string.contains "\\" v)
  && std.string.is_match "^/[A-Za-z0-9._+/@-]+$" v
  && (
    let rest = std.string.substring 1 (std.string.length v) v in
    std.string.split "/" rest
    |> std.array.all (fun seg => seg != "" && seg != "." && seg != "..")
  )
in

let is_valid_flag_id = fun v =>
  is_safe_token v && v != "user-args"
in

let is_valid_rel_config_path = fun v =>
  std.is_string v
  && std.string.length v >= 1
  && std.string.length v <= max_rel_path_bytes
  && !(has_ctrl v)
  && std.string.substring 0 1 v != "/"
  && !(std.string.contains "//" v)
  && !(std.string.contains "\\" v)
  && std.string.is_match "^[A-Za-z0-9._/@+-]+$" v
  && (
    let segs = std.string.split "/" v in
    std.array.length segs <= max_path_depth
    && (segs |> std.array.all (fun seg => seg != "" && seg != "." && seg != ".."))
  )
in

let is_valid_octal_permissions = fun v =>
  std.is_string v
  && std.string.is_match "^0[0-7]{3}$" v
  && v != "0000"
in

let forbidden_env_vars = [
  "LD_PRELOAD",
  "LD_LIBRARY_PATH",
  "LD_AUDIT",
  "LD_DEBUG",
  "LD_DYNAMIC_WEAK",
  "LD_ORIGIN_PATH",
  "LD_PROFILE",
  "LD_SHOW_AUXV",
  "LD_USE_LOAD_BIAS",
  "DYLD_INSERT_LIBRARIES",
  "DYLD_LIBRARY_PATH",
  "DYLD_FRAMEWORK_PATH",
  "IFS",
  "BASH_ENV",
  "ENV",
  "SHELLOPTS",
  "BASHOPTS",
  "PS4",
  "PROMPT_COMMAND",
  "GCONV_PATH",
  "ASPEN_VAULT_IROH_ADDR",
  "ASPEN_VAULT_IROH_KEY_FILE",
  "ASPEN_VAULT_IROH_TRANSPORT_JSON",
  "CREDENTIALS_DIRECTORY",
]
in

let is_forbidden_env_var = fun v =>
  std.array.elem v forbidden_env_vars
  || std.string.is_match "^(LD_|DYLD_)" v
in

let is_forbidden_cred_env_var = fun v =>
  is_forbidden_env_var v || v == "PATH"
in

let is_valid_argv0 = fun v =>
  std.is_string v
  && std.string.length v >= 1
  && std.string.length v <= 256
  && !(has_ctrl v)
in

let is_valid_chdir = fun v =>
  if !(std.is_string v) || std.string.length v == 0 || std.string.length v > max_rel_path_bytes || has_ctrl v then
    false
  else if v == "/" || v == "${CONFIG_DIR}" then
    true
  else if std.string.length v > 14 && std.string.substring 0 14 v == "${CONFIG_DIR}/" then
    let rel = std.string.substring 14 (std.string.length v) v in
    is_valid_rel_config_path rel
  else
    is_valid_path_dir v
in

let is_valid_cred_key = is_safe_token in

let is_valid_cred_scope = fun v =>
  std.is_string v
  && !(has_ctrl v)
  && !(std.string.is_match "\\s" v)
  && !(std.string.contains ".." v)
  && (
    v == "shared"
    || std.string.is_match "^machine:[A-Za-z0-9][A-Za-z0-9._-]{0,63}$" v
  )
in

let is_valid_cred_segment = fun v =>
  std.is_string v
  && std.string.length v >= 1
  && std.string.length v <= max_token_bytes
  && !(has_ctrl v)
  && !(std.string.is_match "\\s" v)
  && !(std.string.contains "/" v)
  && !(std.string.contains ".." v)
  && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$" v
in

let is_valid_cred_artifact = is_valid_cred_segment in
let is_valid_cred_file = is_valid_cred_segment in

let is_valid_cred_unit = fun v =>
  std.is_string v
  && std.string.length v >= 1
  && std.string.length v <= max_token_bytes
  && !(has_ctrl v)
  && !(std.string.is_match "\\s" v)
  && !(std.string.contains "/" v)
  && !(std.string.contains ".." v)
  && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._@:-]{0,127}$" v
in

let dedup = fun arr =>
  std.array.fold_left
    (fun acc item => if std.array.elem item acc then acc else acc @ [item])
    []
    arr
in

let field_or = fun obj k fallback =>
  if std.record.has_field k obj then
    std.record.get k obj
  else
    fallback
in

let merge_override_record = fun base_rec over_rec =>
  let base_only =
    std.record.to_array base_rec
    |> std.array.filter (fun kv => !(std.record.has_field kv.field over_rec))
  in
  std.record.from_array (base_only @ std.record.to_array over_rec)
in

let validate_unknown_fields = fun context allowed obj =>
  std.record.fields obj
  |> std.array.sort std.string.compare
  |> std.array.flat_map (fun k =>
    if std.array.elem k allowed then
      []
    else if std.array.elem k forbidden_secret_fields then
      ["%{context}: forbidden inline secret field '%{k}' (use credentials with aspen-vault-iroh)"]
    else
      ["%{context}: unknown field '%{k}'"]
  )
in

let validate_env_name_list = fun field_name arr =>
  if !(std.is_array arr) then
    ["%{field_name}: must be an array of env var names"]
  else
    arr
    |> std.array.flat_map (fun item =>
      if is_valid_env_name item then
        []
      else
        ["%{field_name}: invalid env var name '%{std.to_string item}' (must match ^[A-Za-z_][A-Za-z0-9_]*$)"]
    )
in

let validate_path_dir_list = fun field_name arr =>
  if !(std.is_array arr) then
    ["%{field_name}: must be an array of clean absolute directory paths"]
  else
    arr
    |> std.array.flat_map (fun item =>
      if is_valid_path_dir item then
        []
      else
        ["%{field_name}: invalid directory path '%{std.to_string item}' (must be clean absolute path without ':', '..', or control chars)"]
    )
in

let validate_env_record = fun env_rec =>
  if !(std.is_record env_rec) then
    ["env: must be a record mapping env var names to strings"]
  else
    std.record.fields env_rec
    |> std.array.sort std.string.compare
    |> std.array.flat_map (fun k =>
      let v = std.record.get k env_rec in
      let key_err =
        if is_valid_env_name k then
          []
        else
          ["env.'%{k}': invalid env var name (must match ^[A-Za-z_][A-Za-z0-9_]*$)"]
      in
      let val_err =
        if is_valid_env_value v then
          []
        else
          ["env.'%{k}': value must be a NUL-free string"]
      in
      key_err @ val_err
    )
in

let validate_env_default_record = fun env_rec =>
  if !(std.is_record env_rec) then
    ["env_default: must be a record mapping env var names to strings"]
  else
    std.record.fields env_rec
    |> std.array.sort std.string.compare
    |> std.array.flat_map (fun k =>
      let v = std.record.get k env_rec in
      let key_err =
        if !(is_valid_env_name k) then
          ["env_default.'%{k}': invalid env var name (must match ^[A-Za-z_][A-Za-z0-9_]*$)"]
        else if is_forbidden_env_var k then
          ["env_default.'%{k}': forbidden env var name"]
        else
          []
      in
      let val_err =
        if is_valid_env_value v then
          []
        else
          ["env_default.'%{k}': value must be a NUL-free string"]
      in
      key_err @ val_err
    )
in

let validate_flags = fun flags =>
  if !(std.is_array flags) then
    ["flags: must be an array of FlagNode records"]
  else
    let structural_errors =
      flags
      |> std.array.flat_map (fun node =>
        if !(std.is_record node) then
          ["flags: every entry must be a record"]
        else
          let unknown_errs = validate_unknown_fields "flags" allowed_flag_fields node in
          let id_err =
            if !(std.record.has_field "id" node) then
              ["flags: missing required field 'id'"]
            else if !(is_valid_flag_id node.id) then
              ["flags: invalid flag id '%{std.to_string node.id}' (must match ^[A-Za-z0-9][A-Za-z0-9._-]*$ and not be 'user-args')"]
            else
              []
          in
          let node_label =
            if std.record.has_field "id" node && std.is_string node.id then
              "flags.'%{node.id}'"
            else
              "flags.<unknown>"
          in
          let args_err =
            if !(std.record.has_field "args" node) then
              ["%{node_label}: missing required field 'args'"]
            else if !(std.is_array node.args) || std.array.length node.args == 0 then
              ["%{node_label}: 'args' must be a non-empty array of strings"]
            else
              node.args
              |> std.array.flat_map (fun arg =>
                if std.is_string arg && !(has_nul arg) then
                  []
                else
                  ["%{node_label}: every element in 'args' must be a NUL-free string"]
              )
          in
          let before_err =
            if std.record.has_field "before" node then
              if !(std.is_array node.before) then
                ["%{node_label}: 'before' must be an array of flag ids"]
              else
                node.before
                |> std.array.flat_map (fun t =>
                  if std.is_string t && std.string.length t > 0 && !(has_ctrl t) then
                    []
                  else
                    ["%{node_label}: invalid 'before' reference '%{std.to_string t}'"]
                )
            else
              []
          in
          let after_err =
            if std.record.has_field "after" node then
              if !(std.is_array node.after) then
                ["%{node_label}: 'after' must be an array of flag ids"]
              else
                node.after
                |> std.array.flat_map (fun t =>
                  if std.is_string t && std.string.length t > 0 && !(has_ctrl t) then
                    []
                  else
                    ["%{node_label}: invalid 'after' reference '%{std.to_string t}'"]
                )
            else
              []
          in
          unknown_errs @ id_err @ args_err @ before_err @ after_err
      )
    in
    let valid_nodes =
      flags
      |> std.array.filter (fun node =>
        std.is_record node
        && std.record.has_field "id" node
        && is_valid_flag_id node.id
      )
      |> std.array.map (fun node => {
        id = node.id,
        before =
          if std.record.has_field "before" node && std.is_array node.before then
            std.array.filter std.is_string node.before
          else
            [],
        after =
          if std.record.has_field "after" node && std.is_array node.after then
            std.array.filter std.is_string node.after
          else
            [],
      })
    in
    let all_ids = std.array.map (fun n => n.id) valid_nodes in
    let unique_ids = dedup all_ids in
    let dup_errors =
      unique_ids
      |> std.array.flat_map (fun id =>
        let count = std.array.length (std.array.filter (fun x => x == id) all_ids) in
        if count > 1 then
          ["flags: duplicate flag id '%{id}'"]
        else
          []
      )
    in
    let valid_targets = unique_ids @ ["user-args"] in
    let ref_errors =
      valid_nodes
      |> std.array.flat_map (fun node =>
        let b_errs =
          node.before
          |> std.array.flat_map (fun target =>
            if target == node.id then
              ["flags.'%{node.id}': self-loop in 'before' referencing '%{target}'"]
            else if !(std.array.elem target valid_targets) then
              ["flags.'%{node.id}': unknown 'before' reference '%{target}'"]
            else
              []
          )
        in
        let a_errs =
          node.after
          |> std.array.flat_map (fun target =>
            if target == node.id then
              ["flags.'%{node.id}': self-loop in 'after' referencing '%{target}'"]
            else if !(std.array.elem target valid_targets) then
              ["flags.'%{node.id}': unknown 'after' reference '%{target}'"]
            else
              []
          )
        in
        b_errs @ a_errs
      )
    in
    let cycle_errors =
      if std.array.length dup_errors > 0 || std.array.length ref_errors > 0 then
        []
      else
        let edges =
          valid_nodes
          |> std.array.flat_map (fun node =>
            (node.before |> std.array.map (fun b => { src = node.id, dst = b }))
            @ (node.after |> std.array.map (fun a => { src = a, dst = node.id }))
          )
        in
        let verts = unique_ids @ ["user-args"] in
        let remaining =
          std.array.fold_left
            (fun rem _step =>
              rem
              |> std.array.filter (fun v =>
                std.array.any (fun e => e.dst == v && std.array.elem e.src rem) edges
              )
            )
            verts
            verts
        in
        if std.array.length remaining > 0 then
          ["flags: cycle detected in flag DAG involving [%{std.string.join ", " remaining}]"]
        else
          []
    in
    structural_errors @ dup_errors @ ref_errors @ cycle_errors
in

let validate_config_files = fun cfgs =>
  if !(std.is_record cfgs) then
    ["config_files: must be a record mapping relative paths to { content, permissions }"]
  else
    let sorted_paths = std.record.fields cfgs |> std.array.sort std.string.compare in
    let per_file_errs =
      sorted_paths
      |> std.array.flat_map (fun rel_path =>
        let entry = std.record.get rel_path cfgs in
        let path_err =
          if is_valid_rel_config_path rel_path then
            []
          else
            ["config_files.'%{rel_path}': invalid relative path (must have no leading '/', no '..', no control chars, <= 1024 bytes, <= 32 segments)"]
        in
        let entry_errs =
          if !(std.is_record entry) then
            ["config_files.'%{rel_path}': entry must be a record"]
          else
            let unknown_errs = validate_unknown_fields "config_files.'%{rel_path}'" allowed_config_file_fields entry in
            let content_err =
              if !(std.record.has_field "content" entry) then
                ["config_files.'%{rel_path}': missing required field 'content'"]
              else if !(std.is_string entry.content) || has_nul entry.content then
                ["config_files.'%{rel_path}': 'content' must be a NUL-free string"]
              else if std.string.length entry.content > max_config_file_bytes then
                ["config_files.'%{rel_path}': 'content' exceeds 2 MiB maximum size"]
              else
                []
            in
            let perms_err =
              if std.record.has_field "permissions" entry then
                if is_valid_octal_permissions entry.permissions then
                  []
                else
                  ["config_files.'%{rel_path}': invalid permissions '%{std.to_string entry.permissions}' (must be octal string 0001..=0777)"]
              else
                []
            in
            unknown_errs @ content_err @ perms_err
        in
        path_err @ entry_errs
      )
    in
    let valid_paths = sorted_paths |> std.array.filter is_valid_rel_config_path in
    let overlap_errs =
      valid_paths
      |> std.array.flat_map (fun p_a =>
        let prefix = "%{p_a}/" in
        let prefix_len = std.string.length prefix in
        valid_paths
        |> std.array.flat_map (fun p_b =>
          if
            p_b != p_a
            && std.string.length p_b > prefix_len
            && std.string.substring 0 prefix_len p_b == prefix
          then
            ["config_files: overlapping file/directory prefix paths '%{p_a}' and '%{p_b}'"]
          else
            []
        )
      )
    in
    per_file_errs @ overlap_errs
in

let validate_credentials = fun env_keys env_default_keys creds =>
  if !(std.is_record creds) then
    ["credentials: must be a record mapping safe keys to aspen-vault-iroh bindings"]
  else
    let sorted_keys = std.record.fields creds |> std.array.sort std.string.compare in
    let per_cred_errs =
      sorted_keys
      |> std.array.flat_map (fun key =>
        let entry = std.record.get key creds in
        let key_err =
          if is_valid_cred_key key then
            []
          else
            ["credentials.'%{key}': invalid credential key (must match ^[A-Za-z0-9][A-Za-z0-9._-]*$, len 1..=128, no '..')"]
        in
        let entry_errs =
          if !(std.is_record entry) then
            ["credentials.'%{key}': entry must be a record"]
          else
            let unknown_errs = validate_unknown_fields "credentials.'%{key}'" allowed_cred_fields entry in
            let provider_err =
              if !(std.record.has_field "provider" entry) then
                ["credentials.'%{key}': missing required field 'provider'"]
              else if entry.provider != "aspen-vault-iroh" then
                ["credentials.'%{key}': provider must be \"aspen-vault-iroh\", got '%{std.to_string entry.provider}' (aspen-vault-socket and HTTP forbidden)"]
              else
                []
            in
            let scope_err =
              if !(std.record.has_field "scope" entry) then
                ["credentials.'%{key}': missing required field 'scope'"]
              else if !(is_valid_cred_scope entry.scope) then
                ["credentials.'%{key}': invalid scope '%{std.to_string entry.scope}' (must be \"shared\" or \"machine:<host>\" without '..')"]
              else
                []
            in
            let artifact_err =
              if !(std.record.has_field "artifact" entry) then
                ["credentials.'%{key}': missing required field 'artifact'"]
              else if !(is_valid_cred_artifact entry.artifact) then
                ["credentials.'%{key}': invalid artifact '%{std.to_string entry.artifact}' (must match ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ without '/' or '..')"]
              else
                []
            in
            let file_err =
              if !(std.record.has_field "file" entry) then
                ["credentials.'%{key}': missing required field 'file'"]
              else if !(is_valid_cred_file entry.file) then
                ["credentials.'%{key}': invalid file '%{std.to_string entry.file}' (must match ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ without '/' or '..')"]
              else
                []
            in
            let unit_err =
              if !(std.record.has_field "unit" entry) then
                ["credentials.'%{key}': missing required field 'unit'"]
              else if !(is_valid_cred_unit entry.unit) then
                ["credentials.'%{key}': invalid unit '%{std.to_string entry.unit}' (must match ^[A-Za-z0-9][A-Za-z0-9._@:-]{0,127}$ without '/' or '..')"]
              else
                []
            in
            let env_var_err =
              if !(std.record.has_field "env_var" entry) then
                ["credentials.'%{key}': missing required field 'env_var'"]
              else if !(is_valid_env_name entry.env_var) then
                ["credentials.'%{key}': invalid env_var '%{std.to_string entry.env_var}' (must match ^[A-Za-z_][A-Za-z0-9_]*$, len 1..=128)"]
              else if is_forbidden_cred_env_var entry.env_var then
                ["credentials.'%{key}': forbidden env_var '%{entry.env_var}'"]
              else
                []
            in
            let env_conflict_err =
              if
                std.record.has_field "env_var" entry
                && is_valid_env_name entry.env_var
                && std.array.elem entry.env_var env_keys
              then
                ["credentials.'%{key}': env_var '%{entry.env_var}' conflicts with static env['%{entry.env_var}']"]
              else if
                std.record.has_field "env_var" entry
                && is_valid_env_name entry.env_var
                && std.array.elem entry.env_var env_default_keys
              then
                ["credentials.'%{key}': env_var '%{entry.env_var}' conflicts with env_default['%{entry.env_var}']"]
              else
                []
            in
            unknown_errs @ provider_err @ scope_err @ artifact_err @ file_err @ unit_err @ env_var_err @ env_conflict_err
        in
        key_err @ entry_errs
      )
    in
    let bound_pairs =
      sorted_keys
      |> std.array.flat_map (fun c_key =>
        let entry = std.record.get c_key creds in
        if
          std.is_record entry
          && std.record.has_field "env_var" entry
          && is_valid_env_name entry.env_var
        then
          [{ key = c_key, env_var = entry.env_var }]
        else
          []
      )
    in
    let unique_env_vars = dedup (std.array.map (fun p => p.env_var) bound_pairs) in
    let dup_env_var_errs =
      unique_env_vars
      |> std.array.flat_map (fun ev =>
        let holders =
          bound_pairs
          |> std.array.filter (fun p => p.env_var == ev)
          |> std.array.map (fun p => p.key)
        in
        if std.array.length holders > 1 then
          ["credentials: duplicate env_var '%{ev}' bound by [%{std.string.join ", " holders}]"]
        else
          []
      )
    in
    per_cred_errs @ dup_env_var_errs
in

let _validate_wrapper_spec_impl = fun raw =>
  if !(std.is_record raw) then
    'Error {
      message = "WrapperSpec must be a record",
      notes = ["Expected a mantle.wrapper.v1 record"],
    }
  else
    let unknown_errs = validate_unknown_fields "WrapperSpec" allowed_spec_fields raw in
    let schema_err =
      if !(std.record.has_field "schema" raw) then
        ["schema: missing required field (must be \"mantle.wrapper.v1\")"]
      else if raw.schema != "mantle.wrapper.v1" then
        ["schema: must be \"mantle.wrapper.v1\", got '%{std.to_string raw.schema}'"]
      else
        []
    in
    let version_err =
      if !(std.record.has_field "version" raw) then
        ["version: missing required field (must be 1)"]
      else if !(std.is_number raw.version) || raw.version != 1 then
        ["version: must be 1, got '%{std.to_string raw.version}'"]
      else
        []
    in
    let name_err =
      if !(std.record.has_field "name" raw) then
        ["name: missing required field"]
      else if !(is_valid_name raw.name) then
        ["name: invalid wrapper name '%{std.to_string raw.name}' (must match ^[A-Za-z0-9][A-Za-z0-9._-]*$, len 1..=128)"]
      else
        []
    in
    let bin_name_err =
      if !(std.record.has_field "bin_name" raw) then
        ["bin_name: missing required field"]
      else if !(is_valid_bin_name raw.bin_name) then
        ["bin_name: invalid binary name '%{std.to_string raw.bin_name}' (must match ^[A-Za-z0-9][A-Za-z0-9._+-]*$, no '/' or '..')"]
      else
        []
    in
    let exec_err =
      if !(std.record.has_field "executable" raw) then
        ["executable: missing required field"]
      else if !(is_valid_executable raw.executable) then
        ["executable: invalid executable path '%{std.to_string raw.executable}' (must match ^/[A-Za-z0-9._+:@/-]+$ without '..' or control chars)"]
      else
        []
    in
    let argv0_err =
      if std.record.has_field "argv0" raw && !(is_valid_argv0 raw.argv0) then
        ["argv0: invalid argv0 '%{std.to_string raw.argv0}' (must be non-empty control-char-free string, len 1..=256)"]
      else
        []
    in
    let clean_env_err =
      if std.record.has_field "clean_env" raw && !(std.is_bool raw.clean_env) then
        ["clean_env: must be a Bool"]
      else
        []
    in
    let env_keep_errs =
      if std.record.has_field "env_keep" raw then
        validate_env_name_list "env_keep" raw.env_keep
      else
        []
    in
    let env_unset_errs =
      if std.record.has_field "env_unset" raw then
        validate_env_name_list "env_unset" raw.env_unset
      else
        []
    in
    let env_errs =
      if std.record.has_field "env" raw then
        validate_env_record raw.env
      else
        []
    in
    let env_default_errs =
      if std.record.has_field "env_default" raw then
        validate_env_default_record raw.env_default
      else
        []
    in
    let chdir_err =
      if std.record.has_field "chdir" raw && !(is_valid_chdir raw.chdir) then
        ["chdir: invalid chdir path '%{std.to_string raw.chdir}' (must be clean absolute path or ${CONFIG_DIR}[/<rel>] without '..' or control chars)"]
      else
        []
    in
    let path_prepend_errs =
      if std.record.has_field "path_prepend" raw then
        validate_path_dir_list "path_prepend" raw.path_prepend
      else
        []
    in
    let path_append_errs =
      if std.record.has_field "path_append" raw then
        validate_path_dir_list "path_append" raw.path_append
      else
        []
    in
    let flags_errs =
      if std.record.has_field "flags" raw then
        validate_flags raw.flags
      else
        []
    in
    let config_files_errs =
      if std.record.has_field "config_files" raw then
        validate_config_files raw.config_files
      else
        []
    in
    let env_keys =
      if std.record.has_field "env" raw && std.is_record raw.env then
        std.record.fields raw.env
      else
        []
    in
    let env_default_keys =
      if std.record.has_field "env_default" raw && std.is_record raw.env_default then
        std.record.fields raw.env_default
      else
        []
    in
    let creds_errs =
      if std.record.has_field "credentials" raw then
        validate_credentials env_keys env_default_keys raw.credentials
      else
        []
    in
    let errors =
      unknown_errs
      @ schema_err
      @ version_err
      @ name_err
      @ bin_name_err
      @ exec_err
      @ argv0_err
      @ clean_env_err
      @ env_keep_errs
      @ env_unset_errs
      @ env_errs
      @ env_default_errs
      @ chdir_err
      @ path_prepend_errs
      @ path_append_errs
      @ flags_errs
      @ config_files_errs
      @ creds_errs
    in
    if std.array.length errors == 0 then
      'Ok
    else
      'Error {
        message = std.string.join "; " errors,
        notes = errors,
      }
in

let _FlagNode = {
  id | String,
  args | Array String,
  before | Array String | default = [],
  after | Array String | default = [],
}
in

let _ConfigFile = {
  content | String,
  permissions | String | default = "0444",
}
in

let _Credential = {
  provider | String,
  scope | String,
  artifact | String,
  file | String,
  unit | String,
  env_var | String,
}
in

let _WrapperSpecRecord = {
  schema | String | default = "mantle.wrapper.v1",
  version | Number | default = 1,
  name | String,
  bin_name | String,
  executable | String,
  argv0 | String | optional,
  clean_env | Bool | default = false,
  env_keep | Array String | default = [],
  env_unset | Array String | default = [],
  env | { _ : String } | default = {},
  env_default | { _ : String } | default = {},
  chdir | String | optional,
  path_prepend | Array String | default = [],
  path_append | Array String | default = [],
  flags | Array _FlagNode | default = [],
  config_files | { _ : _ConfigFile } | default = {},
  credentials | { _ : _Credential } | default = {},
}
in

let _WrapperSpec =
  std.contract.custom (fun label value =>
    let typed = std.contract.apply _WrapperSpecRecord label value in
    (_validate_wrapper_spec_impl typed)
    |> match {
      'Ok => 'Ok typed,
      'Error err => 'Error err,
    }
  )
in

let _defaults = {
  schema | default = "mantle.wrapper.v1",
  version | default = 1,
  clean_env | default = false,
  env_keep | default = [],
  env_unset | default = [],
  env | default = {},
  env_default | default = {},
  path_prepend | default = [],
  path_append | default = [],
  flags | default = [],
  config_files | default = {},
  credentials | default = {},
}
in

let _wrap = fun spec =>
  (_defaults & spec) | _WrapperSpec
in

let normalize_flag = fun node =>
  if !(std.is_record node) then
    node
  else
    let base_flag = {
      id = field_or node "id" "",
      args = field_or node "args" [],
      before = field_or node "before" [],
      after = field_or node "after" [],
    }
    in
    let extra =
      std.record.to_array node
      |> std.array.filter (fun kv => !(std.array.elem kv.field allowed_flag_fields))
    in
    if std.array.length extra == 0 then
      base_flag
    else
      std.record.from_array (std.record.to_array base_flag @ extra)
in

let normalize_config_files = fun cfgs =>
  std.record.map
    (fun _path entry =>
      if !(std.is_record entry) then
        entry
      else if std.record.has_field "permissions" entry then
        entry
      else
        entry & { permissions = "0444" }
    )
    cfgs
in

let merge_flags = fun base_flags over_flags =>
  let norm_base = std.array.map normalize_flag base_flags in
  let norm_over = std.array.map normalize_flag over_flags in
  let base_ids =
    norm_base
    |> std.array.filter (fun n => std.is_record n && std.record.has_field "id" n)
    |> std.array.map (fun n => n.id)
  in
  let replaced_base =
    norm_base
    |> std.array.flat_map (fun bn =>
      let matches =
        norm_over
        |> std.array.filter (fun on =>
          std.is_record on && std.record.has_field "id" on && on.id == bn.id
        )
      in
      if std.array.length matches > 0 then
        matches
      else
        [bn]
    )
  in
  let new_over =
    norm_over
    |> std.array.filter (fun on =>
      !(std.is_record on && std.record.has_field "id" on && std.array.elem on.id base_ids)
    )
  in
  replaced_base @ new_over
in

let _compose_raw_impl = fun base override =>
  let base_extra_fields =
    std.record.to_array base
    |> std.array.filter (fun kv =>
      !(std.array.elem kv.field allowed_spec_fields)
      && !(std.record.has_field kv.field override)
    )
  in
  let override_extra_fields =
    std.record.to_array override
    |> std.array.filter (fun kv => !(std.array.elem kv.field allowed_spec_fields))
  in
  let extra_fields = base_extra_fields @ override_extra_fields in
  let merged_base = {
    schema = field_or override "schema" (field_or base "schema" "mantle.wrapper.v1"),
    version = field_or override "version" (field_or base "version" 1),
    name = field_or override "name" (field_or base "name" ""),
    bin_name = field_or override "bin_name" (field_or base "bin_name" ""),
    executable = field_or override "executable" (field_or base "executable" ""),
    clean_env = field_or override "clean_env" (field_or base "clean_env" false),
    env_keep = dedup ((field_or base "env_keep" []) @ (field_or override "env_keep" [])),
    env_unset = dedup ((field_or base "env_unset" []) @ (field_or override "env_unset" [])),
    env = merge_override_record (field_or base "env" {}) (field_or override "env" {}),
    env_default = merge_override_record (field_or base "env_default" {}) (field_or override "env_default" {}),
    path_prepend = dedup ((field_or base "path_prepend" []) @ (field_or override "path_prepend" [])),
    path_append = dedup ((field_or base "path_append" []) @ (field_or override "path_append" [])),
    flags = merge_flags (field_or base "flags" []) (field_or override "flags" []),
    config_files =
      normalize_config_files (
        merge_override_record (field_or base "config_files" {}) (field_or override "config_files" {})
      ),
    credentials = merge_override_record (field_or base "credentials" {}) (field_or override "credentials" {}),
  }
  in
  let optional_fields =
    (
      if std.record.has_field "argv0" override then
        [{ field = "argv0", value = override.argv0 }]
      else if std.record.has_field "argv0" base then
        [{ field = "argv0", value = base.argv0 }]
      else
        []
    )
    @ (
      if std.record.has_field "chdir" override then
        [{ field = "chdir", value = override.chdir }]
      else if std.record.has_field "chdir" base then
        [{ field = "chdir", value = base.chdir }]
      else
        []
    )
  in
  let merged =
    if std.array.length optional_fields == 0 then
      merged_base
    else
      std.record.from_array (std.record.to_array merged_base @ optional_fields)
  in
  if std.array.length extra_fields == 0 then
    merged
  else
    std.record.from_array (std.record.to_array merged @ extra_fields)
in

let _compose = fun base override =>
  (_compose_raw_impl base override) | _WrapperSpec
in

let _flag = fun f_id f_args =>
  {
    id = f_id,
    args = f_args,
    before = ["user-args"],
    after = [],
  }
in

let _after_flag = fun f_id f_after f_args =>
  {
    id = f_id,
    args = f_args,
    before = [],
    after = f_after,
  }
in

let _vault_cred = fun c_scope c_artifact c_file c_unit c_env_var =>
  {
    provider = "aspen-vault-iroh",
    scope = c_scope,
    artifact = c_artifact,
    file = c_file,
    unit = c_unit,
    env_var = c_env_var,
  }
in

{
  WrapperSpec = _WrapperSpec,
  FlagNode = _FlagNode,
  ConfigFile = _ConfigFile,
  Credential = _Credential,
  defaults = _defaults,
  _validate_wrapper_spec = _validate_wrapper_spec_impl,
  _compose_raw = _compose_raw_impl,
  wrap = _wrap,
  compose = _compose,
  flag = _flag,
  after_flag = _after_flag,
  vault_cred = _vault_cred,
}
