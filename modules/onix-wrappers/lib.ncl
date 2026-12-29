# Shared helper for `modules/onix-wrappers/` prebuilt wrapper modules.
#
# Re-exports the typed `onixos/lib/wrapper.ncl` library alongside the
# WCAG-verified Onix design-token catalog (`design-tokens.ncl`) and
# pure-Nickel pack lookup helpers.

let _wrapper = import "../../onixos/lib/wrapper.ncl" in
let _design_tokens = import "../../inventory/home-profiles/brittonr/base/design-tokens.ncl" in

let _ValidPackId =
  std.contract.from_validator (fun v =>
    if std.is_string v && std.record.has_field v _design_tokens.packs then
      'Ok
    else
      'Error {
        message = "onix-wrappers: unknown design-tokens pack '%{std.to_string v}'",
        notes = ["Valid packs: %{std.string.join ", " _design_tokens.packOrder}"],
      }
  )
in

let _resolve_pack = fun pack_id =>
  let checked = pack_id | _ValidPackId in
  std.record.get checked _design_tokens.packs
in

let _no_hash = fun hex =>
  if std.string.length hex > 0 && std.string.substring 0 1 hex == "#" then
    std.string.substring 1 (std.string.length hex) hex
  else
    hex
in

let _opt_or = fun opts key fallback =>
  if std.is_record opts && std.record.has_field key opts then
    std.record.get key opts
  else
    fallback
in

let _merge_override_record = fun base_rec over_rec =>
  let base_only =
    std.record.to_array base_rec
    |> std.array.filter (fun kv => !(std.record.has_field kv.field over_rec))
  in
  std.record.from_array (base_only @ std.record.to_array over_rec)
in

{
  wrapper = _wrapper,
  WrapperSpec = _wrapper.WrapperSpec,
  FlagNode = _wrapper.FlagNode,
  ConfigFile = _wrapper.ConfigFile,
  Credential = _wrapper.Credential,
  defaults = _wrapper.defaults,
  _validate_wrapper_spec = _wrapper._validate_wrapper_spec,
  wrap = _wrapper.wrap,
  compose = _wrapper.compose,
  flag = _wrapper.flag,
  after_flag = _wrapper.after_flag,
  vault_cred = _wrapper.vault_cred,

  design_tokens = _design_tokens,
  pack_order = _design_tokens.packOrder,
  default_pack = "op-1-field",
  ValidPackId = _ValidPackId,
  resolve_pack = _resolve_pack,
  no_hash = _no_hash,
  opt_or = _opt_or,
  merge_override_record = _merge_override_record,
}
