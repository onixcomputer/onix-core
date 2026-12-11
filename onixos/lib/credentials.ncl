# Compile-time typed secret references, systemd credential bindings, and
# dangling-credential audit guards for OnixOS host service modules.
#
# Prevents boot-time ENOENT secret failures at Nickel evaluation time by:
# 1. Typing secret references (`SecretRef`) with non-empty, traversal-free
#    `<artifact>` and `<file>` segments.
# 2. Generating systemd `LoadCredential=` / `EnvironmentFile=` directives and
#    `output.artifacts` declarations from the same typed binding (`load_credential`,
#    `env_file`, `collect_artifacts`).
# 3. Supporting Phase 2 AF_UNIX credential sockets (`load_socket`, defaulting to
#    `/run/onix-creds/socket`).
# 4. Rejecting legacy raw `/run/secrets/...` (including `/run/secrets/vars/...`)
#    paths and malformed `/run/artifacts/...` paths via contracts (`SecretPath`,
#    `NonStoreSecretPath`, `from_paths`).
# 5. Auditing every evaluated unit's `LoadCredential`, `LoadCredentialEncrypted`,
#    and `EnvironmentFile` directives against `output.artifacts`
#    (`audit_credentials` / `assert_no_dangling_credentials`).
let ordered = import "ordered.ncl" in
let _default_socket_path : String = "/run/onix-creds/socket" in
let _socket_unit_name : String = "onix-creds-agent.socket" in
let _CredentialsMode = [| 'artifact, 'socket |] in

let _is_artifact_segment = fun v =>
  std.is_string v
  && std.string.length v > 0
  && v != "."
  && v != ".."
  && !(std.string.contains "/" v)
  && !(std.string.contains ".." v)
  && std.string.is_match "^[A-Za-z0-9._-]+$" v
in

let _is_credential_name = fun v =>
  std.is_string v
  && std.string.length v > 0
  && v != "."
  && v != ".."
  && !(std.string.contains ":" v)
  && !(std.string.contains "/" v)
  && !(std.string.contains ".." v)
  && std.string.is_match "^[A-Za-z0-9._-]+$" v
in

let _is_absolute_path = fun v =>
  std.is_string v && std.string.is_match "^/[^\\n\\r]+$" v
in

let _has_path_traversal = fun v =>
  std.is_string v
  && (
    std.string.split "/" v
    |> std.array.any (fun seg => seg == "..")
  )
in

let _is_forbidden_secret_path = fun v =>
  std.is_string v
  && (v == "/run/secrets" || std.string.is_match "^/run/secrets/" v)
in

let _is_artifact_prefix = fun v =>
  std.is_string v
  && (v == "/run/artifacts" || std.string.is_match "^/run/artifacts/" v)
in

let _is_artifact_path = fun path =>
  if !(std.is_string path) || !(_is_artifact_prefix path) then
    false
  else
    let parts = std.string.split "/" path in
    std.array.length parts == 5
    && std.array.at 0 parts == ""
    && std.array.at 1 parts == "run"
    && std.array.at 2 parts == "artifacts"
    && _is_artifact_segment (std.array.at 3 parts)
    && _is_artifact_segment (std.array.at 4 parts)
in

let _parse_artifact_path : String -> { artifact : String, file : String } = fun path =>
  let parts = std.string.split "/" path in
  {
    artifact = std.array.at 3 parts,
    file = std.array.at 4 parts,
  }
in

let _validate_secret_path_raw = fun allow_nix_store field_name path =>
  if !(std.is_string path) then
    'Error { message = "%{field_name} must be a string path" }
  else if !(_is_absolute_path path) then
    'Error { message = "%{field_name} must be an absolute path, got '%{path}'" }
  else if _has_path_traversal path then
    'Error { message = "%{field_name} rejects path traversal '..' in '%{path}'" }
  else if _is_forbidden_secret_path path then
    'Error {
      message = "%{field_name} rejects raw /run/secrets path '%{path}'; use a typed SecretRef or /run/artifacts/<artifact>/<file>",
    }
  else if !allow_nix_store && std.string.is_match "^/nix/store(/|$)" path then
    'Error { message = "%{field_name} must not point into /nix/store, got '%{path}'" }
  else if _is_artifact_prefix path && !(_is_artifact_path path) then
    'Error {
      message = "%{field_name} has malformed /run/artifacts path '%{path}'; expected /run/artifacts/<artifact>/<file> with safe segments",
    }
  else
    'Ok
in

let _validate_local_secret_path = fun field_name path =>
  _validate_secret_path_raw false field_name path
  |> match {
    'Error e => 'Error e,
    'Ok =>
      if _is_artifact_prefix path then
        'Error {
          message = "%{field_name} rejects /run/artifacts path '%{path}'; use the 'Artifact CredentialSource variant instead",
        }
      else
        'Ok,
  }
in

let _is_valid_secret_path = fun path =>
  _validate_secret_path_raw true "secret_path" path == 'Ok
in

let _is_valid_non_store_secret_path = fun path =>
  _validate_secret_path_raw false "secret_path" path == 'Ok
in

let _is_valid_local_secret_path = fun path =>
  _validate_local_secret_path "local_secret_path" path == 'Ok
in

let _SecretFormat = [| 'secret, 'public |] in
let _SecretScope = [| 'machine, 'shared |] in

let _ArtifactSegment =
  std.contract.custom (fun label value =>
    if _is_artifact_segment value then
      'Ok value
    else
      let rendered = if std.is_string value then "'%{value}'" else std.to_string value in
      label
      |> std.contract.label.with_message "invalid artifact/file segment %{rendered}: must be non-empty [A-Za-z0-9._-]+ with no leading '/', '/', or '..'"
      |> std.contract.blame
  )
in

let _CredentialName =
  std.contract.custom (fun label value =>
    if _is_credential_name value then
      'Ok value
    else
      let rendered = if std.is_string value then "'%{value}'" else std.to_string value in
      label
      |> std.contract.label.with_message "invalid systemd credential name %{rendered}: must be non-empty [A-Za-z0-9._-]+ with no ':', '/', or '..'"
      |> std.contract.blame
  )
in

let _SecretPath =
  std.contract.custom (fun label value =>
    _validate_secret_path_raw true "secret path" value
    |> match {
      'Ok => 'Ok value,
      'Error e =>
        label
        |> std.contract.label.with_message e.message
        |> std.contract.blame,
    }
  )
in

let _NonStoreSecretPath =
  std.contract.custom (fun label value =>
    _validate_secret_path_raw false "secret path" value
    |> match {
      'Ok => 'Ok value,
      'Error e =>
        label
        |> std.contract.label.with_message e.message
        |> std.contract.blame,
    }
  )
in

let _LocalSecretPath =
  std.contract.custom (fun label value =>
    _validate_local_secret_path "local credential path" value
    |> match {
      'Ok => 'Ok value,
      'Error e =>
        label
        |> std.contract.label.with_message e.message
        |> std.contract.blame,
    }
  )
in

let _SocketPath =
  std.contract.custom (fun label value =>
    _validate_local_secret_path "credential socket path" value
    |> match {
      'Ok => 'Ok value,
      'Error e =>
        label
        |> std.contract.label.with_message e.message
        |> std.contract.blame,
    }
  )
in

let _SecretRef = {
  scope
    | doc "Artifact scope: machine-local ('machine) or shared across machines ('shared)."
    | _SecretScope
    | default
    = 'machine,
  artifact
    | doc "Artifact directory name under /run/artifacts/<artifact>/<file>."
    | _ArtifactSegment,
  file
    | doc "File name under /run/artifacts/<artifact>/<file>."
    | _ArtifactSegment,
  credential
    | doc "Optional systemd LoadCredential= identifier (defaults to `file` when omitted)."
    | _CredentialName
    | optional,
  format
    | doc "Whether the artifact file is secret material ('secret) or public ('public)."
    | _SecretFormat
    | default
    = 'secret,
  share
    | doc "Boolean alias for scope = 'shared."
    | Bool
    | default
    = false,
  owner
    | doc "Optional file owner on the target system."
    | String
    | optional,
  group
    | doc "Optional file group on the target system."
    | String
    | optional,
  mode
    | doc "Optional octal file mode on the target system."
    | String
    | optional,
  description
    | doc "Optional human-readable description of this artifact."
    | String
    | optional,
}
in

# Native Nickel 1.18 Enum Variant ADT making illegal credential states
# (/run/secrets/..., /nix/store/..., missing socket paths, or unknown tags)
# structurally unrepresentable at contract time.
let _CredentialSource = [|
  'Artifact _SecretRef,
  'Socket {
    credential
      | doc "Systemd LoadCredential= identifier served by the AF_UNIX credential socket."
      | _CredentialName,
    socket
      | doc "AF_UNIX credential socket path (rejects /nix/store, /run/secrets, /run/artifacts, and '..')."
      | _SocketPath
      | default
      = _default_socket_path,
  },
  'LocalFile {
    credential
      | doc "Systemd LoadCredential= identifier for a host-local non-store secret file."
      | _CredentialName,
    path
      | doc "Absolute non-store host-local secret path (rejects /nix/store, /run/secrets, /run/artifacts, and '..')."
      | _LocalSecretPath,
  },
|]
in

let _CredentialSourceMap = { _ : _CredentialSource } in

let _ArtifactEntry = {
  artifact | _ArtifactSegment,
  file | _ArtifactSegment,
  path | _SecretPath,
  secret | Bool | default = true,
  shared | Bool | default = false,
  owner | String | optional,
  group | String | optional,
  mode | String | optional,
  description | String | optional,
}
in

let _CredentialBinding = {
  directive | String,
  artifact_entry | _ArtifactEntry | optional,
}
in

let _validate_secret_ref = fun ref =>
  if !(std.is_record ref) then
    'Error { message = "SecretRef must be a record" }
  else if !(std.record.has_field "artifact" ref) || !(_is_artifact_segment ref.artifact) then
    'Error {
      message = "SecretRef.artifact must be a non-empty safe segment with no leading '/' or '..'",
    }
  else if !(std.record.has_field "file" ref) || !(_is_artifact_segment ref.file) then
    'Error {
      message = "SecretRef.file must be a non-empty safe segment with no leading '/' or '..'",
    }
  else if std.record.has_field "credential" ref && !(_is_credential_name ref.credential) then
    'Error {
      message = "SecretRef.credential must be a valid systemd credential name",
    }
  else if std.record.has_field "scope" ref && ref.scope != 'machine && ref.scope != 'shared then
    'Error { message = "SecretRef.scope must be 'machine or 'shared" }
  else if std.record.has_field "format" ref && ref.format != 'secret && ref.format != 'public then
    'Error { message = "SecretRef.format must be 'secret or 'public" }
  else if std.record.has_field "share" ref && !(std.is_bool ref.share) then
    'Error { message = "SecretRef.share must be a Bool" }
  else
    'Ok
in

let _validate_credential_source = fun raw_source =>
  raw_source
  |> match {
    'Artifact ref => _validate_secret_ref ref,
    'Socket spec =>
      if !(std.is_record spec) then
        'Error { message = "CredentialSource 'Socket payload must be a record" }
      else if !(std.record.has_field "credential" spec) || !(_is_credential_name spec.credential) then
        'Error { message = "CredentialSource 'Socket.credential must be a valid systemd credential name" }
      else if std.record.has_field "socket" spec then
        _validate_local_secret_path "CredentialSource 'Socket.socket" spec.socket
      else
        'Ok,
    'LocalFile spec =>
      if !(std.is_record spec) then
        'Error { message = "CredentialSource 'LocalFile payload must be a record" }
      else if !(std.record.has_field "credential" spec) || !(_is_credential_name spec.credential) then
        'Error { message = "CredentialSource 'LocalFile.credential must be a valid systemd credential name" }
      else if !(std.record.has_field "path" spec) then
        'Error { message = "CredentialSource 'LocalFile is missing required field 'path'" }
      else
        _validate_local_secret_path "CredentialSource 'LocalFile.path" spec.path,
    _ =>
      'Error {
        message = "CredentialSource must be one of 'Artifact <SecretRef>, 'Socket { credential, socket? }, or 'LocalFile { credential, path }",
      },
  }
in

let _runtime_path = fun raw_ref =>
  let ref = raw_ref | _SecretRef in
  "/run/artifacts/%{ref.artifact}/%{ref.file}"
in

let _artifact_entry_of = fun raw_ref =>
  let ref = raw_ref | _SecretRef in
  {
    artifact = ref.artifact,
    file = ref.file,
    path = "/run/artifacts/%{ref.artifact}/%{ref.file}",
    secret = ref.format == 'secret,
    shared = ref.scope == 'shared || ref.share,
  }
  & (if std.record.has_field "owner" ref then { owner = ref.owner } else {})
  & (if std.record.has_field "group" ref then { group = ref.group } else {})
  & (if std.record.has_field "mode" ref then { mode = ref.mode } else {})
  & (if std.record.has_field "description" ref then { description = ref.description } else {})
in

let _load_credential = fun name raw_ref =>
  let id = name | _CredentialName in
  let entry = _artifact_entry_of raw_ref in
  {
    directive = "%{id}:%{entry.path}",
    artifact_entry = entry,
  }
in

let _load_socket = fun name socket_path =>
  let id = name | _CredentialName in
  let resolved =
    if socket_path == null || socket_path == "" then
      _default_socket_path
    else
      socket_path | _SocketPath
  in
  "%{id}:%{resolved}"
in

let _env_file = fun raw_ref =>
  let entry = _artifact_entry_of raw_ref in
  {
    directive = entry.path,
    artifact_entry = entry,
  }
in

let _insert_artifact_entry = fun onix acc entry =>
  let art = entry.artifact in
  let file = entry.file in
  let file_args =
    { secret = entry.secret }
    & (if std.record.has_field "owner" entry then { owner = entry.owner } else {})
    & (if std.record.has_field "group" entry then { group = entry.group } else {})
    & (if std.record.has_field "mode" entry then { mode = entry.mode } else {})
  in
  let file_entry = onix.artifact_file file_args in
  if std.record.has_field art acc then
    let existing = std.record.get art acc in
    let merged_files =
      if std.record.has_field file existing.files then
        existing.files
      else
        existing.files & std.record.from_array [{ field = file, value = file_entry }]
    in
    let updated_files = std.record.update "files" merged_files existing in
    let updated =
      if entry.shared && !(std.record.has_field "shared" updated_files) then
        updated_files & { shared = true }
      else
        updated_files
    in
    std.record.update art updated acc
  else
    let decl =
      {
        files = std.record.from_array [{ field = file, value = file_entry }],
      }
      & (if entry.shared then { shared = true } else {})
      & (if std.record.has_field "description" entry then { description = entry.description } else {})
    in
    acc & std.record.from_array [{ field = art, value = decl }]
in

let _collect_artifacts = fun onix bindings =>
  bindings
  |> std.array.fold_left
    (fun acc item =>
      let maybe_entry =
        if std.record.has_field "artifact_entry" item then
          item.artifact_entry | _ArtifactEntry
        else if std.record.has_field "artifact" item && std.record.has_field "file" item then
          if std.record.has_field "path" item then
            item | _ArtifactEntry
          else
            _artifact_entry_of item
        else
          null
      in
      if maybe_entry == null then
        acc
      else
        _insert_artifact_entry onix acc maybe_entry
    )
    {}
in

let _output_artifacts = fun onix bindings =>
  let decls = _collect_artifacts onix bindings in
  if decls == {} then
    {}
  else
    { artifacts = decls }
in

let _from_paths = fun onix specs =>
  let decls =
    specs
    |> std.array.fold_left
      (fun acc spec =>
        let checked_path = spec.path | _SecretPath in
        if _is_artifact_path checked_path then
          let parsed = _parse_artifact_path checked_path in
          let entry =
            {
              artifact = parsed.artifact,
              file = parsed.file,
              path = checked_path,
              secret = if std.record.has_field "secret" spec then spec.secret else true,
              shared = if std.record.has_field "shared" spec then spec.shared else false,
            }
            & (if std.record.has_field "owner" spec then { owner = spec.owner } else {})
            & (if std.record.has_field "group" spec then { group = spec.group } else {})
            & (if std.record.has_field "mode" spec then { mode = spec.mode } else {})
            & (if std.record.has_field "description" spec then { description = spec.description } else {})
          in
          _insert_artifact_entry onix acc entry
        else
          acc
      )
      {}
  in
  if decls == {} then
    {}
  else
    { artifacts = decls }
in

let _to_string_array = fun v =>
  if std.is_array v then
    v |> std.array.filter std.is_string
  else if std.is_string v then
    [v]
  else
    []
in

let _dedup_strings : Array String -> Array String = fun xs =>
  xs
  |> std.array.fold_left
    (fun acc item => if std.array.any (fun existing => existing == item) acc then acc else acc @ [item])
    []
in

let _merge_artifact_decls = fun left right =>
  right
  |> std.record.fields
  |> std.array.fold_left
    (fun acc art =>
      let r_decl = std.record.get art right in
      if std.record.has_field art acc then
        let l_decl = std.record.get art acc in
        let merged_files =
          r_decl.files
          |> std.record.fields
          |> std.array.fold_left
            (fun f_acc fname =>
              if std.record.has_field fname f_acc then
                f_acc
              else
                f_acc & std.record.from_array [{ field = fname, value = std.record.get fname r_decl.files }]
            )
            l_decl.files
        in
        let updated_files = std.record.update "files" merged_files l_decl in
        let updated =
          if std.record.has_field "shared" r_decl && r_decl.shared && !(std.record.has_field "shared" updated_files) then
            updated_files & { shared = true }
          else
            updated_files
        in
        std.record.update art updated acc
      else
        acc & std.record.from_array [{ field = art, value = r_decl }]
    )
    left
in

# Exhaustive Nickel 1.18 `match` over `CredentialSource` ADT.
# - `'Artifact ref` -> `LoadCredential=<cred>:/run/artifacts/<art>/<file>`, `needs_socket_unit = false`, `artifacts = { ... }`
# - `'Socket { credential, socket }` -> `LoadCredential=<credential>:<socket>`, `needs_socket_unit = true`, `artifacts = {}`
# - `'LocalFile { credential, path }` -> `LoadCredential=<credential>:<path>`, `needs_socket_unit = false`, `artifacts = {}`
let _bind_source = fun onix raw_source =>
  (raw_source | _CredentialSource)
  |> match {
    'Artifact ref =>
      let cred_name =
        if std.record.has_field "credential" ref then
          ref.credential | _CredentialName
        else
          ref.file | _CredentialName
      in
      let entry = _artifact_entry_of ref in
      {
        load_credential = "%{cred_name}:%{entry.path}",
        needs_socket_unit = false,
        artifacts = _collect_artifacts onix [entry],
      },
    'Socket { credential, socket } =>
      {
        load_credential = "%{credential}:%{socket}",
        needs_socket_unit = true,
        artifacts = {},
      },
    'LocalFile { credential, path } =>
      {
        load_credential = "%{credential}:%{path}",
        needs_socket_unit = false,
        artifacts = {},
      },
  }
in

# Bind a keyed record `{ _ : CredentialSource }` (merging cleanly across modules via `&`,
# overriding individual credentials by key) into deterministic combined systemd bindings.
let _bind_sources = fun onix raw_sources =>
  let sources = raw_sources | _CredentialSourceMap in
  sources
  |> std.record.fields
  |> std.array.sort std.string.compare
  |> std.array.fold_left
    (fun acc key =>
      let bound = _bind_source onix (std.record.get key sources) in
      {
        load_credentials = acc.load_credentials @ [bound.load_credential],
        needs_socket_unit = acc.needs_socket_unit || bound.needs_socket_unit,
        artifacts = _merge_artifact_decls acc.artifacts bound.artifacts,
      }
    )
    {
      load_credentials = [],
      needs_socket_unit = false,
      artifacts = {},
    }
in

# Bridge a legacy non-store secret path string into a typed `CredentialSource`:
# `/run/artifacts/<art>/<file>` becomes `'Artifact`, any other valid non-store path becomes `'LocalFile`.
let _source_from_path = fun cred_name raw_path =>
  let id = cred_name | _CredentialName in
  let checked = raw_path | _NonStoreSecretPath in
  if _is_artifact_path checked then
    let parsed = _parse_artifact_path checked in
    'Artifact {
      artifact = parsed.artifact,
      file = parsed.file,
      credential = id,
      format = 'secret,
    }
  else
    'LocalFile {
      credential = id,
      path = checked,
    }
in

let _is_socket_mode = fun mode =>
  (mode | _CredentialsMode) == 'socket
in

let _artifact_entry_from_path = fun path =>
  let checked = path | _SecretPath in
  if _is_artifact_path checked then
    let parsed = _parse_artifact_path checked in
    {
      artifact = parsed.artifact,
      file = parsed.file,
      path = checked,
      secret = true,
      shared = false,
    }
  else
    null
in

# Mode-aware systemd LoadCredential= builder.
# Accepts either a typed `SecretRef` record or a runtime `SecretPath` string.
# - 'artifact: emits `LoadCredential=<name>:<path>` + optional `artifact_entry`
# - 'socket:   emits `LoadCredential=<name>:<socket_path>` with ZERO artifact_entry
let _bind_credential = fun mode socket_path name raw_ref_or_path =>
  let id = name | _CredentialName in
  if _is_socket_mode mode then
    {
      directive = _load_socket id socket_path,
    }
  else if std.is_record raw_ref_or_path then
    _load_credential id raw_ref_or_path
  else
    let checked = raw_ref_or_path | _SecretPath in
    let maybe_entry = _artifact_entry_from_path checked in
    {
      directive = "%{id}:%{checked}",
    }
    & (if maybe_entry != null then { artifact_entry = maybe_entry } else {})
in

# Mode-aware environment secret builder.
# - 'artifact: emits `EnvironmentFile=` binding (`kind = 'env_file`, `directive = <path>`)
# - 'socket:   emits `LoadCredential=` socket binding (`kind = 'load_credential`, `directive = <name>:<socket_path>`)
#              with ZERO `artifact_entry` and ZERO `/run/artifacts/...` dependency
let _bind_env_credential = fun mode socket_path name raw_ref_or_path =>
  let id = name | _CredentialName in
  if _is_socket_mode mode then
    {
      kind = 'load_credential,
      directive = _load_socket id socket_path,
    }
  else if std.is_record raw_ref_or_path then
    (_env_file raw_ref_or_path) & { kind = 'env_file }
  else
    let checked = raw_ref_or_path | _SecretPath in
    let maybe_entry = _artifact_entry_from_path checked in
    {
      kind = 'env_file,
      directive = checked,
    }
    & (if maybe_entry != null then { artifact_entry = maybe_entry } else {})
in

# Append `onix-creds-agent.socket` to a unit's `After` or `Wants` value in `'socket` mode;
# preserve the existing value verbatim in `'artifact` mode for 100% backwards compatibility.
let _append_unit_dep = fun mode existing =>
  if _is_socket_mode mode then
    _dedup_strings ((_to_string_array existing) @ [_socket_unit_name])
  else
    existing
in

# Return `{ After, Wants }` updated with `onix-creds-agent.socket` when `mode == 'socket`.
let _socket_unit_ordering = fun mode base_after base_wants =>
  {
    After = _append_unit_dep mode base_after,
    Wants = _append_unit_dep mode base_wants,
  }
in

# Mode-aware artifact collector: returns `{}` in `'socket` mode (ZERO Clan `vars/` artifacts).
let _collect_artifacts_for_mode = fun mode onix bindings =>
  if _is_socket_mode mode then
    {}
  else
    _collect_artifacts onix bindings
in

# Mode-aware `output.artifacts` builder supporting both `from_paths` specs (`{ path, ... }`)
# and typed `CredentialBinding` / `SecretRef` arrays. Emits `{}` (no `artifacts` field) in `'socket` mode.
let _output_artifacts_for_mode = fun mode onix items =>
  if _is_socket_mode mode then
    {}
  else
    let path_specs =
      items
      |> std.array.filter (fun item =>
        std.is_record item
        && std.record.has_field "path" item
        && !(std.record.has_field "artifact" item)
        && !(std.record.has_field "artifact_entry" item)
      )
    in
    let binding_items =
      items
      |> std.array.filter (fun item =>
        std.is_record item
        && (
          std.record.has_field "artifact_entry" item
          || (std.record.has_field "artifact" item && std.record.has_field "file" item)
        )
      )
    in
    let from_paths_out = _from_paths onix path_specs in
    let from_paths_decls =
      if std.record.has_field "artifacts" from_paths_out then from_paths_out.artifacts else {}
    in
    let binding_decls = _collect_artifacts onix binding_items in
    let merged = _merge_artifact_decls from_paths_decls binding_decls in
    if merged == {} then
      {}
    else
      { artifacts = merged }
in

let _extract_load_credential_path : String -> String = fun raw_entry =>
  let trimmed = std.string.trim raw_entry in
  if trimmed == "" then
    ""
  else
    let parts = std.string.split ":" trimmed in
    if std.array.length parts >= 2 then
      parts
      |> std.array.slice 1 (std.array.length parts)
      |> std.string.join ":"
      |> std.string.trim
    else
      trimmed
in

let _extract_env_file_path : String -> String = fun raw_entry =>
  let trimmed = std.string.trim raw_entry in
  if trimmed == "" then
    ""
  else if std.string.is_match "^-" trimmed then
    std.string.substring 1 (std.string.length trimmed) trimmed |> std.string.trim
  else
    trimmed
in

let _extract_text_directive_refs : String -> String -> Array { unit : String, directive : String, path : String } = fun unit_name text =>
  std.string.split "\n" text
  |> std.array.flat_map (fun raw_line =>
    let line = std.string.trim raw_line in
    let parts = std.string.split "=" line in
    if std.array.length parts < 2 then
      []
    else
      let key = std.string.trim (std.array.at 0 parts) in
      let value =
        parts
        |> std.array.slice 1 (std.array.length parts)
        |> std.string.join "="
        |> std.string.trim
      in
      if value == "" then
        []
      else if key == "LoadCredential" || key == "LoadCredentialEncrypted" then
        [
          {
            unit = unit_name,
            directive = key,
            path = _extract_load_credential_path value,
          },
        ]
      else if key == "EnvironmentFile" then
        [
          {
            unit = unit_name,
            directive = key,
            path = _extract_env_file_path value,
          },
        ]
      else
        []
  )
in

let _extract_unit_credential_refs = fun unit_name unit =>
  let section_refs =
    if std.record.has_field "sections" unit && std.record.has_field "Service" unit.sections then
      let svc = unit.sections.Service in
      let lc_refs =
        if std.record.has_field "LoadCredential" svc then
          _to_string_array svc.LoadCredential
          |> std.array.map (fun raw => {
            unit = unit_name,
            directive = "LoadCredential",
            path = _extract_load_credential_path raw,
          })
        else
          []
      in
      let lce_refs =
        if std.record.has_field "LoadCredentialEncrypted" svc then
          _to_string_array svc.LoadCredentialEncrypted
          |> std.array.map (fun raw => {
            unit = unit_name,
            directive = "LoadCredentialEncrypted",
            path = _extract_load_credential_path raw,
          })
        else
          []
      in
      let ef_refs =
        if std.record.has_field "EnvironmentFile" svc then
          _to_string_array svc.EnvironmentFile
          |> std.array.map (fun raw => {
            unit = unit_name,
            directive = "EnvironmentFile",
            path = _extract_env_file_path raw,
          })
        else
          []
      in
      lc_refs @ lce_refs @ ef_refs
    else
      []
  in
  let text_refs =
    if std.record.has_field "text" unit && std.is_string unit.text then
      _extract_text_directive_refs unit_name unit.text
    else
      []
  in
  (section_refs @ text_refs)
  |> std.array.filter (fun ref => ref.path != "")
in

let _has_declared_artifact_file = fun artifacts artifact file =>
  std.record.has_field artifact artifacts
  && (
    let decl = std.record.get artifact artifacts in
    std.is_record decl
    && std.record.has_field "files" decl
    && std.is_record decl.files
    && std.record.has_field file decl.files
  )
in

let _audit_credentials = fun host_output =>
  let units =
    if std.record.has_field "host" host_output && std.record.has_field "units" host_output.host then
      host_output.host.units
    else if std.record.has_field "units" host_output then
      host_output.units
    else
      {}
  in
  let artifacts =
    if std.record.has_field "artifacts" host_output then
      host_output.artifacts
    else
      {}
  in
  let found_violations =
    units
    |> std.record.fields
    |> std.array.sort std.string.compare
    |> std.array.flat_map (fun unit_name =>
      let unit = std.record.get unit_name units in
      _extract_unit_credential_refs unit_name unit
      |> std.array.flat_map (fun ref =>
        let p = ref.path in
        if _has_path_traversal p then
          ["%{ref.unit} %{ref.directive} rejects path traversal in '%{p}'"]
        else if _is_forbidden_secret_path p then
          [
            "%{ref.unit} %{ref.directive} references forbidden raw /run/secrets path '%{p}' (use a typed SecretRef / /run/artifacts/<artifact>/<file>)",
          ]
        else if _is_artifact_prefix p then
          if !(_is_artifact_path p) then
            [
              "%{ref.unit} %{ref.directive} references malformed /run/artifacts path '%{p}'",
            ]
          else
            let parsed = _parse_artifact_path p in
            if _has_declared_artifact_file artifacts parsed.artifact parsed.file then
              []
            else
              [
                "%{ref.unit} %{ref.directive} references undeclared artifact '%{parsed.artifact}/%{parsed.file}' ('%{p}') missing from output.artifacts",
              ]
        else
          []
      )
    )
  in
  if std.array.length found_violations == 0 then
    'Ok
  else
    'Error {
      message = "dangling or forbidden credentials detected:\n  - %{std.string.join "\n  - " found_violations}",
      violations = found_violations,
    }
in

let _assert_no_dangling_credentials = fun host_output =>
  _audit_credentials host_output
  |> match {
    'Ok => true,
    'Error e => std.fail_with e.message,
  }
in

let _contains_clan_vars_path = fun s =>
  std.is_string s
  && (
    s == "/run/artifacts"
    || std.string.contains "/run/artifacts/" s
    || s == "/run/secrets"
    || std.string.contains "/run/secrets/" s
  )
in

let _extract_clan_vars_unit_violations = fun unit_name unit =>
  let section_violations =
    if std.record.has_field "sections" unit && std.is_record unit.sections then
      unit.sections
      |> std.record.fields
      |> std.array.sort std.string.compare
      |> std.array.flat_map (fun sec_name =>
        let sec = std.record.get sec_name unit.sections in
        if !(std.is_record sec) then
          []
        else
          sec
          |> std.record.fields
          |> std.array.sort std.string.compare
          |> std.array.flat_map (fun key =>
            # `InaccessiblePaths = ["/run/secrets"]` is a systemd hardening deny-list, not a secret reference.
            if key == "InaccessiblePaths" then
              []
            else
              let vals = _to_string_array (std.record.get key sec) in
              vals
              |> std.array.flat_map (fun val =>
                if _contains_clan_vars_path val then
                  ["%{unit_name} [%{sec_name}].%{key} references forbidden Clan vars/artifact path in '%{val}'"]
                else
                  []
              )
          )
      )
    else
      []
  in
  let text_violations =
    if std.record.has_field "text" unit && std.is_string unit.text then
      std.string.split "\n" unit.text
      |> std.array.flat_map (fun raw_line =>
        let line = std.string.trim raw_line in
        let is_inaccessible = std.string.is_match "^InaccessiblePaths\\s*=" line in
        if !is_inaccessible && _contains_clan_vars_path line then
          ["%{unit_name} unit text references forbidden Clan vars/artifact path in '%{line}'"]
        else
          []
      )
    else
      []
  in
  section_violations @ text_violations
in

let _audit_zero_clan_vars = fun host_output =>
  let base_audit = _audit_credentials host_output in
  let base_violations =
    base_audit
    |> match {
      'Ok => [],
      'Error e => e.violations,
    }
  in
  let artifact_violations =
    if std.record.has_field "artifacts" host_output && std.is_record host_output.artifacts then
      let art_names = std.record.fields host_output.artifacts |> std.array.sort std.string.compare in
      if std.array.length art_names > 0 then
        [
          "output.artifacts must be empty in socket/zero-clan-vars mode, found: %{std.string.join ", " art_names}",
        ]
      else
        []
    else
      []
  in
  let units =
    if std.record.has_field "host" host_output && std.record.has_field "units" host_output.host then
      host_output.host.units
    else if std.record.has_field "units" host_output then
      host_output.units
    else
      {}
  in
  let unit_violations =
    units
    |> std.record.fields
    |> std.array.sort std.string.compare
    |> std.array.flat_map (fun unit_name =>
      _extract_clan_vars_unit_violations unit_name (std.record.get unit_name units)
    )
  in
  let all_violations = base_violations @ artifact_violations @ unit_violations in
  if std.array.length all_violations == 0 then
    'Ok
  else
    'Error {
      message = "zero-clan-vars audit failed:\n  - %{std.string.join "\n  - " all_violations}",
      violations = all_violations,
    }
in

let _assert_zero_clan_vars = fun host_output =>
  _audit_zero_clan_vars host_output
  |> match {
    'Ok => true,
    'Error e => std.fail_with e.message,
  }
in

{
  # Contracts
  CredentialsMode = _CredentialsMode,
  SecretFormat = _SecretFormat,
  SecretScope = _SecretScope,
  ArtifactSegment = _ArtifactSegment,
  CredentialName = _CredentialName,
  SecretPath = _SecretPath,
  NonStoreSecretPath = _NonStoreSecretPath,
  LocalSecretPath = _LocalSecretPath,
  SocketPath = _SocketPath,
  SecretRef = _SecretRef,
  CredentialSource = _CredentialSource,
  CredentialSourceMap = _CredentialSourceMap,
  ArtifactEntry = _ArtifactEntry,
  CredentialBinding = _CredentialBinding,

  # Keyed OrderedMap contracts & deterministic resolution helpers (re-exported from ordered.ncl)
  OrderedEntry = ordered.OrderedEntry,
  OrderedMap = ordered.OrderedMap,
  OrderedEntryOf = ordered.OrderedEntryOf,
  OrderedMapOf = ordered.OrderedMapOf,
  resolve_ordered_map = ordered.resolve_ordered_map,
  resolve_ordered_entries = ordered.resolve_ordered_entries,
  resolve_ordered_keys = ordered.resolve_ordered_keys,
  validate_ordered_map = ordered.validate_ordered_map,

  # Constants
  default_socket_path = _default_socket_path,
  socket_unit_name = _socket_unit_name,

  # Predicates & raw validators (for service `_validate_settings_impl` hooks)
  is_artifact_segment = _is_artifact_segment,
  is_artifact_path = _is_artifact_path,
  is_forbidden_secret_path = _is_forbidden_secret_path,
  has_path_traversal = _has_path_traversal,
  is_valid_secret_path = _is_valid_secret_path,
  is_valid_non_store_secret_path = _is_valid_non_store_secret_path,
  is_valid_local_secret_path = _is_valid_local_secret_path,
  validate_secret_ref = _validate_secret_ref,
  validate_credential_source = _validate_credential_source,
  validate_secret_path = _validate_secret_path_raw true,
  validate_non_store_secret_path = _validate_secret_path_raw false,
  validate_local_secret_path = _validate_local_secret_path,

  # Typed builders
  runtime_path = _runtime_path,
  artifact_entry_of = _artifact_entry_of,
  load_credential = _load_credential,
  load_socket = _load_socket,
  env_file = _env_file,
  collect_artifacts = _collect_artifacts,
  output_artifacts = _output_artifacts,
  merge_artifact_decls = _merge_artifact_decls,

  # Nickel 1.18 CredentialSource ADT builders
  bind_source = _bind_source,
  bind_sources = _bind_sources,
  source_from_path = _source_from_path,

  # Mode-aware ('artifact | 'socket) builders
  bind_credential = _bind_credential,
  bind_env_credential = _bind_env_credential,
  append_unit_dep = _append_unit_dep,
  socket_unit_ordering = _socket_unit_ordering,
  collect_artifacts_for_mode = _collect_artifacts_for_mode,
  output_artifacts_for_mode = _output_artifacts_for_mode,

  # Backward-compatible path bridge (enforces SecretPath contract, rejects /run/secrets/...)
  from_paths = _from_paths,

  # Compile-time host credential audits
  audit_credentials = _audit_credentials,
  assert_no_dangling_credentials = _assert_no_dangling_credentials,
  audit_zero_clan_vars = _audit_zero_clan_vars,
  assert_zero_clan_vars = _assert_zero_clan_vars,
}
