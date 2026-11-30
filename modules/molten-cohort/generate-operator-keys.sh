#!/usr/bin/env bash
# Create the molten cohort operator's two never-deployed keys as clan secrets
# encrypted only to the operator (docs/molten-raft-cohort.md):
#
#   sops/secrets/aspen-production-approval-operator-key
#       raw 32-byte Ed25519 seed as a JSON byte array; signs production
#       approvals offline. Public half: keys/aspen-production-approval-operator.public-key-hex
#       (64 lowercase hex), which Aspen pins in operators.ncl.
#   sops/secrets/molten-source-signer-key
#       Nix signing key; signs the pinned Aspen binding with `nix store sign`.
#       Public half: keys/molten-source-signer.pub (`molten-source-signer-1:<base64>`).
#
# Run as the operator, from the onix-core checkout, inside the flake's dev
# shell (for `clan`), with the operator's age key available to sops:
#
#   nix develop --accept-flake-config .#minimal -c modules/molten-cohort/generate-operator-keys.sh
#
# No prompts: each secret is piped to `clan secrets set <name> --user brittonr`,
# which encrypts to brittonr's age keys and adds no machine or group. The
# script refuses to replace an existing secret or public file.
set -euo pipefail

OPERATOR=brittonr
ROOT="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
KEYS="$ROOT/modules/molten-cohort/keys"
APPROVAL=aspen-production-approval-operator-key
SIGNER=molten-source-signer-key
APPROVAL_PUB="$KEYS/aspen-production-approval-operator.public-key-hex"
SIGNER_PUB="$KEYS/molten-source-signer.pub"

for path in "$ROOT/sops/secrets/$APPROVAL" "$ROOT/sops/secrets/$SIGNER" "$APPROVAL_PUB" "$SIGNER_PUB"; do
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

# Approval key: the same seed form as the cohort's clan vars keys.
# shellcheck disable=SC2016 # the expression is Nix, not shell
PYTHON="$(nix build --no-link --print-out-paths --impure --expr \
  '(builtins.getFlake "nixpkgs").legacyPackages.${builtins.currentSystem}.python3.withPackages (p: [ p.cryptography ])')"
"$PYTHON/bin/python3" modules/molten-cohort/ed25519-key.py --secret "$WORK/approval" --public-hex "$WORK/approval.pub"
clan secrets set "$APPROVAL" --user "$OPERATOR" <"$WORK/approval"
install -m 0644 "$WORK/approval.pub" "$APPROVAL_PUB"

# Source signer: Nix's signing-key format.
nix key generate-secret --key-name molten-source-signer-1 >"$WORK/signer"
nix key convert-secret-to-public <"$WORK/signer" >"$WORK/signer.pub"
clan secrets set "$SIGNER" --user "$OPERATOR" <"$WORK/signer"
install -m 0644 "$WORK/signer.pub" "$SIGNER_PUB"

echo "Created sops/secrets/{$APPROVAL,$SIGNER} (recipients: $OPERATOR only),"
echo "  $APPROVAL_PUB and $SIGNER_PUB. Commit them."
