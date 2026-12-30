# Pure-Nickel Zero-Nix DevShell for `onixcomputer/onix-core` (`mantle.devshell.v1`).
#
# Evaluated directly by `mantle direnv export` (via embedded Nickel evaluator,
# zero `nix` binary, zero `flake.nix`) with BLAKE3 content-hash caching.
let has_ctrl = fun s =>
  std.string.is_match "[\\x00-\\x1f\\x7f]" s
in
let has_ws = fun s =>
  std.string.is_match "\\s" s
in
let is_valid_name = fun v =>
  std.is_string v && std.string.is_match "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$" v
in
let is_store_pkg_path = fun v =>
  std.is_string v
  && !(has_ctrl v)
  && !(has_ws v)
  && !(std.string.contains ".." v)
  && !(std.string.contains "//" v)
  && (
    std.string.is_match "^/mantle/store/[A-Za-z0-9._+-]+$" v
    || std.string.is_match "^/nix/store/[A-Za-z0-9._+-]+$" v
  )
in
let is_clean_path_entry = fun v =>
  std.is_string v
  && std.string.length v > 1
  && std.string.substring 0 1 v == "/"
  && !(has_ctrl v)
  && !(std.string.contains ":" v)
  && !(std.string.contains "//" v)
  && !(std.string.contains "\\" v)
  && (
    let rest = std.string.substring 1 (std.string.length v) v in
    std.string.split "/" rest
    |> std.array.all (fun seg => seg != "" && seg != "." && seg != "..")
  )
in
let is_valid_env_key = fun k =>
  std.is_string k && std.string.is_match "^[A-Z][A-Z0-9_]*$" k
in
let is_forbidden_env_key = fun k =>
  let up = std.string.uppercase k in
  std.array.elem
    up
    [
      "PATH",
      "IFS",
      "BASH_ENV",
      "ENV",
      "PROMPT_COMMAND",
      "SHELLOPTS",
      "BASHOPTS",
      "PS4",
      "GCONV_PATH",
      "CREDENTIALS_DIRECTORY",
    ]
  || std.string.is_match "^LD_" up
  || std.string.is_match "^DYLD_" up
  || std.string.is_match "^ASPEN_VAULT_IROH_" up
in
let has_secret_marker = fun s =>
  std.string.contains "sk-live-" s
  || std.string.contains "sk-proj-" s
  || std.string.contains "sk-ant-" s
  || std.string.contains "-----BEGIN " s
  || std.string.contains "ghp_" s
  || std.string.contains "github_pat_" s
  || std.string.contains "AKIA" s
in
let allowed_fields = [
  "schema",
  "name",
  "packages",
  "env",
  "path_prepend",
  "unset",
]
in
let _validate_devshell_impl = fun d =>
  if !(std.is_record d) then
    'Error { message = "mantle.devshell.v1 must be a record" }
  else
    let unknown_fields =
      std.record.fields d
      |> std.array.filter (fun k => !(std.array.elem k allowed_fields))
    in
    if std.array.length unknown_fields > 0 then
      'Error { message = "mantle.devshell.v1: unknown field(s): %{std.string.join ", " unknown_fields}" }
    else if !(std.record.has_field "schema" d) || d.schema != "mantle.devshell.v1" then
      'Error { message = "mantle.devshell.v1: schema must be 'mantle.devshell.v1'" }
    else if !(std.record.has_field "name" d) || !(is_valid_name d.name) then
      'Error { message = "mantle.devshell.v1: invalid name" }
    else if !(std.record.has_field "packages" d) || !(std.is_array d.packages) || !(std.array.all is_store_pkg_path d.packages) then
      'Error { message = "mantle.devshell.v1: packages must be clean /mantle/store/... or /nix/store/... paths" }
    else if !(std.record.has_field "path_prepend" d) || !(std.is_array d.path_prepend) || !(std.array.all is_clean_path_entry d.path_prepend) then
      'Error { message = "mantle.devshell.v1: path_prepend entries must be clean absolute colon-free, traversal-free paths" }
    else if std.record.has_field "unset" d
    && (
      !(std.is_array d.unset)
      || !(std.array.all (fun k => is_valid_env_key k && !(is_forbidden_env_key k)) d.unset)
    ) then
      'Error { message = "mantle.devshell.v1: unset entries must be valid non-forbidden env var names" }
    else if !(std.record.has_field "env" d) || !(std.is_record d.env) then
      'Error { message = "mantle.devshell.v1: env must be a record" }
    else
      let env_errs =
        std.record.to_array d.env
        |> std.array.flat_map (fun e =>
          if !(is_valid_env_key e.field) then
            ["invalid env var name '%{e.field}'"]
          else if is_forbidden_env_key e.field then
            ["forbidden env var '%{e.field}'"]
          else if !(std.is_string e.value) || has_ctrl e.value || has_secret_marker e.value then
            ["invalid or secret-bearing env value for '%{e.field}'"]
          else
            []
        )
      in
      if std.array.length env_errs > 0 then
        'Error { message = "mantle.devshell.v1: %{std.string.join "; " env_errs}" }
      else
        'Ok
in
let devshell_v1_contract = std.contract.from_validator _validate_devshell_impl in
let devshell_data =
  {
    schema = "mantle.devshell.v1",
    name = "onix-core",
    packages = [
      "/mantle/store/0ax8fy0m1zsifwz16h9q1zwrssc28c0h-mantle-21cae555a-x86_64",
      "/mantle/store/7qj9lvz6jj7pnwhfgp258k5yg2drjq93-nickel-1.17.0",
      "/mantle/store/6b4d726srsg3qf769lvs5dls80ll4fa7-nushell-0.116.1",
      "/mantle/store/9l0j15jg8634hkb6d4c9y95mpxl0nhrd-jq-1.8.2-bin",
      "/mantle/store/xgw813vgzl2q0696sq45adpj0xd690jq-git-2.56.0",
      "/mantle/store/5lpg7j8y8lf8c4zv318yi4rmgyn5yhip-curl-8.22.0-bin",
      "/mantle/store/16znx80695f7rawfd00cki86637n8fag-direnv-2.38.2",
      "/mantle/store/cy1kp9s0vklml5di3hddw0x4k38bixv6-openssh-10.6p1",
    ],
    env = {
      ONIX_DEVSHELL = "onix-core",
      ONIX_DEVSHELL_SCHEMA = "mantle.devshell.v1",
      ONIX_ZERO_NIX = "1",
      ONIXOS_EVALUATOR = "mantle",
    },
    path_prepend = [],
  } | devshell_v1_contract
in
devshell_data
& {
  _validate_devshell | not_exported = _validate_devshell_impl,
  DevShellV1Contract | not_exported = devshell_v1_contract,
}
