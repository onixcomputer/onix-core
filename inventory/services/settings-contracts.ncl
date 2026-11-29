# Service settings validation contracts — auto-derived from module schemas.
#
# Each module's schema.ncl defines field names, types, defaults, and
# descriptions. This file imports every schema and generates the
# validator registry via mk_validator from lib/schema-contracts.ncl.
#
# Adding a field to a module's schema.ncl automatically makes it
# validated here — no manual sync step.
let sc = import "../../lib/schema-contracts.ncl" in

# The same contract-checked schema data is consumed by Nix's module loader.
let schemas = import "../../modules/schemas.ncl" in

# --- Type name helper (for error messages) ---
let type_name = fun val =>
  if std.is_bool val then
    "Bool"
  else if std.is_number val then
    "Number"
  else if std.is_string val then
    "String"
  else if std.is_array val then
    "Array"
  else if std.is_record val then
    "Record"
  else if val == null then
    "Null"
  else
    "Unknown"
in

# --- Build the registry from schemas ---
let registry =
  std.record.to_array schemas
  |> std.array.fold_left
    (fun acc { field, value } => acc & sc.mk_registry field value)
    {}
in

{
  # Validate settings fields for a given module:role key.
  #
  # Args:
  #   key  — "module-name:role-name"
  #   path — human-readable location (e.g. "my-instance.roles.server")
  #   settings — the settings record to validate
  #
  # Returns: array of error message strings (empty = all OK)
  validate_fields = fun key path settings =>
    if std.record.has_field key registry then
      registry."%{key}"
      |> std.array.flat_map (fun { name, check, label, required } =>
        if std.record.has_field name settings then
          let val = settings."%{name}" in
          if check val then
            []
          else
            ["%{path}.settings.%{name}: expected %{label}, got %{type_name val}"]
        else if required then
          ["%{path}.settings.%{name}: required field missing (expected %{label})"]
        else
          []
      )
    else
      [],
}
