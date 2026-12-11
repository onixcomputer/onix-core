# Idiomatic Nickel 1.18 keyed OrderedMap contracts and statically typed
# deterministic resolution helpers for OnixOS modules.
#
# Replaces brittle positional arrays with keyed records that merge cleanly
# across modules via `&`, support per-key override and `enable = false`
# toggling without array index arithmetic, and resolve deterministically by
# ascending `(order, key)`.

let _OrderedEntry = {
  order
    | doc "Ascending sort priority (ties break lexicographically by map key)."
    | Number
    | default
    = 100,
  enable
    | doc "Whether this keyed entry is emitted when resolving the ordered map."
    | Bool
    | default
    = true,
  value
    | doc "Payload stored under this keyed entry.",
}
in

let _OrderedMap = { _ : _OrderedEntry } in

let _OrderedEntryOf = fun ValueContract =>
  {
    order
      | doc "Ascending sort priority (ties break lexicographically by map key)."
      | Number
      | default
      = 100,
    enable
      | doc "Whether this keyed entry is emitted when resolving the ordered map."
      | Bool
      | default
      = true,
    value
      | doc "Typed payload stored under this keyed entry."
      | ValueContract,
  }
in

let _OrderedMapOf = fun ValueContract => { _ : _OrderedEntryOf ValueContract } in

let _compare_order_key
  : forall a b. { order : Number, key : String; a } -> { order : Number, key : String; b } -> [| 'Lesser, 'Equal, 'Greater |]
  = fun lhs rhs =>
    if lhs.order < rhs.order then
      'Lesser
    else if lhs.order > rhs.order then
      'Greater
    else
      std.string.compare lhs.key rhs.key
in

let _normalize_typed_entries
  : forall a. { _ : { order : Number, enable : Bool, value : a } } -> Array { key : String, order : Number, enable : Bool, value : a }
  = fun entries =>
    entries
    |> std.record.to_array
    |> std.array.map (fun kv => {
      key = kv.field,
      order = kv.value.order,
      enable = kv.value.enable,
      value = kv.value.value,
    })
in

let _sort_typed_entries
  : forall a. Array { key : String, order : Number, enable : Bool, value : a } -> Array { key : String, order : Number, value : a }
  = fun entries =>
    entries
    |> std.array.filter (fun e => e.enable)
    |> std.array.sort _compare_order_key
    |> std.array.map (fun e => {
      key = e.key,
      order = e.order,
      value = e.value,
    })
in

let _resolve_typed_entries
  : forall a. { _ : { order : Number, enable : Bool, value : a } } -> Array { key : String, order : Number, value : a }
  = fun entries =>
    entries
    |> _normalize_typed_entries
    |> _sort_typed_entries
in

let _resolve_typed_values
  : forall a. { _ : { order : Number, enable : Bool, value : a } } -> Array a
  = fun entries =>
    entries
    |> _resolve_typed_entries
    |> std.array.map (fun e => e.value)
in

let _resolve_typed_keys
  : forall a. { _ : { order : Number, enable : Bool, value : a } } -> Array String
  = fun entries =>
    entries
    |> _resolve_typed_entries
    |> std.array.map (fun e => e.key)
in

let _resolve_ordered_entries = fun raw_map =>
  _resolve_typed_entries (raw_map | _OrderedMap)
in

let _resolve_ordered_map = fun raw_map =>
  _resolve_typed_values (raw_map | _OrderedMap)
in

let _resolve_ordered_keys = fun raw_map =>
  _resolve_typed_keys (raw_map | _OrderedMap)
in

let _validate_ordered_map = fun raw_map =>
  if !(std.is_record raw_map) then
    'Error { message = "OrderedMap must be a record" }
  else
    let errors =
      raw_map
      |> std.record.fields
      |> std.array.sort std.string.compare
      |> std.array.flat_map (fun k =>
        let entry = std.record.get k raw_map in
        if !(std.is_record entry) then
          ["OrderedMap entry '%{k}' must be a record"]
        else if !(std.record.has_field "value" entry) then
          ["OrderedMap entry '%{k}' is missing required field 'value'"]
        else if std.record.has_field "order" entry && !(std.is_number entry.order) then
          ["OrderedMap entry '%{k}'.order must be a Number"]
        else if std.record.has_field "enable" entry && !(std.is_bool entry.enable) then
          ["OrderedMap entry '%{k}'.enable must be a Bool"]
        else
          []
      )
    in
    if std.array.length errors == 0 then
      'Ok
    else
      'Error {
        message = std.string.join "; " errors,
      }
in

{
  # Contracts
  OrderedEntry = _OrderedEntry,
  OrderedMap = _OrderedMap,
  OrderedEntryOf = _OrderedEntryOf,
  OrderedMapOf = _OrderedMapOf,

  # Statically typed pure helpers
  compare_order_key = _compare_order_key,
  normalize_typed_entries = _normalize_typed_entries,
  sort_typed_entries = _sort_typed_entries,
  resolve_typed_entries = _resolve_typed_entries,
  resolve_typed_values = _resolve_typed_values,
  resolve_typed_keys = _resolve_typed_keys,

  # Contract-applying entry points
  resolve_ordered_entries = _resolve_ordered_entries,
  resolve_ordered_map = _resolve_ordered_map,
  resolve_ordered_keys = _resolve_ordered_keys,

  # Raw validator (for negative unit tests)
  validate_ordered_map = _validate_ordered_map,
}
