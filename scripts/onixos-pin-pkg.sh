#!/usr/bin/env bash
# One-command OnixOS catalog pin helper.
# Computes NAR sha256 (SRI) + NAR blake3 (64-hex, matching Mantle / publish-cas.nu)
# for a local /nix/store path and atomically updates:
#   onixos/host/<host>-packages.json
#   onixos/host/<host>-catalog.lock.ncl
#
# Usage:
#   scripts/onixos-pin-pkg.sh <host> <pkg-key> <store-path> <source-rev>
set -euo pipefail

if [[ $# -ne 4 ]]; then
  echo "Usage: $0 <host> <pkg-key> <store-path> <source-rev>" >&2
  exit 2
fi

HOST="$1"
PKG_KEY="$2"
STORE_PATH="$3"
SOURCE_REV="$4"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG_JSON="$REPO_ROOT/onixos/host/${HOST}-packages.json"
LOCK_NCL="$REPO_ROOT/onixos/host/${HOST}-catalog.lock.ncl"

if [[ ! -f "$PKG_JSON" ]]; then
  echo "error: missing $PKG_JSON" >&2
  exit 1
fi
if [[ ! -f "$LOCK_NCL" ]]; then
  echo "error: missing $LOCK_NCL" >&2
  exit 1
fi
if [[ ! -e "$STORE_PATH" ]]; then
  echo "error: store path does not exist locally: $STORE_PATH" >&2
  exit 1
fi
if [[ ! "$STORE_PATH" =~ ^/nix/store/[0-9a-df-np-sv-z]{32}-[A-Za-z0-9+._?=-]+$ ]]; then
  echo "error: invalid /nix/store path format: $STORE_PATH" >&2
  exit 1
fi

python3 - "$PKG_JSON" "$LOCK_NCL" "$PKG_KEY" "$STORE_PATH" "$SOURCE_REV" <<'PY'
import base64
import hashlib
import json
import os
import re
import shutil
import stat
import struct
import subprocess
import sys
from pathlib import Path

pkg_json_path, lock_ncl_path, pkg_key, store_path, source_rev = sys.argv[1:6]

b3sum_bin = shutil.which("b3sum")
if not b3sum_bin:
    raise RuntimeError("b3sum is required on PATH to compute Mantle NAR blake3")

sha = hashlib.sha256()
b3_proc = subprocess.Popen(
    [b3sum_bin, "--raw", "-"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
)

def feed(data: bytes) -> None:
    sha.update(data)
    assert b3_proc.stdin is not None
    b3_proc.stdin.write(data)

def write_bytes(b: bytes) -> None:
    feed(struct.pack("<Q", len(b)))
    feed(b)
    rem = len(b) % 8
    if rem:
        feed(b"\x00" * (8 - rem))

def write_str(s: str) -> None:
    write_bytes(s.encode("utf-8"))

def write_file_contents(p: str, size: int) -> None:
    feed(struct.pack("<Q", size))
    with open(p, "rb") as f:
        while True:
            chunk = f.read(1 << 20)
            if not chunk:
                break
            feed(chunk)
    rem = size % 8
    if rem:
        feed(b"\x00" * (8 - rem))

def dump_nar(root: str) -> None:
    write_str("nix-archive-1")
    def rec(p: str) -> None:
        st = os.lstat(p)
        mode = st.st_mode
        write_str("(")
        if stat.S_ISLNK(mode):
            write_str("type")
            write_str("symlink")
            write_str("target")
            write_bytes(os.readlink(p).encode("utf-8", "surrogateescape"))
        elif stat.S_ISDIR(mode):
            write_str("type")
            write_str("directory")
            for name in sorted(os.listdir(p), key=lambda n: n.encode("utf-8")):
                write_str("entry")
                write_str("(")
                write_str("name")
                write_str(name)
                write_str("node")
                rec(os.path.join(p, name))
                write_str(")")
        elif stat.S_ISREG(mode):
            write_str("type")
            write_str("regular")
            if mode & 0o111:
                write_str("executable")
                write_str("")
            write_str("contents")
            write_file_contents(p, st.st_size)
        else:
            raise RuntimeError(f"unsupported file type in NAR: {p}")
        write_str(")")
    rec(root)

dump_nar(store_path)
assert b3_proc.stdin is not None
b3_proc.stdin.close()
b3_out, b3_err = b3_proc.communicate()
if b3_proc.returncode != 0:
    raise RuntimeError(f"b3sum failed: {b3_err.decode()}")

nar_hash = "sha256-" + base64.b64encode(sha.digest()).decode("ascii")
blake3_hex = b3_out.hex()
if len(blake3_hex) != 64:
    raise RuntimeError(f"unexpected blake3 digest length: {len(blake3_hex)}")

# 1. Update <host>-packages.json
pkg_data = json.loads(Path(pkg_json_path).read_text(encoding="utf-8"))
old_path = pkg_data.get("packages", {}).get(pkg_key)
pkg_data.setdefault("packages", {})[pkg_key] = store_path
Path(pkg_json_path).write_text(json.dumps(pkg_data, indent=2) + "\n", encoding="utf-8")

# 2. Update <host>-catalog.lock.ncl in-place preserving exact layout
lock_text = Path(lock_ncl_path).read_text(encoding="utf-8")
key_pat = rf'(?:"{re.escape(pkg_key)}"|{re.escape(pkg_key)})'
block_re = re.compile(
    rf'(    {key_pat} = \{{\n)'
    rf'      store_path = "[^"]+",\n'
    rf'      blake3 = "[0-9a-f]{{64}}",\n'
    rf'(      system = \'[A-Za-z0-9_]+,\n)'
    rf'      source_rev = "[^"]+",\n'
    rf'      nar_hash = "[^"]+",\n'
    rf'(      outputs = \[[^\]]+\],\n    \}},)'
)
def repl(m: re.Match[str]) -> str:
    return (
        f'{m.group(1)}'
        f'      store_path = "{store_path}",\n'
        f'      blake3 = "{blake3_hex}",\n'
        f'{m.group(2)}'
        f'      source_rev = "{source_rev}",\n'
        f'      nar_hash = "{nar_hash}",\n'
        f'{m.group(3)}'
    )

new_lock_text, count = block_re.subn(repl, lock_text, count=1)
if count != 1:
    raise RuntimeError(f"could not locate existing catalog lock block for '{pkg_key}' in {lock_ncl_path}")
Path(lock_ncl_path).write_text(new_lock_text, encoding="utf-8")

print(json.dumps({
    "host": Path(pkg_json_path).name.replace("-packages.json", ""),
    "package": pkg_key,
    "old_store_path": old_path,
    "store_path": store_path,
    "blake3": blake3_hex,
    "nar_hash": nar_hash,
    "source_rev": source_rev,
}, indent=2))
PY
