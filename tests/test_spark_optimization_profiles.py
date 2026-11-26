"""Consumer-visible one-axis and graph-shape boundaries for Spark plans."""

from __future__ import annotations

import copy
import importlib.util
import json
from pathlib import Path
from types import ModuleType

import pytest

ROOT = Path(__file__).resolve().parent.parent
DIRECTORY = ROOT / "scripts/spark-optimization"


@pytest.fixture(scope="module")
def profiles_module() -> ModuleType:
    spec = importlib.util.spec_from_file_location(
        "spark_profiles_test", DIRECTORY / "profiles.py"
    )
    assert spec is not None
    assert spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@pytest.fixture
def policy() -> dict:
    receipt = json.loads((DIRECTORY / "runtime-baseline.json").read_text())
    return {
        "baseline": receipt["baseline"],
        "runtime_validation": {
            "kind": "pinned_source_inspection",
            "supported_draft_tokens": [1, 2, 3],
        },
        "profiles": [{"id": "baseline", "axis": "baseline", "overrides": {}}],
    }


def add_profile(policy: dict, axis: str, key: str, value: int, **extra: object) -> str:
    name = f"{axis}-{value}"
    policy["profiles"].append(
        {"id": name, "axis": axis, "overrides": {key: value}, **extra}
    )
    return name


@pytest.mark.parametrize(
    ("axis", "key", "value"),
    [
        ("scheduling", "max_num_batched_tokens", 2048),
        ("scheduling", "max_num_batched_tokens", 8192),
        ("draft", "num_speculative_tokens", 1),
        ("draft", "num_speculative_tokens", 2),
        ("sequences", "max_num_seqs", 4),
        ("sequences", "max_num_seqs", 8),
        ("clock", "gpu_clock_mhz", 2000),
    ],
)
def test_standalone_axis_and_dependent_graphs(
    profiles_module, policy, axis, key, value
):
    profile_id = add_profile(policy, axis, key, value)
    if axis == "sequences":
        policy["profiles"][-1].update(
            capability_reducing_opt_in=True,
            sequence_tradeoff="Fewer sequences may be admitted; other requests must wait.",
        )
    before = copy.deepcopy(policy)
    plan = profiles_module.build_plan(policy, profile_id)
    assert policy == before
    candidate = plan["candidate"]
    changed = {k for k in plan["baseline"] if candidate[k] != plan["baseline"][k]}
    assert changed == {key}
    sizes = candidate["cudagraph_capture_sizes"]
    k, seqs = candidate["num_speculative_tokens"], candidate["max_num_seqs"]
    assert sizes == sorted(set(sizes))
    for count in range(1, seqs + 1):
        assert k * count in sizes
        assert (k + 1) * count in sizes
    assert all(
        (n % k == 0 and 1 <= n // k <= seqs)
        or (n % (k + 1) == 0 and 1 <= n // (k + 1) <= seqs)
        for n in sizes
    )
    assert sizes[-1] == (k + 1) * seqs
    assert plan["requires_clock_change"] == (axis == "clock")
    assert plan["requires_group_restart"] == (axis != "clock")
    assert plan["capability_reducing_opt_in"] == (axis == "sequences")
    if axis == "sequences":
        assert plan["sequence_tradeoff"]
        assert plan["context_tradeoff"] is None
    if axis in ("draft", "sequences"):
        assert (
            plan["vllm_arg_overrides"]["--compilation-config"][
                "cudagraph_capture_sizes"
            ]
            == sizes
        )
    else:
        assert "--compilation-config" not in plan["vllm_arg_overrides"]
    if axis == "draft":
        spec = plan["vllm_arg_overrides"]["--speculative-config"]
        assert spec["draft_sample_method"] == policy["baseline"]["draft_sample_method"]
        assert (
            spec["rejection_sample_method"]
            == policy["baseline"]["rejection_sample_method"]
        )
        assert spec["enable_adaptive_verification"] is False
        assert spec["num_speculative_tokens"] == value
    if axis == "clock":
        assert plan["vllm_arg_overrides"] == {}


def test_plans_do_not_accumulate_or_share_mutable_state(profiles_module, policy):
    draft_id = add_profile(policy, "draft", "num_speculative_tokens", 1)
    seq_id = add_profile(
        policy,
        "sequences",
        "max_num_seqs",
        4,
        capability_reducing_opt_in=True,
        sequence_tradeoff="Fewer sequences may be admitted; other requests must wait.",
    )
    draft = profiles_module.build_plan(policy, draft_id)
    draft["candidate"]["max_num_seqs"] = 999
    draft["runtime_validation"]["supported_draft_tokens"].clear()
    seq = profiles_module.build_plan(policy, seq_id)
    assert (
        seq["candidate"]["num_speculative_tokens"]
        == seq["baseline"]["num_speculative_tokens"]
    )
    assert seq["candidate"]["max_num_seqs"] == 4
    assert seq["runtime_validation"]["supported_draft_tokens"]
    baseline = profiles_module.build_plan(policy, "baseline")
    assert baseline["changes"] == {}
    assert baseline["vllm_arg_overrides"] == {}
    assert not baseline["requires_group_restart"]
    assert not baseline["requires_clock_change"]


@pytest.mark.parametrize("length", [131072, 262144])
def test_context_reduction_requires_capability_opt_in(profiles_module, policy, length):
    profile_id = add_profile(policy, "context", "max_model_len", length)
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, profile_id)
    policy["profiles"][-1].update(capability_reducing_opt_in=True)
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, profile_id)
    policy["profiles"][-1]["context_tradeoff"] = (
        "Requests above this total context cap cannot be served."
    )
    plan = profiles_module.build_plan(policy, profile_id)
    assert plan["capability_reducing_opt_in"]
    assert plan["candidate"]["max_model_len"] == length
    assert set(plan["changes"]) == {"max_model_len"}
    assert plan["context_tradeoff"]


@pytest.mark.parametrize("sequences", [4, 8])
def test_sequence_reduction_requires_capacity_opt_in(
    profiles_module, policy, sequences
):
    profile_id = add_profile(policy, "sequences", "max_num_seqs", sequences)
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, profile_id)
    policy["profiles"][-1]["capability_reducing_opt_in"] = True
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, profile_id)
    policy["profiles"][-1]["sequence_tradeoff"] = "Additional requests must queue."
    plan = profiles_module.build_plan(policy, profile_id)
    assert plan["capability_reducing_opt_in"]
    assert plan["candidate"]["max_num_seqs"] == sequences
    assert set(plan["changes"]) == {"max_num_seqs", "cudagraph_capture_sizes"}
    assert plan["sequence_tradeoff"] == "Additional requests must queue."
    assert plan["context_tradeoff"] is None


def test_rejects_combined_axes_and_unsupported_draft(profiles_module, policy):
    profile_id = add_profile(policy, "draft", "num_speculative_tokens", 1)
    policy["profiles"][-1]["overrides"]["max_num_seqs"] = 4
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, profile_id)
    policy["profiles"][-1]["overrides"] = {"num_speculative_tokens": 4}
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, profile_id)


@pytest.mark.parametrize("invalid", [0, -1, True, 2.5])
def test_rejects_nonpositive_or_noninteger_draft(profiles_module, policy, invalid):
    profile_id = add_profile(policy, "draft", "num_speculative_tokens", invalid)
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, profile_id)


def test_rejects_changes_to_preserved_sampling_and_memory(profiles_module, policy):
    policy["baseline"]["gpu_memory_utilization"] = 0.80
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, "baseline")


def test_unknown_and_duplicate_profiles_fail_closed(profiles_module, policy):
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, "does-not-exist")
    policy["profiles"].append(copy.deepcopy(policy["profiles"][0]))
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, "baseline")


def test_candidate_cannot_be_relabelled_as_inspected_baseline(profiles_module, policy):
    policy["baseline"]["max_model_len"] = 131072
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        profiles_module.build_plan(policy, "baseline")
