# Helper for OnixOS systemd-host service modules to declare `output.artifacts`
# from configured `/run/artifacts/<artifact>/<file>` runtime paths.
#
# Paths outside `/run/artifacts/<artifact>/<file>` (such as `/var/lib/...`
# non-sops credentials or legacy `/run/secrets/...` overrides in unit tests)
# are ignored so services remain composable without emitting invalid artifact
# declarations.
let is_artifact_path = fun path =>
  std.is_string path
  && std.string.is_match "^/run/artifacts/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$" path
in
let parse_artifact_path = fun path =>
  let parts = std.string.split "/" path in
  {
    artifact = std.array.at 3 parts,
    file = std.array.at 4 parts,
  }
in
{
  # Build `{ artifacts = ... }` (or `{}` when no `/run/artifacts/<art>/<file>`
  # paths are present) from an array of artifact file specs:
  #   { path, shared?, secret?, owner?, group?, mode?, description? }
  from_paths = fun onix specs =>
    let decls =
      specs
      |> std.array.filter (fun spec => is_artifact_path spec.path)
      |> std.array.fold_left
        (fun acc spec =>
          let parsed = parse_artifact_path spec.path in
          let art = parsed.artifact in
          let file = parsed.file in
          let is_shared = if std.record.has_field "shared" spec then spec.shared else false in
          let is_secret = if std.record.has_field "secret" spec then spec.secret else true in
          let file_args =
            { secret = is_secret }
            & (if std.record.has_field "owner" spec then { owner = spec.owner } else {})
            & (if std.record.has_field "group" spec then { group = spec.group } else {})
            & (if std.record.has_field "mode" spec then { mode = spec.mode } else {})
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
            std.record.update
              art
              (std.record.update "files" merged_files existing)
              acc
          else
            let decl =
              {
                files = std.record.from_array [{ field = file, value = file_entry }],
              }
              & (if is_shared then { shared = true } else {})
              & (if std.record.has_field "description" spec then { description = spec.description } else {})
            in
            acc & std.record.from_array [{ field = art, value = decl }]
        )
        {}
    in
    if decls == {} then
      {}
    else
      { artifacts = decls },
}
