"""Consumer-visible regressions for isolated bounded Spark measurements."""

from __future__ import annotations

import importlib.util
import json
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts/spark-optimization/bench.py"


@pytest.fixture(scope="module")
def bench():
    spec = importlib.util.spec_from_file_location(
        "spark_optimization_bench_test", SCRIPT
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def event(packet):
    return b"data: " + json.dumps(packet, ensure_ascii=False).encode() + b"\n\n"


def delta(content=None, *, tools=None, finish=None):
    value = {}
    if content is not None:
        value["content"] = content
    if tools is not None:
        value["tool_calls"] = tools
    return {"choices": [{"index": 0, "delta": value, "finish_reason": finish}]}


def stream(packets, *, usage=True, done=True, prompt_tokens=32, output_tokens=4):
    body = b"".join(event(packet) for packet in packets)
    if usage:
        body += event(
            {
                "choices": [],
                "usage": {
                    "prompt_tokens": prompt_tokens,
                    "completion_tokens": output_tokens,
                },
            }
        )
    if done:
        body += b"data: [DONE]\n\n"
    return body


def result():
    return {"text": "", "reasoning": "", "tool_calls": [], "usage": None}


def policy(*, retrieval=False):
    return {
        "schema_version": 1,
        "repetitions": 2,
        "concurrency": [1, 2, 4],
        "cache_cases": ["cold", "warm"],
        "workloads": [
            {
                "id": "retrieval-2k" if retrieval else "arithmetic",
                "kind": "retrieval" if retrieval else "arithmetic",
                "target_prompt_tokens": 2048 if retrieval else 0,
                "max_tokens": 128,
            }
        ],
    }


def plan(bench, *flags, retrieval=False):
    args = bench.parser().parse_args(["plan", *flags])
    profile = {
        "candidate": {"max_model_len": 1048576},
        "status": "prepared_not_activated",
    }
    return bench.make_plan(policy(retrieval=retrieval), profile, args, "fixed-run")


def test_fragmented_utf8_multitoken_chunks_are_not_token_timings(bench):
    wire = stream(
        [delta("café plusieurs"), delta(" mots"), delta(finish="stop")],
        output_tokens=11,
    )
    samples = iter([1.0, 1.4, 1.5, 1.6, 1.7])
    value = result()
    bench.consume_stream(
        (wire[i : i + 1] for i in range(len(wire))),
        value,
        0,
        clock=lambda: next(samples),
    )
    assert value["text"] == "café plusieurs mots"
    assert value["first_output_chunk_seconds"] == 1
    assert value["stream_chunk_gaps_seconds"] == pytest.approx([0.4])
    assert value["token_count_derived_tpot_seconds"] == pytest.approx(0.04)
    assert value["usage"] == {"prompt_tokens": 32, "completion_tokens": 11}


def test_one_multitoken_chunk_has_no_observed_decode_interval(bench):
    value = result()
    wire = stream([delta("many tokens in one chunk", finish="stop")], output_tokens=12)
    bench.consume_stream([wire], value, 0, clock=lambda: 1)
    assert value["token_count_derived_tpot_seconds"] is None
    assert value["stream_chunk_gaps_seconds"] == []


def test_crlf_multiline_and_cr_only_sse(bench):
    assert list(
        bench.sse_events([b": heartbeat\r\ndata: one\r\ndata: two\r\n\r\n"])
    ) == ["one\ntwo"]
    assert list(bench.sse_events([b"data: one\r\r"])) == ["one"]


def test_fragmented_tool_call_checks_exact_consumer_arguments(bench):
    first = {
        "index": 0,
        "id": "call_1",
        "type": "function",
        "function": {"name": "lookup_", "arguments": '{"city":"Os'},
    }
    second = {
        "index": 0,
        "function": {"name": "weather", "arguments": 'lo","unit":"celsius"}'},
    }
    value = result()
    wire = stream(
        [delta(tools=[first]), delta(tools=[second]), delta(finish="tool_calls")]
    )
    bench.consume_stream([wire[:77], wire[77:]], value, 0, clock=lambda: 1)
    assert bench.check_correctness({"kind": "tool"}, value)
    value["tool_calls"][0]["function"]["arguments"] = (
        '{"city":"Oslo","unit":"fahrenheit"}'
    )
    assert not bench.check_correctness({"kind": "tool"}, value)
    value["tool_calls"][0]["function"]["arguments"] = (
        '{"city":"Oslo","unit":"celsius","extra":true}'
    )
    assert not bench.check_correctness({"kind": "tool"}, value)


@pytest.mark.parametrize(
    ("wire", "error_type"),
    [
        (stream([delta("143", finish="stop")], usage=False), ValueError),
        (stream([delta("143", finish="stop")], done=False), ValueError),
        (stream([delta("143", finish="length")]), ValueError),
        (event({"error": {"message": "engine failed"}}), ValueError),
        (b'data: {"choices":', ValueError),
        (event(["not an object"]), TypeError),
    ],
)
def test_incomplete_or_error_streams_never_become_success(bench, wire, error_type):
    value = result()
    with pytest.raises(error_type):
        bench.consume_stream([wire], value, 0, clock=lambda: 1)
    if b"143" in wire:
        assert value["text"] == "143"


def test_intermediate_usage_is_not_accepted_as_final(bench):
    wire = event({"choices": [], "usage": {"prompt_tokens": 5, "completion_tokens": 0}})
    wire += stream([delta("143", finish="stop")], usage=False)
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        bench.consume_stream([wire], result(), 0, clock=lambda: 1)


def test_admission_includes_warmup_and_rejects_before_execution(bench):
    value = plan(
        bench, "--concurrency", "2", "--cache-case", "warm", "--max-requests", "5"
    )
    assert value["admission"]["measured_requests"] == 4
    assert value["admission"]["warmup_requests"] == 1
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        plan(bench, "--concurrency", "2", "--cache-case", "warm", "--max-requests", "4")
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        plan(
            bench,
            "--concurrency",
            "2",
            "--cache-case",
            "warm",
            "--max-output-tokens",
            "639",
        )
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        plan(bench, "--workload", "typo")


def test_cache_case_identity_is_early_unique_or_exactly_reused(bench):
    value = plan(bench, "--concurrency", "2")
    cold, warm = value["cases"]
    cold_prompts = [
        bench.prompt_for(
            cold["workload"], bench.case_identity("run", cold, repetition, slot)
        )
        for repetition in range(2)
        for slot in range(2)
    ]
    assert len({prompt.split("\n", 1)[0] for prompt in cold_prompts}) == 4
    warmup = bench.prompt_for(warm["workload"], bench.case_identity("run", warm))
    assert all(
        bench.prompt_for(
            warm["workload"], bench.case_identity("run", warm, repetition, slot)
        )
        == warmup
        for repetition in range(2)
        for slot in range(2)
    )
    assert bench.case_identity("other-run", warm) != bench.case_identity("run", warm)


class Tokenizer:
    def __init__(self, bench, constant=None):
        self.bench = bench
        self.constant = constant
        self.calls = 0

    def json(self, path, payload):
        assert path == "/tokenize"
        self.calls += 1
        count = (
            self.constant
            or 50 + payload["messages"][0]["content"].count(self.bench.FILLER) * 20
        )
        return {"count": count}


def test_sized_prompts_require_bounded_tokenizer_calibration(bench):
    value = plan(bench, "--concurrency", "1", "--cache-case", "warm", retrieval=True)
    client = Tokenizer(bench)
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        bench.preflight_tokenizers(value, client, "local-model", False)
    assert client.calls == 0
    bench.preflight_tokenizers(value, client, "local-model", True)
    case = value["cases"][0]
    assert abs(case["tokenizer"]["prompt_tokens"] - 2048) <= 2048 * 0.05
    assert 1 < client.calls <= 5
    assert (
        value["admission"]["prompt_bytes"]
        == len(
            bench.prompt_for(
                case["workload"], bench.case_identity("fixed-run", case)
            ).encode()
        )
        * 3
    )


def test_calibration_cannot_expand_unboundedly_or_exceed_candidate_context(bench):
    value = plan(bench, "--concurrency", "1", "--cache-case", "cold", retrieval=True)
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        bench.preflight_tokenizers(
            value, Tokenizer(bench, constant=1), "local-model", True
        )
    value = plan(bench, "--concurrency", "1", "--cache-case", "cold", retrieval=True)
    value["profile"]["candidate"]["max_model_len"] = 2100
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        bench.preflight_tokenizers(
            value, Tokenizer(bench, constant=2048), "local-model", True
        )


class Inference:
    host = "127.0.0.1"
    port = 1
    timeout = 1

    def __init__(self, *, prompt_tokens=32):
        self.prompts = []
        self.prompt_tokens = prompt_tokens

    def chunks(self, path, payload):
        self.prompts.append(payload["messages"][0]["content"])
        yield stream([delta("143", finish="stop")], prompt_tokens=self.prompt_tokens)

    def metrics(self):
        return {"status": "unavailable", "error": "no metrics exporter"}


def test_actual_usage_outside_size_tolerance_invalidates_trial(bench):
    value = plan(bench, "--concurrency", "1", "--cache-case", "cold", retrieval=True)
    prepared = bench.prepare_request(value["cases"][0], "identity", "model")
    measured = bench.measure(Inference(prompt_tokens=1000), value["cases"][0], prepared)
    assert not measured["success"]
    assert measured["usage"]["prompt_tokens"] == 1000
    assert measured["prompt_size_within_tolerance"] is False


def test_warmup_is_excluded_from_counts_and_aggregate_interval(bench):
    value = plan(bench, "--concurrency", "2", "--cache-case", "warm")
    client = Inference()
    bench.preflight_tokenizers(value, client, "model", False)
    record = bench.execute_plan(value, client, "model", None, {}, None)
    report = bench.make_report(record)
    assert len(client.prompts) == 5
    assert len(set(client.prompts)) == 1
    assert record["cases"][0]["warmup"]["success"]
    assert report["summary"]["requests"] == 4
    assert report["summary"]["measured_output_tokens"] == 16
    assert report["summary"]["aggregate_output_tokens_per_second"] == pytest.approx(
        16 / record["cases"][0]["measurement_seconds"]
    )
    assert report["before"]["resources"]["status"] == "unavailable"
    assert report["wall_energy"]["status"] == "unavailable"


def test_aggregate_is_tokens_over_shared_elapsed_and_partial_is_unavailable(bench):
    rows = [
        {
            "success": True,
            "correct": True,
            "stream_done": True,
            "usage": {"prompt_tokens": 20, "completion_tokens": 10},
            "first_output_chunk_seconds": 0.1,
            "stream_chunk_gaps_seconds": [0.2],
            "token_count_derived_tpot_seconds": 0.02,
        }
        for _ in range(2)
    ]
    assert bench.summarize(rows, 4)["aggregate_output_tokens_per_second"] == 5
    rows[0]["success"] = False
    summary = bench.summarize(rows, 4)
    assert summary["aggregate_output_tokens_per_second"] is None
    assert summary["measured_output_tokens"] == 10


@pytest.mark.parametrize(
    "endpoint",
    [
        "http://192.168.1.244:8888",
        "http://localhost:8888",
        "http://127.0.0.1",
        "https://127.0.0.1:1",
        "http://user:secret@127.0.0.1:1",
        "http://127.0.0.1:1/v1",
        "http://127.0.0.1:1?x=1",
    ],
)
def test_nonexplicit_or_nonloopback_endpoints_rejected(bench, endpoint):
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        bench.LocalClient(endpoint)


@pytest.fixture
def http_endpoint():
    state = {"status": 200, "body": b"{}", "requests": 0, "authorization": None}

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            state["requests"] += 1
            state["authorization"] = self.headers.get("Authorization")
            if state.get("trickle"):
                try:
                    self.wfile.write(b"HTTP/1.1 200 OK\r\nX-Slow: ")
                    self.wfile.flush()
                    for _ in range(200):
                        self.wfile.write(b"x")
                        self.wfile.flush()
                        time.sleep(0.02)
                except OSError:
                    pass
                return
            self.send_response(state["status"])
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Content-Length", str(len(state["body"])))
            if state["status"] == 302:
                self.send_header("Location", "http://192.0.2.1:1/forbidden")
            self.end_headers()
            self.wfile.write(state["body"])

        def log_message(self, *args):
            pass

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield f"http://127.0.0.1:{server.server_port}", state
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


def test_direct_http_ignores_proxies_auth_stays_out_of_result_and_bounds_bytes(
    bench, http_endpoint, monkeypatch
):
    endpoint, state = http_endpoint
    monkeypatch.setenv("http_proxy", "http://192.0.2.1:1")
    state["body"] = b"hello"
    client = bench.LocalClient(endpoint, max_bytes=1024, api_key="test-secret")
    assert b"".join(client.chunks("/metrics")) == b"hello"
    assert state["authorization"] == "Bearer test-secret"
    state["body"] = b"x" * 1025
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        b"".join(client.chunks("/metrics"))
    state["status"] = 302
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        b"".join(client.chunks("/metrics"))
    assert state["requests"] == 3


def test_slow_trickle_headers_cannot_extend_absolute_deadline(bench, http_endpoint):
    endpoint, state = http_endpoint
    state["trickle"] = True
    started = time.monotonic()
    observation = bench.LocalClient(endpoint, timeout=0.1).metrics()
    assert observation["status"] == "unavailable"
    assert time.monotonic() - started < 2


def test_strict_correctness_rejects_substring_and_unexecuted_code(bench):
    for kind, text in [
        ("arithmetic", "143"),
        ("code", "18"),
        ("retrieval", "Q7X-4421"),
    ]:
        value = {"text": text, "tool_calls": []}
        assert bench.check_correctness({"kind": kind}, value)
        value["text"] = "The answer is " + text
        assert not bench.check_correctness({"kind": kind}, value)
    assert not bench.check_correctness(
        {"kind": "code"}, {"text": "print(18)", "tool_calls": []}
    )
