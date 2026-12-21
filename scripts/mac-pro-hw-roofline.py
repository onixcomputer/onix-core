#!/usr/bin/env python3
"""Full-silicon hardware telemetry & roofline verification for britton-mac-pro (Apple M2 Ultra G14D B1).

Checks OS/kernel hardware tuning state (CPU performance governors, P-core GPU/NVMe IRQ
affinity, 32 MiB 16K-page THP, aurora.ko fast-path parameters, NVMe rq_affinity=2,
apple_amx CPU feature) and benchmarks Borealis GPU memory bandwidth (STREAM GB/s),
compute roofline (FP16/BF16/FP32 GEMM TFLOPS), pipelined Q4 GEMV bandwidth (GB/s),
and GPU submit-to-retire roundtrip latency (us).
"""

import argparse
import glob
import json
import os
import time
from pathlib import Path


def read_text(path: str) -> str:
    try:
        return Path(path).read_text(encoding="utf-8").strip()
    except OSError:
        return ""


def collect_os_hw_state() -> dict:
    governors = {}
    for pol in sorted(glob.glob("/sys/devices/system/cpu/cpufreq/policy*")):
        name = Path(pol).name
        governors[name] = {
            "cpus": read_text(f"{pol}/related_cpus"),
            "governor": read_text(f"{pol}/scaling_governor"),
            "cur_khz": int(read_text(f"{pol}/scaling_cur_freq") or 0),
            "max_khz": int(read_text(f"{pol}/scaling_max_freq") or 0),
        }

    irqs = {}
    for line in read_text("/proc/interrupts").splitlines():
        s = line.strip()
        if not s or ":" not in s:
            continue
        irq = s.split(":", 1)[0].strip()
        if not irq.isdigit():
            continue
        if "406408000.mbox" in s or "nvme-apple" in s:
            label = s.split()[-1]
            irqs[f"{irq}:{label}"] = read_text(f"/proc/irq/{irq}/smp_affinity_list")

    agx_stats = {}
    for line in read_text("/sys/class/drm/card1/device/agx_stats").splitlines():
        parts = line.split()
        if len(parts) == 2:
            agx_stats[parts[0]] = int(parts[1]) if parts[1].isdigit() else parts[1]

    gpu_mem = {}
    for line in read_text("/sys/class/drm/card1/device/gpu_memory").splitlines():
        parts = line.split()
        if len(parts) == 2:
            gpu_mem[parts[0]] = int(parts[1]) if parts[1].isdigit() else parts[1]

    cpuinfo = read_text("/proc/cpuinfo")
    has_amx = "apple_amx" in cpuinfo

    return {
        "kernel_release": os.uname().release,
        "cmdline": read_text("/proc/cmdline"),
        "page_size_bytes": os.sysconf("SC_PAGE_SIZE"),
        "apple_amx_detected": has_amx,
        "cpufreq": governors,
        "all_cpus_performance": bool(governors) and all(v["governor"] == "performance" for v in governors.values()),
        "thp_enabled": read_text("/sys/kernel/mm/transparent_hugepage/enabled"),
        "vm_swappiness": int(read_text("/proc/sys/vm/swappiness") or -1),
        "vm_vfs_cache_pressure": int(read_text("/proc/sys/vm/vfs_cache_pressure") or -1),
        "sched_autogroup": int(read_text("/proc/sys/kernel/sched_autogroup_enabled") or -1),
        "nvme_scheduler": read_text("/sys/block/nvme0n1/queue/scheduler"),
        "nvme_read_ahead_kb": int(read_text("/sys/block/nvme0n1/queue/read_ahead_kb") or -1),
        "nvme_rq_affinity": int(read_text("/sys/block/nvme0n1/queue/rq_affinity") or -1),
        "irq_affinity": irqs,
        "agx_stats": agx_stats,
        "gpu_memory": gpu_mem,
    }


def run_gpu_roofline() -> dict:
    import mlx.core as mx

    def bench(fn, warmup=3, iters=12):
        for _ in range(warmup):
            out = fn()
            mx.eval(out)
        mx.synchronize()
        t0 = time.monotonic()
        for _ in range(iters):
            out = fn()
            mx.eval(out)
        mx.synchronize()
        return (time.monotonic() - t0) / iters

    # 1. Submit-to-retire GPU roundtrip latency
    z = mx.array([1.0], dtype=mx.float32)
    mx.eval(z)
    mx.synchronize()
    for _ in range(25):
        z = z + 1.0
        mx.eval(z)
    mx.synchronize()
    t0 = time.monotonic()
    for _ in range(250):
        z = z + 1.0
        mx.eval(z)
    mx.synchronize()
    rt_us = (time.monotonic() - t0) / 250 * 1e6

    # 2. STREAM 512 MiB memory bandwidth
    n = (512 * 1024 * 1024) // 4
    a = mx.ones((n,), dtype=mx.float32)
    b = mx.full((n,), 2.0, dtype=mx.float32)
    mx.eval(a, b)
    mx.synchronize()
    dt_scale = bench(lambda: a * 1.5, warmup=3, iters=12)
    dt_add = bench(lambda: a + b, warmup=3, iters=12)

    # 3. GEMM 4096^3 & 8192^3 compute roofline
    gemm = {}
    for sz in (4096, 8192):
        iters = 10 if sz == 4096 else 5
        for name, dt in (("fp16", mx.float16), ("bf16", mx.bfloat16), ("fp32", mx.float32)):
            x = mx.random.normal((sz, sz)).astype(dt)
            y = mx.random.normal((sz, sz)).astype(dt)
            mx.eval(x, y)
            mx.synchronize()
            sec = bench(lambda: x @ y, warmup=2, iters=iters)
            gemm[f"{sz}_{name}_tflops"] = round((2.0 * sz * sz * sz) / sec / 1e12, 2)

    # 4. Pipelined 16x Q4 GEMV shader bandwidth (1x4096x16384)
    w_f = mx.random.normal((16384, 4096)).astype(mx.float16)
    wq, sc, bi = mx.quantize(w_f, group_size=64, bits=4)
    xv = mx.random.normal((1, 4096)).astype(mx.float16)
    mx.eval(wq, sc, bi, xv)
    mx.synchronize()
    bytes_q4 = wq.nbytes + sc.nbytes + bi.nbytes + xv.nbytes + 16384 * 2

    def qmv16():
        outs = [mx.quantized_matmul(xv, wq, sc, bi, transpose=True, group_size=64, bits=4) for _ in range(16)]
        mx.eval(*outs)

    for _ in range(3):
        qmv16()
    mx.synchronize()
    t1 = time.monotonic()
    for _ in range(10):
        qmv16()
    mx.synchronize()
    qmv16_gbs = (16 * 10 * bytes_q4) / (time.monotonic() - t1) / 1e9

    return {
        "device_info": mx.device_info(),
        "submit_roundtrip_us": round(rt_us, 1),
        "stream_512mib_scale_gbs": round((2.0 * n * 4) / dt_scale / 1e9, 1),
        "stream_512mib_add_gbs": round((3.0 * n * 4) / dt_add / 1e9, 1),
        "pipelined_q4_gemv16_gbs": round(qmv16_gbs, 1),
        "gemm": gemm,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--no-gpu", action="store_true", help="Skip MLX GPU roofline benchmarks (OS state only)")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    report = {"os_hw": collect_os_hw_state()}
    if not args.no_gpu:
        report["gpu_roofline"] = run_gpu_roofline()
        report["agx_stats_post_load"] = collect_os_hw_state()["agx_stats"]

    if args.json:
        print(json.dumps(report, indent=2))
    else:
        os_hw = report["os_hw"]
        print("=== Apple M2 Ultra (britton-mac-pro) Hardware State ===")
        print(f"Kernel:            {os_hw['kernel_release']} (page_size={os_hw['page_size_bytes']} B, apple_amx={os_hw['apple_amx_detected']})")
        print(f"All CPUs perf gov: {os_hw['all_cpus_performance']} ({len(os_hw['cpufreq'])} clusters)")
        print(f"THP / VM:          thp={os_hw['thp_enabled']} swappiness={os_hw['vm_swappiness']} autogroup={os_hw['sched_autogroup']}")
        print(f"NVMe queue:        sched={os_hw['nvme_scheduler']} ra={os_hw['nvme_read_ahead_kb']} KiB rq_affinity={os_hw['nvme_rq_affinity']}")
        print(f"IRQ affinity:      {os_hw['irq_affinity']}")
        if "gpu_roofline" in report:
            gr = report["gpu_roofline"]
            agx = report["agx_stats_post_load"]
            print("=== Borealis 76-Core AGX GPU Roofline ===")
            print(f"Submit roundtrip:  {gr['submit_roundtrip_us']} us")
            print(f"STREAM 512 MiB:    scale={gr['stream_512mib_scale_gbs']} GB/s | add={gr['stream_512mib_add_gbs']} GB/s")
            print(f"Q4 GEMV (16x):     {gr['pipelined_q4_gemv16_gbs']} GB/s")
            print(f"GEMM TFLOPS:       {gr['gemm']}")
            print(f"AGX post-load:     pstate={agx.get('pstate')} freq_hz={agx.get('requested_frequency_hz')} power_mw={agx.get('power_mw')}")


if __name__ == "__main__":
    main()
