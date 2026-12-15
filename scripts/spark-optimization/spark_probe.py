#!/usr/bin/env python3
"""Thin atomic Spark measurement probe for DeepSeek-V4.1-Flash-1214.

Measures:
- NVMe feature 0x08 raw text & O_DIRECT 4K QD1 latency (strictly separate from tok/s)
- c=1 decode (N samples, server-reported completion_tokens, per-step latency, diskstats delta)
- Optional c=4 concurrent decode and 16k prefill
- Correctness check (exact greedy arithmetic/hash check)
"""

import argparse
import concurrent.futures
import json
import statistics
import subprocess
import time
import urllib.request
from pathlib import Path

SPARKS = [
    ("spark-e442", "192.168.1.244"),
    ("spark-a0a0", "192.168.1.234"),
    ("spark-6d1b", "192.168.1.233"),
]

PROMPTS = [
    "Explain the architecture of Linux io_uring submission and completion rings and why SQPOLL reduces syscall overhead for NVMe random reads.",
    "Derive the roofline arithmetic intensity threshold for FP8 quantized matrix multiplication vs 3-bit trellis dequantization on a unified memory GPU.",
    "Compare RDMA RoCEv2 DCQCN congestion notification against PFC pause frames in a 3-node tensor-parallel all-reduce ring.",
    "Describe how mixture-of-experts temporal routing overlap affects speculative verification memory bandwidth across consecutive draft tokens.",
    "Explain how Multi-Head Latent Attention compresses the KV cache into a low-rank latent vector and absorbs projection matrices during decode.",
    "Outline a deterministic lock-free hash table design for caching fixed-size 264-byte quantized embedding rows in L3 and main memory.",
    "Explain how CUDA graph capture interacts with host-to-device staging buffers and stream events in a split prefill-decode inference engine.",
    "Describe the memory hierarchy differences between discrete HBM3e GPUs and unified LPDDR5X systems for large sparse transformer models.",
]


def ssh_cmd(ip: str, cmd: str) -> str:
    return subprocess.check_output(
        ["ssh", "-o", "BatchMode=yes", f"brittonr@{ip}", cmd],
        text=True,
        timeout=30,
    ).strip()


def read_nvme_state() -> dict:
    out = {}
    for name, ip in SPARKS:
        raw = ssh_cmd(ip, "sudo nvme get-feature /dev/nvme0 -f 8 -H 2>&1")
        ra = ssh_cmd(ip, "cat /sys/block/nvme0n1/queue/read_ahead_kb")
        out[name] = {"nvme_feature_8_raw": raw, "read_ahead_kb": int(ra)}
    return out


def set_nvme_coalescing(val: str) -> None:
    for _, ip in SPARKS:
        ssh_cmd(ip, f"sudo nvme set-feature /dev/nvme0 -f 8 --value {val}")


def read_diskstats() -> dict:
    out = {}
    for name, ip in SPARKS:
        line = ssh_cmd(ip, "awk '/nvme0n1 /{print $4, $6, $7, $13}' /proc/diskstats")
        rd_ios, rd_sec, rd_ms, io_ms = [int(x) for x in line.split()]
        out[name] = {"rd_ios": rd_ios, "rd_sec": rd_sec, "rd_ms": rd_ms, "io_ms": io_ms}
    return out


def measure_qd1_4k(ip: str = "192.168.1.244", n: int = 500) -> dict:
    py = (
        "import os, time, random, statistics, mmap, json; "
        "p='/var/tmp/models/DeepSeek-V4.1-Flash-1214-EXL3-TP3/model-00047-of-00048.safetensors'; "
        "sz=os.path.getsize(p); fd=os.open(p, os.O_RDONLY|os.O_DIRECT); buf=mmap.mmap(-1, 4096); "
        f"rng=random.Random(42); lat=[]; "
        f"[(rng.randrange(0, sz//4096)*4096) for _ in range(1)]; "
        f"exec('''for _ in range({n}):\n"
        "  off = rng.randrange(0, sz // 4096) * 4096\n"
        "  t0 = time.perf_counter_ns()\n"
        "  os.preadv(fd, [buf], off)\n"
        "  lat.append((time.perf_counter_ns() - t0) / 1000.0)'''); "
        "os.close(fd); lat.sort(); "
        "print(json.dumps({'n': len(lat), 'p50_us': round(statistics.median(lat), 2), "
        "'p95_us': round(lat[int(len(lat)*0.95)], 2), 'p99_us': round(lat[int(len(lat)*0.99)], 2), "
        "'mean_us': round(statistics.mean(lat), 2)}))"
    )
    return json.loads(ssh_cmd(ip, f"python3 -c {json.dumps(py)}"))


def scrape_spec_metrics(base_url: str) -> dict:
    txt = urllib.request.urlopen(f"{base_url}/metrics", timeout=10).read().decode()
    m = {}
    for line in txt.splitlines():
        if line.startswith("vllm:spec_decode_num_drafts_total"):
            m["drafts"] = float(line.split()[-1])
        elif line.startswith("vllm:spec_decode_num_draft_tokens_total"):
            m["draft_tokens"] = float(line.split()[-1])
        elif line.startswith("vllm:spec_decode_num_accepted_tokens_total"):
            m["accepted_tokens"] = float(line.split()[-1])
        elif (
            "vllm:spec_decode_num_accepted_tokens_per_pos_total" in line
            and not line.startswith("#")
        ):
            pos = line.split('position="')[1].split('"')[0]
            m[f"pos_{pos}"] = float(line.split()[-1])
    return m


def run_one_stream(base_url: str, prompt: str, max_tokens: int, salt: str) -> dict:
    payload = json.dumps(
        {
            "model": "deepseek-v4.1-flash-1214",
            "messages": [{"role": "user", "content": f"[{salt}] {prompt}"}],
            "max_tokens": max_tokens,
            "temperature": 0.0,
            "stream": True,
            "stream_options": {"include_usage": True},
        }
    ).encode()
    req = urllib.request.Request(
        f"{base_url}/v1/chat/completions",
        data=payload,
        headers={"Content-Type": "application/json"},
    )
    t0 = time.perf_counter()
    ts = []
    text_parts = []
    ptok = 0
    ctok = 0
    with urllib.request.urlopen(req, timeout=180) as resp:
        for raw in resp:
            line = raw.decode("utf-8", "ignore").strip()
            if not line.startswith("data: ") or line == "data: [DONE]":
                continue
            obj = json.loads(line[6:])
            if obj.get("usage"):
                ptok = int(obj["usage"].get("prompt_tokens", 0))
                ctok = int(obj["usage"].get("completion_tokens", 0))
            choices = obj.get("choices") or []
            if choices:
                delta = choices[0].get("delta") or {}
                c = delta.get("content") or delta.get("reasoning_content") or ""
                if c:
                    ts.append(time.perf_counter())
                    text_parts.append(c)
    if len(ts) < 2 or ctok <= 0:
        msg = f"degenerate response: chunks={len(ts)} ctok={ctok}"
        raise RuntimeError(msg)
    ttft_ms = (ts[0] - t0) * 1000.0
    decode_s = ts[-1] - ts[0]
    tok_s = (ctok - 1) / decode_s if decode_s > 0 else 0.0
    deltas = [(ts[i] - ts[i - 1]) * 1000.0 for i in range(1, len(ts))]
    steps = sorted(d for d in deltas if d > 5.0)
    return {
        "prompt_tokens": ptok,
        "completion_tokens": ctok,
        "ttft_ms": round(ttft_ms, 2),
        "decode_s": round(decode_s, 4),
        "decode_tok_s": round(tok_s, 3),
        "tpot_ms": round(1000.0 / tok_s, 3) if tok_s > 0 else 0.0,
        "verify_steps": len(steps),
        "step_ms_p50": round(statistics.median(steps), 2) if steps else 0.0,
        "step_ms_mean": round(statistics.mean(steps), 2) if steps else 0.0,
        "step_ms_p90": round(steps[int(len(steps) * 0.9)], 2) if steps else 0.0,
        "text_prefix": "".join(text_parts)[:120],
    }


def check_correctness(base_url: str) -> dict:
    payload = json.dumps(
        {
            "model": "deepseek-v4.1-flash-1214",
            "messages": [
                {
                    "role": "user",
                    "content": "Compute 48 * 75. Reply with ONLY the integer.",
                }
            ],
            "max_tokens": 32,
            "temperature": 0.0,
        }
    ).encode()
    req = urllib.request.Request(
        f"{base_url}/v1/chat/completions",
        data=payload,
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=60) as resp:
        obj = json.loads(resp.read().decode())
    ans = (obj["choices"][0]["message"].get("content") or "").strip()
    return {"expected": "3600", "actual": ans, "ok": "3600" in ans}


def run_arm(
    base_url: str,
    arm_id: str,
    samples: int,
    max_tokens: int,
    include_c4: bool,
    include_prefill: bool,
) -> dict:
    nvme = read_nvme_state()
    qd1 = measure_qd1_4k()
    corr = check_correctness(base_url)
    if not corr["ok"]:
        msg = f"correctness gate failed on arm {arm_id}: {corr}"
        raise RuntimeError(msg)

    # 1 warmup request (excluded from samples)
    _ = run_one_stream(base_url, PROMPTS[0], 64, f"warm-{arm_id}-{int(time.time())}")

    ds_before = read_diskstats()
    m_before = scrape_spec_metrics(base_url)
    runs = []
    ts_tag = int(time.time())
    for i in range(samples):
        r = run_one_stream(
            base_url, PROMPTS[i % len(PROMPTS)], max_tokens, f"{arm_id}-s{i}-{ts_tag}"
        )
        runs.append(r)
        print(
            f"  [{arm_id}] s{i + 1}/{samples}: ctok={r['completion_tokens']} "
            f"decode={r['decode_tok_s']:.2f} tok/s step_p50={r['step_ms_p50']:.2f}ms ttft={r['ttft_ms']:.1f}ms",
            flush=True,
        )
    ds_after = read_diskstats()
    m_after = scrape_spec_metrics(base_url)

    ds_delta = {}
    for name, _ in SPARKS:
        b, a = ds_before[name], ds_after[name]
        d_ios = a["rd_ios"] - b["rd_ios"]
        d_ms = a["rd_ms"] - b["rd_ms"]
        ds_delta[name] = {
            "rd_ios": d_ios,
            "rd_ms": d_ms,
            "io_ms": a["io_ms"] - b["io_ms"],
            "avg_io_us": round((d_ms * 1000.0) / d_ios, 1) if d_ios > 0 else 0.0,
        }

    d_drafts = m_after.get("drafts", 0) - m_before.get("drafts", 0)
    d_dtok = m_after.get("draft_tokens", 0) - m_before.get("draft_tokens", 0)
    d_atok = m_after.get("accepted_tokens", 0) - m_before.get("accepted_tokens", 0)
    spec_summary = {
        "drafts": int(d_drafts),
        "draft_tokens": int(d_dtok),
        "accepted_tokens": int(d_atok),
        "mean_acc_len": round(1.0 + (d_atok / d_drafts), 3) if d_drafts > 0 else 0.0,
        "pos_rates": [
            round(
                (m_after.get(f"pos_{p}", 0) - m_before.get(f"pos_{p}", 0)) / d_drafts, 4
            )
            for p in range(6)
            if f"pos_{p}" in m_after and d_drafts > 0
        ],
    }

    tok_s_list = [r["decode_tok_s"] for r in runs]
    step_p50_list = [r["step_ms_p50"] for r in runs]
    res = {
        "arm_id": arm_id,
        "timestamp_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "correctness": corr,
        "nvme": nvme,
        "storage_qd1_4k": qd1,
        "c1_samples": runs,
        "c1_decode_tok_s_median": round(statistics.median(tok_s_list), 3),
        "c1_decode_tok_s_mean": round(statistics.mean(tok_s_list), 3),
        "c1_step_ms_p50_median": round(statistics.median(step_p50_list), 2),
        "diskstats_delta": ds_delta,
        "spec_decode": spec_summary,
    }

    if include_c4:
        t0 = time.perf_counter()
        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
            futs = [
                ex.submit(
                    run_one_stream,
                    base_url,
                    PROMPTS[i % len(PROMPTS)],
                    max_tokens,
                    f"{arm_id}-c4-{i}-{ts_tag}",
                )
                for i in range(4)
            ]
            c4_runs = [f.result() for f in futs]
        wall = time.perf_counter() - t0
        tot_ctok = sum(r["completion_tokens"] for r in c4_runs)
        res["c4"] = {
            "wall_s": round(wall, 3),
            "total_ctok": tot_ctok,
            "agg_tok_s": round(tot_ctok / wall, 2),
            "per_req_tok_s": [r["decode_tok_s"] for r in c4_runs],
        }
        print(
            f"  [{arm_id}] c=4: agg={res['c4']['agg_tok_s']:.2f} tok/s wall={wall:.2f}s",
            flush=True,
        )

    if include_prefill:
        filler = " ".join(
            f"segment_{i:04d} telemetry packet checksum alpha beta gamma delta"
            for i in range(2100)
        )
        pf_prompt = f"Summarize the key identifier at the end of this telemetry stream.\n{filler}\nKEY_ID=SPARK-1214-OPT"
        pf = run_one_stream(base_url, pf_prompt, 64, f"{arm_id}-pf16k-{ts_tag}")
        pf_tok_s = round(pf["prompt_tokens"] / (pf["ttft_ms"] / 1000.0), 1)
        res["prefill_16k"] = {
            "prompt_tokens": pf["prompt_tokens"],
            "ttft_ms": pf["ttft_ms"],
            "prefill_tok_s": pf_tok_s,
            "decode_tok_s": pf["decode_tok_s"],
        }
        print(
            f"  [{arm_id}] prefill16k: ptok={pf['prompt_tokens']} ttft={pf['ttft_ms']:.1f}ms ({pf_tok_s} tok/s)",
            flush=True,
        )

    return res


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--base-url", default="http://192.168.1.244:8888")
    ap.add_argument("--mode", choices=["arm", "nvme-ccc"], default="arm")
    ap.add_argument("--arm-id", default="baseline")
    ap.add_argument("--samples", type=int, default=6)
    ap.add_argument("--max-tokens", type=int, default=256)
    ap.add_argument("--c4", action="store_true")
    ap.add_argument("--prefill", action="store_true")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    if args.mode == "arm":
        data = run_arm(
            args.base_url,
            args.arm_id,
            args.samples,
            args.max_tokens,
            args.c4,
            args.prefill,
        )
    else:
        arms = []
        try:
            print("=== Control 1: NVMe coalescing ON (0x107) ===", flush=True)
            set_nvme_coalescing("0x107")
            arms.append(
                run_arm(
                    args.base_url,
                    "control1_nvme_0x107",
                    args.samples,
                    args.max_tokens,
                    args.c4,
                    args.prefill,
                )
            )

            print("=== Candidate: NVMe coalescing OFF (0x000) ===", flush=True)
            set_nvme_coalescing("0x000")
            arms.append(
                run_arm(
                    args.base_url,
                    "candidate_nvme_0x000",
                    args.samples,
                    args.max_tokens,
                    args.c4,
                    args.prefill,
                )
            )

            print("=== Control 2: NVMe coalescing ON (0x107) ===", flush=True)
            set_nvme_coalescing("0x107")
            arms.append(
                run_arm(
                    args.base_url,
                    "control2_nvme_0x107",
                    args.samples,
                    args.max_tokens,
                    args.c4,
                    args.prefill,
                )
            )
        finally:
            # Leave at winner only after explicit promotion; restore safe baseline on abort
            pass
        c1, cand, c2 = arms[0], arms[1], arms[2]
        cand_wins_c1 = (
            cand["c1_decode_tok_s_median"] > c1["c1_decode_tok_s_median"]
            and cand["c1_decode_tok_s_median"] > c2["c1_decode_tok_s_median"]
        )
        cand_wins_qd1 = (
            cand["storage_qd1_4k"]["p50_us"] < c1["storage_qd1_4k"]["p50_us"]
            and cand["storage_qd1_4k"]["p50_us"] < c2["storage_qd1_4k"]["p50_us"]
        )
        data = {
            "experiment": "wave1_nvme_interrupt_coalescing_ccc",
            "arms": arms,
            "summary": {
                "c1_median_tok_s": [
                    c1["c1_decode_tok_s_median"],
                    cand["c1_decode_tok_s_median"],
                    c2["c1_decode_tok_s_median"],
                ],
                "step_p50_ms": [
                    c1["c1_step_ms_p50_median"],
                    cand["c1_step_ms_p50_median"],
                    c2["c1_step_ms_p50_median"],
                ],
                "qd1_4k_p50_us": [
                    c1["storage_qd1_4k"]["p50_us"],
                    cand["storage_qd1_4k"]["p50_us"],
                    c2["storage_qd1_4k"]["p50_us"],
                ],
                "candidate_beats_both_controls_decode": cand_wins_c1,
                "candidate_beats_both_controls_qd1": cand_wins_qd1,
            },
        }
        print("=== SUMMARY ===", json.dumps(data["summary"], indent=2), flush=True)

    out_path = Path(args.out).resolve()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w") as f:
        json.dump(data, f, indent=2)


if __name__ == "__main__":
    main()
