#!/usr/bin/env python3
"""Explicit read-only CPU config probe of an already-running pinned container.

This is not an inference client or launcher. The local wrapper streams this file
into docker exec's stdin; it never copies files onto a Spark. Run only when
requested, after integration. Every rank is fingerprinted against the receipt.
"""

from __future__ import annotations

import argparse
import base64
import importlib.metadata
import json
import os
import shlex
import shutil
import stat
import subprocess
import sys
from pathlib import Path


def remote_probe(expected: dict) -> int:
    """Instantiate actual installed config classes, not an engine or a model."""
    sys.dont_write_bytecode = True

    def audit(event: str, args: tuple) -> None:
        if event == "subprocess.Popen":
            # ctypes queries the installed linker cache while importing Torch.
            if isinstance(args[1], (list, tuple)) and tuple(args[1]) == (
                "/sbin/ldconfig",
                "-p",
            ):
                return
            msg = f"CPU read-only probe forbids child executable: {args[0]}"
            raise RuntimeError(msg)
        if event in {"socket.connect", "socket.bind", "os.system"}:
            msg = f"CPU read-only probe forbids {event}"
            raise RuntimeError(msg)
        if event == "open":
            # Discard-only writes do not mutate a file or a device's state.
            if args[0] == os.devnull:
                device = Path(os.devnull).stat()
                if stat.S_ISCHR(device.st_mode) and device.st_rdev == os.makedev(1, 3):
                    return
            mode, flags = args[1], args[2]
            if (isinstance(mode, str) and any(c in mode for c in "wax+")) or (
                isinstance(flags, int)
                and flags & (os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_TRUNC)
            ):
                msg = f"CPU read-only probe forbids file writes: {args[0]}"
                raise RuntimeError(msg)
        if event in {"os.mkdir", "os.remove", "os.rename", "os.rmdir", "os.chmod"}:
            msg = f"CPU read-only probe forbids {event}"
            raise RuntimeError(msg)

    sys.addaudithook(audit)
    root = Path(importlib.metadata.distribution("vllm").locate_file("vllm"))
    if importlib.metadata.version("vllm") != expected["version"]:
        msg = "Installed vLLM version differs from inspection receipt"
        raise ValueError(msg)
    config_path = Path(expected["model_config"]["path"])
    contents = globals().get("_preflight_contents")
    if not isinstance(contents, dict):
        msg = "BLAKE3-verified source bytes must accompany the CPU probe"
        raise TypeError(msg)

    def verify_loaded_files() -> None:
        for relative in expected["source_blake3"]:
            if (root / relative).read_bytes() != base64.b64decode(
                contents[relative], validate=True
            ):
                msg = f"Effective source changed since BLAKE3 preflight: {relative}"
                raise ValueError(msg)
        if config_path.read_bytes() != base64.b64decode(
            contents["@model_config"], validate=True
        ):
            msg = "Model config changed since BLAKE3 preflight"
            raise ValueError(msg)

    verify_loaded_files()

    import torch

    def forbidden_cuda_init(*args: object, **kwargs: object) -> None:
        msg = "CPU probe must not initialize CUDA"
        raise RuntimeError(msg)

    # Fail closed if any config path unexpectedly attempts device allocation.
    # This changes no config validators and is scoped to this disposable process.
    torch.cuda._lazy_init = forbidden_cuda_init  # noqa: SLF001 -- inspected allocation barrier
    from vllm.config import (
        CompilationConfig,
        ModelConfig,
        ParallelConfig,
        SpeculativeConfig,
    )

    parallel = ParallelConfig(tensor_parallel_size=3, distributed_executor_backend="mp")
    results = []
    for tokens in (1, 2, 3):
        target = ModelConfig(
            model=str(config_path.parent),
            max_model_len=1048576,
            skip_tokenizer_init=True,
            trust_remote_code=False,
        )
        speculative = SpeculativeConfig(
            method="dspark",
            num_speculative_tokens=tokens,
            draft_sample_method="probabilistic",
            rejection_sample_method="block",
            enable_adaptive_verification=False,
            target_model_config=target,
            target_parallel_config=parallel,
        )
        draft = speculative.draft_model_config
        rows = []
        for seqs in (4, 8, 32):
            sizes = sorted(
                {n * k for n in range(1, seqs + 1) for k in (tokens, tokens + 1)}
            )
            compilation = CompilationConfig(
                cudagraph_mode="FULL_AND_PIECEWISE",
                cudagraph_capture_sizes=sizes,
            )
            if list(compilation.cudagraph_capture_sizes) != sizes:
                msg = "Actual CompilationConfig changed requested graph sizes"
                raise ValueError(msg)
            rows.append({"max_num_seqs": seqs, "capture_sizes": sizes})
        results.append(
            {
                "num_speculative_tokens": speculative.num_speculative_tokens,
                "draft_n_predict": getattr(draft.hf_config, "n_predict", None),
                "draft_architectures": draft.architectures,
                "parallel_drafting": speculative.parallel_drafting,
                "graph_configs": rows,
            }
        )
    if torch.cuda.is_initialized():
        msg = "Unexpected CUDA initialization"
        raise RuntimeError(msg)
    verify_loaded_files()
    print(
        json.dumps(
            {
                "status": "cpu_config_instantiation_passed",
                "host": expected["host"],
                "version": expected["version"],
                "results": results,
                "limits": "No engine/model construction, GPU launch, CUDA graph capture, inference, performance, or candidate application verified. BLAKE3 byte preflight and before/after byte comparisons cover receipt-listed files, not transitive imports. Concurrent edits during config loading are not transactionally excluded (TOCTOU).",
            },
            sort_keys=True,
        )
    )
    return 0


def preflight(ssh_args: list[str], expected: dict) -> dict:
    """Fingerprint bounded effective bytes locally; no remote hash binary needed."""
    executable = shutil.which("b3sum")
    if executable is None:
        msg = "Local b3sum is required for pinned-runtime BLAKE3 identity verification"
        raise ValueError(msg)
    inspect = subprocess.run(
        [
            *ssh_args,
            shlex.join(
                [
                    "sudo",
                    "-n",
                    "docker",
                    "inspect",
                    "--format",
                    "{{json .Id}} {{json .Image}} {{json .State.Running}}",
                    expected["container_id"],
                ]
            ),
        ],
        capture_output=True,
        text=True,
        check=True,
        timeout=30,
    )
    wanted = f"{json.dumps(expected['container_id'])} {json.dumps(expected['image_id'])} true"
    if inspect.stdout.strip() != wanted:
        msg = "Container identity/image/running state differs from receipt"
        raise ValueError(msg)
    scope = list(expected["source_blake3"])
    code = """import base64,importlib.metadata,json,sys
from pathlib import Path
record=json.loads(sys.argv[1])
root=Path(importlib.metadata.distribution("vllm").locate_file("vllm"))
if importlib.metadata.version("vllm") != record["version"]:
    raise ValueError("Runtime version differs from receipt")
paths={name:root/name for name in record["source_blake3"]}
paths["@model_config"]=Path(record["model_config"]["path"])
payload={}
total=0
for name,path in paths.items():
    with path.open("rb") as handle:
        data=handle.read(2097153)
    total+=len(data)
    if len(data)>2097152 or total>8388608:
        raise ValueError("Pinned source/config scope exceeds 2MiB/file or 8MiB total")
    payload[name]=base64.b64encode(data).decode()
print(json.dumps(payload))
"""
    command = [
        "sudo",
        "-n",
        "docker",
        "exec",
        expected["container_id"],
        "python3",
        "-B",
        "-c",
        code,
        json.dumps(expected),
    ]
    result = subprocess.run(
        [*ssh_args, shlex.join(command)],
        capture_output=True,
        text=True,
        check=True,
        timeout=60,
    )
    contents = json.loads(result.stdout)
    if set(contents) != set(scope) | {"@model_config"}:
        msg = "Preflight returned an unexpected source/config scope"
        raise ValueError(msg)
    digests = expected["source_blake3"] | {
        "@model_config": expected["model_config"]["blake3"]
    }
    for name, digest in digests.items():
        raw = base64.b64decode(contents[name], validate=True)
        actual = subprocess.run(
            [executable, "--no-names"],
            input=raw,
            capture_output=True,
            check=True,
            timeout=15,
        )
        if actual.stdout.decode().strip() != digest:
            msg = f"Pinned BLAKE3 identity changed: {name}"
            raise ValueError(msg)
    return contents


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--receipt",
        type=Path,
        default=Path(__file__).with_name("runtime-baseline.json"),
    )
    parser.add_argument(
        "--ssh-host", help="Explicit SSH target; must use existing strict host keys"
    )
    parser.add_argument("--rank", choices=("spark-e442", "spark-a0a0", "spark-6d1b"))
    parser.add_argument("--remote-record", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.remote_record:
        return remote_probe(json.loads(args.remote_record))
    if not args.ssh_host or not args.rank:
        parser.error("--ssh-host and --rank explicitly select the inspected runtime")
    receipt = json.loads(args.receipt.read_text())
    expected = next(rank for rank in receipt["ranks"] if rank["host"] == args.rank)
    ssh_args = [
        "ssh",
        "-T",
        "-o",
        "BatchMode=yes",
        "-o",
        "StrictHostKeyChecking=yes",
        "-o",
        "ConnectTimeout=15",
        args.ssh_host,
    ]
    contents = preflight(ssh_args, expected)
    # No --privileged, new container, launch command, file copy, endpoint, or
    # active configuration access. Environment overrides affect this exec only.
    command = [
        "sudo",
        "-n",
        "docker",
        "exec",
        "-i",
        "-e",
        "CUDA_VISIBLE_DEVICES=",
        "-e",
        "NVIDIA_VISIBLE_DEVICES=none",
        "-e",
        "PYTHONDONTWRITEBYTECODE=1",
        "-e",
        "HF_HUB_OFFLINE=1",
        "-e",
        "TRANSFORMERS_OFFLINE=1",
        "-e",
        "VLLM_ENABLE_V1_MULTIPROCESSING=0",
        expected["container_id"],
        "python3",
        "-B",
        "-c",
        (
            "import json,sys; _preflight_contents=json.loads(sys.stdin.readline()); "
            "__file__='<streamed-probe>'; exec(compile(sys.stdin.read(),__file__,'exec'))"
        ),
        "--remote-record",
        json.dumps(expected),
    ]
    completed = subprocess.run(
        [*ssh_args, shlex.join(command)],
        input=json.dumps(contents) + "\n" + Path(__file__).read_text(),
        text=True,
        timeout=180,
        check=False,
    )
    return completed.returncode


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(
            json.dumps(
                {
                    "status": "cpu_config_validation_unavailable",
                    "error": str(exc),
                    "static_source_support": "Separately recorded in profiles.ncl; not a CPU config-validation pass.",
                }
            ),
            file=sys.stderr,
        )
        raise SystemExit(1) from exc
