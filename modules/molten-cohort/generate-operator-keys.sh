#!/usr/bin/env bash
# Create the molten cohort operator's never-deployed key as a clan secret
# encrypted only to the operator (docs/molten-raft-cohort.md):
#
#   sops/secrets/molten-source-signer-key
#       Nix signing key; signs the pinned Aspen binding with `nix store sign`.
#       Public half: keys/molten-source-signer.pub (`molten-source-signer-1:<base64>`).
#
# Run as the operator, from the onix-core checkout, inside the flake's dev
# shell (for `clan`), with the operator's age key available to sops:
#
#   nix develop --accept-flake-config .#minimal -c modules/molten-cohort/generate-operator-keys.sh
#
# No prompts: the secret is piped to `clan secrets set <name> --user brittonr`,
# which encrypts to brittonr's age keys and adds no machine or group. The
# script refuses to replace an existing secret or public file.
set -euo pipefail

OPERATOR=brittonr
ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
KEYS="$ROOT/modules/molten-cohort/keys"
SIGNER=molten-source-signer-key
SIGNER_PUB="$KEYS/molten-source-signer.pub"

for path in "$ROOT/sops/secrets/$SIGNER" "$SIGNER_PUB"; do
  if [[ -e $path ]]; then
    echo "ERROR: $path already exists; remove it deliberately to rotate the key" >&2
    exit 1
  fi
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
umask 077
mkdir -p "$KEYS"
cd "$ROOT"

# Source signer: Nix's signing-key format.
nix key generate-secret --key-name molten-source-signer-1 >"$WORK/signer"
nix key convert-secret-to-public <"$WORK/signer" >"$WORK/signer.pub"
clan secrets set "$SIGNER" --user "$OPERATOR" <"$WORK/signer"
install -m 0644 "$WORK/signer.pub" "$SIGNER_PUB"

echo "Created sops/secrets/$SIGNER (recipients: $OPERATOR only) and $SIGNER_PUB. Commit them."
