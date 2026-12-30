# Prebuilt Hardened Wrapper Module: GitHub CLI (`gh`).
#
# Generates a sealed `gh/config.yml` (`editor: hx`, `pager: bat -pp`,
# `git_protocol: ssh`) and supports opt-in `with_vault_token = true` to inject
# `GH_TOKEN` at runtime over Aspen Vault Iroh QUIC ALPN `/onix/secrets/1`
# (zero plaintext secrets, zero Nix, zero shell scripts).

let lib = import "lib.ncl" in

let render_config_yml = fun editor pager git_protocol =>
  m%"
# Onix GitHub CLI Wrapper Config
version: "1"
git_protocol: %{git_protocol}
editor: %{editor}
prompt: enabled
pager: %{pager}
prefer_editor_prompt: disabled
"%
in

fun opts =>
  let user = lib.opt_or opts "user" "brittonr" in
  let w_name = lib.opt_or opts "name" "gh" in
  let w_bin_name = lib.opt_or opts "bin_name" "gh" in
  let w_executable = lib.opt_or opts "executable" "/etc/profiles/per-user/%{user}/bin/gh" in
  let editor = lib.opt_or opts "editor" "hx" in
  let pager = lib.opt_or opts "pager" "bat -pp" in
  let git_protocol = lib.opt_or opts "git_protocol" "ssh" in
  let with_vault_token = lib.opt_or opts "with_vault_token" false in
  let token_credential = lib.opt_or opts "token_credential" null in
  let vault_scope = lib.opt_or opts "vault_scope" "shared" in
  let vault_artifact = lib.opt_or opts "vault_artifact" "github-cli" in
  let vault_file = lib.opt_or opts "vault_file" "gh.token" in
  let vault_unit = lib.opt_or opts "vault_unit" "onix-gh.service" in
  let token_env_var = lib.opt_or opts "token_env_var" "GH_TOKEN" in
  let extra_env = lib.opt_or opts "extra_env" {} in
  let extra_env_default = lib.opt_or opts "extra_env_default" {} in
  let extra_flags = lib.opt_or opts "extra_flags" [] in
  let extra_credentials = lib.opt_or opts "credentials" {} in
  let token_creds =
    if token_credential != null then
      { gh_token = token_credential }
    else if with_vault_token then
      { gh_token = lib.vault_cred vault_scope vault_artifact vault_file vault_unit token_env_var }
    else
      {}
  in
  lib.wrap {
    name = w_name,
    bin_name = w_bin_name,
    executable = w_executable,
    env = lib.merge_override_record { GH_CONFIG_DIR = "${CONFIG_DIR}/gh" } extra_env,
    env_default =
      lib.merge_override_record
        {
          EDITOR = editor,
          PAGER = pager,
        }
        extra_env_default,
    flags = extra_flags,
    config_files = {
      "gh/config.yml" = {
        content = render_config_yml editor pager git_protocol,
        permissions = "0444",
      },
    },
    credentials = lib.merge_override_record token_creds extra_credentials,
  }
