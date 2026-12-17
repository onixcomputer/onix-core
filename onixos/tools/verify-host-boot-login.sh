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

# Write the in-VM verification script enforcing all 6 hard gates.
cat >"$ROOTFS/usr/local/libexec/onixos-boot-login-verify.py" <<'PYEOF'
#!/usr/bin/env python3
import ctypes
import json
import os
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

    gates = {
        "gate1_user_password_unit": gate1,
        "gate2_shadow_hash": gate2,
        "gate3_pam_auth": gate3,
        "gate4_creds_and_vault": gate4,
        "gate5_platform_services": gate5,
        "gate6_no_stuck_activating_creds": gate6,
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
