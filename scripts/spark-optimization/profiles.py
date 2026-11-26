"""Offline, standalone Spark experiment plans; never activate a configuration."""

from __future__ import annotations

import copy
import json
import math
import shutil
import subprocess
from pathlib import Path

AXIS_KEYS = {
    "scheduling": "max_num_batched_tokens",
    "draft": "num_speculative_tokens",
    "context": "max_model_len",
    "sequences": "max_num_seqs",
    "clock": "gpu_clock_mhz",
}
BASELINE_KEYS = {
    "tensor_parallel_size",
    "max_model_len",
    "max_num_seqs",
    "max_num_batched_tokens",
    "gpu_memory_utilization",
    "num_speculative_tokens",
    "speculative_method",
    "draft_sample_method",
    "rejection_sample_method",
    "enable_adaptive_verification",
    "cudagraph_mode",
    "gpu_clock_mhz",
}
SPEC_KEYS = {
    "num_speculative_tokens": "num_speculative_tokens",
    "speculative_method": "method",
    "draft_sample_method": "draft_sample_method",
    "rejection_sample_method": "rejection_sample_method",
    "enable_adaptive_verification": "enable_adaptive_verification",
}


def load_policy(path: Path) -> dict:
    """Read Nickel, or its already-exported JSON representation, without Nix."""
    path = Path(path)
    if path.suffix == ".json":
        value = json.loads(path.read_text())
    elif path.suffix == ".ncl":
        nickel = shutil.which("nickel")
        if nickel is None:
            msg = (
                "Nickel is required to export this policy. Use: nix shell "
                "--inputs-from . nixpkgs#nickel -c python3 "
                "scripts/spark-optimization/bench.py plan"
            )
            raise ValueError(msg)
        try:
            result = subprocess.run(
                [nickel, "export", "--format", "json", str(path)],
                check=True,
                capture_output=True,
                text=True,
                timeout=30,
            )
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
            msg = f"Nickel policy export failed for {path}: {exc}"
            raise ValueError(msg) from exc
        value = json.loads(result.stdout)
    else:
        msg = "Policy must be a .ncl record or already-exported .json"
        raise ValueError(msg)
    if not isinstance(value, dict):
        msg = "Policy must export a record"
        raise TypeError(msg)
    return value


def graph_sizes(tokens: int, sequences: int) -> list[int]:
    """Pinned DSpark draft K and target verification K+1 query shapes."""
    if (
        type(tokens) is not int
        or type(sequences) is not int
        or min(tokens, sequences) < 1
    ):
        msg = "Draft tokens and sequence count must be positive integers"
        raise ValueError(msg)
    return sorted(
        {factor * n for n in range(1, sequences + 1) for factor in (tokens, tokens + 1)}
    )


def _validate_baseline(baseline: dict) -> None:
    if not isinstance(baseline, dict) or set(baseline) != BASELINE_KEYS:
        msg = "Baseline must contain exactly the documented scalar keys"
        raise ValueError(msg)
    for key in (
        BASELINE_KEYS - set(SPEC_KEYS) - {"cudagraph_mode", "gpu_memory_utilization"}
    ):
        if type(baseline[key]) is not int or baseline[key] <= 0:
            msg = f"{key} must be a positive integer"
            raise ValueError(msg)
    if (
        type(baseline["num_speculative_tokens"]) is not int
        or baseline["num_speculative_tokens"] <= 0
    ):
        msg = "num_speculative_tokens must be a positive integer"
        raise ValueError(msg)
    gmu = baseline["gpu_memory_utilization"]
    if type(gmu) not in (float, int) or not math.isfinite(gmu) or not 0 < gmu < 1:
        msg = "gpu_memory_utilization must be finite and between zero and one"
        raise ValueError(msg)
    preserved = {
        "tensor_parallel_size": 3,
        "gpu_memory_utilization": 0.78,
        "speculative_method": "dspark",
        "draft_sample_method": "probabilistic",
        "rejection_sample_method": "block",
        "enable_adaptive_verification": False,
        "cudagraph_mode": "FULL_AND_PIECEWISE",
    }
    if (
        any(baseline[k] != v for k, v in preserved.items())
        or type(baseline["enable_adaptive_verification"]) is not bool
    ):
        msg = "Policy does not preserve the inspected TP3/GMU/DSpark sampling/graph baseline"
        raise ValueError(msg)


def build_plan(policy: dict, profile_id: str) -> dict:
    """Build one independent-axis plan against the inspected baseline, offline."""
    baseline = copy.deepcopy(policy.get("baseline"))
    _validate_baseline(baseline)
    inspected = {
        "max_model_len": 1048576,
        "max_num_seqs": 32,
        "max_num_batched_tokens": 4096,
        "num_speculative_tokens": 3,
        "gpu_clock_mhz": 2200,
    }
    if any(baseline[k] != value for k, value in inspected.items()):
        msg = "Baseline differs from the freshly inspected runtime; re-inspection is required"
        raise ValueError(msg)
    profiles = policy.get("profiles")
    if not isinstance(profiles, list) or any(not isinstance(p, dict) for p in profiles):
        msg = "profiles must be a list of records"
        raise ValueError(msg)
    ids = [p.get("id") for p in profiles]
    if any(not isinstance(i, str) for i in ids) or len(ids) != len(set(ids)):
        msg = "Profile IDs must be unique strings"
        raise ValueError(msg)
    if profile_id not in ids:
        msg = f"Unknown profile: {profile_id}"
        raise ValueError(msg)
    profile = profiles[ids.index(profile_id)]
    axis, overrides = profile.get("axis"), profile.get("overrides")
    if not isinstance(overrides, dict):
        msg = "Profile overrides must be a record"
        raise TypeError(msg)
    if axis == "baseline":
        if profile_id != "baseline" or overrides:
            msg = "Baseline profile cannot override any values"
            raise ValueError(msg)
    elif axis not in AXIS_KEYS or set(overrides) != {AXIS_KEYS[axis]}:
        msg = "Each profile must change exactly one independent axis"
        raise ValueError(msg)
    candidate = baseline | copy.deepcopy(overrides)
    _validate_baseline(candidate)
    if overrides and all(candidate[k] == baseline[k] for k in overrides):
        msg = "Candidate must differ from baseline on its declared axis"
        raise ValueError(msg)
    provenance = policy.get("runtime_validation")
    if (
        not isinstance(provenance, dict)
        or provenance.get("kind") != "pinned_source_inspection"
    ):
        msg = "Pinned runtime source-inspection provenance is required"
        raise ValueError(msg)
    if len(json.dumps(provenance, allow_nan=False)) > 8192:
        msg = "Runtime provenance must remain a bounded static receipt summary"
        raise ValueError(msg)
    if candidate["num_speculative_tokens"] not in provenance.get(
        "supported_draft_tokens", []
    ):
        msg = "Draft token count is not supported by the inspected pinned source"
        raise ValueError(msg)
    # This is a preparation package, not a general config generator. Stay within
    # the ranges actually inspected, including the checkpoint's trained context.
    allowed = {
        "max_num_batched_tokens": {2048, 4096, 8192},
        "num_speculative_tokens": {1, 2, 3},
        "max_model_len": {131072, 262144, 1048576},
        "max_num_seqs": {4, 8, 32},
        "gpu_clock_mhz": {2000, 2200},
    }
    if any(
        candidate[k] not in values or baseline[k] not in values
        for k, values in allowed.items()
    ):
        msg = "Plan exceeds the prepared pinned-runtime experiment range"
        raise ValueError(msg)
    context_reduction = candidate["max_model_len"] < baseline["max_model_len"]
    if axis == "context" and (
        not context_reduction
        or profile.get("capability_reducing_opt_in") is not True
        or not isinstance(profile.get("context_tradeoff"), str)
        or not profile["context_tradeoff"].strip()
    ):
        msg = "Context reductions require an explicit capability-reducing opt-in and tradeoff"
        raise ValueError(msg)
    sequence_reduction = candidate["max_num_seqs"] < baseline["max_num_seqs"]
    if axis == "sequences" and (
        not sequence_reduction
        or profile.get("capability_reducing_opt_in") is not True
        or not isinstance(profile.get("sequence_tradeoff"), str)
        or not profile["sequence_tradeoff"].strip()
    ):
        msg = "Sequence reductions require an explicit capability-reducing opt-in and tradeoff"
        raise ValueError(msg)
    candidate["cudagraph_capture_sizes"] = graph_sizes(
        candidate["num_speculative_tokens"],
        candidate["max_num_seqs"],
    )
    baseline_graph = graph_sizes(
        baseline["num_speculative_tokens"], baseline["max_num_seqs"]
    )
    changes = {
        k: {"from": baseline[k], "to": candidate[k]}
        for k in baseline
        if baseline[k] != candidate[k]
    }
    args = {}
    for key in changes:
        if key not in SPEC_KEYS and key != "gpu_clock_mhz":
            args["--" + key.replace("_", "-")] = candidate[key]
    if any(k in SPEC_KEYS for k in changes):
        args["--speculative-config"] = {
            dest: candidate[src] for src, dest in SPEC_KEYS.items()
        }
    if baseline_graph != candidate["cudagraph_capture_sizes"]:
        changes["cudagraph_capture_sizes"] = {
            "from": baseline_graph,
            "to": candidate["cudagraph_capture_sizes"],
        }
        args["--compilation-config"] = {
            "cudagraph_mode": candidate["cudagraph_mode"],
            "cudagraph_capture_sizes": candidate["cudagraph_capture_sizes"],
        }
    return {
        "profile_id": profile_id,
        "axis": axis,
        "baseline": baseline,
        "candidate": candidate,
        "changes": changes,
        "vllm_arg_overrides": args,
        "requires_group_restart": bool(args),
        "requires_clock_change": "gpu_clock_mhz" in changes,
        "status": "prepared_not_activated",
        "capability_reducing_opt_in": context_reduction or sequence_reduction,
        "context_tradeoff": profile.get("context_tradeoff")
        if context_reduction
        else None,
        "sequence_tradeoff": profile.get("sequence_tradeoff")
        if sequence_reduction
        else None,
        "runtime_validation": copy.deepcopy(provenance),
    }
