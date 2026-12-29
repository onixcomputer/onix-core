# Concrete `mantle.wrapper.v1` Helix wrapper specification (default pack: `op-1-field`).
#
# Ready for direct use with:
#   mantle wrap inspect modules/onix-wrappers/helix-default.ncl
#   mantle wrap build   modules/onix-wrappers/helix-default.ncl --out <DIR>
#   mantle wrap run     modules/onix-wrappers/helix-default.ncl -- <FILE>

(import "helix.ncl") { pack = "op-1-field" }
