# Module names come from the same checked schema registry consumed by Nix.
{
  selfModules = std.record.fields (import "../../modules/schemas.ncl"),
}
