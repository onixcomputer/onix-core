#!/usr/bin/env python3
"""Generate one raw Ed25519 key for a molten-cohort clan vars generator.

Writes the 32-byte seed as a JSON byte array (the form Aspen's
`molten reliability live-authority` and iroh's `SecretKey::from_bytes` read),
and optionally the public half as an `onixos.live-public-keys.v1` entry
(`{"bytes": [...], "hex": "..."}`) and/or as bare lowercase hex.
"""

import argparse
import json
import os
import pathlib

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import (
    Encoding,
    NoEncryption,
    PrivateFormat,
    PublicFormat,
)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--secret", required=True, type=pathlib.Path)
    parser.add_argument("--entry", type=pathlib.Path)
    parser.add_argument("--public-hex", type=pathlib.Path)
    args = parser.parse_args()

    key = Ed25519PrivateKey.generate()
    seed = key.private_bytes(Encoding.Raw, PrivateFormat.Raw, NoEncryption())
    public = key.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)
    del key

    os.umask(0o077)
    args.secret.write_text(json.dumps(list(seed), separators=(",", ":")))
    if args.entry is not None:
        entry = {"bytes": list(public), "hex": public.hex()}
        args.entry.write_text(json.dumps(entry, separators=(",", ":")))
    if args.public_hex is not None:
        args.public_hex.write_text(public.hex())


if __name__ == "__main__":
    main()
