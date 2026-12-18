#!/usr/bin/env bash
# Atomic, receipt-gated, zero-Nix OnixOS host deployer.
#
# Enforces:
#   1. Clean-commit guard (refuses -dirty revisions unless --allow-dirty)
#   2. Receipt-bound admission (overall==PASS, Gate 8 + Gate 9 passed & non-skipped,
#      receipt_blake3 integrity, and exact generation_blake3 match against <gen>)
#   3. Atomic /nix/store install + GC root pinning (idempotent, 0:0, a-w, atomic mv)
#   4. Atomic GRUB drop-ins under /boot/grub/onixos.d/ verified by grub-script-check
#      (NEVER regex-edits /boot/grub/grub.cfg in place; keeps default 0 intact)
#   5. Live-switch with dry-activate protected-unit guard, immediate post-switch health
#      probe (/etc/shadow + onix-creds-agent + aspen-vault + greetd + sshd), and automatic
#      rollback to $PREV_GEN on any failure
#   6. One-shot boot-commit mode via grub-reboot + onixos-boot-commit readiness verification

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: onix-onixos-deploy.sh --host <HOST> --gen <GEN_PATH> --receipt <RECEIPT_JSON> [OPTIONS]

Required:
  --host <HOST>              Target logical host name (e.g. aspen3)
  --gen <PATH>               OnixOS generation path (/nix/store/<hash>-onixos-system-<host>)
  --receipt <PATH>           Gate receipt JSON from verify-host-boot-login.sh --write-receipt

Optional:
  --mode <MODE>              Deployment mode: live | boot-commit | dry-run (default: live)
  --dry-run                  Shorthand for --mode dry-run
  --allow-dirty              Allow deploying a generation whose configuration-revision ends in -dirty
  --allow-disruptive         Allow live-switch even if dry-activate would stop a protected unit
  --keep <N>                 Number of GRUB drop-in entries to retain per host (default: 5)
  --user <USER>              Primary login user for /etc/shadow health probe (default: brittonr)
  --grub-dir <PATH>          Override GRUB directory (default: /boot/grub)
  --boot-dir <PATH>          Override /boot mount root for kernel/initrd copy (default: /boot)
  --gc-roots-dir <PATH>      Override GC roots directory (default: /nix/var/onixos/gcroots)
  --current-system <PATH>    Override /run/current-system symlink path (for testing)
  -h, --help                 Show this help message
EOF
}

HOST=""
GEN=""
RECEIPT=""
MODE="live"
ALLOW_DIRTY=0
ALLOW_DISRUPTIVE=0
KEEP_COUNT="5"
TARGET_USER="brittonr"
GRUB_DIR="/boot/grub"
BOOT_DIR="/boot"
GC_ROOTS_DIR="/nix/var/onixos/gcroots"
CURRENT_SYSTEM="/run/current-system"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --host)
      [ "$#" -ge 2 ] || { echo "error: --host requires a value" >&2; exit 2; }
      HOST="$2"
      shift 2
      ;;
    --gen)
      [ "$#" -ge 2 ] || { echo "error: --gen requires a value" >&2; exit 2; }
      GEN="$2"
      shift 2
      ;;
    --receipt)
      [ "$#" -ge 2 ] || { echo "error: --receipt requires a value" >&2; exit 2; }
      RECEIPT="$2"
      shift 2
      ;;
    --mode)
      [ "$#" -ge 2 ] || { echo "error: --mode requires a value" >&2; exit 2; }
      MODE="$2"
      shift 2
      ;;
    --dry-run)
      MODE="dry-run"
      shift
      ;;
    --allow-dirty)
      ALLOW_DIRTY=1
      shift
      ;;
    --allow-disruptive)
      ALLOW_DISRUPTIVE=1
      shift
      ;;
    --keep)
      [ "$#" -ge 2 ] || { echo "error: --keep requires a value" >&2; exit 2; }
      KEEP_COUNT="$2"
      shift 2
      ;;
    --user)
      [ "$#" -ge 2 ] || { echo "error: --user requires a value" >&2; exit 2; }
      TARGET_USER="$2"
      shift 2
      ;;
    --grub-dir)
      [ "$#" -ge 2 ] || { echo "error: --grub-dir requires a value" >&2; exit 2; }
      GRUB_DIR="$2"
      shift 2
      ;;
    --boot-dir)
      [ "$#" -ge 2 ] || { echo "error: --boot-dir requires a value" >&2; exit 2; }
      BOOT_DIR="$2"
      shift 2
      ;;
    --gc-roots-dir)
      [ "$#" -ge 2 ] || { echo "error: --gc-roots-dir requires a value" >&2; exit 2; }
      GC_ROOTS_DIR="$2"
      shift 2
      ;;
    --current-system)
      [ "$#" -ge 2 ] || { echo "error: --current-system requires a value" >&2; exit 2; }
      CURRENT_SYSTEM="$2"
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

if [ -z "$HOST" ] || [ -z "$GEN" ] || [ -z "$RECEIPT" ]; then
  echo "error: --host, --gen, and --receipt are all required" >&2
  usage >&2
  exit 2
fi

case "$MODE" in
  live|boot-commit|dry-run) ;;
  *) echo "error: invalid --mode '$MODE' (expected live, boot-commit, or dry-run)" >&2; exit 2 ;;
esac

case "$KEEP_COUNT" in
  ''|*[!0-9]*) echo "error: --keep must be a positive integer" >&2; exit 2 ;;
esac
if [ "$KEEP_COUNT" -lt 1 ]; then
  echo "error: --keep must be >= 1" >&2
  exit 2
fi

GEN="$(readlink -f "$GEN")"
if [ ! -d "$GEN" ]; then
  echo "error: generation directory does not exist: $GEN" >&2
  exit 2
fi
if [ ! -f "$RECEIPT" ]; then
  echo "error: receipt file does not exist: $RECEIPT" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Zero-Nix host tool auto-discovery
# ---------------------------------------------------------------------------
discover_tool() {
  local bin="$1"
  shift
  local found=""
  if found="$(command -v "$bin" 2>/dev/null)" && [ -x "$found" ]; then
    printf '%s\n' "$found"
    return 0
  fi
  for base in "$GEN/sw/bin" "/run/current-system/sw/bin" "/etc/profiles/per-user/${USER:-root}/bin"; do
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

B3SUM_BIN="$(discover_tool b3sum b3sum 2>/dev/null || true)"
GRUB_CHECK_BIN="$(discover_tool grub-script-check grub 2>/dev/null || true)"
GRUB_REBOOT_BIN="$(discover_tool grub-reboot grub 2>/dev/null || true)"
PYTHON_BIN="$(discover_tool python3 python3 2>/dev/null || true)"
if [ -z "$PYTHON_BIN" ]; then
  for cand in /nix/store/*-python3-*/bin/python3; do
    [ -x "$cand" ] || continue
    case "$cand" in *-python3-minimal-*) continue ;; esac
    PYTHON_BIN="$cand"
    break
  done
fi
if [ -z "$PYTHON_BIN" ]; then
  echo "error: unable to locate python3 in PATH or /nix/store" >&2
  exit 2
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/onix-onixos-deploy.XXXXXX")"
# shellcheck disable=SC2329
cleanup() {
  rm -rf "$WORK"
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# 1. Clean-commit guard + 2. Receipt-bound admission (with exact BLAKE3 match)
# ---------------------------------------------------------------------------
ADMISSION_JSON="$WORK/admission.json"
"$PYTHON_BIN" - \
  "$HOST" "$GEN" "$RECEIPT" "$ALLOW_DIRTY" "${B3SUM_BIN:-}" "$ADMISSION_JSON" <<'PYEOF'
import hashlib
import json
import os
import subprocess
import sys

host, gen, receipt_path, allow_dirty_flag, b3sum_bin, out_path = sys.argv[1:7]
allow_dirty = allow_dirty_flag == "1"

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

def compute_generation_blake3(gen_dir):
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

    return hash_bytes(("\n".join(lines) + "\n").encode("utf-8"))

errors = []

# Clean-commit guard: check both <gen>/configuration-revision and <gen>/onixos-host.json
config_rev = ""
rev_file = os.path.join(gen, "configuration-revision")
if os.path.isfile(rev_file):
    config_rev = open(rev_file, "r", encoding="utf-8", errors="replace").read().strip()
host_json_path = os.path.join(gen, "onixos-host.json")
host_json = {}
if os.path.isfile(host_json_path):
    try:
        host_json = json.load(open(host_json_path, "r", encoding="utf-8"))
        if not config_rev:
            config_rev = str(host_json.get("configuration_revision", "")).strip()
    except Exception as exc:
        errors.append(f"failed to parse {host_json_path}: {exc}")

if config_rev.endswith("-dirty") and not allow_dirty:
    errors.append(f"clean-commit guard rejected dirty revision '{config_rev}' (pass --allow-dirty to override)")

if host_json.get("machine") and host_json["machine"] != host:
    errors.append(f"host mismatch: --host={host} but onixos-host.json machine={host_json['machine']}")

# Receipt-bound admission
try:
    receipt = json.load(open(receipt_path, "r", encoding="utf-8"))
except Exception as exc:
    receipt = None
    errors.append(f"failed to parse receipt JSON {receipt_path}: {exc}")

actual_b3 = compute_generation_blake3(gen)
receipt_b3 = None

if isinstance(receipt, dict):
    if receipt.get("overall") != "PASS" or not bool(receipt.get("passed")):
        errors.append(f"receipt overall is not PASS (overall={receipt.get('overall')!r}, passed={receipt.get('passed')!r})")

    gates = receipt.get("gates", {})
    g8 = gates.get("gate8_static_closure", {})
    g9 = gates.get("gate9_live_switch_and_rollback", {})
    if not bool(g8.get("passed")):
        errors.append("receipt gate8_static_closure did not pass")
    if not bool(g9.get("passed")):
        errors.append("receipt gate9_live_switch_and_rollback did not pass")
    if g9.get("skipped") is True or g9.get("enabled") is False:
        errors.append("receipt gate9_live_switch_and_rollback was skipped; live-switch proof is required for admission")

    receipt_gen = receipt.get("generation", "")
    if receipt_gen and os.path.basename(receipt_gen) != os.path.basename(gen):
        errors.append(f"receipt generation basename mismatch: receipt={os.path.basename(receipt_gen)} vs gen={os.path.basename(gen)}")

    if receipt.get("machine") and receipt["machine"] != host:
        errors.append(f"receipt machine mismatch: receipt={receipt['machine']} vs --host={host}")

    receipt_b3 = receipt.get("generation_blake3")
    if not receipt_b3:
        errors.append("receipt is missing generation_blake3")
    elif receipt_b3 != actual_b3:
        errors.append(f"generation_blake3 mismatch: receipt={receipt_b3} vs actual={actual_b3}")

    # Verify receipt self-integrity hash if present
    if "receipt_blake3" in receipt:
        payload = dict(receipt)
        expected_rb3 = payload.pop("receipt_blake3")
        actual_rb3 = hash_bytes(json.dumps(payload, separators=(",", ":"), sort_keys=True).encode("utf-8"))
        if expected_rb3 != actual_rb3:
            errors.append(f"receipt_blake3 tamper/integrity mismatch: expected={expected_rb3} vs computed={actual_rb3}")

result = {
    "admitted": len(errors) == 0,
    "host": host,
    "generation": gen,
    "configuration_revision": config_rev,
    "allow_dirty": allow_dirty,
    "actual_generation_blake3": actual_b3,
    "receipt_generation_blake3": receipt_b3,
    "errors": errors,
}
with open(out_path, "w", encoding="utf-8") as fh:
    json.dump(result, fh, indent=2, sort_keys=True)
if errors:
    for e in errors:
        print(f"admission-error: {e}", file=sys.stderr)
    sys.exit(1)
PYEOF

# ---------------------------------------------------------------------------
# 3. Atomic /nix/store install + GC root pinning
# ---------------------------------------------------------------------------
GEN_BASENAME="$(basename "$GEN")"
SHORT_HASH="${GEN_BASENAME:0:12}"
TARGET_STORE_PATH="/nix/store/${GEN_BASENAME}"
GC_ROOT_LINK="${GC_ROOTS_DIR}/${HOST}-${SHORT_HASH}"

install_store_and_gc_root() {
  if [ "$MODE" = "dry-run" ]; then
    return 0
  fi
  if [ "$GEN" != "$TARGET_STORE_PATH" ]; then
    if [ ! -e "$TARGET_STORE_PATH" ]; then
      local stage="/nix/store/.${GEN_BASENAME}.stage.$$"
      rm -rf "$stage"
      cp -a "$GEN" "$stage"
      chown -R 0:0 "$stage"
      chmod -R a-w "$stage"
      mv -T "$stage" "$TARGET_STORE_PATH"
    fi
    GEN="$TARGET_STORE_PATH"
  else
    if [ "$(id -u)" -eq 0 ]; then
      chown 0:0 "$GEN" 2>/dev/null || true
      chmod a-w "$GEN" 2>/dev/null || true
    fi
  fi

  mkdir -p "$GC_ROOTS_DIR"
  local tmp_link="${GC_ROOT_LINK}.tmp.$$"
  ln -sfn "$GEN" "$tmp_link"
  mv -Tf "$tmp_link" "$GC_ROOT_LINK"
}

# ---------------------------------------------------------------------------
# 4. Atomic GRUB drop-ins under <grub-dir>/onixos.d/ (NEVER regex-edit grub.cfg!)
# ---------------------------------------------------------------------------
DROPIN_DIR="${GRUB_DIR}/onixos.d"
ENTRY_ID="onixos-${HOST}-${SHORT_HASH}"
DROPIN_FILE="${DROPIN_DIR}/50-${HOST}-${SHORT_HASH}.cfg"
GRUB_CFG="${GRUB_DIR}/grub.cfg"
KERNEL_REL="onixos/${HOST}-${SHORT_HASH}-bzImage"
INITRD_REL="onixos/${HOST}-${SHORT_HASH}-initrd"

generate_grub_dropin() {
  local out_cfg="$1"
  local kparams=""
  if [ -f "$GEN/kernel-params" ]; then
    kparams="$(tr '\n' ' ' < "$GEN/kernel-params" | sed 's/[[:space:]]\+/ /g; s/^ //; s/ $//')"
  fi
  cat >"$out_cfg" <<EOF
# Immutable OnixOS generation drop-in (managed atomically by onix-onixos-deploy.sh)
# host=${HOST}
# generation=${GEN}
# short_hash=${SHORT_HASH}
menuentry 'OnixOS ${HOST} (${SHORT_HASH})' --class onixos --id '${ENTRY_ID}' {
  search --no-floppy --set=root --file /${KERNEL_REL}
  linux /${KERNEL_REL} init=${GEN}/init ${kparams}
  initrd /${INITRD_REL}
}
EOF
  if [ -n "$GRUB_CHECK_BIN" ] && [ -x "$GRUB_CHECK_BIN" ]; then
    "$GRUB_CHECK_BIN" "$out_cfg"
  fi
}

ensure_grub_dropin_hook_content() {
  local src_cfg="$1"
  local dst_cfg="$2"
  local hook_marker="# onixos-dropin-hook-v1"
  if [ -f "$src_cfg" ]; then
    cp "$src_cfg" "$dst_cfg"
  else
    cat >"$dst_cfg" <<'EOF'
# Minimal GRUB config created with default=0 preserved
set default=0
set timeout=5
EOF
  fi
  if ! grep -qF "$hook_marker" "$dst_cfg"; then
    cat >>"$dst_cfg" <<'EOF'

# onixos-dropin-hook-v1
for _onixos_cfg in /boot/grub/onixos.d/*.cfg /grub/onixos.d/*.cfg; do
  if [ -f "${_onixos_cfg}" ]; then
    source "${_onixos_cfg}"
  fi
done
EOF
  fi
  if [ -n "$GRUB_CHECK_BIN" ] && [ -x "$GRUB_CHECK_BIN" ]; then
    "$GRUB_CHECK_BIN" "$dst_cfg"
  fi
}

stage_grub_dropins() {
  local tmp_dropin="$WORK/50-${HOST}-${SHORT_HASH}.cfg"
  generate_grub_dropin "$tmp_dropin"

  if [ "$MODE" = "dry-run" ]; then
    # Also test hook append syntax on a temp copy without touching live grub.cfg
    local tmp_hook="$WORK/grub-hook-test.cfg"
    if [ -r "$GRUB_CFG" ]; then
      ensure_grub_dropin_hook_content "$GRUB_CFG" "$tmp_hook"
    else
      ensure_grub_dropin_hook_content "/dev/null" "$tmp_hook"
    fi
    return 0
  fi

  mkdir -p "$DROPIN_DIR" "${BOOT_DIR}/onixos"

  # Atomically copy kernel & initrd into $BOOT_DIR/onixos/
  local k_src i_src
  k_src="$(readlink -f "$GEN/kernel")"
  i_src="$(readlink -f "$GEN/initrd")"
  if [ ! -f "${BOOT_DIR}/${KERNEL_REL}" ]; then
    cp "$k_src" "${BOOT_DIR}/${KERNEL_REL}.tmp.$$"
    chmod 0644 "${BOOT_DIR}/${KERNEL_REL}.tmp.$$"
    mv -Tf "${BOOT_DIR}/${KERNEL_REL}.tmp.$$" "${BOOT_DIR}/${KERNEL_REL}"
  fi
  if [ ! -f "${BOOT_DIR}/${INITRD_REL}" ]; then
    cp "$i_src" "${BOOT_DIR}/${INITRD_REL}.tmp.$$"
    chmod 0644 "${BOOT_DIR}/${INITRD_REL}.tmp.$$"
    mv -Tf "${BOOT_DIR}/${INITRD_REL}.tmp.$$" "${BOOT_DIR}/${INITRD_REL}"
  fi

  # Atomically install validated drop-in
  cp "$tmp_dropin" "${DROPIN_FILE}.tmp.$$"
  chmod 0644 "${DROPIN_FILE}.tmp.$$"
  mv -Tf "${DROPIN_FILE}.tmp.$$" "$DROPIN_FILE"

  # Ensure one-time safe drop-in source hook in grub.cfg (NEVER regex-editing existing entries!)
  if [ -f "$GRUB_CFG" ]; then
    local tmp_grub="${GRUB_CFG}.onixos-tmp.$$"
    ensure_grub_dropin_hook_content "$GRUB_CFG" "$tmp_grub"
    if ! cmp -s "$GRUB_CFG" "$tmp_grub"; then
      chmod 0644 "$tmp_grub"
      mv -Tf "$tmp_grub" "$GRUB_CFG"
    else
      rm -f "$tmp_grub"
    fi
  fi

  # Prune older 50-<host>-*.cfg drop-ins beyond KEEP_COUNT (keeping newest + current + booted)
  local current_hash="" booted_hash=""
  if [ -L "$CURRENT_SYSTEM" ] || [ -e "$CURRENT_SYSTEM" ]; then
    current_hash="$(basename "$(readlink -f "$CURRENT_SYSTEM")")"
    current_hash="${current_hash:0:12}"
  fi
  if [ -L "/run/booted-system" ] || [ -e "/run/booted-system" ]; then
    booted_hash="$(basename "$(readlink -f "/run/booted-system")")"
    booted_hash="${booted_hash:0:12}"
  fi

  local -a all_dropins=()
  local f
  while IFS= read -r f; do
    [ -n "$f" ] && all_dropins+=("$f")
  done < <(ls -1t "${DROPIN_DIR}/50-${HOST}-"*.cfg 2>/dev/null || true)

  local kept=0
  for f in "${all_dropins[@]}"; do
    local b="${f##*/}"
    if [ "$f" = "$DROPIN_FILE" ] ||
       { [ -n "$current_hash" ] && [ "$b" = "50-${HOST}-${current_hash}.cfg" ]; } ||
       { [ -n "$booted_hash" ] && [ "$b" = "50-${HOST}-${booted_hash}.cfg" ]; }; then
      kept=$((kept + 1))
      continue
    fi
    if [ "$kept" -lt "$KEEP_COUNT" ]; then
      kept=$((kept + 1))
    else
      rm -f "$f"
    fi
  done
  sync -f "$GRUB_DIR" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# 5. dry-activate protected-unit guard + live-switch + automatic rollback
# ---------------------------------------------------------------------------
PROTECTED_UNITS=("greetd.service" "sshd.service" "tailscaled.service" "onix-creds-agent.service")

check_dry_activate_disruption() {
  local stc="$GEN/bin/switch-to-configuration"
  if [ ! -x "$stc" ]; then
    echo "error: missing executable $stc" >&2
    return 1
  fi
  local dry_out=""
  local dry_rc=0
  # Run dry-activate; in non-root dry-run on live hosts, dry-activate may require root to read systemd/etc,
  # so handle non-root gracefully in dry-run while strictly enforcing in live mode!
  if [ "$MODE" = "dry-run" ] && [ "$(id -u)" -ne 0 ]; then
    dry_out="$("$stc" dry-activate 2>&1 || true)"
  else
    dry_out="$("$stc" dry-activate 2>&1)" || dry_rc=$?
    if [ "$dry_rc" -ne 0 ]; then
      echo "error: dry-activate failed (rc=$dry_rc): $dry_out" >&2
      return 1
    fi
  fi

  local disruptive_units=()
  local u
  for u in "${PROTECTED_UNITS[@]}"; do
    # Catch lines like "stopping the following units: ... greetd.service" or "restarting the following units: ... sshd.service"
    if printf '%s\n' "$dry_out" | grep -E '(stopping|restarting) the following units:' | grep -qw "$u"; then
      disruptive_units+=("$u")
    fi
  done

  if [ "${#disruptive_units[@]}" -gt 0 ] && [ "$ALLOW_DISRUPTIVE" -ne 1 ]; then
    echo "error: dry-activate would stop/restart protected unit(s): ${disruptive_units[*]} (pass --allow-disruptive to override)" >&2
    return 1
  fi
  return 0
}

read_shadow_hash() {
  local want_user="$1" s_user s_hash _s_rest
  while IFS=: read -r s_user s_hash _s_rest; do
    if [ "$s_user" = "$want_user" ]; then
      printf '%s\n' "$s_hash"
      return 0
    fi
  done < /etc/shadow
  return 1
}

probe_live_health() {
  local failures=()
  # 1. /etc/shadow unlocked for TARGET_USER
  local shadow_ok=0
  if [ -r /etc/shadow ]; then
    local pw_field
    pw_field="$(read_shadow_hash "$TARGET_USER" || true)"
    case "$pw_field" in
      '$'*) [ "${#pw_field}" -ge 20 ] && shadow_ok=1 ;;
    esac
  fi
  if [ "$shadow_ok" -ne 1 ]; then
    failures+=("shadow:${TARGET_USER}:locked_or_unreadable")
  fi

  # 2. Active health of key daemons present in $GEN
  local svc
  for svc in onix-creds-agent.service aspen-vault.service greetd.service sshd.service; do
    if [ -e "$GEN/etc/systemd/system/$svc" ]; then
      if ! systemctl is-active --quiet "$svc"; then
        failures+=("unit:${svc}:inactive")
      fi
    fi
  done

  if [ "${#failures[@]}" -gt 0 ]; then
    printf 'health-probe-failed: %s\n' "${failures[*]}" >&2
    return 1
  fi
  return 0
}

do_live_switch_with_rollback() {
  local prev_gen=""
  if [ -e "$CURRENT_SYSTEM" ]; then
    prev_gen="$(readlink -f "$CURRENT_SYSTEM")"
  fi
  if [ -z "$prev_gen" ] || [ ! -x "$prev_gen/bin/switch-to-configuration" ]; then
    echo "error: cannot determine rollback target PREV_GEN from $CURRENT_SYSTEM ($prev_gen)" >&2
    return 1
  fi

  check_dry_activate_disruption

  local sw_rc=0
  "$GEN/bin/switch-to-configuration" test || sw_rc=$?
  if [ "$sw_rc" -eq 0 ] && probe_live_health; then
    return 0
  fi

  echo "WARNING: live-switch or post-switch health probe failed (switch_rc=$sw_rc); rolling back to $prev_gen" >&2
  "$prev_gen/bin/switch-to-configuration" test >&2 || true

  # If rolling back to a legacy pre-fix generation that wiped /etc/shadow, restore via user-password-<user>.service
  if [ -r /etc/shadow ]; then
    local rb_pw
    rb_pw="$(read_shadow_hash "$TARGET_USER" || true)"
    case "$rb_pw" in
      '$'*) ;;
      *)
        if systemctl list-unit-files "user-password-${TARGET_USER}.service" >/dev/null 2>&1; then
          systemctl restart "user-password-${TARGET_USER}.service" >&2 || true
        fi
        ;;
    esac
  fi
  return 1
}

# ---------------------------------------------------------------------------
# 6. One-shot boot-commit mode (grub-reboot + onixos-boot-commit readiness)
# ---------------------------------------------------------------------------
check_boot_commit_readiness() {
  if [ ! -e "$GEN/etc/systemd/system/onixos-boot-commit.service" ]; then
    echo "error: boot-commit mode requires $GEN/etc/systemd/system/onixos-boot-commit.service" >&2
    return 1
  fi
  if [ ! -x "$GEN/boot-commit" ]; then
    echo "error: boot-commit mode requires executable $GEN/boot-commit" >&2
    return 1
  fi
  return 0
}

do_boot_commit_stage() {
  check_boot_commit_readiness
  if [ "$MODE" = "dry-run" ]; then
    return 0
  fi
  if [ -z "$GRUB_REBOOT_BIN" ] || [ ! -x "$GRUB_REBOOT_BIN" ]; then
    echo "error: grub-reboot not found in PATH or /nix/store" >&2
    return 1
  fi
  "$GRUB_REBOOT_BIN" --boot-directory="$BOOT_DIR" "$ENTRY_ID"
}

# ---------------------------------------------------------------------------
# Execute mode
# ---------------------------------------------------------------------------
install_store_and_gc_root
stage_grub_dropins

BOOT_COMMIT_READY=false
if check_boot_commit_readiness >/dev/null 2>&1; then
  BOOT_COMMIT_READY=true
fi

case "$MODE" in
  dry-run)
    check_dry_activate_disruption
    "$PYTHON_BIN" - "$ADMISSION_JSON" "$MODE" "$ENTRY_ID" "$DROPIN_FILE" "$GC_ROOT_LINK" "$BOOT_COMMIT_READY" "${GRUB_CHECK_BIN:-}" <<'PYEOF'
import json, sys
adm_path, mode, entry_id, dropin, gc_root, bc_ready, grub_check = sys.argv[1:8]
adm = json.load(open(adm_path, "r", encoding="utf-8"))
report = {
    "schema": "onixos.deploy.v1",
    "mode": mode,
    "status": "DRY_RUN_PASS",
    "admission": adm,
    "planned": {
        "gc_root": gc_root,
        "grub_entry_id": entry_id,
        "grub_dropin_file": dropin,
        "grub_script_check_bin": grub_check or None,
        "grub_script_check_passed": bool(grub_check),
        "boot_commit_ready": bc_ready == "true",
        "dry_activate_protected_units_safe": True,
    },
}
print(json.dumps(report, indent=2, sort_keys=True))
PYEOF
    exit 0
    ;;
  live)
    do_live_switch_with_rollback
    "$PYTHON_BIN" - "$ADMISSION_JSON" "$MODE" "$ENTRY_ID" "$DROPIN_FILE" "$GC_ROOT_LINK" <<'PYEOF'
import json, sys
adm_path, mode, entry_id, dropin, gc_root = sys.argv[1:6]
adm = json.load(open(adm_path, "r", encoding="utf-8"))
print(json.dumps({
    "schema": "onixos.deploy.v1",
    "mode": mode,
    "status": "LIVE_DEPLOY_PASS",
    "admission": adm,
    "gc_root": gc_root,
    "grub_entry_id": entry_id,
    "grub_dropin_file": dropin,
}, indent=2, sort_keys=True))
PYEOF
    exit 0
    ;;
  boot-commit)
    do_boot_commit_stage
    "$PYTHON_BIN" - "$ADMISSION_JSON" "$MODE" "$ENTRY_ID" "$DROPIN_FILE" "$GC_ROOT_LINK" <<'PYEOF'
import json, sys
adm_path, mode, entry_id, dropin, gc_root = sys.argv[1:6]
adm = json.load(open(adm_path, "r", encoding="utf-8"))
print(json.dumps({
    "schema": "onixos.deploy.v1",
    "mode": mode,
    "status": "BOOT_COMMIT_STAGED",
    "admission": adm,
    "gc_root": gc_root,
    "grub_entry_id": entry_id,
    "grub_dropin_file": dropin,
    "next_boot_one_shot": True,
}, indent=2, sort_keys=True))
PYEOF
    exit 0
    ;;
esac
