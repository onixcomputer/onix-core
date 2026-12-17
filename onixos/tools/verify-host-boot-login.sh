#!/usr/bin/env bash
# Permanent, unbypassable OnixOS pre-cutover QEMU/KVM boot + login verification gate.
#
# Boots the REAL target generation ($GEN/kernel, $GEN/initrd + tiny VM-only 9p/virtio
# overlay, REAL stage-2 init=$GEN/init -> $GEN/activate -> REAL systemd PID 1) inside
# unprivileged QEMU/KVM against read-only host /nix/store, with synthetic seeded local
# aspen-vault (127.0.0.1:8443) and 0:0 0400 kek.key / sealing.key.
#
# Enforces 6 hard gates before emitting machine-readable JSON + ONIXOS_BOOT_LOGIN_GATE=PASS|FAIL:
#   1. user-password-<user>.service == active (exited)
#   2. /etc/shadow for <user> has a real $-prefixed password hash (not !, *, or empty)
#   3. Real PAM authentication succeeds for /etc/pam.d/greetd and /etc/pam.d/login
#      (plus negative check: wrong password MUST be rejected)
#   4. onix-creds-agent.socket AND onix-creds-agent.service active, AND aspen-vault.service active
#   5. rtkit-daemon.service active (if present), dnsmasq.service active (if present),
#      aspen3-power-profile.service not failed (if present)
#   6. ZERO stuck activating credential-consumer units + full systemctl --failed report

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: verify-host-boot-login.sh --gen <STORE_PATH> [OPTIONS]

Required:
  --gen <PATH>           OnixOS host generation path (/nix/store/<hash>-onixos-system-<host>)

Optional:
  --user <USER>          Target login user (default: brittonr)
  --machine <NAME>       Logical machine name (default: from $GEN/onixos-host.json or basename)
  --test-password <PW>   Synthetic password used for vault seeding and PAM verification
                         (default: OnixOS-PreCutover-Verify-9f3a!)
  --settle-secs <N>      Seconds inside VM to wait for multi-user.target + user-password settle (default: 35)
  --timeout-secs <N>     Outer hard QEMU timeout in seconds (default: 150)
  --json-out <PATH>      Optional file path to write machine-readable JSON report
  --keep-log <PATH>      Optional file path to save raw QEMU serial console log
  -h, --help             Show this help message
EOF
}

GEN=""
TARGET_USER="brittonr"
MACHINE=""
TEST_PASSWORD="OnixOS-PreCutover-Verify-9f3a!"
SETTLE_SECS="35"
TIMEOUT_SECS="150"
JSON_OUT=""
KEEP_LOG=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --gen)
      [ "$#" -ge 2 ] || { echo "error: --gen requires a value" >&2; exit 2; }
      GEN="$2"
      shift 2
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
    echo "error: generation $GEN is missing required path: $req" >&2
    exit 2
  fi
done

for bin in qemu-system-x86_64 mkfs.ext4 cpio gzip python3 timeout; do
  if ! command -v "$bin" >/dev/null 2>&1; then
    echo "error: required host tool not found in PATH: $bin" >&2
    exit 2
  fi
done

if [ ! -r /dev/kvm ] || [ ! -w /dev/kvm ]; then
  echo "error: /dev/kvm is not readable/writable by current user" >&2
  exit 2
fi

HOST_PYTHON="$(readlink -f "$(command -v python3)")"
case "$HOST_PYTHON" in
  /nix/store/*) ;;
  *)
    echo "error: python3 ($HOST_PYTHON) must live inside /nix/store to be visible inside VM" >&2
    exit 2
    ;;
esac

if [ -z "$MACHINE" ]; then
  if [ -f "$GEN/onixos-host.json" ]; then
    MACHINE="$("$HOST_PYTHON" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("machine",""))' "$GEN/onixos-host.json")"
  fi
  if [ -z "$MACHINE" ]; then
    base="$(basename "$GEN")"
    MACHINE="${base##*-onixos-system-}"
  fi
fi

# Locate generation's real libpam.so.0 from /etc/pam.d/{greetd,login}.
LIBPAM_PATH=""
for pam_file in "$GEN/etc/pam.d/greetd" "$GEN/etc/pam.d/login"; do
  if [ -f "$pam_file" ]; then
    pam_so="$(grep -oE '/nix/store/[^[:space:]]+/lib/security/pam_unix\.so' "$pam_file" | head -n 1 || true)"
    if [ -n "$pam_so" ]; then
      pam_lib_dir="${pam_so%/security/pam_unix.so}"
      if [ -f "$pam_lib_dir/libpam.so.0" ]; then
        LIBPAM_PATH="$pam_lib_dir/libpam.so.0"
        break
      fi
    fi
  fi
done

# Locate generation's aspen-vault binary if aspen-vault.service exists.
VAULT_BIN=""
if [ -f "$GEN/etc/systemd/system/aspen-vault.service" ]; then
  VAULT_BIN="$(sed -n 's/^ExecStart=\([^[:space:]]*aspen-vault\)[[:space:]].*/\1/p' "$GEN/etc/systemd/system/aspen-vault.service" | head -n 1 || true)"
fi

# Resolve a python3 ExecStart command that can dlopen the generation's real libpam.so.0
# even when the generation links against a newer glibc than the host's python3.
VM_PYTHON_EXEC="$HOST_PYTHON"
if [ -n "$LIBPAM_PATH" ] && [ -f "$LIBPAM_PATH" ]; then
  if ! "$HOST_PYTHON" -c 'import ctypes, sys; ctypes.CDLL(sys.argv[1])' "$LIBPAM_PATH" >/dev/null 2>&1; then
    GEN_LD="$(ldd "$LIBPAM_PATH" | awk '/ld-linux/ {print $1; exit}')"
    GEN_GLIBC_DIR="$(ldd "$LIBPAM_PATH" | awk '/libc\.so\.6/ {print $3; exit}')"
    GEN_GLIBC_DIR="${GEN_GLIBC_DIR:+$(dirname "$GEN_GLIBC_DIR")}"
    PY_LIB_DIR="$(dirname "$(dirname "$HOST_PYTHON")")/lib"
    if [ -n "$GEN_LD" ] && [ -x "$GEN_LD" ] && [ -n "$GEN_GLIBC_DIR" ]; then
      if "$GEN_LD" --library-path "${GEN_GLIBC_DIR}:${PY_LIB_DIR}" "$HOST_PYTHON" \
          -c 'import ctypes, sys; ctypes.CDLL(sys.argv[1])' "$LIBPAM_PATH" >/dev/null 2>&1; then
        VM_PYTHON_EXEC="$GEN_LD --library-path ${GEN_GLIBC_DIR}:${PY_LIB_DIR} $HOST_PYTHON"
      fi
    fi
  fi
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

# Generate synthetic 32-byte KEK and sealing key (never real secrets).
dd if=/dev/urandom of="$WORK/kek.key" bs=32 count=1 status=none
chmod 0400 "$WORK/kek.key"
dd if=/dev/urandom of="$WORK/sealing.key" bs=32 count=1 status=none
chmod 0400 "$WORK/sealing.key"

# Generate synthetic SHA-512 crypt hash for --test-password.
generate_password_hash() {
  if command -v mkpasswd >/dev/null 2>&1; then
    printf '%s\n' "$TEST_PASSWORD" | mkpasswd -m sha-512 --stdin
    return 0
  fi
  # Fallback using generation's libcrypt via python3 ctypes.
  "$HOST_PYTHON" - "$GEN" "$TEST_PASSWORD" <<'PYEOF'
import ctypes, os, secrets, subprocess, sys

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

# Bootstrap minimal root identity so activate_etc's `chown root:root` succeeds before activate_users replaces /etc/{passwd,group}.
printf 'root:x:0:0:root:/root:/bin/sh\n' >"$ROOTFS/etc/passwd"
printf 'root:x:0:\n' >"$ROOTFS/etc/group"
chmod 0644 "$ROOTFS/etc/passwd" "$ROOTFS/etc/group"

cp "$WORK/kek.key" "$ROOTFS/var/lib/aspen-vault/kek.key"
chmod 0400 "$ROOTFS/var/lib/aspen-vault/kek.key"
if [ -f "$WORK/vault-state/vault-catalog.json" ]; then
  cp "$WORK/vault-state/vault-catalog.json" "$ROOTFS/var/lib/aspen-vault/vault-catalog.json"
  chmod 0600 "$ROOTFS/var/lib/aspen-vault/vault-catalog.json"
fi
cp "$WORK/sealing.key" "$ROOTFS/var/lib/onix-creds-agent/sealing.key"
chmod 0400 "$ROOTFS/var/lib/onix-creds-agent/sealing.key"

# Write VM verification config JSON (read by /usr/local/libexec/onixos-boot-login-verify.py).
"$HOST_PYTHON" - \
  "$ROOTFS/usr/local/libexec/onixos-verify-config.json" \
  "$GEN" "$MACHINE" "$TARGET_USER" "$TEST_PASSWORD" "$SETTLE_SECS" "$LIBPAM_PATH" <<'PYEOF'
import json, sys
out, gen, machine, user, pw, settle, libpam = sys.argv[1:8]
with open(out, "w", encoding="utf-8") as f:
    json.dump({
        "gen": gen,
        "machine": machine,
        "user": user,
        "test_password": pw,
        "settle_secs": int(settle),
        "libpam_path": libpam,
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
  ip route replace unreachable 100.64.0.0/10 2>/dev/null || true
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

# Write the in-VM verification script enforcing all 7 hard gates.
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
import signal
import subprocess
import sys
import time
import urllib.request

VERIFY_UNIT = "onixos-boot-login-verify.service"
CONFIG_PATH = "/usr/local/libexec/onixos-verify-config.json"


def run_cmd(argv, timeout=10):
    try:
        res = subprocess.run(
            argv,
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
    # Note: `systemctl show -p LoadCredential` prints `[unprintable]` for ALL units;
    # inspect the unit definition via `systemctl cat` for exact directive detection.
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
                        # Record only the algorithm prefix (e.g. $6$, $y$), NEVER the hash.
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
        _fields_ = [("resp", ctypes.c_char_p), ("resp_retcode", ctypes.c_int)]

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
                arr[i].resp = ctypes.cast(dup, ctypes.c_char_p)
            elif style in (PAM_ERROR_MSG, PAM_TEXT_INFO):
                arr[i].resp = None
            arr[i].resp_retcode = 0
        resp_ptr[0] = arr
        return PAM_SUCCESS

    conv = PamConv(CONV_FUNC(conv_cb), None)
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


def check_pam_services(libpam_path, user, password):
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
    for svc in ("greetd", "login"):
        pam_cfg = f"/etc/pam.d/{svc}"
        if not os.path.exists(pam_cfg):
            services[svc] = {"present": False, "passed": False, "error": f"{pam_cfg} missing"}
            all_ok = False
            continue
        checked += 1
        pos = pam_authenticate_once(libpam_path, svc, user, password)
        neg = pam_authenticate_once(libpam_path, svc, user, password + "-WRONG-NEGATIVE-CHECK")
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
    try:
        with urllib.request.urlopen("http://127.0.0.1:8443/v1/secrets/health", timeout=2) as resp:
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
    """Verify a daemon is active (running) with a stable MainPID across 1.5s (catches Type=simple crash loops)."""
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

    def _drop_privs():
        os.initgroups(pw_entry.pw_name, gid)
        os.setgid(gid)
        os.setuid(uid)

    try:
        res = subprocess.run(
            argv,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=env,
            preexec_fn=_drop_privs,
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
    """Open a real systemd PAMName=greetd session on seat0/tty<vt>, run session_cmd (niri-session),
    and verify niri.service + graphical-session.target + Wayland + NIRI_SOCKET come up live."""
    VT_ACTIVATE = 0x5606
    VT_WAITACTIVE = 0x5607

    uid = pw_entry.pw_uid
    gid = pw_entry.pw_gid
    runtime_dir = f"/run/user/{uid}"
    tty_path = f"/dev/tty{vt_num}"
    verify_session_unit = "onixos-verify-desktop-session.service"

    # Ensure a DRM KMS device exists (virtio-gpu in QEMU, or vkms fallback).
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

    # Stop greetd temporarily so seat0/tty<vt> is free for our real PAM session launch.
    run_cmd(["systemctl", "stop", "greetd.service"], timeout=10)
    run_cmd(["systemctl", "stop", verify_session_unit], timeout=5)
    run_cmd(["systemctl", "reset-failed", verify_session_unit], timeout=5)
    time.sleep(0.3)

    # Activate VT so logind considers the session active on seat0.
    try:
        tty0_fd = os.open("/dev/tty0", os.O_RDWR)
        try:
            fcntl.ioctl(tty0_fd, VT_ACTIVATE, vt_num)
            fcntl.ioctl(tty0_fd, VT_WAITACTIVE, vt_num)
        finally:
            os.close(tty0_fd)
    except Exception:
        pass

    # Write a minimal valid niri config for the synthetic VM user (does not touch any real home).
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

    # Launch the exact greetd session command via systemd-run with PAMName=greetd on /dev/tty<vt>.
    # Pass -l so niri-session runs directly without re-execing an interactive login shell.
    launch_cmd = [
        "systemd-run",
        "--no-block",
        f"--unit={verify_session_unit}",
        f"-p", f"User={pw_entry.pw_name}",
        f"-p", "PAMName=greetd",
        f"-p", f"TTYPath={tty_path}",
        f"-p", "TTYReset=yes",
        f"-p", "TTYVHangup=yes",
        f"-p", "StandardInput=tty",
        f"-p", "StandardOutput=journal",
        f"-p", "StandardError=journal",
        f"-p", "Environment=SHELL=/run/current-system/sw/bin/bash",
        f"-p", "Environment=PATH=/run/wrappers/bin:/run/current-system/sw/bin",
        f"-p", f"Environment=XDG_RUNTIME_DIR={runtime_dir}",
        f"-p", f"Environment=DBUS_SESSION_BUS_ADDRESS=unix:path={runtime_dir}/bus",
        f"-p", "Environment=XDG_SEAT=seat0",
        f"-p", f"Environment=XDG_VTNR={vt_num}",
        f"-p", "Environment=XDG_SESSION_TYPE=wayland",
        f"-p", "Environment=XDG_CURRENT_DESKTOP=niri",
        f"-p", f"Environment=NIRI_CONFIG={cfg_path}",
        f"-p", "Environment=LIBGL_ALWAYS_SOFTWARE=1",
        f"-p", "Environment=WLR_RENDERER_ALLOW_SOFTWARE=1",
        session_cmd,
        "-l",
    ]
    try:
        l_rc, _, l_err = run_cmd(launch_cmd, timeout=10)
        if l_rc != 0:
            result["session_journal_tail"] = f"systemd-run failed (rc={l_rc}): {l_err}"
            return result
        result["pam_session_started"] = True

        # Wait up to 12s for niri.service to reach active (running) + Wayland/Niri sockets.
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

    # 7a. Verify greetd.service is active and parse /etc/greetd/config.toml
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

    # 7b. Start user@<uid>.service and inspect real systemd --user unit graph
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

    # Verify dbus-update-activation-environment works against the real user bus
    dbus_env_rc, _, dbus_env_err = run_user_cmd(
        pw_entry,
        ["/run/current-system/sw/bin/dbus-update-activation-environment", "--systemd", "XDG_CURRENT_DESKTOP=niri"],
        timeout=10,
    )
    result["dbus_activation_env_ok"] = dbus_env_rc == 0
    if dbus_env_rc != 0:
        result["dbus_activation_env_error"] = dbus_env_err

    # 7c. Verify required desktop runtime artifacts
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

    # 7d. Real PAM greetd session -> niri-session -> niri.service -> Wayland + NIRI_SOCKET proof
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
    with open(CONFIG_PATH, "r", encoding="utf-8") as fh:
        cfg = json.load(fh)

    gen = cfg["gen"]
    machine = cfg["machine"]
    user = cfg["user"]
    test_pw = cfg["test_password"]
    settle_secs = int(cfg["settle_secs"])
    libpam_path = cfg["libpam_path"]
    user_pw_unit = f"user-password-{user}.service"

    # Wait up to settle_secs for multi-user.target + user-password-<user>.service to settle.
    # Exit wait early ONLY if all core boot targets/units have settled cleanly (with 2s grace).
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

    # Gate 1: user-password-<user>.service == active (exited)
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

    # Gate 2: /etc/shadow for <user> has a real $-prefixed password hash
    gate2 = check_shadow_user(user)

    # Gate 3: Real PAM auth succeeds against /etc/pam.d/greetd and /etc/pam.d/login
    gate3 = check_pam_services(libpam_path, user, test_pw)

    # Gate 4: onix-creds-agent.socket + onix-creds-agent.service active, aspen-vault.service active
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

    # Gate 5: rtkit-daemon.service active (if present), dnsmasq.service active (if present),
    #         aspen3-power-profile.service NOT failed (if present)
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

    # Gate 6: ZERO stuck activating credential-consumer units + full systemctl --failed report
    # A unit hung inside systemd's LoadCredential=...:/run/onix-creds/socket fetch has its
    # MainPID/ControlPID still in systemd's pre-exec state (comm wrapped in parens, e.g. "(nu)",
    # "(kiln-fleet)"), whereas a unit running ExecStartPre/ExecStart in an airgapped VM has
    # already passed LoadCredential= and execve'd its real binary.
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

    # Gate 7: Desktop session end-to-end proof (when greetd is present: user targets,
    #         portals/fontconfig/OpenGL/xwayland/ALSA, and live PAM greetd -> niri-session -> Wayland + NIRI_SOCKET)
    gate7 = check_desktop_session(gen, libpam_path, user, test_pw)

    gates = {
        "gate1_user_password_unit": gate1,
        "gate2_shadow_hash": gate2,
        "gate3_pam_auth": gate3,
        "gate4_creds_and_vault": gate4,
        "gate5_platform_services": gate5,
        "gate6_no_stuck_activating_creds": gate6,
        "gate7_desktop_session": gate7,
    }
    failed_gates = [name for name, g in gates.items() if not g["passed"]]
    overall_pass = len(failed_gates) == 0

    report = {
        "schema": "onixos.boot-login-gate.v1",
        "overall": "PASS" if overall_pass else "FAIL",
        "passed": overall_pass,
        "failed_gates": failed_gates,
        "generation": gen,
        "machine": machine,
        "user": user,
        "waited_secs": waited_secs,
        "settled_early": settled_early,
        "multi_user_target": systemctl_show("multi-user.target", ["ActiveState", "SubState"]),
        "gates": gates,
    }

    # Print diagnostic journal snippets on failure for immediate root-cause visibility.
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

    # Emit compact single-line JSON + verdict directly to /dev/ttyS0 (avoids kmsg 1024B
    # truncation, kmsg prefixes, and multi-line console interleaving).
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
Type=oneshot
StandardOutput=journal+console
StandardError=journal+console
ExecStart=$VM_PYTHON_EXEC /usr/local/libexec/onixos-boot-login-verify.py
EOF
ln -s ../onixos-boot-login-verify.service \
  "$ROOTFS/usr/local/lib/systemd/system/multi-user.target.wants/onixos-boot-login-verify.service"

# Create 128 MiB sparse ext4 root filesystem image from $ROOTFS.
truncate -s 128M "$WORK/root.img"
mkfs.ext4 -q -F -d "$ROOTFS" -L onixos-verify "$WORK/root.img"

# Build tiny VM-only initrd overlay (concatenated onto REAL $GEN/initrd, NEVER modifying $GEN)
# that loads virtio/ext4/9p modules from $GEN/kernel-modules, mounts /dev/vda -> /mnt-root,
# mounts host /nix/store read-only via 9p onto /mnt-root/nix/store, and switch_roots into REAL $GEN/init!
OVERLAY="$WORK/overlay"
mkdir -p "$OVERLAY/lib/modules-vm"

"$HOST_PYTHON" - "$GEN/kernel-modules" "$OVERLAY/lib/modules-vm" <<'PYEOF'
import gzip
import lzma
import os
import shutil
import subprocess
import sys

kmod_root, out_dir = sys.argv[1], sys.argv[2]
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
            subprocess.check_call(["zstd", "-dc", src], stdout=fout)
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
for x in $(cat /proc/cmdline); do
  case "$x" in
    init=*) init=${x#init=} ;;
    onixos.verify_gen=*) gen=${x#onixos.verify_gen=} ;;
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

# If the generation still has legacy SOPS-encrypted artifacts (encrypted=1 in artifacts.plan),
# filter them out in the VM's ephemeral mount namespace ONLY (never touching $GEN) because
# bare-metal host SOPS private keys must never be copied into the verification VM.
if [ -n "$gen" ] && [ -f "/mnt-root$gen/artifacts.plan" ]; then
  if awk '$2 == "1" { found=1 } END { exit !found }' "/mnt-root$gen/artifacts.plan" 2>/dev/null; then
    awk '$2 != "1" { print }' "/mnt-root$gen/artifacts.plan" > /mnt-root/var/lib/onixos-vm-harness/artifacts.plan
    mount --bind /mnt-root/var/lib/onixos-vm-harness/artifacts.plan "/mnt-root$gen/artifacts.plan" || true
    echo "onixos-vm-initrd: filtered SOPS-encrypted artifacts in VM ephemeral mount namespace"
  fi
fi

umount /proc /sys
mount --move /dev /mnt-root/dev
exec switch_root /mnt-root "$init"
EOF
chmod 0755 "$OVERLAY/init"

(
  cd "$OVERLAY"
  find . | cpio -H newc -o --quiet | gzip -1 >"$WORK/overlay.cpio.gz"
)
cat "$GEN/initrd" "$WORK/overlay.cpio.gz" >"$WORK/initrd.img"

SERIAL_LOG="$WORK/serial.log"
QEMU_RC=0
timeout --foreground "${TIMEOUT_SECS}s" \
  qemu-system-x86_64 \
    -enable-kvm \
    -M q35 \
    -cpu host \
    -m 2048 \
    -smp 2 \
    -nographic \
    -no-reboot \
    -kernel "$GEN/kernel" \
    -initrd "$WORK/initrd.img" \
    -append "console=ttyS0,115200 panic=1 fstab=no systemd.show_status=true init=${GEN}/init onixos.verify_gen=${GEN}" \
    -drive "file=${WORK}/root.img,format=raw,if=virtio" \
    -virtfs "local,path=/nix/store,mount_tag=nixstore,security_model=none,readonly=on" \
    -device "virtio-gpu-pci" \
    -netdev "user,id=net0,restrict=on" \
    -device "virtio-net-pci,netdev=net0" \
    >"$SERIAL_LOG" 2>&1 || QEMU_RC=$?

if [ -n "$KEEP_LOG" ]; then
  cp "$SERIAL_LOG" "$KEEP_LOG"
fi

# Extract structured JSON report and verdict from serial log.
GATE_VERDICT="$(grep -oE 'ONIXOS_BOOT_LOGIN_GATE=(PASS|FAIL)' "$SERIAL_LOG" | tail -n 1 || true)"

"$HOST_PYTHON" - "$SERIAL_LOG" "${JSON_OUT:-}" "$GEN" "$MACHINE" "$TARGET_USER" "$QEMU_RC" <<'PYEOF'
import json
import sys

log_path, json_out, gen, machine, user, qemu_rc = sys.argv[1:7]
text = open(log_path, "r", encoding="utf-8", errors="replace").read().replace("\r\n", "\n")
begin_marker = "---ONIXOS_BOOT_LOGIN_JSON_BEGIN---"
end_marker = "---ONIXOS_BOOT_LOGIN_JSON_END---"

report = None
if begin_marker in text and end_marker in text:
    chunk = text.split(begin_marker, 1)[1].split(end_marker, 1)[0].strip()
    try:
        report = json.loads(chunk)
    except Exception as exc:
        report = {
            "schema": "onixos.boot-login-gate.v1",
            "overall": "FAIL",
            "passed": False,
            "generation": gen,
            "machine": machine,
            "user": user,
            "error": f"failed to parse VM JSON payload: {exc}",
            "qemu_exit_code": int(qemu_rc),
        }
else:
    tail_lines = text.splitlines()[-60:]
    report = {
        "schema": "onixos.boot-login-gate.v1",
        "overall": "FAIL",
        "passed": False,
        "generation": gen,
        "machine": machine,
        "user": user,
        "error": f"VM did not emit boot-login verification JSON (qemu_rc={qemu_rc})",
        "serial_tail": tail_lines,
    }

rendered = json.dumps(report, indent=2, sort_keys=True)
if json_out:
    with open(json_out, "w", encoding="utf-8") as fh:
        fh.write(rendered + "\n")
print(rendered)
PYEOF

if [ "$GATE_VERDICT" = "ONIXOS_BOOT_LOGIN_GATE=PASS" ]; then
  echo "ONIXOS_BOOT_LOGIN_GATE=PASS"
  exit 0
fi

echo "ONIXOS_BOOT_LOGIN_GATE=FAIL" >&2
exit 1
