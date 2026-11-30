# Command prefix for ed25519-key.py inside a clan vars generator script.
pkgs:
let
  python = pkgs.python3.withPackages (ps: [ ps.cryptography ]);
in
"${python}/bin/python3 ${./ed25519-key.py}"
