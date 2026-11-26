# Module schema contracts and validator generation.
#
# Provides:
#   - FieldDescriptor: contract validating individual field descriptors
#   - RoleSchema: contract validating a role's field descriptor record
#   - Schema: contract validating a full module schema (role → fields)
#   - mk_validator: converts a role schema into the { name, check, label, required }
#     validator array consumed by settings-contracts.ncl
#
# The descriptor vocabulary also supplies the predicates and diagnostics used
# by service settings validation. Nix maps number/port to integer option types.
let nullable : (Dyn -> Bool) -> Dyn -> Bool = fun check value =>
  value == null || check value
in

let is_integer = fun value =>
  std.is_number value && std.number.is_integer value
in

let type_specs = {
  bool = { check = std.is_bool, label = "Bool" },
  string = { check = std.is_string, label = "String" },
  number = { check = is_integer, label = "Integer" },
  port = {
    check = fun value => is_integer value && value >= 1 && value <= 65535,
    label = "Port (integer, 1-65535)",
  },
  array = { check = std.is_array, label = "Array" },
  array_string = {
    check = fun value => std.is_array value && std.array.all std.is_string value,
    label = "Array of String",
  },
  record = { check = std.is_record, label = "Record" },
  nullable_string = { check = nullable std.is_string, label = "String or null" },
  nullable_number = { check = nullable is_integer, label = "Integer or null" },
  nullable_record = { check = nullable std.is_record, label = "Record or null" },
  enum = { check = std.is_string, label = "Enum" },
}
in

let type_check = fun tag => type_specs."%{tag}".check in
let type_label = fun tag => type_specs."%{tag}".label in

# --- Contracts ---
let TypeTag =
  std.contract.from_validator (match {
    value if std.is_string value && std.record.has_field value type_specs => 'Ok,
    value if std.is_string value =>
      'Error {
        message = "unknown type: \"%{value}\"",
        notes = ["Valid types: %{std.serialize 'Json (std.record.fields type_specs)}"],
      },
    _ => 'Error { message = "field descriptor 'type' must be a string" },
  }
  )
in

let DescriptorShape = {
  type | TypeTag,
  default | Dyn | optional,
  description | String | optional,
  values | Array String | optional,
}
in

# Preserve native delayed field checks on the returned descriptor. The enum
# and default checks are dependent on its type and must execute, not sit in
# unused lazy bindings.
let FieldDescriptor_ =
  std.contract.custom (fun label value =>
    let fd = std.contract.apply DescriptorShape label value in
    let is_enum = fd.type == "enum" in
    let has_values = std.record.has_field "values" fd in
    if is_enum && !has_values then
      'Error { message = "enum field descriptor requires 'values' array" }
    else if is_enum && std.array.length fd.values == 0 then
      'Error { message = "enum 'values' must not be empty" }
    else if !is_enum && has_values then
      'Error { message = "'values' is only valid for type = \"enum\"" }
    else if std.record.has_field "default" fd then
      let check =
        if is_enum then
          fun candidate => std.is_string candidate && std.array.elem candidate fd.values
        else
          type_check fd.type
      in
      if check fd.default then
        'Ok fd
      else
        'Error { message = "default value does not match type \"%{fd.type}\"" }
    else
      'Ok fd
  )
in

# Native dictionary contracts retain subcontracts on the values actually
# consumed/exported instead of traversing records and discarding their checks.
let RoleSchema_ = { _ : FieldDescriptor_ } in
let Schema_ = { _ : RoleSchema_ } in

# --- Validator generation ---

# Convert a single field descriptor to a validator entry.
let mk_validator_entry = fun field_name fd =>
  let chk =
    if fd.type == "enum" then
      let vals = fd.values in
      fun val => std.is_string val && std.array.elem val vals
    else
      type_check fd.type
  in
  let lbl =
    if fd.type == "enum" then
      let vals_str = std.string.join ", " fd.values in
      "Enum (%{vals_str})"
    else
      type_label fd.type
  in
  {
    name = field_name,
    check = chk,
    label = lbl,
    required = !std.record.has_field "default" fd,
  }
in

let mk_validator_ = fun role_schema =>
  std.record.to_array (role_schema | RoleSchema_)
  |> std.array.map (fun { field, value } => mk_validator_entry field value)
in

# --- Exports ---
{
  # Contracts for validating schema files.
  FieldDescriptor = FieldDescriptor_,
  RoleSchema = RoleSchema_,

  # Full module schema contract: record of role names → field descriptor records.
  # Each field descriptor is validated by FieldDescriptor.
  Schema = Schema_,

  # Convert a role schema (record of field descriptors) into the validator
  # array format used by settings-contracts.ncl: Array { name, check, label, required }.
  mk_validator = mk_validator_,

  # Convenience: convert an entire module schema into a registry fragment.
  # Input: { role_name = { field = descriptor, ... }, ... }
  # Output: { "module:role" = [ validator_entry, ... ], ... }
  mk_registry = fun module_name schema =>
    let entries =
      std.record.to_array (schema | Schema_)
      |> std.array.map (fun { field = role_name, value = role } =>
        let validators = mk_validator_ role in
        { field = "%{module_name}:%{role_name}", value = validators }
      )
    in
    std.array.fold_right (fun entry acc => std.record.insert entry.field entry.value acc) {} entries,
}
