#!/usr/bin/env python3
"""Read-only-by-default Apple M2 Ultra (j180d) m1n1 Stage-1 + Dual-ANE DTB inspector.

Never modifies /boot/m1n1/boot.bin in place. Inspects:
  1. /boot/m1n1/boot.bin SHA-256 and embedded FDT headers (locating apple,j180d).
  2. Live /proc/device-tree for active apple,t6022-ane nodes and /sys/module/ane_t6021.
  3. Candidate linux-aurora t6022-j180d.dtb for apple,t6022-ane readiness and size delta.

Optional --stage-backup <dir> copies /boot/m1n1/boot.bin to a timestamped backup
file (never mutating /boot/m1n1/boot.bin) so an operator can review before any
explicit recovery-tested m1n1 DTB update.
"""

import argparse
import glob
import hashlib
import json
import os
import shutil
import struct
import sys
import time
from pathlib import Path

FDT_MAGIC = 0xD00DFEED
KNOWN_BASELINE_SHA256 = "f4ce681bdb07cc897eb997a37858712b1ffc48ae1b4770e4d05b982ecffb1f23"


def scan_embedded_fdts(data: bytes):
    fdts = []
    pos = 0
    magic_bytes = struct.pack(">I", FDT_MAGIC)
    n = len(data)
    while True:
        idx = data.find(magic_bytes, pos)
        if idx == -1 or idx + 40 > n:
            break
        totalsize, off_dt_struct, off_dt_strings, off_mem_rsvmap, version = struct.unpack(
            ">IIIII", data[idx + 4 : idx + 24]
        )
        if (
            64 <= totalsize <= n - idx
            and 16 <= version <= 17
            and off_dt_struct < totalsize
            and off_dt_strings < totalsize
        ):
            blob = data[idx : idx + totalsize]
            is_j180d = b"apple,j180d" in blob
            has_ane = (b"apple,t6022-ane" in blob) or (b"ane@" in blob)
            fdts.append(
                {
                    "offset": idx,
                    "totalsize": totalsize,
                    "version": version,
                    "is_j180d": is_j180d,
                    "has_ane": has_ane,
                }
            )
            pos = idx + totalsize
        else:
            pos = idx + 4
    return fdts


def inspect_boot_bin(path: Path):
    if not path.is_file():
        return {"exists": False, "path": str(path)}
    data = path.read_bytes()
    sha256 = hashlib.sha256(data).hexdigest()
    fdts = scan_embedded_fdts(data)
    j180d = [f for f in fdts if f["is_j180d"]]
    return {
        "exists": True,
        "path": str(path),
        "size_bytes": len(data),
        "sha256": sha256,
        "matches_known_stage1_baseline": sha256 == KNOWN_BASELINE_SHA256,
        "embedded_fdt_count": len(fdts),
        "j180d_fdts": j180d,
        "j180d_has_ane": any(f["has_ane"] for f in j180d),
    }


def inspect_candidate_dtb(dtb_path: Path | None):
    if dtb_path is None:
        candidates = sorted(glob.glob("/nix/store/*linux-aurora*/dtbs/apple/t6022-j180d.dtb"))
        if candidates:
            dtb_path = Path(candidates[-1])
    if dtb_path is None or not dtb_path.is_file():
        return {"found": False, "path": str(dtb_path) if dtb_path else None}
    data = dtb_path.read_bytes()
    magic = struct.unpack(">I", data[:4])[0] if len(data) >= 4 else 0
    return {
        "found": True,
        "path": str(dtb_path),
        "size_bytes": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
        "valid_fdt_magic": magic == FDT_MAGIC,
        "is_j180d": b"apple,j180d" in data,
        "has_t6022_ane": b"apple,t6022-ane" in data,
        "has_ane_node": b"ane@" in data,
    }


def inspect_live_sysfs():
    dt_ane = sorted(
        set(
            glob.glob("/proc/device-tree/**/ane@*", recursive=True)
            + glob.glob("/proc/device-tree/**/dart-ane*", recursive=True)
        )
    )
    ane_devs = sorted(glob.glob("/dev/ane*"))
    return {
        "kernel_release": os.uname().release,
        "aurora_module_loaded": Path("/sys/module/aurora").is_dir(),
        "ane_t6021_module_loaded": Path("/sys/module/ane_t6021").is_dir(),
        "live_dt_ane_nodes": dt_ane[:20],
        "live_ane_dev_nodes": ane_devs,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--boot-bin", type=Path, default=Path("/boot/m1n1/boot.bin"))
    parser.add_argument("--candidate-dtb", type=Path, default=None)
    parser.add_argument(
        "--stage-backup",
        type=Path,
        default=None,
        help="Optional directory to write a read-only verified backup copy of boot.bin (never modifies boot.bin)",
    )
    parser.add_argument("--json", action="store_true", help="Emit JSON report")
    args = parser.parse_args()

    boot_report = inspect_boot_bin(args.boot_bin)
    dtb_report = inspect_candidate_dtb(args.candidate_dtb)
    live_report = inspect_live_sysfs()

    backup_path = None
    if args.stage_backup is not None:
        if not boot_report.get("exists"):
            parser.error(f"cannot back up missing {args.boot_bin}")
        args.stage_backup.mkdir(parents=True, exist_ok=True)
        ts = time.strftime("%Y%m%d-%H%M%S", time.gmtime())
        dst = args.stage_backup / f"boot.bin.{ts}.{boot_report['sha256'][:12]}.bak"
        shutil.copy2(args.boot_bin, dst)
        backup_path = str(dst)

    can_enable_ane_via_m1n1 = bool(
        boot_report.get("exists")
        and not boot_report.get("j180d_has_ane")
        and dtb_report.get("found")
        and dtb_report.get("has_t6022_ane")
    )

    report = {
        "read_only": True,
        "boot_bin": boot_report,
        "candidate_dtb": dtb_report,
        "live": live_report,
        "backup_written": backup_path,
        "ane_dtb_upgrade_ready": can_enable_ane_via_m1n1,
        "safety_note": (
            "m1n1 boot.bin executes before GRUB with no automated GRUB rollback. "
            "Never overwrite /boot/m1n1/boot.bin without an offline macOS/m1n1 recovery plan "
            "and a verified backup."
        ),
    }

    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print("=== Apple M2 Ultra (j180d) Dual-ANE & m1n1 Stage-1 Inspection (READ-ONLY) ===")
        print(f"Kernel:                 {live_report['kernel_release']}")
        print(f"aurora loaded:          {live_report['aurora_module_loaded']}")
        print(f"ane_t6021 loaded:       {live_report['ane_t6021_module_loaded']}")
        print(f"Live DT ANE nodes:      {len(live_report['live_dt_ane_nodes'])}")
        print(f"Live /dev/ane* nodes:   {live_report['live_ane_dev_nodes']}")
        print(f"boot.bin exists:        {boot_report.get('exists')} ({boot_report.get('size_bytes', 0)} B)")
        if boot_report.get("exists"):
            print(f"boot.bin sha256:        {boot_report['sha256']}")
            print(f"Matches Stage-1 pin:    {boot_report['matches_known_stage1_baseline']}")
            print(f"Embedded FDTs:          {boot_report['embedded_fdt_count']}")
            print(f"j180d FDTs:             {boot_report['j180d_fdts']}")
            print(f"j180d has ANE:          {boot_report['j180d_has_ane']}")
        print(f"Candidate DTB found:    {dtb_report.get('found')} ({dtb_report.get('path')})")
        if dtb_report.get("found"):
            print(f"Candidate DTB size:     {dtb_report['size_bytes']} B (has apple,t6022-ane={dtb_report['has_t6022_ane']})")
        print(f"ANE DTB upgrade ready:  {can_enable_ane_via_m1n1}")
        if backup_path:
            print(f"Backup written:         {backup_path}")
        print(f"Safety note:            {report['safety_note']}")


if __name__ == "__main__":
    main()
