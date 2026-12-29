# Prebuilt Hardened Wrapper Module: curl (`curl`).
#
# Demonstrates Onix wrapper capabilities vs `nix-wrapper-modules`:
#   - `clean_env = true` with explicit `env_keep` allowlist (zero ambient leak)
#   - Kahn DAG-ordered security flags (`--fail-with-body` -> `--proto =https` -> `--tlsv1.2`)
#   - Optional `aspen-vault-iroh` runtime credential binding (zero plaintext secrets,
#     works out-of-the-box with `curl {}` when no bearer secret is required)
#   - Zero Nix, zero bash/sh wrapper scripts.

let lib = import "lib.ncl" in

fun opts =>
  let w_name = lib.opt_or opts "name" "curl" in
  let w_bin_name = lib.opt_or opts "bin_name" "curl" in
  let w_executable = lib.opt_or opts "executable" "/run/current-system/sw/bin/curl" in
  let with_vault_bearer = lib.opt_or opts "with_vault_bearer" false in
  let bearer_credential = lib.opt_or opts "bearer_credential" null in
  let vault_scope = lib.opt_or opts "vault_scope" "shared" in
  let vault_artifact = lib.opt_or opts "vault_artifact" "fleet-http" in
  let vault_file = lib.opt_or opts "vault_file" "bearer-token" in
  let vault_unit = lib.opt_or opts "vault_unit" "onix-curl.service" in
  let token_env_var = lib.opt_or opts "token_env_var" "ONIX_HTTP_TOKEN" in
  let extra_env = lib.opt_or opts "extra_env" {} in
  let extra_env_keep = lib.opt_or opts "extra_env_keep" [] in
  let extra_flags = lib.opt_or opts "extra_flags" [] in
  let extra_credentials = lib.opt_or opts "credentials" {} in
  let bearer_creds =
    if bearer_credential != null then
      { http_bearer = bearer_credential }
    else if with_vault_bearer then
      { http_bearer = lib.vault_cred vault_scope vault_artifact vault_file vault_unit token_env_var }
    else
      {}
  in
  lib.wrap {
    name = w_name,
    bin_name = w_bin_name,
    executable = w_executable,
    clean_env = true,
    env_keep = ["HOME", "TERM", "SSL_CERT_FILE"] @ extra_env_keep,
    env = extra_env,
    flags = [
      lib.flag "fail-with-body" ["--fail-with-body"],
      lib.after_flag "proto-https" ["fail-with-body"] ["--proto", "=https"],
      lib.after_flag "tls-min" ["proto-https"] ["--tlsv1.2"],
    ] @ extra_flags,
    credentials = lib.merge_override_record bearer_creds extra_credentials,
  }
