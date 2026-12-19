#!/usr/bin/env bash
# Permanent, unbypassable OnixOS pre-cutover QEMU/KVM boot + login + live-switch verification gate.
#
# Runs Gate 8 (static closure & systemd unit-graph gate) BEFORE booting QEMU (<2s),
# then boots the REAL generation ($BOOT_GEN/kernel, $BOOT_GEN/initrd + tiny VM-only 9p/virtio
# overlay, REAL stage-2 init=$BOOT_GEN/init -> $BOOT_GEN/activate -> REAL systemd PID 1) inside
# unprivileged QEMU/KVM against read-only host /nix/store, with synthetic seeded local
# aspen-vault (127.0.0.1:8443) and 0:0 0400 kek.key / sealing.key.
#
# Enforces up to 11 hard gates before emitting machine-readable JSON + signed/hashed receipt +
# ONIXOS_BOOT_LOGIN_GATE=PASS|FAIL:
#   1. user-password-<user>.service == active (exited)
#   2. /etc/shadow for <user> has a real $-prefixed password hash (not !, *, or empty)
#   3. Real PAM authentication succeeds for /etc/pam.d/greetd and /etc/pam.d/login
#      (plus negative check: wrong password MUST be rejected)
#   4. onix-creds-agent.socket AND onix-creds-agent.service active, AND aspen-vault.service active
#   5. rtkit-daemon.service active (if present), dnsmasq.service active (if present),
#      aspen3-power-profile.service not failed (if present)
#   6. ZERO stuck activating credential-consumer units + full systemctl --failed report
#   7. Desktop session end-to-end proof (when greetd present: user targets, runtime artifacts,
#      live PAM greetd -> niri-session -> Wayland + NIRI_SOCKET)
#   8. Static closure & systemd unit-graph gate (pre-boot fail-fast on target --gen)
#   9. Live-switch & rollback proof inside QEMU (when --from-gen or --test-live-switch is set)
#  10. Pure-OnixOS GC safety (nix-gc.timer/nix-gc.service absent/masked/inactive) +
#      /etc/passwd login shells for root and <user> resolve to live executables (test -x)
#  11. Watchdog drop-in (90-onixos-watchdog.conf) + onixos-boot-bless.service unit validity
#      when configured (skipped cleanly when neither is configured)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<'EOF'
Usage: verify-host-boot-login.sh --gen <STORE_PATH> [OPTIONS]

Required:
  --gen <PATH>           Target OnixOS host generation path (/nix/store/<hash>-onixos-system-<host>)

Optional:
  --from-gen <PATH>      Previous generation to boot in QEMU before live-switching to --gen (enables Gate 9)
  --test-live-switch     Enable Gate 9 using --gen as a self-switch when --from-gen is omitted
  --user <USER>          Target login user (default: brittonr)
  --machine <NAME>       Logical machine name (default: from $GEN/onixos-host.json or basename)
  --test-password <PW>   Synthetic password used for vault seeding and PAM verification
                         (default: OnixOS-PreCutover-Verify-9f3a!)
  --settle-secs <N>      Seconds inside VM to wait for multi-user.target + user-password settle (default: 35)
  --timeout-secs <N>     Outer hard QEMU timeout in seconds (default: 180)
  --json-out <PATH>      Optional file path to write machine-readable JSON report
  --write-receipt <PATH> Optional file path to write BLAKE3-hashed Gate Receipt JSON
  --keep-log <PATH>      Optional file path to save raw QEMU serial console log
  -h, --help             Show this help message
EOF
}

GEN=""
FROM_GEN=""
TEST_LIVE_SWITCH=0
TARGET_USER="brittonr"
MACHINE=""
TEST_PASSWORD="OnixOS-PreCutover-Verify-9f3a!"
SETTLE_SECS="35"
TIMEOUT_SECS="180"
JSON_OUT=""
WRITE_RECEIPT=""
KEEP_LOG=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --gen)
      [ "$#" -ge 2 ] || { echo "error: --gen requires a value" >&2; exit 2; }
      GEN="$2"
      shift 2
      ;;
    --from-gen)
      [ "$#" -ge 2 ] || { echo "error: --from-gen requires a value" >&2; exit 2; }
      FROM_GEN="$2"
      TEST_LIVE_SWITCH=1
      shift 2
      ;;
    --test-live-switch)
      TEST_LIVE_SWITCH=1
      shift
      ;;
    --user)
      [ "$#" -ge 2 ] || { echo "error: --user requires a value" >&2; exit 2; }
      TARGET_USER="$2"
      shift 2
      ;;
    --machine)
      [ "$#" -ge 2 ] || { echo "error: --machine requires a value" >&2; exit 2; }
      MACHINE="$2"
      shift 2
      ;;
    --test-password)
      [ "$#" -ge 2 ] || { echo "error: --test-password requires a value" >&2; exit 2; }
      TEST_PASSWORD="$2"
      shift 2
      ;;
    --settle-secs)
      [ "$#" -ge 2 ] || { echo "error: --settle-secs requires a value" >&2; exit 2; }
      SETTLE_SECS="$2"
      shift 2
      ;;
    --timeout-secs)
      [ "$#" -ge 2 ] || { echo "error: --timeout-secs requires a value" >&2; exit 2; }
      TIMEOUT_SECS="$2"
      shift 2
      ;;
    --json-out)
      [ "$#" -ge 2 ] || { echo "error: --json-out requires a value" >&2; exit 2; }
      JSON_OUT="$2"
      shift 2
      ;;
    --write-receipt)
      [ "$#" -ge 2 ] || { echo "error: --write-receipt requires a value" >&2; exit 2; }
      WRITE_RECEIPT="$2"
      shift 2
      ;;
    --keep-log)
      [ "$#" -ge 2 ] || { echo "error: --keep-log requires a value" >&2; exit 2; }
      KEEP_LOG="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ -z "$GEN" ]; then
  echo "error: --gen <STORE_PATH> is required" >&2
  usage >&2
  exit 2
fi

GEN="$(readlink -f "$GEN")"
if [ ! -d "$GEN" ]; then
  echo "error: generation directory does not exist: $GEN" >&2
  exit 2
fi

if [ -n "$FROM_GEN" ]; then
  FROM_GEN="$(readlink -f "$FROM_GEN")"
  if [ ! -d "$FROM_GEN" ]; then
    echo "error: --from-gen directory does not exist: $FROM_GEN" >&2
    exit 2
  fi
  BOOT_GEN="$FROM_GEN"
else
  BOOT_GEN="$GEN"
fi

case "$SETTLE_SECS" in
  ''|*[!0-9]*) echo "error: --settle-secs must be a positive integer" >&2; exit 2 ;;
esac
case "$TIMEOUT_SECS" in
  ''|*[!0-9]*) echo "error: --timeout-secs must be a positive integer" >&2; exit 2 ;;
esac
if [ "$SETTLE_SECS" -lt 1 ] || [ "$TIMEOUT_SECS" -lt 15 ]; then
  echo "error: invalid --settle-secs ($SETTLE_SECS) or --timeout-secs ($TIMEOUT_SECS)" >&2
  exit 2
fi

for req in kernel initrd init activate kernel-modules etc/systemd/system; do
  if [ ! -e "$GEN/$req" ]; then
    echo "error: target generation $GEN is missing required path: $req" >&2
    exit 2
  fi
  if [ ! -e "$BOOT_GEN/$req" ]; then
    echo "error: boot generation $BOOT_GEN is missing required path: $req" >&2
    exit 2
  fi
done

if [ "$TEST_LIVE_SWITCH" -eq 1 ]; then
  for g in "$GEN" "$BOOT_GEN"; do
    if [ ! -x "$g/bin/switch-to-configuration" ]; then
      echo "error: Gate 9 requires executable $g/bin/switch-to-configuration" >&2
      exit 2
    fi
  done
fi

# ---------------------------------------------------------------------------
# Zero-Nix host tool auto-discovery (no manual PATH= overrides needed!)
# ---------------------------------------------------------------------------
discover_tool() {
  local bin="$1"
  shift
  local found=""
  if found="$(command -v "$bin" 2>/dev/null)" && [ -x "$found" ]; then
    printf '%s\n' "$found"
    return 0
  fi
  for base in "$GEN/sw/bin" "$BOOT_GEN/sw/bin" "/run/current-system/sw/bin" "/etc/profiles/per-user/${USER:-root}/bin"; do
    if [ -x "$base/$bin" ]; then
      printf '%s\n' "$base/$bin"
      return 0
    fi
  done
  local pattern cand best=""
  for pattern in "$@"; do
    for cand in /nix/store/*-"$pattern"-*/bin/"$bin" /nix/store/*-"$pattern"/bin/"$bin"; do
      if [ -x "$cand" ]; then
        best="$cand"
      fi
    done
    if [ -n "$best" ]; then
      printf '%s\n' "$best"
      return 0
    fi
  done
  return 1
}

QEMU_BIN="$(discover_tool qemu-system-x86_64 qemu)" || {
  echo "error: required host tool qemu-system-x86_64 not found in PATH or /nix/store" >&2
  exit 2
}
MKFS_EXT4_BIN="$(discover_tool mkfs.ext4 e2fsprogs)" || {
  echo "error: required host tool mkfs.ext4 not found in PATH or /nix/store" >&2
  exit 2
}
CPIO_BIN="$(discover_tool cpio cpio)" || {
  echo "error: required host tool cpio not found in PATH or /nix/store" >&2
  exit 2
}
GZIP_BIN="$(discover_tool gzip gzip)" || {
  echo "error: required host tool gzip not found in PATH or /nix/store" >&2
  exit 2
}
TIMEOUT_BIN="$(discover_tool timeout coreutils)" || {
  echo "error: required host tool timeout not found in PATH or /nix/store" >&2
  exit 2
}
B3SUM_BIN="$(discover_tool b3sum b3sum 2>/dev/null || true)"
READELF_BIN="$(discover_tool readelf binutils 2>/dev/null || true)"
ZSTD_BIN="$(discover_tool zstd zstd 2>/dev/null || true)"
ONIX_BIN="$(discover_tool onix onix-modules onix 2>/dev/null || true)"

BOOT_PROBE_BIN=""
for cand in "$SCRIPT_DIR/boot-probe/target/release/boot-probe" "$SCRIPT_DIR/boot-probe/target/debug/boot-probe"; do
  if [ -x "$cand" ]; then
    BOOT_PROBE_BIN="$cand"
    break
  fi
done

if [ ! -r /dev/kvm ] || [ ! -w /dev/kvm ]; then
  echo "error: /dev/kvm is not readable/writable by current user" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Zero-Ambient-Host-Glibc Resolution (ELF PT_INTERP -> exact matching python3)
# ---------------------------------------------------------------------------
read_elf_interp() {
  local bin="$1"
  [ -r "$bin" ] || return 1
  local interp=""
  if [ -n "$BOOT_PROBE_BIN" ]; then
    interp="$("$BOOT_PROBE_BIN" elf-interp "$bin" 2>/dev/null || true)"
  fi
  if [ -z "$interp" ] && [ -n "$READELF_BIN" ]; then
    interp="$("$READELF_BIN" -l "$bin" 2>/dev/null | sed -n 's/.*interpreter: \([^]]*\)\].*/\1/p' | head -n 1 || true)"
  fi
  if [ -z "$interp" ]; then
    interp="$(grep -aoE '/nix/store/[a-z0-9]{32}-glibc-[^/[:space:]]+/lib(64)?/ld-linux[^[:space:]]*' "$bin" 2>/dev/null | tr -d '\0' | head -n 1 || true)"
  fi
  [ -n "$interp" ] || return 1
  printf '%s\n' "$interp"
}

glibc_store_root() {
  local path="$1"
  printf '%s\n' "$path" | sed -n 's|^\(/nix/store/[a-z0-9]\{32\}-glibc-[^/]*\)/.*|\1|p'
}

locate_gen_libpam() {
  local gen_dir="$1"
  local pam_file pam_so pam_lib_dir
  for pam_file in "$gen_dir/etc/pam.d/greetd" "$gen_dir/etc/pam.d/login"; do
    if [ -f "$pam_file" ]; then
      pam_so="$(grep -oE '/nix/store/[^[:space:]]+/lib/security/pam_unix\.so' "$pam_file" | head -n 1 || true)"
      if [ -n "$pam_so" ]; then
        pam_lib_dir="${pam_so%/security/pam_unix.so}"
        if [ -f "$pam_lib_dir/libpam.so.0" ]; then
          printf '%s\n' "$pam_lib_dir/libpam.so.0"
          return 0
        fi
      fi
    fi
  done
  return 1
}

locate_gen_glibc_interp() {
  local gen_dir="$1"
  local libpam="$2"
  local interp=""
  for probe_bin in "$gen_dir/sw/bin/bash" "$gen_dir/sw/bin/chpasswd" "$gen_dir/systemd/lib/systemd/systemd"; do
    if [ -f "$probe_bin" ]; then
      interp="$(read_elf_interp "$(readlink -f "$probe_bin")" 2>/dev/null || true)"
      if [ -n "$interp" ]; then
        printf '%s\n' "$interp"
        return 0
      fi
    fi
  done
  if [ -n "$libpam" ] && [ -f "$libpam" ]; then
    local g_root
    g_root="$(grep -aoE '/nix/store/[a-z0-9]{32}-glibc-[^/:[:space:]]+' "$libpam" 2>/dev/null | head -n 1 || true)"
    if [ -n "$g_root" ] && [ -x "$g_root/lib/ld-linux-x86-64.so.2" ]; then
      printf '%s\n' "$g_root/lib/ld-linux-x86-64.so.2"
      return 0
    fi
  fi
  return 1
}

resolve_glibc_matched_python() {
  local gen_dir="$1"
  local libpam="$2"
  local gen_interp="$3"
  local gen_glibc_root=""
  [ -n "$gen_interp" ] && gen_glibc_root="$(glibc_store_root "$gen_interp")"

  local py_check='import ctypes, json, lzma, sys, urllib.request
if sys.argv[1]:
    ctypes.CDLL(sys.argv[1])'

  # 1. Generation's own python3 if present
  if [ -x "$gen_dir/sw/bin/python3" ]; then
    local gpy
    gpy="$(readlink -f "$gen_dir/sw/bin/python3")"
    if "$gpy" -c "$py_check" "$libpam" >/dev/null 2>&1; then
      printf '%s\n' "$gpy"
      return 0
    fi
  fi

  # 2. Scan /nix/store/*-python3-*/bin/python3 matching the EXACT generation glibc store root!
  #    Prefer plain non-env full python3 first, then -env, then -minimal.
  if [ -n "$gen_glibc_root" ]; then
    local pass cand real_cand c_interp c_root
    for pass in plain env minimal; do
      for cand in /nix/store/*-python3-*/bin/python3; do
        [ -x "$cand" ] || continue
        case "$cand" in
          *-python3-minimal-*) [ "$pass" = "minimal" ] || continue ;;
          *-env/bin/python3) [ "$pass" = "env" ] || continue ;;
          *) [ "$pass" = "plain" ] || continue ;;
        esac
        real_cand="$(readlink -f "$cand")"
        c_interp="$(read_elf_interp "$real_cand" 2>/dev/null || true)"
        c_root="$(glibc_store_root "$c_interp")"
        if [ "$c_root" = "$gen_glibc_root" ]; then
          if "$real_cand" -c "$py_check" "$libpam" >/dev/null 2>&1; then
            printf '%s\n' "$real_cand"
            return 0
          fi
        fi
      done
    done
  fi

  # 3. Fallback: any /nix/store python3 (including PATH python3 if in /nix/store) that can load libpam
  local path_py=""
  if path_py="$(command -v python3 2>/dev/null)"; then
    path_py="$(readlink -f "$path_py")"
    case "$path_py" in
      /nix/store/*)
        if "$path_py" -c "$py_check" "$libpam" >/dev/null 2>&1; then
          printf '%s\n' "$path_py"
          return 0
        fi
        ;;
    esac
  fi

  local cand real_cand
  for cand in /nix/store/*-python3-*/bin/python3; do
    [ -x "$cand" ] || continue
    case "$cand" in *-python3-minimal-*) continue ;; esac
    real_cand="$(readlink -f "$cand")"
    if "$real_cand" -c "$py_check" "$libpam" >/dev/null 2>&1; then
      printf '%s\n' "$real_cand"
      return 0
    fi
  done

  # 4. Last-resort fallback: explicit generation ld-linux loader with a /nix/store python3
  if [ -n "$gen_interp" ] && [ -x "$gen_interp" ] && [ -n "$gen_glibc_root" ]; then
    for cand in ${path_py:+"$path_py"} /nix/store/*-python3-*/bin/python3; do
      [ -x "$cand" ] || continue
      real_cand="$(readlink -f "$cand")"
      local py_lib_dir
      py_lib_dir="$(dirname "$(dirname "$real_cand")")/lib"
      if "$gen_interp" --library-path "${gen_glibc_root}/lib:${py_lib_dir}" "$real_cand" \
          -c "$py_check" "$libpam" >/dev/null 2>&1; then
        printf '%s\n' "$gen_interp --library-path ${gen_glibc_root}/lib:${py_lib_dir} $real_cand"
        return 0
      fi
    done
  fi

  return 1
}

TARGET_LIBPAM="$(locate_gen_libpam "$GEN" || true)"
BOOT_LIBPAM="$(locate_gen_libpam "$BOOT_GEN" || true)"
TARGET_GLIBC_INTERP="$(locate_gen_glibc_interp "$GEN" "$TARGET_LIBPAM" || true)"
BOOT_GLIBC_INTERP="$(locate_gen_glibc_interp "$BOOT_GEN" "$BOOT_LIBPAM" || true)"

VM_PYTHON_EXEC="$(resolve_glibc_matched_python "$BOOT_GEN" "$BOOT_LIBPAM" "$BOOT_GLIBC_INTERP")" || {
  echo "error: unable to locate a /nix/store python3 compatible with booted generation glibc ($BOOT_GLIBC_INTERP)" >&2
  exit 2
}

if [ "$BOOT_GEN" = "$GEN" ]; then
  TARGET_PYTHON_EXEC="$VM_PYTHON_EXEC"
else
  TARGET_PYTHON_EXEC="$(resolve_glibc_matched_python "$GEN" "$TARGET_LIBPAM" "$TARGET_GLIBC_INTERP")" || {
    echo "error: unable to locate a /nix/store python3 compatible with target generation glibc ($TARGET_GLIBC_INTERP)" >&2
    exit 2
  }
fi

# Extract a direct binary path for host-side python helpers (first/last token of VM_PYTHON_EXEC).
HOST_PYTHON="${TARGET_PYTHON_EXEC##* }"
if [ ! -x "$HOST_PYTHON" ]; then
  echo "error: resolved HOST_PYTHON is not executable: $HOST_PYTHON" >&2
  exit 2
fi

if [ -z "$MACHINE" ]; then
  if [ -f "$GEN/onixos-host.json" ]; then
    MACHINE="$("$HOST_PYTHON" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("machine",""))' "$GEN/onixos-host.json")"
  fi
  if [ -z "$MACHINE" ]; then
    base="$(basename "$GEN")"
    MACHINE="${base##*-onixos-system-}"
  fi
fi

# Locate booted generation's aspen-vault binary if aspen-vault.service exists.
VAULT_BIN=""
if [ -f "$BOOT_GEN/etc/systemd/system/aspen-vault.service" ]; then
  VAULT_BIN="$(sed -n 's/^ExecStart=\([^[:space:]]*aspen-vault\)[[:space:]].*/\1/p' "$BOOT_GEN/etc/systemd/system/aspen-vault.service" | head -n 1 || true)"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/onixos-verify-boot.XXXXXX")"
VAULT_PID=""
# shellcheck disable=SC2329
cleanup() {
  if [ -n "$VAULT_PID" ]; then
    kill "$VAULT_PID" 2>/dev/null || true
    wait "$VAULT_PID" 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Canonical generation BLAKE3 manifest digest (shared with onix-onixos-deploy.sh)
# ---------------------------------------------------------------------------
compute_generation_blake3() {
  local gen_dir="$1"
  "$HOST_PYTHON" - "$gen_dir" "${B3SUM_BIN:-}" <<'PYEOF'
import hashlib
import os
import subprocess
import sys

gen_dir, b3sum_bin = sys.argv[1], sys.argv[2]

def hash_file(path):
    if b3sum_bin and os.path.isfile(b3sum_bin):
        out = subprocess.check_output([b3sum_bin, "--no-names", path], text=True).strip()
        return out.split()[0]
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return "sha256:" + h.hexdigest()

def hash_bytes(data: bytes):
    if b3sum_bin and os.path.isfile(b3sum_bin):
        p = subprocess.run([b3sum_bin, "--no-names", "-"], input=data, stdout=subprocess.PIPE, check=True)
        return p.stdout.decode("ascii").strip().split()[0]
    return "sha256:" + hashlib.sha256(data).hexdigest()

lines = ["onixos-generation-manifest-v1"]
key_files = [
    "activate",
    "activation.d",
    "artifacts.plan",
    "bin/switch-to-configuration",
    "boot-commit",
    "etc-copies",
    "etc-entries",
    "init",
    "init-interface-version",
    "initrd",
    "install-bootloader",
    "kernel-params",
    "onixos-host.json",
    "pre-switch-check",
    "switch-inhibitors",
    "users/groups.plan",
    "users/password-files",
    "users/shadow",
    "users/users.plan",
    "wrappers",
]
for rel in key_files:
    p = os.path.join(gen_dir, rel)
    if os.path.isfile(p):
        lines.append(f"file {rel} {hash_file(p)}")
    else:
        lines.append(f"missing {rel}")

for link_name in ("kernel", "systemd"):
    p = os.path.join(gen_dir, link_name)
    if os.path.islink(p):
        lines.append(f"link {link_name} {os.readlink(p)}")
    elif os.path.exists(p):
        lines.append(f"path {link_name} {os.path.realpath(p)}")
    else:
        lines.append(f"missing {link_name}")

sw_bin = os.path.join(gen_dir, "sw/bin")
if os.path.isdir(sw_bin):
    for name in sorted(os.listdir(sw_bin)):
        p = os.path.join(sw_bin, name)
        if os.path.islink(p):
            lines.append(f"swbin {name} -> {os.readlink(p)}")
        elif os.path.isfile(p):
            lines.append(f"swbin {name} {hash_file(p)}")

for scope in ("system", "user"):
    udir = os.path.join(gen_dir, "etc/systemd", scope)
    if not os.path.isdir(udir):
        continue
    unit_entries = []
    for root, dirs, files in os.walk(udir):
        for f in files:
            full = os.path.join(root, f)
            rel = os.path.relpath(full, gen_dir)
            unit_entries.append((rel, full))
    for rel, full in sorted(unit_entries, key=lambda x: x[0]):
        if os.path.islink(full):
            lines.append(f"unit-link {rel} -> {os.readlink(full)}")
        elif os.path.isfile(full):
            lines.append(f"unit-file {rel} {hash_file(full)}")

manifest_bytes = ("\n".join(lines) + "\n").encode("utf-8")
print(hash_bytes(manifest_bytes))
PYEOF
}

GENERATION_BLAKE3="$(compute_generation_blake3 "$GEN")"

# ---------------------------------------------------------------------------
# Gate 8: Static Closure & Systemd Unit-Graph Gate (pre-boot fail-fast <2s)
# ---------------------------------------------------------------------------
GATE8_JSON="$WORK/gate8.json"
GATE8_RC=0
"$HOST_PYTHON" - "$GEN" "$GATE8_JSON" "${BOOT_PROBE_BIN:-}" "${ONIX_BIN:-}" <<'PYEOF' || GATE8_RC=$?
import json
import os
import shlex
import struct
import subprocess
import sys
import time

gen, out_path, boot_probe_bin, onix_bin = sys.argv[1:5]
t0 = time.monotonic()

sw_bin = os.path.join(gen, "sw/bin")
wrappers = set()
wfile = os.path.join(gen, "wrappers")
if os.path.isfile(wfile):
    with open(wfile, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            parts = line.split()
            if parts:
                wrappers.add(parts[0])

# Detect envfs (/usr/bin and /bin) mount and optional fallback-path
usr_bin_mount = os.path.join(gen, "etc/systemd/system/usr-bin.mount")
has_envfs = os.path.exists(usr_bin_mount) or os.path.exists(os.path.join(gen, "etc/systemd/system/bin.mount"))
envfs_fallback = None
if os.path.isfile(usr_bin_mount):
    with open(usr_bin_mount, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if "fallback-path=" in line:
                tail = line.split("fallback-path=", 1)[1]
                cand = tail.split(",", 1)[0].strip()
                if cand:
                    envfs_fallback = cand
                    break

def is_exec(path):
    return os.path.isfile(path) and os.access(path, os.X_OK)

def read_elf64_interp(path):
    try:
        with open(path, "rb") as f:
            hdr = f.read(64)
            if len(hdr) < 64 or hdr[:4] != b"\x7fELF":
                return False, None
            if hdr[4] != 2 or hdr[5] != 1:
                return True, None
            e_phoff = struct.unpack("<Q", hdr[32:40])[0]
            e_phentsize, e_phnum = struct.unpack("<HH", hdr[54:58])
            if e_phoff == 0 or e_phentsize < 56 or e_phnum == 0 or e_phnum > 1024:
                return True, None
            f.seek(e_phoff)
            for _ in range(e_phnum):
                ph = f.read(e_phentsize)
                if len(ph) < 56:
                    break
                p_type = struct.unpack("<I", ph[0:4])[0]
                if p_type == 3:
                    p_offset = struct.unpack("<Q", ph[8:16])[0]
                    p_filesz = struct.unpack("<Q", ph[32:40])[0]
                    if 0 < p_filesz <= 4096:
                        f.seek(p_offset)
                        raw = f.read(p_filesz).split(b"\x00", 1)[0]
                        return True, raw.decode("utf-8", "replace")
            return True, None
    except OSError:
        return False, None

def first_exec_token(raw):
    s = raw.strip()
    while s and s[0] in "-@+!:":
        s = s[1:]
    s = s.lstrip()
    if not s:
        return ""
    try:
        return shlex.split(s)[0]
    except Exception:
        return s.split()[0]

def resolve_exec(tok):
    if not tok:
        return True
    if tok.startswith("/run/current-system/sw/bin/"):
        return is_exec(os.path.join(sw_bin, tok[len("/run/current-system/sw/bin/"):]))
    if tok.startswith("/run/current-system/"):
        return is_exec(os.path.join(gen, tok[len("/run/current-system/"):]))
    if tok.startswith("/run/wrappers/bin/"):
        return tok[len("/run/wrappers/bin/"):] in wrappers
    if tok.startswith("/etc/"):
        return is_exec(os.path.join(gen, tok.lstrip("/")))
    if has_envfs:
        if tok.startswith("/usr/bin/"):
            name = tok[len("/usr/bin/"):]
            if is_exec(os.path.join(sw_bin, name)):
                return True
            if envfs_fallback and is_exec(os.path.join(envfs_fallback, name)):
                return True
        elif tok.startswith("/bin/"):
            name = tok[len("/bin/"):]
            if is_exec(os.path.join(sw_bin, name)):
                return True
            if envfs_fallback and is_exec(os.path.join(envfs_fallback, name)):
                return True
    if tok.startswith("/"):
        return is_exec(tok)
    return is_exec(os.path.join(sw_bin, tok)) or (tok in wrappers)

def dep_exists(dep, present):
    if dep in present:
        return True
    if "@" in dep and "." in dep:
        prefix, rest = dep.split("@", 1)
        if "." in rest:
            tmpl = f"{prefix}@.{rest.rsplit('.', 1)[-1]}"
            if tmpl in present:
                return True
    if dep.endswith((".device", ".mount", ".automount", ".swap", ".scope", ".slice")):
        return True
    return False

# 1. sw/bin dangling/non-executable + ELF PT_INTERP check
dangling_sw_bin = []
missing_pt_interp = []
sw_bin_total = 0
sw_bin_elfs = 0
if os.path.isdir(sw_bin):
    for name in sorted(os.listdir(sw_bin)):
        sw_bin_total += 1
        p = os.path.join(sw_bin, name)
        if not is_exec(p):
            dangling_sw_bin.append(name)
            continue
        real = os.path.realpath(p)
        is_elf, interp = read_elf64_interp(real)
        if is_elf:
            sw_bin_elfs += 1
            if interp and not is_exec(interp):
                missing_pt_interp.append(f"{name} -> {interp}")
else:
    dangling_sw_bin.append("<sw/bin missing>")

# 2. Systemd system & user units (honoring .d/*.conf drop-ins and ExecStart= resets)
missing_exec_start = []
missing_unit_deps = []
systemd_units_checked = 0
user_units_present = set()

for scope in ("system", "user"):
    udir = os.path.join(gen, "etc/systemd", scope)
    if not os.path.isdir(udir):
        continue
    entries = sorted(os.listdir(udir))
    present = set(entries)
    if scope == "user":
        user_units_present = present

    # Check *.wants / *.requires symlink dirs for dangling links
    for name in entries:
        full = os.path.join(udir, name)
        if os.path.isdir(full) and (name.endswith(".wants") or name.endswith(".requires")):
            for sub in sorted(os.listdir(full)):
                sub_p = os.path.join(full, sub)
                if not os.path.exists(sub_p):
                    missing_unit_deps.append(f"{scope}/{name}/{sub} (dangling wants/requires symlink)")

    for name in entries:
        full = os.path.join(udir, name)
        if not os.path.isfile(full):
            continue
        systemd_units_checked += 1
        files = [full]
        ddir = os.path.join(udir, f"{name}.d")
        if os.path.isdir(ddir):
            for c in sorted(os.listdir(ddir)):
                if c.endswith(".conf"):
                    files.append(os.path.join(ddir, c))
        exec_starts = []
        deps = []
        for fpath in files:
            try:
                with open(fpath, "r", encoding="utf-8", errors="replace") as fh:
                    for raw in fh:
                        line = raw.strip()
                        if not line or line.startswith(("#", ";")):
                            continue
                        if line.startswith("ExecStart="):
                            val = line.split("=", 1)[1].strip()
                            if not val:
                                exec_starts = []
                            else:
                                exec_starts.append(val)
                        elif "=" in line:
                            k, v = line.split("=", 1)
                            k = k.strip()
                            if k in ("WantedBy", "Requires", "BindsTo"):
                                for dep in v.split():
                                    deps.append((k, dep))
            except OSError:
                continue
        for raw_exec in exec_starts:
            tok = first_exec_token(raw_exec)
            if not resolve_exec(tok):
                missing_exec_start.append(f"{scope}/{name}: {tok}")
        for k, dep in deps:
            if not dep_exists(dep, present):
                missing_unit_deps.append(f"{scope}/{name}: {k}={dep}")

# Explicitly check required desktop user targets when greetd or niri is present
missing_desktop_targets = []
is_desktop = os.path.exists(os.path.join(gen, "etc/greetd/config.toml")) or ("niri.service" in user_units_present)
if is_desktop:
    for req in ("graphical-session.target", "graphical-session-pre.target", "xdg-desktop-autostart.target"):
        if req not in user_units_present:
            missing_desktop_targets.append(req)

# 3. .desktop files in sw/share/applications/
desktop_files_checked = 0
missing_desktop_exec = []
apps_dir = os.path.join(gen, "sw/share/applications")
if os.path.isdir(apps_dir):
    for fname in sorted(os.listdir(apps_dir)):
        if not fname.endswith(".desktop"):
            continue
        desktop_files_checked += 1
        fpath = os.path.join(apps_dir, fname)
        try:
            with open(fpath, "r", encoding="utf-8", errors="replace") as fh:
                in_entry = False
                for raw in fh:
                    line = raw.strip()
                    if line.startswith("[") and line.endswith("]"):
                        in_entry = (line == "[Desktop Entry]")
                        continue
                    if in_entry and line.startswith("Exec="):
                        val = line.split("=", 1)[1].strip()
                        tok = first_exec_token(val)
                        if tok in ("env", "/usr/bin/env"):
                            for part in val.split()[1:]:
                                if "=" not in part and not part.startswith("-"):
                                    tok = part.strip("\"'")
                                    break
                        if not resolve_exec(tok):
                            missing_desktop_exec.append(f"{fname}: {tok}")
                        break
        except OSError:
            missing_desktop_exec.append(f"{fname}: unreadable")

# Cross-check with native boot-probe if compiled, and onix verify-closure if present
boot_probe_crosscheck = None
if boot_probe_bin and os.path.isfile(boot_probe_bin):
    p = subprocess.run([boot_probe_bin, "check-closure", gen], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        bp_data = json.loads(p.stdout)
        boot_probe_crosscheck = {"used": True, "passed": bool(bp_data.get("passed", False))}
    except Exception as exc:
        boot_probe_crosscheck = {"used": True, "passed": False, "error": str(exc)}

onix_verify_closure_crosscheck = None
if onix_bin and os.path.isfile(onix_bin):
    probe = subprocess.run([onix_bin, "verify-closure", "--help"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if probe.returncode == 0:
        ovc = subprocess.run([onix_bin, "verify-closure", gen], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        onix_verify_closure_crosscheck = {"used": True, "passed": ovc.returncode == 0, "rc": ovc.returncode}

passed = (
    not dangling_sw_bin
    and not missing_pt_interp
    and not missing_exec_start
    and not missing_unit_deps
    and not missing_desktop_targets
    and not missing_desktop_exec
    and (boot_probe_crosscheck is None or boot_probe_crosscheck["passed"])
    and (onix_verify_closure_crosscheck is None or onix_verify_closure_crosscheck["passed"])
)

result = {
    "passed": passed,
    "duration_secs": round(time.monotonic() - t0, 3),
    "sw_bin_total": sw_bin_total,
    "sw_bin_elfs": sw_bin_elfs,
    "systemd_units_checked": systemd_units_checked,
    "desktop_files_checked": desktop_files_checked,
    "dangling_sw_bin": dangling_sw_bin,
    "missing_pt_interp": missing_pt_interp,
    "missing_exec_start": missing_exec_start,
    "missing_unit_deps": missing_unit_deps,
    "missing_desktop_targets": missing_desktop_targets,
    "missing_desktop_exec": missing_desktop_exec,
}
if boot_probe_crosscheck is not None:
    result["boot_probe_crosscheck"] = boot_probe_crosscheck
if onix_verify_closure_crosscheck is not None:
    result["onix_verify_closure_crosscheck"] = onix_verify_closure_crosscheck

with open(out_path, "w", encoding="utf-8") as fh:
    json.dump(result, fh, indent=2, sort_keys=True)
sys.exit(0 if passed else 1)
PYEOF

# Helper to emit final report + signed/hashed receipt
emit_report_and_receipt() {
  local mode="$1"
  local serial_log="$2"
  local qemu_rc="$3"
  "$HOST_PYTHON" - \
    "$mode" "$serial_log" "$GATE8_JSON" "${JSON_OUT:-}" "${WRITE_RECEIPT:-}" \
    "$GEN" "$BOOT_GEN" "${FROM_GEN:-}" "$GENERATION_BLAKE3" "$MACHINE" "$TARGET_USER" \
    "$qemu_rc" "${B3SUM_BIN:-}" "$TEST_LIVE_SWITCH" <<'PYEOF'
import datetime
import hashlib
import json
import os
import subprocess
import sys

(
    mode, serial_log, gate8_path, json_out, write_receipt,
    gen, boot_gen, from_gen, gen_blake3, machine, user,
    qemu_rc, b3sum_bin, live_switch_flag
) = sys.argv[1:15]

gate8 = json.load(open(gate8_path, "r", encoding="utf-8"))
now_utc = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

def compute_receipt_b3(obj):
    canonical = json.dumps(obj, separators=(",", ":"), sort_keys=True).encode("utf-8")
    if b3sum_bin and os.path.isfile(b3sum_bin):
        p = subprocess.run([b3sum_bin, "--no-names", "-"], input=canonical, stdout=subprocess.PIPE, check=True)
        return p.stdout.decode("ascii").strip().split()[0]
    return "sha256:" + hashlib.sha256(canonical).hexdigest()

if mode == "gate8_failed":
    report = {
        "schema": "onixos.boot-login-gate.v2",
        "overall": "FAIL",
        "passed": False,
        "failed_gates": ["gate8_static_closure"],
        "generation": gen,
        "generation_blake3": gen_blake3,
        "from_gen": from_gen if from_gen else None,
        "booted_generation": boot_gen,
        "machine": machine,
        "user": user,
        "timestamp_utc": now_utc,
        "error": "Gate 8 static closure check failed pre-boot (QEMU skipped)",
        "gates": {
            "gate8_static_closure": gate8,
        },
    }
else:
    text = open(serial_log, "r", encoding="utf-8", errors="replace").read().replace("\r\n", "\n")
    begin_marker = "---ONIXOS_BOOT_LOGIN_JSON_BEGIN---"
    end_marker = "---ONIXOS_BOOT_LOGIN_JSON_END---"
    if begin_marker in text and end_marker in text:
        chunk = text.split(begin_marker, 1)[1].split(end_marker, 1)[0].strip()
        try:
            report = json.loads(chunk)
        except Exception as exc:
            report = {
                "schema": "onixos.boot-login-gate.v2",
                "overall": "FAIL",
                "passed": False,
                "generation": gen,
                "machine": machine,
                "user": user,
                "error": f"failed to parse VM JSON payload: {exc}",
                "qemu_exit_code": int(qemu_rc),
                "gates": {},
            }
    else:
        tail_lines = text.splitlines()[-60:]
        report = {
            "schema": "onixos.boot-login-gate.v2",
            "overall": "FAIL",
            "passed": False,
            "generation": gen,
            "machine": machine,
            "user": user,
            "error": f"VM did not emit boot-login verification JSON (qemu_rc={qemu_rc})",
            "serial_tail": tail_lines,
            "gates": {},
        }

    report["schema"] = "onixos.boot-login-gate.v2"
    report["generation"] = gen
    report["generation_blake3"] = gen_blake3
    report["from_gen"] = from_gen if from_gen else None
    report["booted_generation"] = boot_gen
    report["timestamp_utc"] = now_utc
    gates = report.setdefault("gates", {})
    gates["gate8_static_closure"] = gate8
    if "gate9_live_switch_and_rollback" not in gates:
        if live_switch_flag == "1":
            gates["gate9_live_switch_and_rollback"] = {"enabled": True, "passed": False, "error": "VM exited before Gate 9"}
        else:
            gates["gate9_live_switch_and_rollback"] = {"enabled": False, "skipped": True, "passed": True}

    failed_gates = sorted([name for name, g in gates.items() if not g.get("passed", False)])
    has_all_vm_gates = all(
        k in gates for k in (
            "gate1_user_password_unit",
            "gate2_shadow_hash",
            "gate3_pam_auth",
            "gate4_creds_and_vault",
            "gate5_platform_services",
            "gate6_no_stuck_activating_creds",
            "gate7_desktop_session",
            "gate8_static_closure",
            "gate9_live_switch_and_rollback",
            "gate10_gc_safety_and_login_shells",
            "gate11_watchdog_and_boot_bless",
        )
    )
    overall_pass = has_all_vm_gates and len(failed_gates) == 0 and ("error" not in report)
    report["failed_gates"] = failed_gates
    report["passed"] = overall_pass
    report["overall"] = "PASS" if overall_pass else "FAIL"

receipt_payload = dict(report)
receipt_payload.pop("receipt_blake3", None)
report["receipt_blake3"] = compute_receipt_b3(receipt_payload)

rendered = json.dumps(report, indent=2, sort_keys=True)
if json_out:
    os.makedirs(os.path.dirname(os.path.abspath(json_out)), exist_ok=True)
    with open(json_out, "w", encoding="utf-8") as fh:
        fh.write(rendered + "\n")
if write_receipt:
    os.makedirs(os.path.dirname(os.path.abspath(write_receipt)), exist_ok=True)
    with open(write_receipt, "w", encoding="utf-8") as fh:
        fh.write(rendered + "\n")
print(rendered)
sys.exit(0 if report["overall"] == "PASS" else 1)
PYEOF
}

if [ "$GATE8_RC" -ne 0 ]; then
  emit_report_and_receipt "gate8_failed" "" "0" || true
  echo "ONIXOS_BOOT_LOGIN_GATE=FAIL" >&2
  exit 1
fi

# Generate synthetic 32-byte KEK and sealing key (never real secrets).
dd if=/dev/urandom of="$WORK/kek.key" bs=32 count=1 status=none
chmod 0400 "$WORK/kek.key"
dd if=/dev/urandom of="$WORK/sealing.key" bs=32 count=1 status=none
chmod 0400 "$WORK/sealing.key"

# Generate synthetic SHA-512 crypt hash for --test-password using generation's libcrypt.
generate_password_hash() {
  if command -v mkpasswd >/dev/null 2>&1; then
    printf '%s\n' "$TEST_PASSWORD" | mkpasswd -m sha-512 --stdin
    return 0
  fi
  "$HOST_PYTHON" - "$GEN" "$TEST_PASSWORD" <<'PYEOF'
import ctypes, glob, os, secrets, subprocess, sys

gen, pw = sys.argv[1], sys.argv[2]
chpasswd = os.path.join(gen, "sw/bin/chpasswd")
libcrypt_path = None
try:
    out = subprocess.check_output(["ldd", chpasswd], text=True)
    for line in out.splitlines():
        if "libcrypt.so" in line and "=>" in line:
            libcrypt_path = line.split("=>", 1)[1].strip().split()[0]
            break
except Exception:
    pass
if not libcrypt_path:
    # Fallback: scan RUNPATH of chpasswd or /nix/store/*-libxcrypt-*/lib/libcrypt.so.2
    for cand in sorted(glob.glob("/nix/store/*-libxcrypt-*/lib/libcrypt.so*")):
        if os.path.isfile(cand):
            libcrypt_path = cand
            break
if not libcrypt_path:
    raise SystemExit("cannot locate libcrypt.so for synthetic password hash")
lib = ctypes.CDLL(libcrypt_path)
lib.crypt.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
lib.crypt.restype = ctypes.c_char_p
alphabet = "./0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
salt = "$6$" + "".join(secrets.choice(alphabet) for _ in range(16)) + "$"
res = lib.crypt(pw.encode("utf-8"), salt.encode("ascii"))
if not res or not res.startswith(b"$6$"):
    raise SystemExit("libcrypt.crypt failed to generate SHA-512 hash")
print(res.decode("ascii"))
PYEOF
}

PW_HASH="$(generate_password_hash)"
if [ -z "$PW_HASH" ] || [ "${PW_HASH#\$}" = "$PW_HASH" ]; then
  echo "error: failed to generate valid synthetic password hash" >&2
  exit 2
fi

# Seed synthetic local aspen-vault catalog on an ephemeral host port using the generation's own binary.
mkdir -p "$WORK/vault-state"
if [ -n "$VAULT_BIN" ] && [ -x "$VAULT_BIN" ]; then
  VAULT_PORT="$("$HOST_PYTHON" -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
  "$VAULT_BIN" serve \
    --listen "127.0.0.1:$VAULT_PORT" \
    --kek-file "$WORK/kek.key" \
    --state-dir "$WORK/vault-state" \
    >"$WORK/host-vault.log" 2>&1 &
  VAULT_PID="$!"

  "$HOST_PYTHON" - "$VAULT_PORT" <<'PYEOF'
import sys, time, urllib.request
url = f"http://127.0.0.1:{sys.argv[1]}/v1/secrets/health"
for _ in range(50):
    try:
        with urllib.request.urlopen(url, timeout=0.5) as resp:
            if resp.status == 200:
                sys.exit(0)
    except Exception:
        time.sleep(0.1)
raise SystemExit("host temporary aspen-vault failed to become healthy within 5s")
PYEOF

  printf '%s' "$PW_HASH" | "$VAULT_BIN" put \
    --server "http://127.0.0.1:$VAULT_PORT" \
    --id "machine:${MACHINE}/user-password-${TARGET_USER}/user-password-hash" \
    --unit "user-password-${TARGET_USER}.service" \
    --allow-offline-cache \
    --file /dev/stdin \
    >"$WORK/vault-seed.json"

  kill "$VAULT_PID" 2>/dev/null || true
  wait "$VAULT_PID" 2>/dev/null || true
  VAULT_PID=""
fi

# Build ext4 rootfs staging directory.
ROOTFS="$WORK/rootfs"
mkdir -p \
  "$ROOTFS/dev" \
  "$ROOTFS/proc" \
  "$ROOTFS/sys" \
  "$ROOTFS/run" \
  "$ROOTFS/etc" \
  "$ROOTFS/tmp" \
  "$ROOTFS/root" \
  "$ROOTFS/home" \
  "$ROOTFS/var/empty" \
  "$ROOTFS/var/log" \
  "$ROOTFS/nix/store" \
  "$ROOTFS/var/lib/aspen-vault" \
  "$ROOTFS/var/lib/onix-creds-agent" \
  "$ROOTFS/var/lib/onixos-vm-harness" \
  "$ROOTFS/usr/local/lib/systemd/system/sysinit.target.wants" \
  "$ROOTFS/usr/local/lib/systemd/system/multi-user.target.wants" \
  "$ROOTFS/usr/local/libexec"

# Bootstrap minimal identities (root plus etc-copies owners explicitly declared in
# users.plan/groups.plan) so activate_etc's `chown` succeeds before activate_users
# replaces /etc/{passwd,group} with the canonical generation tables.
"$HOST_PYTHON" - "$BOOT_GEN" "$ROOTFS/etc/passwd" "$ROOTFS/etc/group" <<'PYEOF'
import os, sys
boot_gen, passwd_path, group_path = sys.argv[1:4]
needed_users, needed_groups = {"root"}, {"root"}
etc_copies = os.path.join(boot_gen, "etc-copies")
if os.path.isfile(etc_copies):
    with open(etc_copies, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            parts = line.split()
            if len(parts) >= 4:
                needed_users.add(parts[2])
                needed_groups.add(parts[3])
declared_groups = {"root": 0}
gplan = os.path.join(boot_gen, "users/groups.plan")
next_gid = 950
if os.path.isfile(gplan):
    with open(gplan, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            parts = line.strip().split(":")
            if len(parts) >= 2 and parts[0]:
                name, gid_s = parts[0], parts[1]
                if gid_s.isdigit():
                    declared_groups[name] = int(gid_s)
                elif name not in declared_groups:
                    declared_groups[name] = next_gid
                    next_gid += 1
declared_users = {"root": (0, 0)}
uplan = os.path.join(boot_gen, "users/users.plan")
next_uid = 950
if os.path.isfile(uplan):
    with open(uplan, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            parts = line.strip().split(":")
            if len(parts) >= 3 and parts[0]:
                name, uid_s, grp = parts[0], parts[1], parts[2]
                uid = int(uid_s) if uid_s.isdigit() else next_uid
                if not uid_s.isdigit():
                    next_uid += 1
                gid = declared_groups.get(grp, uid)
                declared_users.setdefault(name, (uid, gid))
with open(group_path, "w", encoding="utf-8") as fh:
    fh.write("root:x:0:\n")
    for name in sorted(needed_groups - {"root"}):
        if name in declared_groups:
            fh.write(f"{name}:x:{declared_groups[name]}:\n")
with open(passwd_path, "w", encoding="utf-8") as fh:
    fh.write("root:x:0:0:root:/root:/bin/sh\n")
    for name in sorted(needed_users - {"root"}):
        if name in declared_users:
            uid, gid = declared_users[name]
            fh.write(f"{name}:x:{uid}:{gid}:{name}:/var/empty:/bin/false\n")
PYEOF
chmod 0644 "$ROOTFS/etc/passwd" "$ROOTFS/etc/group"

cp "$WORK/kek.key" "$ROOTFS/var/lib/aspen-vault/kek.key"
chmod 0400 "$ROOTFS/var/lib/aspen-vault/kek.key"
if [ -f "$WORK/vault-state/vault-catalog.json" ]; then
  cp "$WORK/vault-state/vault-catalog.json" "$ROOTFS/var/lib/aspen-vault/vault-catalog.json"
  chmod 0600 "$ROOTFS/var/lib/aspen-vault/vault-catalog.json"
fi
cp "$WORK/sealing.key" "$ROOTFS/var/lib/onix-creds-agent/sealing.key"
chmod 0400 "$ROOTFS/var/lib/onix-creds-agent/sealing.key"

# Stage native zero-dep boot-probe helper into VM rootfs if compiled against matching glibc.
if [ -n "$BOOT_PROBE_BIN" ] && [ -x "$BOOT_PROBE_BIN" ] && [ -n "$BOOT_GLIBC_INTERP" ]; then
  BP_INTERP="$(read_elf_interp "$BOOT_PROBE_BIN" 2>/dev/null || true)"
  if [ "$(glibc_store_root "$BP_INTERP")" = "$(glibc_store_root "$BOOT_GLIBC_INTERP")" ]; then
    cp "$BOOT_PROBE_BIN" "$ROOTFS/usr/local/libexec/boot-probe"
    chmod 0755 "$ROOTFS/usr/local/libexec/boot-probe"
  fi
fi

# Write VM verification config JSON (read by /usr/local/libexec/onixos-boot-login-verify.py).
"$HOST_PYTHON" - \
  "$ROOTFS/usr/local/libexec/onixos-verify-config.json" \
  "$BOOT_GEN" "$GEN" "$TEST_LIVE_SWITCH" "$MACHINE" "$TARGET_USER" "$TEST_PASSWORD" \
  "$SETTLE_SECS" "$BOOT_LIBPAM" "$TARGET_LIBPAM" "$VM_PYTHON_EXEC" "$TARGET_PYTHON_EXEC" \
  "$BOOT_GLIBC_INTERP" "$TARGET_GLIBC_INTERP" <<'PYEOF'
import json, sys
(
    out, boot_gen, target_gen, live_switch, machine, user, pw,
    settle, boot_libpam, target_libpam, boot_py, target_py,
    boot_glibc, target_glibc
) = sys.argv[1:15]
with open(out, "w", encoding="utf-8") as f:
    json.dump({
        "gen": boot_gen,
        "boot_gen": boot_gen,
        "target_gen": target_gen,
        "live_switch_enabled": live_switch == "1",
        "machine": machine,
        "user": user,
        "test_password": pw,
        "settle_secs": int(settle),
        "libpam_path": boot_libpam,
        "target_libpam_path": target_libpam,
        "boot_python_exec": boot_py,
        "target_python_exec": target_py,
        "boot_glibc_interp": boot_glibc,
        "target_glibc_interp": target_glibc,
    }, f, indent=2)
PYEOF
chmod 0600 "$ROOTFS/usr/local/libexec/onixos-verify-config.json"

# Early one-shot helper: sets aspen-vault state ownership AFTER activate_users creates the user,
# while EXPLICITLY preserving /var/lib/aspen-vault/kek.key as 0:0 mode 0400 (testing LoadCredential
# UID independence), and adds immediate unreachable route for Tailscale CGNAT so onix-creds-agent
# fails over to 127.0.0.1:8443 without waiting on TCP SYN timeouts in isolated QEMU.
cat >"$ROOTFS/usr/local/libexec/onixos-vm-seed-perms.sh" <<'EOF'
#!/run/current-system/sw/bin/bash
set -eu
export PATH="/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin"
if id -u aspen-vault >/dev/null 2>&1; then
  chown aspen-vault:aspen-vault /var/lib/aspen-vault
  chmod 0700 /var/lib/aspen-vault
  if [ -f /var/lib/aspen-vault/vault-catalog.json ]; then
    chown aspen-vault:aspen-vault /var/lib/aspen-vault/vault-catalog.json
    chmod 0600 /var/lib/aspen-vault/vault-catalog.json
  fi
fi
if [ -f /var/lib/aspen-vault/kek.key ]; then
  chown 0:0 /var/lib/aspen-vault/kek.key
  chmod 0400 /var/lib/aspen-vault/kek.key
fi
mkdir -p /var/lib/onix-creds-agent
chown 0:0 /var/lib/onix-creds-agent
chmod 0700 /var/lib/onix-creds-agent
if [ -f /var/lib/onix-creds-agent/sealing.key ]; then
  chown 0:0 /var/lib/onix-creds-agent/sealing.key
  chmod 0400 /var/lib/onix-creds-agent/sealing.key
fi
if command -v ip >/dev/null 2>&1; then
  ip link set lo up 2>/dev/null || true
  ip route replace unreachable 100.64.0.0/10 2>/dev/null || true
  if [ -f /etc/systemd/system/aspen-vault.service ]; then
    vault_ip="$(sed -n 's/.*--listen[[:space:]]\+\([0-9]\+\.[0-9]\+\.[0-9]\+\.[0-9]\+\):[0-9]\+.*/\1/p' /etc/systemd/system/aspen-vault.service | head -n 1 || true)"
    if [ -n "$vault_ip" ] && [ "$vault_ip" != "127.0.0.1" ] && [ "$vault_ip" != "0.0.0.0" ]; then
      ip addr replace "${vault_ip}/32" dev lo 2>/dev/null || true
    fi
  fi
fi
# Seed a synthetic ephemeral VM-only SSH host key if legacy SOPS host key was filtered out.
if [ ! -s /run/artifacts/openssh/ssh.id_ed25519 ] && command -v ssh-keygen >/dev/null 2>&1; then
  mkdir -p /run/artifacts/openssh
  ssh-keygen -q -t ed25519 -N "" -f /run/artifacts/openssh/ssh.id_ed25519 >/dev/null 2>&1 || true
  chown 0:0 /run/artifacts/openssh/ssh.id_ed25519 2>/dev/null || true
  chmod 0400 /run/artifacts/openssh/ssh.id_ed25519 2>/dev/null || true
fi
EOF
chmod 0755 "$ROOTFS/usr/local/libexec/onixos-vm-seed-perms.sh"

cat >"$ROOTFS/usr/local/lib/systemd/system/onixos-vm-seed-perms.service" <<'EOF'
[Unit]
Description=OnixOS VM Harness Seed Ownership & Isolated Route Setup
DefaultDependencies=no
After=local-fs.target
Before=sysinit.target sockets.target aspen-vault.service onix-creds-agent.socket onix-creds-agent.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/libexec/onixos-vm-seed-perms.sh
EOF
ln -s ../onixos-vm-seed-perms.service \
  "$ROOTFS/usr/local/lib/systemd/system/sysinit.target.wants/onixos-vm-seed-perms.service"

# Write the in-VM verification script enforcing Gates 1-7 and Gate 9.
cat >"$ROOTFS/usr/local/libexec/onixos-boot-login-verify.py" <<'PYEOF'
#!/usr/bin/env python3
import ctypes
import fcntl
import glob
import json
import os
import pwd
import re
import shlex
import subprocess
import sys
import time
import urllib.request

VERIFY_UNIT = "onixos-boot-login-verify.service"
CONFIG_PATH = "/usr/local/libexec/onixos-verify-config.json"
PROTECTED_SWITCH_UNITS = (
    "greetd.service",
    "onix-creds-agent.service",
    "aspen-vault.service",
)


def run_cmd(argv, timeout=10, input_text=None):
    try:
        res = subprocess.run(
            argv,
            input=input_text,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=timeout,
            check=False,
        )
        return res.returncode, res.stdout.strip(), res.stderr.strip()
    except Exception as exc:
        return 127, "", str(exc)


def systemctl_show(unit, props):
    cmd = ["systemctl", "show", "--no-pager"]
    for prop in props:
        cmd.extend(["-p", prop])
    cmd.append(unit)
    rc, out, err = run_cmd(cmd)
    data = {}
    if rc == 0:
        for line in out.splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                data[k] = v
    else:
        data["_error"] = err or f"rc={rc}"
    return data


def list_services_by_state(state):
    rc, out, _ = run_cmd([
        "systemctl", "list-units", "--type=service", f"--state={state}",
        "--plain", "--no-legend", "--no-pager",
    ])
    units = []
    if rc == 0:
        for line in out.splitlines():
            parts = line.split()
            if parts:
                units.append(parts[0])
    return sorted(set(units))


def list_failed_units():
    rc, out, _ = run_cmd([
        "systemctl", "list-units", "--state=failed",
        "--plain", "--no-legend", "--no-pager",
    ])
    units = []
    if rc == 0:
        for line in out.splitlines():
            parts = line.split()
            if parts:
                units.append(parts[0])
    return sorted(set(units))


def unit_has_credential_directive(unit):
    rc, out, _ = run_cmd(["systemctl", "cat", "--no-pager", unit])
    if rc == 0:
        for line in out.splitlines():
            stripped = line.strip()
            if stripped.startswith(("LoadCredential=", "LoadCredentialEncrypted=", "ImportCredential=")):
                val = stripped.split("=", 1)[1].strip()
                if val:
                    return True
    return False


def check_shadow_user(user):
    result = {
        "passed": False,
        "user": user,
        "entry_found": False,
        "locked": True,
        "hash_scheme": "missing",
        "hash_length": 0,
    }
    try:
        with open("/etc/shadow", "r", encoding="utf-8") as fh:
            for line in fh:
                if line.startswith(f"{user}:"):
                    result["entry_found"] = True
                    fields = line.rstrip("\n").split(":")
                    pw_field = fields[1] if len(fields) > 1 else ""
                    result["hash_length"] = len(pw_field)
                    if not pw_field:
                        result["hash_scheme"] = "empty"
                        result["locked"] = True
                    elif pw_field.startswith("!") or pw_field == "*":
                        result["hash_scheme"] = "locked"
                        result["locked"] = True
                    elif pw_field.startswith("$") and len(pw_field) >= 20:
                        parts = pw_field.split("$")
                        result["hash_scheme"] = f"${parts[1]}$" if len(parts) > 2 else "$"
                        result["locked"] = False
                        result["passed"] = True
                    else:
                        result["hash_scheme"] = "invalid"
                        result["locked"] = True
                    break
    except Exception as exc:
        result["error"] = str(exc)
    return result


def pam_authenticate_once(libpam_path, service, user, password):
    PAM_PROMPT_ECHO_OFF = 1
    PAM_PROMPT_ECHO_ON = 2
    PAM_ERROR_MSG = 3
    PAM_TEXT_INFO = 4
    PAM_SUCCESS = 0
    PAM_CONV_ERR = 19

    class PamMessage(ctypes.Structure):
        _fields_ = [("msg_style", ctypes.c_int), ("msg", ctypes.c_char_p)]

    class PamResponse(ctypes.Structure):
        _fields_ = [("resp", ctypes.c_void_p), ("resp_retcode", ctypes.c_int)]

    CONV_FUNC = ctypes.CFUNCTYPE(
        ctypes.c_int,
        ctypes.c_int,
        ctypes.POINTER(ctypes.POINTER(PamMessage)),
        ctypes.POINTER(ctypes.POINTER(PamResponse)),
        ctypes.c_void_p,
    )

    class PamConv(ctypes.Structure):
        _fields_ = [("conv", CONV_FUNC), ("appdata_ptr", ctypes.c_void_p)]

    libc = ctypes.CDLL(None)
    libc.calloc.argtypes = [ctypes.c_size_t, ctypes.c_size_t]
    libc.calloc.restype = ctypes.c_void_p
    libc.strdup.argtypes = [ctypes.c_char_p]
    libc.strdup.restype = ctypes.c_void_p

    libpam = ctypes.CDLL(libpam_path)
    libpam.pam_start.argtypes = [
        ctypes.c_char_p, ctypes.c_char_p, ctypes.POINTER(PamConv), ctypes.POINTER(ctypes.c_void_p)
    ]
    libpam.pam_start.restype = ctypes.c_int
    libpam.pam_authenticate.argtypes = [ctypes.c_void_p, ctypes.c_int]
    libpam.pam_authenticate.restype = ctypes.c_int
    libpam.pam_acct_mgmt.argtypes = [ctypes.c_void_p, ctypes.c_int]
    libpam.pam_acct_mgmt.restype = ctypes.c_int
    libpam.pam_end.argtypes = [ctypes.c_void_p, ctypes.c_int]
    libpam.pam_end.restype = ctypes.c_int
    libpam.pam_strerror.argtypes = [ctypes.c_void_p, ctypes.c_int]
    libpam.pam_strerror.restype = ctypes.c_char_p

    pw_bytes = password.encode("utf-8")

    def conv_cb(n_msg, msg_ptr, resp_ptr, _appdata):
        if n_msg <= 0:
            return PAM_CONV_ERR
        raw_arr = libc.calloc(n_msg, ctypes.sizeof(PamResponse))
        if not raw_arr:
            return PAM_CONV_ERR
        arr = ctypes.cast(raw_arr, ctypes.POINTER(PamResponse))
        for i in range(n_msg):
            style = msg_ptr[i].contents.msg_style
            if style in (PAM_PROMPT_ECHO_OFF, PAM_PROMPT_ECHO_ON):
                dup = libc.strdup(pw_bytes)
                if not dup:
                    return PAM_CONV_ERR
                arr[i].resp = dup
            elif style in (PAM_ERROR_MSG, PAM_TEXT_INFO):
                arr[i].resp = None
            arr[i].resp_retcode = 0
        resp_ptr[0] = arr
        return PAM_SUCCESS

    conv_cb_ref = CONV_FUNC(conv_cb)
    conv = PamConv(conv_cb_ref, None)
    pamh = ctypes.c_void_p()
    rc = libpam.pam_start(service.encode("utf-8"), user.encode("utf-8"), ctypes.byref(conv), ctypes.byref(pamh))
    if rc != PAM_SUCCESS:
        return {"ok": False, "stage": "pam_start", "code": rc}
    auth_rc = libpam.pam_authenticate(pamh, 0)
    auth_err = (libpam.pam_strerror(pamh, auth_rc) or b"").decode("utf-8", "replace")
    acct_rc = None
    acct_err = ""
    if auth_rc == PAM_SUCCESS:
        acct_rc = libpam.pam_acct_mgmt(pamh, 0)
        acct_err = (libpam.pam_strerror(pamh, acct_rc) or b"").decode("utf-8", "replace")
    end_rc = auth_rc if auth_rc != PAM_SUCCESS else (acct_rc if acct_rc is not None else PAM_SUCCESS)
    libpam.pam_end(pamh, end_rc)
    return {
        "ok": auth_rc == PAM_SUCCESS and acct_rc == PAM_SUCCESS,
        "auth_rc": auth_rc,
        "auth_error": "" if auth_rc == PAM_SUCCESS else auth_err,
        "acct_rc": acct_rc,
        "acct_error": "" if acct_rc == PAM_SUCCESS else acct_err,
    }


def check_pam_services(libpam_path, user, password, python_exec=None, current_python_exec=None):
    # If probing a target generation that uses a DIFFERENT glibc than the current python process,
    # shell out to the target generation's glibc-matched python3 using this script's --pam-only mode.
    if python_exec and current_python_exec and python_exec != current_python_exec:
        argv = shlex.split(python_exec) + [
            os.path.abspath(__file__), "--pam-only", libpam_path, user
        ]
        rc, out, err = run_cmd(argv, timeout=15, input_text=password)
        if rc == 0 and out:
            try:
                return json.loads(out)
            except Exception as exc:
                return {"passed": False, "libpam_path": libpam_path, "error": f"pam subprocess json parse error: {exc}", "services": {}}
        return {"passed": False, "libpam_path": libpam_path, "error": err or f"pam subprocess rc={rc}", "services": {}}

    services = {}
    all_ok = True
    checked = 0
    if not libpam_path or not os.path.exists(libpam_path):
        return {
            "passed": False,
            "libpam_path": libpam_path,
            "error": "libpam.so.0 not found in generation",
            "services": {},
        }
    # Prefer isolated native boot-probe pam-probe (zero Python heap sharing with libpam)
    # when staged inside /usr/local/libexec/boot-probe and matching the target glibc.
    boot_probe = "/usr/local/libexec/boot-probe"
    use_boot_probe = (
        os.path.isfile(boot_probe)
        and os.access(boot_probe, os.X_OK)
        and (not python_exec or not current_python_exec or python_exec == current_python_exec)
    )

    def _probe_one(svc, pw):
        if use_boot_probe:
            rc, out, err = run_cmd(
                [boot_probe, "pam-probe", "--libpam", libpam_path, "--service", svc, "--user", user],
                timeout=15,
                input_text=pw + "\n",
            )
            if out:
                try:
                    return json.loads(out)
                except Exception as exc:
                    return {"ok": False, "error": f"boot-probe json parse error: {exc}"}
            return {"ok": False, "error": err or f"boot-probe rc={rc}"}
        return pam_authenticate_once(libpam_path, svc, user, pw)

    has_greetd = (
        os.path.exists("/etc/greetd/config.toml")
        or os.path.exists("/etc/systemd/system/greetd.service")
    )
    for svc in ("greetd", "login"):
        pam_cfg = f"/etc/pam.d/{svc}"
        if not os.path.exists(pam_cfg):
            if svc == "greetd" and not has_greetd:
                services[svc] = {"present": False, "passed": True, "skipped": True}
                continue
            services[svc] = {"present": False, "passed": False, "error": f"{pam_cfg} missing"}
            all_ok = False
            continue
        checked += 1
        pos = _probe_one(svc, password)
        neg = _probe_one(svc, password + "-WRONG-NEGATIVE-CHECK")
        svc_ok = bool(pos["ok"]) and (not bool(neg["ok"]))
        services[svc] = {
            "present": True,
            "passed": svc_ok,
            "valid_password": pos,
            "wrong_password_rejected": not bool(neg["ok"]),
        }
        if not svc_ok:
            all_ok = False
    return {
        "passed": all_ok and checked > 0,
        "libpam_path": libpam_path,
        "services": services,
    }


def check_vault_http():
    listen = "127.0.0.1:8443"
    unit_path = "/etc/systemd/system/aspen-vault.service"
    if os.path.isfile(unit_path):
        try:
            with open(unit_path, "r", encoding="utf-8", errors="replace") as fh:
                for line in fh:
                    if "--listen" in line:
                        parts = line.strip().split()
                        for i, tok in enumerate(parts):
                            if tok == "--listen" and i + 1 < len(parts):
                                cand = parts[i + 1]
                                if cand.startswith("0.0.0.0:"):
                                    cand = "127.0.0.1:" + cand.split(":", 1)[1]
                                listen = cand
                                break
        except OSError:
            pass
    try:
        with urllib.request.urlopen(f"http://{listen}/v1/secrets/health", timeout=2) as resp:
            body = json.loads(resp.read().decode("utf-8", "replace"))
            ok = (
                resp.status == 200
                and body.get("status") == "ok"
                and body.get("authority") == "aspen-vault"
                and not body.get("sealed", False)
            )
            return {
                "ok": ok,
                "http_status": resp.status,
                "authority": body.get("authority"),
                "secret_count": body.get("secret_count"),
                "sealed": body.get("sealed", False),
            }
    except Exception as exc:
        return {"ok": False, "http_status": 0, "error": str(exc)}


def check_daemon_stable(unit):
    first = systemctl_show(unit, ["ActiveState", "SubState", "MainPID", "NRestarts", "Result"])
    if first.get("ActiveState") != "active" or first.get("SubState") != "running":
        return False, first
    pid1 = first.get("MainPID", "0")
    time.sleep(1.5)
    second = systemctl_show(unit, ["ActiveState", "SubState", "MainPID", "NRestarts", "Result"])
    stable = (
        second.get("ActiveState") == "active"
        and second.get("SubState") == "running"
        and pid1 not in ("", "0")
        and second.get("MainPID") == pid1
    )
    second["stable_pid"] = stable
    return stable, second


def run_user_cmd(pw_entry, argv, extra_env=None, timeout=15):
    uid = pw_entry.pw_uid
    gid = pw_entry.pw_gid
    runtime_dir = f"/run/user/{uid}"
    env = {
        "HOME": pw_entry.pw_dir,
        "USER": pw_entry.pw_name,
        "LOGNAME": pw_entry.pw_name,
        "SHELL": pw_entry.pw_shell or "/run/current-system/sw/bin/bash",
        "XDG_RUNTIME_DIR": runtime_dir,
        "DBUS_SESSION_BUS_ADDRESS": f"unix:path={runtime_dir}/bus",
        "PATH": "/run/wrappers/bin:/run/current-system/sw/bin",
    }
    if extra_env:
        env.update(extra_env)

    try:
        res = subprocess.run(
            argv,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=env,
            user=uid,
            group=gid,
            extra_groups=os.getgrouplist(pw_entry.pw_name, gid),
            timeout=timeout,
            check=False,
        )
        return res.returncode, res.stdout.strip(), res.stderr.strip()
    except Exception as exc:
        return 127, "", str(exc)


def user_systemctl_show(pw_entry, unit, props):
    cmd = ["systemctl", "--user", "show", "--no-pager"]
    for prop in props:
        cmd.extend(["-p", prop])
    cmd.append(unit)
    rc, out, err = run_user_cmd(pw_entry, cmd, timeout=10)
    data = {}
    if rc == 0:
        for line in out.splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                data[k] = v
    else:
        data["_error"] = err or f"rc={rc}"
    return data


def launch_pam_session_and_verify_niri(libpam_path, pw_entry, password, session_cmd, niri_bin, vt_num):
    VT_ACTIVATE = 0x5606
    VT_WAITACTIVE = 0x5607

    uid = pw_entry.pw_uid
    gid = pw_entry.pw_gid
    runtime_dir = f"/run/user/{uid}"
    tty_path = f"/dev/tty{vt_num}"
    verify_session_unit = "onixos-verify-desktop-session.service"

    dri_cards = sorted(glob.glob("/dev/dri/card*"))
    if not dri_cards:
        for mod in ("virtio-gpu", "vkms"):
            run_cmd(["modprobe", mod], timeout=10)
            for _ in range(20):
                dri_cards = sorted(glob.glob("/dev/dri/card*"))
                if dri_cards:
                    break
                time.sleep(0.1)
            if dri_cards:
                break

    run_cmd(["systemctl", "stop", "greetd.service"], timeout=10)
    run_cmd(["systemctl", "stop", verify_session_unit], timeout=5)
    run_cmd(["systemctl", "reset-failed", verify_session_unit], timeout=5)
    time.sleep(0.3)

    try:
        tty0_fd = os.open("/dev/tty0", os.O_RDWR)
        try:
            fcntl.ioctl(tty0_fd, VT_ACTIVATE, vt_num)
            fcntl.ioctl(tty0_fd, VT_WAITACTIVE, vt_num)
        finally:
            os.close(tty0_fd)
    except Exception:
        pass

    cfg_path = f"/tmp/onixos-verify-niri-{uid}.kdl"
    with open(cfg_path, "w", encoding="utf-8") as cf:
        cf.write("// Minimal valid niri config for OnixOS boot-login-gate Gate 7\n")
    os.chown(cfg_path, uid, gid)
    os.chmod(cfg_path, 0o644)

    niri_ver_rc, niri_ver_out, niri_ver_err = run_user_cmd(pw_entry, [niri_bin, "--version"], timeout=10)
    niri_val_rc, niri_val_out, niri_val_err = run_user_cmd(pw_entry, [niri_bin, "validate", "-c", cfg_path], timeout=10)

    result = {
        "passed": False,
        "dri_cards": dri_cards,
        "niri_version": niri_ver_out if niri_ver_rc == 0 else (niri_ver_err or f"rc={niri_ver_rc}"),
        "niri_validate_ok": niri_val_rc == 0,
        "niri_validate_error": "" if niri_val_rc == 0 else (niri_val_err or niri_val_out),
        "pam_session_started": False,
        "niri_service_active": False,
        "graphical_session_active": False,
        "wayland_sockets": [],
        "niri_sockets": [],
        "niri_ipc_ok": False,
        "niri_ipc_version": "",
        "session_unit_state": "",
        "session_journal_tail": "",
        "niri_journal_tail": "",
    }
    if not dri_cards or niri_ver_rc != 0 or niri_val_rc != 0:
        return result

    launch_cmd = [
        "systemd-run",
        "--no-block",
        f"--unit={verify_session_unit}",
        "-p", f"User={pw_entry.pw_name}",
        "-p", "PAMName=greetd",
        "-p", f"TTYPath={tty_path}",
        "-p", "TTYReset=yes",
        "-p", "TTYVHangup=yes",
        "-p", "StandardInput=tty",
        "-p", "StandardOutput=journal",
        "-p", "StandardError=journal",
        "-p", "Environment=SHELL=/run/current-system/sw/bin/bash",
        "-p", "Environment=PATH=/run/wrappers/bin:/run/current-system/sw/bin",
        "-p", f"Environment=XDG_RUNTIME_DIR={runtime_dir}",
        "-p", f"Environment=DBUS_SESSION_BUS_ADDRESS=unix:path={runtime_dir}/bus",
        "-p", "Environment=XDG_SEAT=seat0",
        "-p", f"Environment=XDG_VTNR={vt_num}",
        "-p", "Environment=XDG_SESSION_TYPE=wayland",
        "-p", "Environment=XDG_CURRENT_DESKTOP=niri",
        "-p", f"Environment=NIRI_CONFIG={cfg_path}",
        "-p", "Environment=LIBGL_ALWAYS_SOFTWARE=1",
        "-p", "Environment=WLR_RENDERER_ALLOW_SOFTWARE=1",
        session_cmd,
        "-l",
    ]
    try:
        l_rc, _, l_err = run_cmd(launch_cmd, timeout=10)
        if l_rc != 0:
            result["session_journal_tail"] = f"systemd-run failed (rc={l_rc}): {l_err}"
            return result
        result["pam_session_started"] = True

        deadline = time.monotonic() + 12.0
        while time.monotonic() < deadline:
            niri_st = user_systemctl_show(pw_entry, "niri.service", ["ActiveState", "SubState", "Result"])
            gs_st = user_systemctl_show(pw_entry, "graphical-session.target", ["ActiveState"])
            sess_st = systemctl_show(verify_session_unit, ["ActiveState", "SubState", "Result"])
            result["session_unit_state"] = f"{sess_st.get('ActiveState','?')}/{sess_st.get('SubState','?')}/{sess_st.get('Result','?')}"
            wl_socks = [s for s in sorted(glob.glob(f"{runtime_dir}/wayland-*")) if not s.endswith(".lock")]
            niri_socks = sorted(glob.glob(f"{runtime_dir}/niri.*.sock"))
            if (
                niri_st.get("ActiveState") == "active"
                and niri_st.get("SubState") == "running"
                and gs_st.get("ActiveState") == "active"
                and wl_socks
                and niri_socks
            ):
                result["niri_service_active"] = True
                result["graphical_session_active"] = True
                result["wayland_sockets"] = [os.path.basename(s) for s in wl_socks]
                result["niri_sockets"] = [os.path.basename(s) for s in niri_socks]
                ipc_rc, ipc_out, ipc_err = run_user_cmd(
                    pw_entry,
                    [niri_bin, "msg", "version"],
                    extra_env={"NIRI_SOCKET": niri_socks[0]},
                    timeout=5,
                )
                result["niri_ipc_ok"] = ipc_rc == 0
                result["niri_ipc_version"] = ipc_out if ipc_rc == 0 else (ipc_err or f"rc={ipc_rc}")
                break
            if sess_st.get("ActiveState") in ("inactive", "failed") and time.monotonic() > (deadline - 10.5):
                break
            time.sleep(0.4)

        result["passed"] = (
            result["pam_session_started"]
            and result["niri_service_active"]
            and result["graphical_session_active"]
            and len(result["wayland_sockets"]) > 0
            and len(result["niri_sockets"]) > 0
            and result["niri_ipc_ok"]
        )
    finally:
        run_user_cmd(pw_entry, ["systemctl", "--user", "stop", "niri.service"], timeout=8)
        run_cmd(["systemctl", "stop", verify_session_unit], timeout=8)
        if not result["passed"]:
            _, sout, _ = run_cmd(["journalctl", "-u", verify_session_unit, "-n", "20", "--no-pager", "-o", "cat"], timeout=5)
            result["session_journal_tail"] = sout[-1200:]
            _, jout, _ = run_user_cmd(pw_entry, ["journalctl", "--user", "-u", "niri.service", "-n", "20", "--no-pager", "-o", "cat"], timeout=5)
            result["niri_journal_tail"] = jout[-1500:]
    return result


def check_desktop_session(gen, libpam_path, user, password):
    greetd_cfg_path = "/etc/greetd/config.toml"
    if not os.path.exists(greetd_cfg_path):
        return {"present": False, "passed": True, "skipped": True}

    result = {
        "present": True,
        "passed": False,
        "greetd_service": {},
        "greetd_config": {},
        "user_manager": {},
        "user_units": {},
        "dbus_activation_env_ok": False,
        "runtime_checks": {},
        "live_niri_launch": {},
    }

    greetd_ok, greetd_info = check_daemon_stable("greetd.service")
    result["greetd_service"] = {"active": greetd_ok, **greetd_info}

    cfg_text = open(greetd_cfg_path, "r", encoding="utf-8", errors="replace").read()
    cmd_match = re.search(r'(?m)^\s*command\s*=\s*"([^"]+)"', cfg_text)
    vt_match = re.search(r'(?m)^\s*vt\s*=\s*(\d+)', cfg_text)
    vt_num = int(vt_match.group(1)) if vt_match else 1
    cmd_str = cmd_match.group(1) if cmd_match else ""
    tokens = shlex.split(cmd_str) if cmd_str else []
    greeter_bin = tokens[0] if tokens else ""
    session_cmd = ""
    for idx, tok in enumerate(tokens):
        if tok == "--cmd" and idx + 1 < len(tokens):
            session_cmd = tokens[idx + 1]
            break
    greeter_exec_ok = bool(greeter_bin) and os.path.isfile(greeter_bin) and os.access(greeter_bin, os.X_OK)
    session_exec_ok = bool(session_cmd) and os.path.isfile(session_cmd) and os.access(session_cmd, os.X_OK)
    result["greetd_config"] = {
        "vt": vt_num,
        "greeter_bin": greeter_bin,
        "greeter_executable": greeter_exec_ok,
        "session_cmd": session_cmd,
        "session_cmd_executable": session_exec_ok,
    }

    try:
        pw_entry = pwd.getpwnam(user)
    except KeyError:
        result["error"] = f"user {user} not found in /etc/passwd"
        return result

    uid = pw_entry.pw_uid
    user_mgr_unit = f"user@{uid}.service"
    run_cmd(["systemctl", "start", user_mgr_unit], timeout=15)
    runtime_dir = f"/run/user/{uid}"
    for _ in range(25):
        if os.path.exists(f"{runtime_dir}/systemd/private") and os.path.exists(f"{runtime_dir}/bus"):
            break
        time.sleep(0.2)
    um_info = systemctl_show(user_mgr_unit, ["ActiveState", "SubState"])
    um_ok = um_info.get("ActiveState") == "active"
    result["user_manager"] = {"unit": user_mgr_unit, "ok": um_ok, **um_info}

    required_user_units = [
        ("graphical-session.target", "loaded"),
        ("graphical-session-pre.target", "loaded"),
        ("xdg-desktop-autostart.target", "loaded"),
        ("niri.service", "loaded"),
        ("niri-shutdown.target", "loaded"),
        ("xdg-desktop-portal.service", "loaded"),
        ("dbus.socket", "active"),
    ]
    all_units_ok = um_ok
    for unit_name, mode in required_user_units:
        info = user_systemctl_show(pw_entry, unit_name, ["LoadState", "ActiveState", "SubState", "FragmentPath"])
        if mode == "active":
            ok = info.get("LoadState") == "loaded" and info.get("ActiveState") == "active"
        else:
            ok = info.get("LoadState") == "loaded"
        result["user_units"][unit_name] = {"ok": ok, "requirement": mode, **info}
        if not ok:
            all_units_ok = False

    dbus_env_rc, _, dbus_env_err = run_user_cmd(
        pw_entry,
        ["/run/current-system/sw/bin/dbus-update-activation-environment", "--systemd", "XDG_CURRENT_DESKTOP=niri"],
        timeout=10,
    )
    result["dbus_activation_env_ok"] = dbus_env_rc == 0
    if dbus_env_rc != 0:
        result["dbus_activation_env_error"] = dbus_env_err

    dri_dir = "/run/opengl-driver/lib/dri"
    dri_ok = os.path.isdir(dri_dir) and len(os.listdir(dri_dir)) > 0
    portals_ok = os.path.isfile("/etc/xdg/xdg-desktop-portal/portals.conf")
    fonts_ok = os.path.isfile("/etc/fonts/fonts.conf")
    xwayland_ok = os.path.isfile("/run/current-system/sw/bin/xwayland-satellite") and os.access("/run/current-system/sw/bin/xwayland-satellite", os.X_OK)
    dbus_upd_ok = os.path.isfile("/run/current-system/sw/bin/dbus-update-activation-environment") and os.access("/run/current-system/sw/bin/dbus-update-activation-environment", os.X_OK)
    pipewire_present = os.path.exists("/etc/systemd/user/pipewire.service")
    alsa_pw_ok = (not pipewire_present) or os.path.isfile("/etc/alsa/conf.d/49-pipewire-modules.conf")

    runtime_ok = all([dri_ok, portals_ok, fonts_ok, xwayland_ok, dbus_upd_ok, alsa_pw_ok])
    result["runtime_checks"] = {
        "ok": runtime_ok,
        "opengl_driver_dri": dri_ok,
        "xdg_desktop_portal_conf": portals_ok,
        "fontconfig_etc_fonts": fonts_ok,
        "xwayland_satellite_bin": xwayland_ok,
        "dbus_update_activation_environment_bin": dbus_upd_ok,
        "alsa_pipewire_conf": alsa_pw_ok,
    }

    niri_bin = "/run/current-system/sw/bin/niri"
    if not os.path.exists(niri_bin) and session_cmd:
        niri_bin = os.path.join(os.path.dirname(session_cmd), "niri")
    if session_exec_ok and os.path.exists(niri_bin) and um_ok and libpam_path and os.path.exists(libpam_path):
        live = launch_pam_session_and_verify_niri(libpam_path, pw_entry, password, session_cmd, niri_bin, vt_num)
    else:
        live = {"passed": False, "error": "prerequisites missing for live niri session launch"}
    result["live_niri_launch"] = live

    result["passed"] = (
        greetd_ok
        and greeter_exec_ok
        and session_exec_ok
        and all_units_ok
        and result["dbus_activation_env_ok"]
        and runtime_ok
        and bool(live.get("passed"))
    )
    return result


def check_gc_safety_and_login_shells(user):
    legacy_units = {}
    legacy_ok = True
    for unit_name in ("nix-gc.timer", "nix-gc.service"):
        info = systemctl_show(unit_name, ["LoadState", "ActiveState", "SubState", "UnitFileState"])
        has_error = "_error" in info
        load_state = info.get("LoadState", "unknown")
        active_state = info.get("ActiveState", "unknown")
        sub_state = info.get("SubState", "unknown")
        unit_file_state = info.get("UnitFileState", "")
        is_absent_or_masked = load_state in ("not-found", "masked")
        is_active = active_state in ("active", "activating", "reloading", "waiting")
        is_enabled = unit_file_state in ("enabled", "enabled-runtime")
        unit_ok = (not has_error) and is_absent_or_masked and (not is_active) and (not is_enabled)
        if not unit_ok:
            legacy_ok = False
        legacy_units[unit_name] = {
            "passed": unit_ok,
            "error": info.get("_error", ""),
            "load_state": load_state,
            "active_state": active_state,
            "sub_state": sub_state,
            "unit_file_state": unit_file_state,
        }

    target_users = ["root"]
    if user and user != "root":
        target_users.append(user)

    shells = {}
    shells_ok = True
    current_system_real = os.path.realpath("/run/current-system") if os.path.exists("/run/current-system") else ""
    for uname in target_users:
        try:
            pw_entry = pwd.getpwnam(uname)
        except KeyError:
            shells[uname] = {"passed": False, "error": "user not found in /etc/passwd"}
            shells_ok = False
            continue
        sh = pw_entry.pw_shell or ""
        non_interactive = sh.endswith("/nologin") or sh.endswith("/false")
        exists = bool(sh) and os.path.isfile(sh)
        executable = exists and os.access(sh, os.X_OK)
        real_path = os.path.realpath(sh) if exists else ""
        in_current_system = sh.startswith("/run/current-system/") or (
            bool(current_system_real) and real_path.startswith(current_system_real + "/")
        )
        ok = bool(sh) and sh.startswith("/") and (not non_interactive) and exists and executable
        if not ok:
            shells_ok = False
        shells[uname] = {
            "passed": ok,
            "shell": sh,
            "realpath": real_path,
            "exists": exists,
            "executable": executable,
            "in_current_system": in_current_system,
            "non_interactive": non_interactive,
        }

    return {
        "passed": legacy_ok and shells_ok,
        "legacy_nix_gc_absent_or_masked": legacy_ok,
        "legacy_nix_gc_units": legacy_units,
        "login_shells_executable": shells_ok,
        "login_shells": shells,
    }


def check_watchdog_and_boot_bless(boot_gen, target_gen):
    expected_watchdog = {
        "RuntimeWatchdogSec": "60s",
        "RebootWatchdogSec": "2min",
        "KExecWatchdogSec": "2min",
    }

    def inspect_generation(gen_dir, check_live_systemd):
        wd_path = os.path.join(gen_dir, "etc/systemd/system.conf.d/90-onixos-watchdog.conf")
        unit_path = os.path.join(gen_dir, "etc/systemd/system/onixos-boot-bless.service")
        script_path = os.path.join(gen_dir, "etc/onix/bin/onixos-boot-bless.nu")
        wants_path = os.path.join(gen_dir, "etc/systemd/system/multi-user.target.wants/onixos-boot-bless.service")
        policy_path = os.path.join(gen_dir, "etc/onix/boot-bless-policy.json")

        has_wd = os.path.lexists(wd_path)
        has_unit = os.path.lexists(unit_path)
        if not (has_wd or has_unit):
            return {
                "configured": False,
                "skipped": True,
                "passed": True,
                "generation": gen_dir,
            }

        errors = []
        watchdog_values = {}
        live_watchdog = {}
        unit_details = {}
        rollback_guard_info = {}
        state_dir = "/var/lib/onixos-boot"
        max_rollback_attempts = 1

        # 1. Watchdog drop-in validation (exact 60s / 2min / 2min required)
        if not has_wd or not os.path.isfile(wd_path) or os.path.realpath(wd_path) == "/dev/null":
            errors.append("missing or invalid etc/systemd/system.conf.d/90-onixos-watchdog.conf")
        else:
            in_manager = False
            try:
                with open(wd_path, "r", encoding="utf-8", errors="replace") as fh:
                    for raw in fh:
                        line = raw.strip()
                        if not line or line.startswith(("#", ";")):
                            continue
                        if line.startswith("[") and line.endswith("]"):
                            in_manager = (line == "[Manager]")
                            continue
                        if in_manager and "=" in line:
                            k, v = line.split("=", 1)
                            watchdog_values[k.strip()] = v.strip()
            except OSError as exc:
                errors.append(f"failed to read 90-onixos-watchdog.conf: {exc}")

            for req_key, req_val in expected_watchdog.items():
                val = watchdog_values.get(req_key, "")
                if val != req_val:
                    errors.append(f"watchdog drop-in {req_key}={val!r} != required {req_val!r}")

        if check_live_systemd:
            if not os.path.isfile("/etc/systemd/system.conf.d/90-onixos-watchdog.conf"):
                errors.append("live /etc/systemd/system.conf.d/90-onixos-watchdog.conf missing")
            rc, out, err = run_cmd([
                "systemctl", "show", "--no-pager",
                "-p", "RuntimeWatchdogUSec",
                "-p", "RebootWatchdogUSec",
                "-p", "KExecWatchdogUSec",
            ], timeout=10)
            if rc != 0:
                errors.append(f"systemctl show manager watchdog properties failed: {err or f'rc={rc}'}")
            else:
                for line in out.splitlines():
                    if "=" in line:
                        k, v = line.split("=", 1)
                        live_watchdog[k.strip()] = v.strip()
                for prop in ("RuntimeWatchdogUSec", "RebootWatchdogUSec", "KExecWatchdogUSec"):
                    val = live_watchdog.get(prop, "")
                    if not val or val in ("0", "0s", "infinity", "off"):
                        errors.append(f"live systemd PID 1 watchdog {prop}={val!r} is disabled")

        # 2. onixos-boot-bless.service unit & script validation
        if not has_unit or not os.path.isfile(unit_path) or os.path.realpath(unit_path) == "/dev/null":
            errors.append("missing or masked etc/systemd/system/onixos-boot-bless.service")
        else:
            unit_type = ""
            exec_starts = []
            wanted_by = []
            after_vals = []
            section = ""
            try:
                with open(unit_path, "r", encoding="utf-8", errors="replace") as fh:
                    for raw in fh:
                        line = raw.strip()
                        if not line or line.startswith(("#", ";")):
                            continue
                        if line.startswith("[") and line.endswith("]"):
                            section = line
                            continue
                        if "=" not in line:
                            continue
                        k, v = line.split("=", 1)
                        k, v = k.strip(), v.strip()
                        if section == "[Service]" and k == "Type":
                            unit_type = v
                        elif section == "[Service]" and k == "ExecStart":
                            if not v:
                                exec_starts = []
                            else:
                                exec_starts.append(v)
                        elif section == "[Install]" and k == "WantedBy":
                            wanted_by.extend(v.split())
                        elif section == "[Unit]" and k == "After":
                            after_vals.extend(v.split())
            except OSError as exc:
                errors.append(f"failed to read onixos-boot-bless.service: {exc}")

            if unit_type != "oneshot":
                errors.append(f"onixos-boot-bless.service Type must be 'oneshot' (got {unit_type!r})")
            if not exec_starts:
                errors.append("onixos-boot-bless.service missing ExecStart")
            else:
                joined_exec = " ".join(exec_starts)
                if "/etc/onix/bin/onixos-boot-bless.nu" not in joined_exec:
                    errors.append("onixos-boot-bless.service ExecStart does not invoke /etc/onix/bin/onixos-boot-bless.nu")
                try:
                    exec_tok = shlex.split(exec_starts[0])[0].lstrip("-@+!:")
                except Exception:
                    exec_tok = exec_starts[0].split()[0].lstrip("-@+!:")
                resolved_tok = exec_tok
                if exec_tok.startswith("/run/current-system/"):
                    resolved_tok = os.path.join(gen_dir, exec_tok[len("/run/current-system/"):])
                elif exec_tok.startswith("/etc/"):
                    resolved_tok = os.path.join(gen_dir, exec_tok.lstrip("/"))
                if resolved_tok.startswith("/") and not (os.path.isfile(resolved_tok) and os.access(resolved_tok, os.X_OK)):
                    errors.append(f"onixos-boot-bless.service ExecStart binary not executable: {exec_tok}")

            if not (os.path.isfile(script_path) and os.access(script_path, os.X_OK)):
                errors.append("missing or non-executable etc/onix/bin/onixos-boot-bless.nu")

            wired = os.path.exists(wants_path) or ("multi-user.target" in wanted_by)
            if not wired:
                errors.append("onixos-boot-bless.service not wired to multi-user.target")

            if "multi-user.target" not in after_vals and "network-online.target" not in after_vals:
                errors.append("onixos-boot-bless.service missing After=network-online.target/multi-user.target ordering")

            unit_details = {
                "type": unit_type,
                "exec_starts": exec_starts,
                "wanted_by": wanted_by,
                "after": after_vals,
                "wants_symlink_present": os.path.exists(wants_path),
                "script_executable": os.path.isfile(script_path) and os.access(script_path, os.X_OK),
            }

        if os.path.exists(policy_path):
            try:
                pol = json.load(open(policy_path, "r", encoding="utf-8"))
                if not isinstance(pol, dict) or pol.get("schema") != "onix.boot-bless-policy.v1":
                    errors.append("etc/onix/boot-bless-policy.json has invalid schema")
                else:
                    pol_state_dir = pol.get("state_dir")
                    if isinstance(pol_state_dir, str) and pol_state_dir.startswith("/") and ".." not in pol_state_dir.split("/"):
                        state_dir = pol_state_dir
                    pol_cap = pol.get("max_rollback_attempts")
                    if isinstance(pol_cap, int) and not isinstance(pol_cap, bool) and 1 <= pol_cap <= 3:
                        max_rollback_attempts = pol_cap
            except Exception as exc:
                errors.append(f"etc/onix/boot-bless-policy.json parse error: {exc}")

        live_unit = {}
        if check_live_systemd:
            live_unit = systemctl_show(
                "onixos-boot-bless.service",
                ["LoadState", "LoadError", "ActiveState", "SubState", "Result", "Type", "UnitFileState", "FragmentPath"],
            )
            if "_error" in live_unit:
                errors.append(f"systemctl show onixos-boot-bless.service failed: {live_unit['_error']}")
            else:
                if live_unit.get("LoadState") != "loaded":
                    errors.append(f"live onixos-boot-bless.service LoadState={live_unit.get('LoadState')!r} != 'loaded'")
                if live_unit.get("LoadError", ""):
                    errors.append(f"live onixos-boot-bless.service LoadError={live_unit.get('LoadError')!r}")
                if live_unit.get("Type") != "oneshot":
                    errors.append(f"live onixos-boot-bless.service Type={live_unit.get('Type')!r} != 'oneshot'")
                if live_unit.get("ActiveState") == "failed" or live_unit.get("Result") == "failed":
                    errors.append(
                        f"live onixos-boot-bless.service is in failed state (ActiveState={live_unit.get('ActiveState')!r}, Result={live_unit.get('Result')!r})"
                    )

            # 3. Rollback-attempts guard state validation (when present: non-symlink, valid JSON, within cap)
            guard_path = os.path.join(state_dir, "rollback-attempts")
            rollback_guard_info = {"path": guard_path, "present": os.path.lexists(guard_path), "cap": max_rollback_attempts}
            if os.path.lexists(guard_path):
                if os.path.islink(guard_path):
                    errors.append(f"rollback-attempts guard {guard_path} is a symlink")
                    rollback_guard_info["is_symlink"] = True
                elif not os.path.isfile(guard_path):
                    errors.append(f"rollback-attempts guard {guard_path} is not a regular file")
                else:
                    try:
                        guard_doc = json.load(open(guard_path, "r", encoding="utf-8"))
                        if not isinstance(guard_doc, dict):
                            errors.append(f"rollback-attempts guard {guard_path} is not a JSON object")
                        else:
                            rollback_guard_info["entries"] = guard_doc
                            for g_key, g_val in guard_doc.items():
                                if not isinstance(g_val, int) or isinstance(g_val, bool) or g_val < 0:
                                    errors.append(f"rollback-attempts guard {guard_path} has invalid count for {g_key!r}: {g_val!r}")
                                elif g_val > max_rollback_attempts:
                                    errors.append(
                                        f"rollback-attempts guard {guard_path} exceeded cap for {g_key!r}: {g_val} > {max_rollback_attempts}"
                                    )
                    except Exception as exc:
                        errors.append(f"rollback-attempts guard {guard_path} parse error: {exc}")

            blessed_path = os.path.join(state_dir, "blessed-generation")
            if os.path.lexists(blessed_path):
                if os.path.islink(blessed_path):
                    errors.append(f"blessed-generation file {blessed_path} is a symlink")
                elif os.path.isfile(blessed_path):
                    try:
                        bdoc = json.load(open(blessed_path, "r", encoding="utf-8"))
                        if not isinstance(bdoc, dict) or bdoc.get("schema") != "onix.boot-blessed-generation.v1":
                            errors.append(f"blessed-generation file {blessed_path} has invalid schema")
                    except Exception as exc:
                        errors.append(f"blessed-generation file {blessed_path} parse error: {exc}")

        return {
            "configured": True,
            "skipped": False,
            "passed": len(errors) == 0,
            "generation": gen_dir,
            "checked_live_systemd": check_live_systemd,
            "watchdog_dropin": watchdog_values,
            "live_watchdog": live_watchdog,
            "unit": unit_details,
            "live_unit": live_unit,
            "rollback_guard": rollback_guard_info,
            "errors": errors,
        }

    same_gen = (boot_gen == target_gen)
    target_res = inspect_generation(target_gen, check_live_systemd=same_gen)
    if same_gen:
        return target_res
    boot_res = inspect_generation(boot_gen, check_live_systemd=True)
    configured = bool(target_res.get("configured")) or bool(boot_res.get("configured"))
    if not configured:
        return {
            "configured": False,
            "skipped": True,
            "passed": True,
            "boot_gen": boot_res,
            "target_gen": target_res,
        }
    return {
        "configured": True,
        "skipped": False,
        "passed": bool(target_res.get("passed")) and bool(boot_res.get("passed")),
        "boot_gen": boot_res,
        "target_gen": target_res,
    }


def log_stage(msg):
    line = f"[onixos-verify] {msg}\n"
    try:
        with open("/dev/ttyS0", "w", encoding="utf-8") as tty:
            tty.write(line)
            tty.flush()
    except Exception:
        print(line, end="", flush=True)


def check_live_switch_and_rollback(cfg, pre_failed_units=None, pre_activating_units=None):
    boot_gen = cfg["boot_gen"]
    target_gen = cfg["target_gen"]
    user = cfg["user"]
    test_pw = cfg["test_password"]
    boot_libpam = cfg["libpam_path"]
    target_libpam = cfg.get("target_libpam_path") or boot_libpam
    boot_py = cfg.get("boot_python_exec")
    target_py = cfg.get("target_python_exec") or boot_py
    user_pw_unit = f"user-password-{user}.service"

    result = {
        "enabled": True,
        "passed": False,
        "booted_gen": boot_gen,
        "target_gen": target_gen,
        "self_switch": boot_gen == target_gen,
        "vm_airgap_conditioned_units": [],
        "protected_units_pre": {},
        "forward_switch": {},
        "rollback_switch": {},
    }

    # Gate 7 stopped greetd.service temporarily to launch a real PAM desktop session on tty1.
    # Restore greetd.service before snapshotting pre-switch protected PIDs.
    if os.path.exists(f"{boot_gen}/etc/systemd/system/greetd.service"):
        run_cmd(["systemctl", "start", "greetd.service"], timeout=15)
        for _ in range(25):
            st = systemctl_show("greetd.service", ["ActiveState", "SubState", "MainPID"])
            if st.get("ActiveState") == "active" and st.get("SubState") == "running" and st.get("MainPID", "0") not in ("", "0"):
                break
            time.sleep(0.2)

    # For units that ALREADY failed or stalled on external internet/hardware in this airgapped
    # QEMU VM (e.g. Tailscale autoconnect, Google Drive FUSE, ZFS daemon), attach a runtime-only
    # ConditionVirtualization=!vm drop-in so switch-to-configuration does not block 90s+ retrying
    # airgap-impossible units. NEVER touch protected units, user-password, or units changed in target_gen.
    never_condition = set(PROTECTED_SWITCH_UNITS) | {
        user_pw_unit,
        "onix-creds-agent.socket",
        "rtkit-daemon.service",
        "dnsmasq.service",
        "sshd.service",
        VERIFY_UNIT,
    }
    airgap_candidates = set(pre_failed_units or []) | set(pre_activating_units or []) | set(list_failed_units()) | set(list_services_by_state("activating")) | {
        "tailscaled-autoconnect.service",
        "tailscale-wait-online.service",
        "rex-tailscale-serve.service",
        "gdrive-vault-mount.service",
        "zfs-zed.service",
        "zfs-mount.service",
        "kiln-fleet-status-reporter.service",
        "munged.service",
        "slurmd.service",
        "amd-gpu-exporter.service",
        "matrix-synapse.service",
        "vaultwarden.service",
    }
    # Also detect any unchanged non-protected service already crash-looping in the airgapped VM (NRestarts > 0)
    for u in list_services_by_state("active"):
        if u in never_condition or u in airgap_candidates:
            continue
        nr = systemctl_show(u, ["NRestarts"]).get("NRestarts", "0")
        if nr.isdigit() and int(nr) > 0:
            airgap_candidates.add(u)
    conditioned = []
    for unit in sorted(airgap_candidates):
        if unit in never_condition or not unit.endswith(".service"):
            continue
        boot_u = os.path.join(boot_gen, "etc/systemd/system", unit)
        targ_u = os.path.join(target_gen, "etc/systemd/system", unit)
        if not (os.path.isfile(boot_u) or os.path.isfile(targ_u)):
            continue
        # Never condition a unit whose definition changed between boot_gen and target_gen
        if os.path.isfile(boot_u) and os.path.isfile(targ_u):
            try:
                if open(boot_u, "rb").read() != open(targ_u, "rb").read():
                    continue
            except OSError:
                continue
        ddir = f"/run/systemd/system/{unit}.d"
        os.makedirs(ddir, exist_ok=True)
        with open(os.path.join(ddir, "99-vm-airgap.conf"), "w", encoding="utf-8") as df:
            df.write("[Unit]\nConditionVirtualization=!vm\n")
        run_cmd(["systemctl", "stop", unit], timeout=5)
        run_cmd(["systemctl", "reset-failed", unit], timeout=5)
        conditioned.append(unit)
    if conditioned:
        run_cmd(["systemctl", "daemon-reload"], timeout=15)
    result["vm_airgap_conditioned_units"] = conditioned

    # Snapshot pre-switch MainPID + ActiveState for all present protected interactive units.
    pre_pids = {}
    pre_ok = True
    for unit in PROTECTED_SWITCH_UNITS:
        if not os.path.exists(f"{boot_gen}/etc/systemd/system/{unit}"):
            result["protected_units_pre"][unit] = {"present": False}
            continue
        ok, st = check_daemon_stable(unit)
        pid = st.get("MainPID", "0")
        result["protected_units_pre"][unit] = {
            "present": True,
            "active_state": st.get("ActiveState", "unknown"),
            "sub_state": st.get("SubState", "unknown"),
            "main_pid": pid,
            "stable": ok,
        }
        if ok:
            pre_pids[unit] = pid
        else:
            pre_ok = False

    if not pre_ok:
        result["error"] = "one or more protected interactive units were not active/stable before switch"
        return result

    target_stc = os.path.join(target_gen, "bin/switch-to-configuration")
    boot_stc = os.path.join(boot_gen, "bin/switch-to-configuration")
    if not os.path.exists(target_stc):
        result["error"] = f"target switch-to-configuration not visible in guest: {target_stc}"
        return result

    # 1. Forward live-switch: <target-gen>/bin/switch-to-configuration test
    log_stage(f"gate9: pre_pids={pre_pids}, running forward switch to {target_gen}")
    fwd_rc, fwd_out, fwd_err = run_cmd([target_stc, "test"], timeout=120)
    log_stage(f"gate9: forward switch done rc={fwd_rc}")
    time.sleep(1.5)
    current_after_fwd = os.path.realpath("/run/current-system") if os.path.exists("/run/current-system") else ""

    fwd_units = {}
    fwd_units_unchanged = True
    for unit, pre_pid in pre_pids.items():
        st = systemctl_show(unit, ["ActiveState", "SubState", "MainPID", "NRestarts"])
        cur_pid = st.get("MainPID", "0")
        unchanged = (st.get("ActiveState") == "active" and cur_pid == pre_pid and cur_pid not in ("", "0"))
        fwd_units[unit] = {
            "pre_pid": pre_pid,
            "post_pid": cur_pid,
            "active_state": st.get("ActiveState", "unknown"),
            "sub_state": st.get("SubState", "unknown"),
            "unchanged": unchanged,
        }
        if not unchanged:
            fwd_units_unchanged = False

    # Forward switch MUST preserve /etc/shadow natively without restarting user-password-<user>.service,
    # keep legacy nix-gc absent/masked, and keep all login shells executable!
    fwd_shadow = check_shadow_user(user)
    fwd_pam = check_pam_services(
        target_libpam, user, test_pw, python_exec=target_py, current_python_exec=boot_py
    )
    fwd_gc_shells = check_gc_safety_and_login_shells(user)

    fwd_passed = (
        fwd_rc == 0
        and current_after_fwd == target_gen
        and fwd_units_unchanged
        and bool(fwd_shadow.get("passed"))
        and bool(fwd_pam.get("passed"))
        and bool(fwd_gc_shells.get("passed"))
    )
    result["forward_switch"] = {
        "passed": fwd_passed,
        "exit_code": fwd_rc,
        "current_system": current_after_fwd,
        "protected_units_unchanged": fwd_units_unchanged,
        "protected_units": fwd_units,
        "shadow": fwd_shadow,
        "pam": fwd_pam,
        "gc_safety_and_login_shells": fwd_gc_shells,
        "stdout_tail": fwd_out[-1000:],
        "stderr_tail": fwd_err[-1000:],
    }

    # 2. Rollback: <booted-gen>/bin/switch-to-configuration test
    log_stage(f"gate9: forward_passed={fwd_passed}, running rollback to {boot_gen}")
    rb_rc, rb_out, rb_err = run_cmd([boot_stc, "test"], timeout=120)
    log_stage(f"gate9: rollback done rc={rb_rc}")
    time.sleep(1.5)
    current_after_rb = os.path.realpath("/run/current-system") if os.path.exists("/run/current-system") else ""

    rb_units = {}
    rb_units_unchanged = True
    for unit, pre_pid in pre_pids.items():
        st = systemctl_show(unit, ["ActiveState", "SubState", "MainPID", "NRestarts"])
        cur_pid = st.get("MainPID", "0")
        unchanged = (st.get("ActiveState") == "active" and cur_pid == pre_pid and cur_pid not in ("", "0"))
        rb_units[unit] = {
            "pre_pid": pre_pid,
            "post_pid": cur_pid,
            "active_state": st.get("ActiveState", "unknown"),
            "sub_state": st.get("SubState", "unknown"),
            "unchanged": unchanged,
        }
        if not unchanged:
            rb_units_unchanged = False

    rb_shadow_initial = check_shadow_user(user)
    rb_shadow_preserved_natively = bool(rb_shadow_initial.get("passed"))
    rb_password_reapplied = False
    rb_shadow_final = rb_shadow_initial

    # If rolling back to a DIFFERENT older legacy generation whose activate_users() predates
    # live-shadow preservation, verify rollback recovery via user-password-<user>.service.
    # For self-switch (boot_gen == target_gen), native preservation is strictly required.
    if (not rb_shadow_preserved_natively) and (boot_gen != target_gen):
        boot_activate_txt = ""
        try:
            boot_activate_txt = open(os.path.join(boot_gen, "activate"), "r", encoding="utf-8", errors="replace").read()
        except OSError:
            pass
        is_legacy_boot_gen = "live_shadow" not in boot_activate_txt
        if is_legacy_boot_gen:
            re_rc, _, _ = run_cmd(["systemctl", "restart", user_pw_unit], timeout=25)
            rb_password_reapplied = (re_rc == 0)
            rb_shadow_final = check_shadow_user(user)

    rb_pam = check_pam_services(boot_libpam, user, test_pw)

    rb_passed = (
        rb_rc == 0
        and current_after_rb == boot_gen
        and rb_units_unchanged
        and bool(rb_shadow_final.get("passed"))
        and bool(rb_pam.get("passed"))
    )
    result["rollback_switch"] = {
        "passed": rb_passed,
        "exit_code": rb_rc,
        "current_system": current_after_rb,
        "protected_units_unchanged": rb_units_unchanged,
        "protected_units": rb_units,
        "shadow_preserved_natively": rb_shadow_preserved_natively,
        "password_reapplied_for_legacy_from_gen": rb_password_reapplied,
        "shadow": rb_shadow_final,
        "pam": rb_pam,
        "stdout_tail": rb_out[-1000:],
        "stderr_tail": rb_err[-1000:],
    }

    result["passed"] = fwd_passed and rb_passed
    return result


def poweroff_vm():
    sys.stdout.flush()
    sys.stderr.flush()
    time.sleep(0.3)
    subprocess.run(["/run/current-system/sw/bin/systemctl", "poweroff", "--force", "--force"], check=False)
    try:
        with open("/proc/sysrq-trigger", "w", encoding="utf-8") as fh:
            fh.write("o")
    except Exception:
        pass


def main():
    if len(sys.argv) >= 4 and sys.argv[1] == "--pam-only":
        libpam_path, user = sys.argv[2], sys.argv[3]
        pw = sys.stdin.read().rstrip("\r\n")
        res = check_pam_services(libpam_path, user, pw)
        print(json.dumps(res, separators=(",", ":"), sort_keys=True))
        sys.exit(0)

    with open(CONFIG_PATH, "r", encoding="utf-8") as fh:
        cfg = json.load(fh)

    gen = cfg["boot_gen"]
    machine = cfg["machine"]
    user = cfg["user"]
    test_pw = cfg["test_password"]
    settle_secs = int(cfg["settle_secs"])
    libpam_path = cfg["libpam_path"]
    user_pw_unit = f"user-password-{user}.service"

    start_ts = time.monotonic()
    settled_early = False
    while True:
        elapsed = time.monotonic() - start_ts
        mu_info = systemctl_show("multi-user.target", ["ActiveState"])
        up_info = systemctl_show(user_pw_unit, ["ActiveState", "SubState"])
        ca_info = systemctl_show("onix-creds-agent.service", ["ActiveState"])
        av_present = os.path.exists(f"{gen}/etc/systemd/system/aspen-vault.service")
        av_info = systemctl_show("aspen-vault.service", ["ActiveState"]) if av_present else {"ActiveState": "active"}

        activating_now = [u for u in list_services_by_state("activating") if u != VERIFY_UNIT]
        if (
            mu_info.get("ActiveState") == "active"
            and up_info.get("ActiveState") == "active"
            and up_info.get("SubState") == "exited"
            and ca_info.get("ActiveState") == "active"
            and av_info.get("ActiveState") == "active"
            and not activating_now
            and elapsed >= 3.0
        ):
            time.sleep(2.0)
            settled_early = True
            break
        if elapsed >= settle_secs:
            break
        time.sleep(1.0)

    waited_secs = round(time.monotonic() - start_ts, 2)

    # Gate 1
    up_state = systemctl_show(user_pw_unit, ["LoadState", "ActiveState", "SubState", "Result"])
    gate1_pass = (
        up_state.get("ActiveState") == "active"
        and up_state.get("SubState") == "exited"
    )
    gate1 = {
        "passed": gate1_pass,
        "unit": user_pw_unit,
        "load_state": up_state.get("LoadState", "unknown"),
        "active_state": up_state.get("ActiveState", "unknown"),
        "sub_state": up_state.get("SubState", "unknown"),
        "result": up_state.get("Result", "unknown"),
    }

    # Gate 2
    gate2 = check_shadow_user(user)

    # Gate 3
    gate3 = check_pam_services(libpam_path, user, test_pw)

    # Gate 4
    sock_info = systemctl_show("onix-creds-agent.socket", ["ActiveState", "SubState"])
    agent_stable, agent_info = check_daemon_stable("onix-creds-agent.service")
    vault_present = os.path.exists(f"{gen}/etc/systemd/system/aspen-vault.service")
    if vault_present:
        vault_stable, vault_info = check_daemon_stable("aspen-vault.service")
    else:
        vault_stable, vault_info = True, {"ActiveState": "not-present", "SubState": "not-present"}
    vault_http = check_vault_http() if vault_present else {"ok": True, "skipped": True}
    kek_stat = {}
    if os.path.exists("/var/lib/aspen-vault/kek.key"):
        st = os.stat("/var/lib/aspen-vault/kek.key")
        kek_stat = {"uid": st.st_uid, "gid": st.st_gid, "mode": oct(st.st_mode & 0o777)}

    gate4_pass = (
        sock_info.get("ActiveState") == "active"
        and agent_stable
        and ((not vault_present) or (vault_stable and vault_http.get("ok", False)))
    )
    gate4 = {
        "passed": gate4_pass,
        "onix_creds_agent_socket": sock_info,
        "onix_creds_agent_service": agent_info,
        "aspen_vault_present": vault_present,
        "aspen_vault_service": vault_info,
        "aspen_vault_http": vault_http,
        "kek_key_stat": kek_stat,
    }

    # Gate 5
    gate5_units = {}
    gate5_pass = True
    for unit_name, req_mode in (
        ("rtkit-daemon.service", "active"),
        ("dnsmasq.service", "active"),
        ("aspen3-power-profile.service", "not-failed"),
    ):
        unit_file = os.path.join(gen, "etc/systemd/system", unit_name)
        if not os.path.exists(unit_file):
            gate5_units[unit_name] = {"present": False, "passed": True, "requirement": req_mode}
            continue
        if req_mode == "active":
            ok, info = check_daemon_stable(unit_name)
        else:
            info = systemctl_show(unit_name, ["ActiveState", "SubState", "Result"])
            ok = info.get("ActiveState", "unknown") not in ("failed", "activating")
        st = info.get("ActiveState", "unknown")
        gate5_units[unit_name] = {
            "present": True,
            "passed": ok,
            "requirement": req_mode,
            "active_state": st,
            "sub_state": info.get("SubState", "unknown"),
            "result": info.get("Result", "unknown"),
            "n_restarts": info.get("NRestarts", "0"),
        }
        if not ok:
            gate5_pass = False
    gate5 = {"passed": gate5_pass, "units": gate5_units}

    # Gate 6
    all_activating = [u for u in list_services_by_state("activating") if u != VERIFY_UNIT]
    activating_details = []
    stuck_credential_units = []
    for u in all_activating:
        info = systemctl_show(u, ["ActiveState", "SubState", "Result", "MainPID", "ControlPID"])
        has_cred = unit_has_credential_directive(u)
        sub = info.get("SubState", "unknown")
        is_stuck_activating = sub != "auto-restart"
        pid_comm = ""
        for pid_key in ("MainPID", "ControlPID"):
            pid_val = info.get(pid_key, "0")
            if pid_val.isdigit() and int(pid_val) > 0:
                try:
                    with open(f"/proc/{pid_val}/comm", "r", encoding="utf-8", errors="replace") as cf:
                        pid_comm = cf.read().strip()
                        break
                except OSError:
                    pass
        pre_exec_cred_wait = pid_comm.startswith("(") and pid_comm.endswith(")")
        entry = {
            "unit": u,
            "active_state": info.get("ActiveState", "unknown"),
            "sub_state": sub,
            "has_load_credential": has_cred,
            "stuck_non_restart": is_stuck_activating,
            "pid_comm": pid_comm,
            "pre_exec_cred_wait": pre_exec_cred_wait,
        }
        activating_details.append(entry)
        if has_cred and (u == user_pw_unit or (is_stuck_activating and pre_exec_cred_wait)):
            stuck_credential_units.append(u)

    failed_units = list_failed_units()
    gate6_pass = len(stuck_credential_units) == 0
    gate6 = {
        "passed": gate6_pass,
        "stuck_credential_activating_units": stuck_credential_units,
        "all_activating_services": activating_details,
        "failed_units": failed_units,
    }

    # Gate 7
    log_stage("running gate7 desktop session")
    gate7 = check_desktop_session(gen, libpam_path, user, test_pw)
    log_stage(f"gate7 passed={gate7.get('passed')}")

    # Gate 10 (Pure-OnixOS GC safety + /etc/passwd login shells executable)
    log_stage("running gate10 gc safety and login shells")
    gate10 = check_gc_safety_and_login_shells(user)
    log_stage(f"gate10 passed={gate10.get('passed')}")

    # Gate 11 (Watchdog drop-in + onixos-boot-bless unit validity when configured)
    log_stage("running gate11 watchdog and boot-bless")
    gate11 = check_watchdog_and_boot_bless(gen, cfg["target_gen"])
    log_stage(f"gate11 passed={gate11.get('passed')} configured={gate11.get('configured')}")

    # Gate 9 (Live-Switch & Rollback Proof inside QEMU)
    if cfg.get("live_switch_enabled"):
        log_stage("running gate9 live-switch and rollback")
        gate9 = check_live_switch_and_rollback(cfg, pre_failed_units=failed_units, pre_activating_units=all_activating)
        log_stage(f"gate9 passed={gate9.get('passed')}")
    else:
        gate9 = {"enabled": False, "skipped": True, "passed": True}

    gates = {
        "gate1_user_password_unit": gate1,
        "gate2_shadow_hash": gate2,
        "gate3_pam_auth": gate3,
        "gate4_creds_and_vault": gate4,
        "gate5_platform_services": gate5,
        "gate6_no_stuck_activating_creds": gate6,
        "gate7_desktop_session": gate7,
        "gate9_live_switch_and_rollback": gate9,
        "gate10_gc_safety_and_login_shells": gate10,
        "gate11_watchdog_and_boot_bless": gate11,
    }
    failed_gates = [name for name, g in gates.items() if not g["passed"]]
    overall_pass = len(failed_gates) == 0

    report = {
        "schema": "onixos.boot-login-gate.v2",
        "overall": "PASS" if overall_pass else "FAIL",
        "passed": overall_pass,
        "failed_gates": failed_gates,
        "generation": cfg["target_gen"],
        "booted_generation": gen,
        "machine": machine,
        "user": user,
        "waited_secs": waited_secs,
        "settled_early": settled_early,
        "boot_glibc_interp": cfg.get("boot_glibc_interp", ""),
        "target_glibc_interp": cfg.get("target_glibc_interp", ""),
        "multi_user_target": systemctl_show("multi-user.target", ["ActiveState", "SubState"]),
        "gates": gates,
    }

    if not overall_pass:
        print("=== ONIXOS BOOT-LOGIN GATE DIAGNOSTICS (FAILED UNITS) ===")
        for u in sorted(set([user_pw_unit, "aspen-vault.service", "onix-creds-agent.service",
                             "rtkit-daemon.service", "dnsmasq.service", "aspen3-power-profile.service"] + failed_units)):
            st = systemctl_show(u, ["ActiveState", "SubState", "Result"])
            if st.get("ActiveState") in ("failed", "activating", "inactive"):
                _, jout, _ = run_cmd(["journalctl", "-u", u, "-n", "8", "--no-pager", "-o", "cat"])
                if jout:
                    print(f"--- journalctl -u {u} ---")
                    print(jout)

    payload = json.dumps(report, separators=(",", ":"), sort_keys=True)
    verdict_line = f"ONIXOS_BOOT_LOGIN_GATE={'PASS' if overall_pass else 'FAIL'}"
    try:
        with open("/dev/ttyS0", "w", encoding="utf-8") as tty:
            tty.write(f"\n---ONIXOS_BOOT_LOGIN_JSON_BEGIN---{payload}---ONIXOS_BOOT_LOGIN_JSON_END---\n")
            tty.write(f"{verdict_line}\n")
            tty.flush()
    except Exception:
        print(f"\n---ONIXOS_BOOT_LOGIN_JSON_BEGIN---{payload}---ONIXOS_BOOT_LOGIN_JSON_END---")
        print(verdict_line)
        sys.stdout.flush()


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "--pam-only":
        main()
    else:
        try:
            main()
        except Exception as exc:
            print(f"ONIXOS_BOOT_LOGIN_VERIFY_ERROR: {exc}", file=sys.stderr)
            print("ONIXOS_BOOT_LOGIN_GATE=FAIL")
            sys.stdout.flush()
        finally:
            poweroff_vm()
PYEOF
chmod 0755 "$ROOTFS/usr/local/libexec/onixos-boot-login-verify.py"

cat >"$ROOTFS/usr/local/lib/systemd/system/onixos-boot-login-verify.service" <<EOF
[Unit]
Description=OnixOS Pre-Cutover Boot & Login Verification Gate
DefaultDependencies=no
After=basic.target onixos-vm-seed-perms.service

[Service]
Type=simple
StandardOutput=journal+console
StandardError=journal+console
ExecStart=$VM_PYTHON_EXEC /usr/local/libexec/onixos-boot-login-verify.py
ExecStopPost=-/run/current-system/sw/bin/systemctl poweroff --force --force
EOF
ln -s ../onixos-boot-login-verify.service \
  "$ROOTFS/usr/local/lib/systemd/system/multi-user.target.wants/onixos-boot-login-verify.service"

# Create 128 MiB sparse ext4 root filesystem image from $ROOTFS.
truncate -s 128M "$WORK/root.img"
"$MKFS_EXT4_BIN" -q -F -d "$ROOTFS" -L onixos-verify "$WORK/root.img"

# Build tiny VM-only initrd overlay (concatenated onto REAL $BOOT_GEN/initrd, NEVER modifying $GEN)
# that loads virtio/ext4/9p modules from $BOOT_GEN/kernel-modules, mounts /dev/vda -> /mnt-root,
# mounts host /nix/store read-only via 9p onto /mnt-root/nix/store, filters SOPS-encrypted artifacts
# in the VM mount namespace for both booted and target generations, and switch_roots into REAL $BOOT_GEN/init!
OVERLAY="$WORK/overlay"
mkdir -p "$OVERLAY/lib/modules-vm"

"$HOST_PYTHON" - "$BOOT_GEN/kernel-modules" "$OVERLAY/lib/modules-vm" "${ZSTD_BIN:-zstd}" <<'PYEOF'
import gzip
import lzma
import os
import shutil
import subprocess
import sys

kmod_root, out_dir, zstd_bin = sys.argv[1], sys.argv[2], sys.argv[3]
mod_base = os.path.join(kmod_root, "lib", "modules")
kvers = [d for d in os.listdir(mod_base) if os.path.isdir(os.path.join(mod_base, d))]
if not kvers:
    raise SystemExit(f"no kernel version directory under {mod_base}")
kdir = os.path.join(mod_base, sorted(kvers)[0])

dep_map = {}
with open(os.path.join(kdir, "modules.dep"), "r", encoding="utf-8") as fh:
    for line in fh:
        line = line.strip()
        if not line or ":" not in line:
            continue
        mod, deps = line.split(":", 1)
        dep_map[mod.strip()] = [d for d in deps.strip().split() if d]

wanted_names = [
    "virtio_pci",
    "virtio_blk",
    "virtio_net",
    "ext4",
    "9pnet_virtio",
    "9p",
]

def find_mod(short_name):
    for rel in dep_map:
        base = os.path.basename(rel)
        stem = base.split(".ko")[0]
        if stem == short_name or stem.replace("-", "_") == short_name.replace("-", "_"):
            return rel
    return None

ordered = []
seen = set()

def visit(rel):
    if rel in seen:
        return
    seen.add(rel)
    for dep in dep_map.get(rel, []):
        visit(dep)
    ordered.append(rel)

for name in wanted_names:
    rel = find_mod(name)
    if rel is None:
        raise SystemExit(f"required VM module not found in generation kernel-modules: {name}")
    visit(rel)

load_names = []
for rel in ordered:
    src = os.path.join(kdir, rel)
    base = os.path.basename(rel)
    ko_name = base.split(".ko")[0] + ".ko"
    dst = os.path.join(out_dir, ko_name)
    if rel.endswith(".ko.xz"):
        with lzma.open(src, "rb") as fin, open(dst, "wb") as fout:
            shutil.copyfileobj(fin, fout)
    elif rel.endswith(".ko.gz"):
        with gzip.open(src, "rb") as fin, open(dst, "wb") as fout:
            shutil.copyfileobj(fin, fout)
    elif rel.endswith(".ko.zst"):
        with open(dst, "wb") as fout:
            subprocess.check_call([zstd_bin, "-dc", src], stdout=fout)
    else:
        shutil.copy2(src, dst)
    load_names.append(ko_name)

with open(os.path.join(out_dir, "load-order"), "w", encoding="utf-8") as fh:
    for name in load_names:
        fh.write(name + "\n")
PYEOF

cat >"$OVERLAY/init" <<'EOF'
#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/sbin:/bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev

for m in $(cat /lib/modules-vm/load-order); do
  insmod "/lib/modules-vm/$m" || echo "onixos-vm-initrd: insmod $m failed" >&2
done

init=
gen=
target_gen=
for x in $(cat /proc/cmdline); do
  case "$x" in
    init=*) init=${x#init=} ;;
    onixos.verify_gen=*) gen=${x#onixos.verify_gen=} ;;
    onixos.verify_target_gen=*) target_gen=${x#onixos.verify_target_gen=} ;;
  esac
done

i=0
while [ ! -b /dev/vda ] && [ "$i" -lt 100 ]; do
  sleep 0.1
  i=$((i + 1))
done
if [ ! -b /dev/vda ]; then
  echo "onixos-vm-initrd: /dev/vda missing" >&2
  echo "ONIXOS_BOOT_LOGIN_GATE=FAIL"
  poweroff -f
fi

mkdir -p /mnt-root
mount -t ext4 -o rw /dev/vda /mnt-root || {
  echo "onixos-vm-initrd: failed to mount /dev/vda" >&2
  echo "ONIXOS_BOOT_LOGIN_GATE=FAIL"
  poweroff -f
}

# Normalize ownership to root:root (unprivileged host mkfs.ext4 -d sets builder uid).
chown 0:0 /mnt-root
chown -R 0:0 /mnt-root/etc /mnt-root/usr /mnt-root/var /mnt-root/nix /mnt-root/dev /mnt-root/proc /mnt-root/sys /mnt-root/run /mnt-root/tmp /mnt-root/root /mnt-root/home 2>/dev/null || true
chmod 0400 /mnt-root/var/lib/aspen-vault/kek.key 2>/dev/null || true
chmod 0400 /mnt-root/var/lib/onix-creds-agent/sealing.key 2>/dev/null || true

mkdir -p /mnt-root/nix/store
mount -t 9p -o trans=virtio,version=9p2000.L,msize=1048576,ro nixstore /mnt-root/nix/store || {
  echo "onixos-vm-initrd: failed to mount 9p nixstore" >&2
  echo "ONIXOS_BOOT_LOGIN_GATE=FAIL"
  poweroff -f
}

# Filter legacy SOPS-encrypted artifacts in the VM's ephemeral mount namespace ONLY
# (never touching host /nix/store) for BOTH booted and target generations.
filter_sops_plan() {
  local g="$1"
  local tag="$2"
  if [ -n "$g" ] && [ -f "/mnt-root$g/artifacts.plan" ]; then
    if awk '$2 == "1" { found=1 } END { exit !found }' "/mnt-root$g/artifacts.plan" 2>/dev/null; then
      awk '$2 != "1" { print }' "/mnt-root$g/artifacts.plan" > "/mnt-root/var/lib/onixos-vm-harness/artifacts-${tag}.plan"
      mount --bind "/mnt-root/var/lib/onixos-vm-harness/artifacts-${tag}.plan" "/mnt-root$g/artifacts.plan" || true
      echo "onixos-vm-initrd: filtered SOPS-encrypted artifacts for ${tag} in VM ephemeral mount namespace"
    fi
  fi
}

filter_sops_plan "$gen" "boot"
if [ -n "$target_gen" ] && [ "$target_gen" != "$gen" ]; then
  filter_sops_plan "$target_gen" "target"
fi

umount /proc /sys
mount --move /dev /mnt-root/dev
exec switch_root /mnt-root "$init"
EOF
chmod 0755 "$OVERLAY/init"

(
  cd "$OVERLAY"
  find . | "$CPIO_BIN" -H newc -o --quiet | "$GZIP_BIN" -1 >"$WORK/overlay.cpio.gz"
)
cat "$BOOT_GEN/initrd" "$WORK/overlay.cpio.gz" >"$WORK/initrd.img"

SERIAL_LOG="$WORK/serial.log"
QEMU_RC=0
CMDLINE="console=ttyS0,115200 panic=1 fstab=no systemd.show_status=true init=${BOOT_GEN}/init onixos.verify_gen=${BOOT_GEN}"
if [ "$GEN" != "$BOOT_GEN" ]; then
  CMDLINE="${CMDLINE} onixos.verify_target_gen=${GEN}"
fi

"$TIMEOUT_BIN" --foreground "${TIMEOUT_SECS}s" \
  "$QEMU_BIN" \
    -enable-kvm \
    -M q35 \
    -cpu host \
    -m 2048 \
    -smp 2 \
    -nographic \
    -no-reboot \
    -kernel "$BOOT_GEN/kernel" \
    -initrd "$WORK/initrd.img" \
    -append "$CMDLINE" \
    -drive "file=${WORK}/root.img,format=raw,if=virtio" \
    -virtfs "local,path=/nix/store,mount_tag=nixstore,security_model=none,readonly=on" \
    -device "virtio-gpu-pci" \
    -netdev "user,id=net0,restrict=on" \
    -device "virtio-net-pci,netdev=net0" \
    >"$SERIAL_LOG" 2>&1 || QEMU_RC=$?

if [ -n "$KEEP_LOG" ]; then
  cp "$SERIAL_LOG" "$KEEP_LOG"
fi

GATE_VERDICT="$(grep -oE 'ONIXOS_BOOT_LOGIN_GATE=(PASS|FAIL)' "$SERIAL_LOG" | tail -n 1 || true)"

REPORT_RC=0
emit_report_and_receipt "vm_done" "$SERIAL_LOG" "$QEMU_RC" || REPORT_RC=$?

if [ "$GATE_VERDICT" = "ONIXOS_BOOT_LOGIN_GATE=PASS" ] && [ "$REPORT_RC" -eq 0 ]; then
  echo "ONIXOS_BOOT_LOGIN_GATE=PASS"
  exit 0
fi

echo "ONIXOS_BOOT_LOGIN_GATE=FAIL" >&2
exit 1
