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
let _default_socket_path = "/run/onix-creds/socket" in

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

let _parse_artifact_path = fun path =>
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

let _is_valid_secret_path = fun path =>
  _validate_secret_path_raw true "secret_path" path == 'Ok
in

let _is_valid_non_store_secret_path = fun path =>
  _validate_secret_path_raw false "secret_path" path == 'Ok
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

let _SocketPath =
  std.contract.custom (fun label value =>
    _validate_secret_path_raw false "credential socket path" value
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
  else if std.record.has_field "scope" ref && ref.scope != 'machine && ref.scope != 'shared then
    'Error { message = "SecretRef.scope must be 'machine or 'shared" }
  else if std.record.has_field "format" ref && ref.format != 'secret && ref.format != 'public then
    'Error { message = "SecretRef.format must be 'secret or 'public" }
  else if std.record.has_field "share" ref && !(std.is_bool ref.share) then
    'Error { message = "SecretRef.share must be a Bool" }
  else
    'Ok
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

let _extract_load_credential_path = fun raw_entry =>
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

let _extract_env_file_path = fun raw_entry =>
  let trimmed = std.string.trim raw_entry in
  if trimmed == "" then
    ""
  else if std.string.is_match "^-" trimmed then
    std.string.substring 1 (std.string.length trimmed) trimmed |> std.string.trim
  else
    trimmed
in

let _extract_text_directive_refs = fun unit_name text =>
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

{
  # Contracts
  SecretFormat = _SecretFormat,
  SecretScope = _SecretScope,
  ArtifactSegment = _ArtifactSegment,
  CredentialName = _CredentialName,
  SecretPath = _SecretPath,
  NonStoreSecretPath = _NonStoreSecretPath,
  SocketPath = _SocketPath,
  SecretRef = _SecretRef,
  ArtifactEntry = _ArtifactEntry,
  CredentialBinding = _CredentialBinding,

  # Constants
  default_socket_path = _default_socket_path,

  # Predicates & raw validators (for service `_validate_settings_impl` hooks)
  is_artifact_segment = _is_artifact_segment,
  is_artifact_path = _is_artifact_path,
  is_forbidden_secret_path = _is_forbidden_secret_path,
  has_path_traversal = _has_path_traversal,
  is_valid_secret_path = _is_valid_secret_path,
  is_valid_non_store_secret_path = _is_valid_non_store_secret_path,
  validate_secret_ref = _validate_secret_ref,
  validate_secret_path = _validate_secret_path_raw true,
  validate_non_store_secret_path = _validate_secret_path_raw false,

  # Typed builders
  runtime_path = _runtime_path,
  artifact_entry_of = _artifact_entry_of,
  load_credential = _load_credential,
  load_socket = _load_socket,
  env_file = _env_file,
  collect_artifacts = _collect_artifacts,
  output_artifacts = _output_artifacts,

  # Backward-compatible path bridge (enforces SecretPath contract, rejects /run/secrets/...)
  from_paths = _from_paths,

  # Compile-time host credential audit
  audit_credentials = _audit_credentials,
  assert_no_dangling_credentials = _assert_no_dangling_credentials,
}
