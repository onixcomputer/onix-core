# Backward-compatible thin re-export over `onixos/lib/credentials.ncl`.
#
# New and migrated OnixOS host service modules should import `credentials.ncl`
# directly for typed `SecretRef`, `SecretPath`, `load_credential`, `load_socket`,
# `env_file`, `collect_artifacts`, and `assert_no_dangling_credentials`.
let credentials = import "credentials.ncl" in
{
  from_paths = credentials.from_paths,
  SecretPath = credentials.SecretPath,
  NonStoreSecretPath = credentials.NonStoreSecretPath,
  SecretRef = credentials.SecretRef,
  load_credential = credentials.load_credential,
  load_socket = credentials.load_socket,
  env_file = credentials.env_file,
  collect_artifacts = credentials.collect_artifacts,
  assert_no_dangling_credentials = credentials.assert_no_dangling_credentials,
}
