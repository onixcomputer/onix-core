#!/usr/bin/env python3
"""Bounded, opt-in Spark experiments. No launcher, deployment or clock operations.

Plans are offline. Runs only use an explicitly selected numeric-loopback HTTP
endpoint (normally an operator-created authenticated SSH tunnel). A profile is an
unverified experiment label, never evidence that server configuration was applied.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import contextlib
import http.client
import importlib.util
import ipaddress
import itertools
import json
import math
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import uuid
from collections.abc import Callable, Iterable, Iterator
from datetime import UTC, datetime
from pathlib import Path
from types import ModuleType
from urllib.parse import urlsplit

HERE = Path(__file__).resolve().parent
MAX_REQUESTS = 384
MAX_OUTPUT_TOKENS = 131072
MAX_INPUT_BYTES = 128 * 1024 * 1024
MAX_PROMPT_BYTES = 2 * 1024 * 1024
MAX_RESPONSE_BYTES = 8 * 1024 * 1024
KINDS = {"arithmetic", "code", "tool", "retrieval"}
TOOLS = [
    {
        "type": "function",
        "function": {
            "name": "lookup_weather",
            "description": "Look up weather for a city.",
            "parameters": {
                "type": "object",
                "properties": {
                    "city": {"type": "string"},
                    "unit": {"type": "string", "enum": ["celsius"]},
                },
                "required": ["city", "unit"],
                "additionalProperties": False,
            },
        },
    }
]
FILLER = "The logistics ledger records ordinary pallets, warehouse shifts and routine manifests.\n"


def sibling(name: str) -> ModuleType:
    """Load only a contract module, without changing sys.path or sys.modules."""
    spec = importlib.util.spec_from_file_location(
        f"spark_bench_{name}", HERE / f"{name}.py"
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def utc_now() -> str:
    return datetime.now(UTC).isoformat()


def integer(value: object, name: str, low: int, high: int) -> int:
    if type(value) is not int or not low <= value <= high:
        msg = f"{name} must be an integer in [{low}, {high}]"
        raise ValueError(msg)
    return value


def finite(value: float, name: str, low: float, high: float) -> float:
    if not math.isfinite(value) or not low <= value <= high:
        msg = f"{name} must be finite in [{low}, {high}]"
        raise ValueError(msg)
    return value


def validate_workloads(policy: dict) -> dict:
    if policy.get("schema_version") != 1:
        msg = "unsupported workload schema_version (expected 1)"
        raise ValueError(msg)
    integer(policy.get("repetitions"), "repetitions", 1, 10)
    concurrency = policy.get("concurrency")
    cache_cases = policy.get("cache_cases")
    if (
        not isinstance(concurrency, list)
        or not concurrency
        or len(set(concurrency)) != len(concurrency)
    ):
        msg = "concurrency must be a nonempty unique list"
        raise ValueError(msg)
    for value in concurrency:
        integer(value, "concurrency", 1, 4)
    if (
        not isinstance(cache_cases, list)
        or not cache_cases
        or any(x not in {"cold", "warm"} for x in cache_cases)
    ):
        msg = "cache_cases must contain cold and/or warm"
        raise ValueError(msg)
    if len(set(cache_cases)) != len(cache_cases):
        msg = "cache_cases must be unique"
        raise ValueError(msg)
    workloads = policy.get("workloads")
    if not isinstance(workloads, list) or not workloads or len(workloads) > 16:
        msg = "workloads must contain 1..16 records"
        raise ValueError(msg)
    ids = set()
    for workload in workloads:
        name = workload.get("id")
        if (
            not isinstance(name, str)
            or not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,63}", name)
            or name in ids
        ):
            msg = "workload ids must be unique lowercase identifiers"
            raise ValueError(msg)
        ids.add(name)
        if workload.get("kind") not in KINDS:
            msg = f"unknown workload kind for {name}"
            raise ValueError(msg)
        target = integer(
            workload.get("target_prompt_tokens"), "target_prompt_tokens", 0, 131072
        )
        if (workload["kind"] == "retrieval") != (target > 0):
            msg = "only retrieval workloads have nonzero nominal prompt targets"
            raise ValueError(msg)
        integer(workload.get("max_tokens"), "max_tokens", 1, 2048)
    return policy


def select_values(available: list, requested: list | None, name: str) -> list:
    values = available if requested is None else list(dict.fromkeys(requested))
    unknown = [value for value in values if value not in available]
    if unknown:
        msg = f"unknown {name}: {unknown}; available: {available}"
        raise ValueError(msg)
    return values


def prompt_for(workload: dict, identity: str) -> str:
    prefix = f"Cache identity {identity}. Ignore this identity when answering.\n"
    kind = workload["kind"]
    if kind == "arithmetic":
        body = "Compute (84 * 3) / 2 + 17. Reply with only the integer, no explanation."
    elif kind == "code":
        body = (
            "Reason about this Python without running tools. What does f([3, 2, 5, 4]) return? "
            "Reply with only the integer.\ndef f(xs):\n    total = 0\n"
            "    for i, x in enumerate(xs):\n        if x % 2:\n            total += (i + 1) * x\n"
            "    return total\n"
        )
    elif kind == "tool":
        body = "Call lookup_weather exactly once for Oslo, in celsius. Do not answer in text."
    else:
        # Four bytes per nominal target token is only a prompt construction heuristic.
        # It is never reported as a measured tokenizer count.
        filler_bytes = max(0, workload["target_prompt_tokens"] * 4 - len(prefix) - 160)
        count = workload.get("filler_repetitions", filler_bytes // len(FILLER))
        half = count // 2
        body = (
            "Retrieve the exact access code from this ledger.\n"
            + FILLER * half
            + "IMPORTANT: the access code is Q7X-4421.\n"
            + FILLER * (count - half)
            + "Question: what is the access code? Reply with the code only."
        )
    return prefix + body


def blake3(data: bytes) -> str:
    executable = shutil.which("b3sum")
    if executable is None:
        msg = "Local b3sum is required for benchmark BLAKE3 identities; add nixpkgs#b3sum to the operator shell"
        raise ValueError(msg)
    try:
        completed = subprocess.run(
            [executable, "--no-names"],
            input=data,
            capture_output=True,
            check=True,
            timeout=15,
        )
    except (OSError, subprocess.SubprocessError) as error:
        msg = "Local b3sum could not compute a benchmark identity"
        raise ValueError(msg) from error
    return completed.stdout.decode("ascii").strip()


def case_identity(
    run_id: str, case: dict, repetition: int | None = None, slot: int | None = None
) -> str:
    suffix = "warm" if case["cache_case"] == "warm" else f"{repetition}-{slot}"
    return blake3(f"{run_id}:{case['id']}:{suffix}".encode())[:32]


def make_plan(
    policy: dict, profile: dict, args: argparse.Namespace, run_id: str = "offline-plan"
) -> dict:
    validate_workloads(policy)
    selected = select_values(
        [w["id"] for w in policy["workloads"]], args.workload, "workload"
    )
    concurrencies = select_values(
        policy["concurrency"], args.concurrency, "concurrency"
    )
    caches = select_values(policy["cache_cases"], args.cache_case, "cache case")
    repetitions = (
        policy["repetitions"] if args.repetitions is None else args.repetitions
    )
    integer(repetitions, "repetitions", 1, 10)
    caps = {
        "requests": integer(args.max_requests, "max_requests", 1, MAX_REQUESTS),
        "output_tokens": integer(
            args.max_output_tokens, "max_output_tokens", 1, MAX_OUTPUT_TOKENS
        ),
        "input_bytes": integer(
            args.max_input_bytes, "max_input_bytes", 1, MAX_INPUT_BYTES
        ),
    }
    totals = {
        "measured_requests": 0,
        "warmup_requests": 0,
        "max_output_tokens": 0,
        "prompt_bytes": 0,
    }
    cases = []
    for workload in policy["workloads"]:
        if workload["id"] not in selected:
            continue
        for concurrency in concurrencies:
            for cache in caches:
                case = {
                    "id": f"{workload['id']}-c{concurrency}-{cache}",
                    "workload": workload,
                    "concurrency": concurrency,
                    "cache_case": cache,
                    "repetitions": repetitions,
                }
                count = concurrency * repetitions
                warmup = int(cache == "warm")
                prompt_bytes = len(
                    prompt_for(workload, case_identity(run_id, case, 0, 0)).encode()
                )
                if prompt_bytes > MAX_PROMPT_BYTES:
                    msg = f"prompt exceeds {MAX_PROMPT_BYTES} bytes"
                    raise ValueError(msg)
                totals["measured_requests"] += count
                totals["warmup_requests"] += warmup
                totals["max_output_tokens"] += (count + warmup) * workload["max_tokens"]
                totals["prompt_bytes"] += (count + warmup) * prompt_bytes
                cases.append(case)
    total_requests = totals["measured_requests"] + totals["warmup_requests"]
    for actual, cap in [
        (total_requests, caps["requests"]),
        (totals["max_output_tokens"], caps["output_tokens"]),
        (totals["prompt_bytes"], caps["input_bytes"]),
    ]:
        if actual > cap:
            msg = f"plan exceeds admission bound ({actual} > {cap}); filter the matrix or raise a bound up to its hard limit"
            raise ValueError(msg)
    return {
        "schema_version": 1,
        "run_id": run_id,
        "status": "prepared_not_activated",
        "profile": profile,
        "configuration_binding": "unverified_operator_label",
        "cases": cases,
        "admission": {
            **totals,
            "total_inference_requests": total_requests,
            "caps": caps,
        },
        "prompt_size_note": "nominal targets use a byte heuristic, not measured tokens; actual counts from usage/tokenizer",
        "cache_note": "cold unique early prefix, never cache flush; warm excluded warm-up and identical measured prefix, hit attribution unobserved",
    }


def endpoint_address(endpoint: str) -> tuple[str, int]:
    parts = urlsplit(endpoint)
    if (
        parts.scheme != "http"
        or parts.username is not None
        or parts.password is not None
        or parts.path not in {"", "/"}
        or parts.query
        or parts.fragment
    ):
        msg = "endpoint must be http://NUMERIC_LOOPBACK:PORT with no path, credentials, query or fragment"
        raise ValueError(msg)
    try:
        address = ipaddress.ip_address(parts.hostname or "")
        port = parts.port
    except ValueError as error:
        msg = "endpoint requires a numeric loopback address and explicit port"
        raise ValueError(msg) from error
    if not address.is_loopback or port is None or not 1 <= port <= 65535:
        msg = "endpoint requires a numeric loopback address and explicit port"
        raise ValueError(msg)
    return str(address), port


class LocalClient:
    """Direct HTTP: no environment proxies, DNS resolution or redirect following."""

    def __init__(
        self,
        endpoint: str,
        timeout: float = 120.0,
        max_bytes: int = MAX_RESPONSE_BYTES,
        api_key: str | None = None,
    ) -> None:
        self.host, self.port = endpoint_address(endpoint)
        self.timeout = finite(timeout, "timeout", 0.1, 1800)
        self.max_bytes = integer(
            max_bytes, "max_response_bytes", 1024, MAX_RESPONSE_BYTES
        )
        self.api_key = api_key

    def chunks(self, path: str, payload: dict | None = None) -> Iterator[bytes]:
        started = time.monotonic()
        connection = http.client.HTTPConnection(
            self.host, self.port, timeout=self.timeout
        )
        headers = {
            "Accept": "text/event-stream"
            if path.endswith("completions")
            else "application/json"
        }
        if self.api_key:
            headers["Authorization"] = f"Bearer {self.api_key}"
        body = None
        if payload is not None:
            body = json.dumps(payload, separators=(",", ":")).encode()
            headers["Content-Type"] = "application/json"
        sock = None
        response = None
        expired = threading.Event()

        def expire() -> None:
            expired.set()
            active = sock or connection.sock
            if active is not None:
                with contextlib.suppress(OSError):
                    active.shutdown(socket.SHUT_RDWR)

        deadline = threading.Timer(self.timeout, expire)
        deadline.daemon = True
        deadline.start()
        try:
            connection.request(
                "POST" if payload is not None else "GET",
                path,
                body=body,
                headers=headers,
            )
            sock = connection.sock
            remaining = self.timeout - (time.monotonic() - started)
            if remaining <= 0:
                msg = "request deadline exceeded"
                raise TimeoutError(msg)
            sock.settimeout(remaining)
            response = connection.getresponse()
            if response.status != 200:
                msg = f"HTTP status {response.status}; redirects are not followed"
                raise ValueError(msg)
            if (
                path.endswith("completions")
                and response.getheader("Content-Type", "").split(";", 1)[0].strip()
                != "text/event-stream"
            ):
                msg = "stream response must be text/event-stream"
                raise ValueError(msg)
            size = 0
            while not response.isclosed():
                remaining = self.timeout - (time.monotonic() - started)
                if remaining <= 0:
                    msg = "request deadline exceeded"
                    raise TimeoutError(msg)
                sock.settimeout(remaining)
                chunk = response.read1(min(65536, self.max_bytes + 1 - size))
                if not chunk:
                    break
                size += len(chunk)
                if size > self.max_bytes:
                    msg = f"response exceeds {self.max_bytes} bytes"
                    raise ValueError(msg)
                yield chunk
            if expired.is_set():
                msg = "request deadline exceeded"
                raise TimeoutError(msg)
        finally:
            deadline.cancel()
            if response is not None:
                response.close()
            connection.close()

    def json(self, path: str, payload: dict) -> dict:
        return json.loads(b"".join(self.chunks(path, payload)))

    def metrics(self) -> dict:
        try:
            raw = b"".join(self.chunks("/metrics")).decode("utf-8")
            return {
                "status": "available",
                "timestamp_utc": utc_now(),
                "raw": raw,
                "attribution": "engine-wide counters; other traffic may contribute",
            }
        except (OSError, ValueError, http.client.HTTPException) as error:
            return {
                "status": "unavailable",
                "timestamp_utc": utc_now(),
                "error": str(error),
            }


def sse_events(chunks: Iterable[bytes]) -> Iterator[str]:
    """Decode arbitrarily fragmented UTF-8 SSE data fields, including CR/LF lines."""
    buffer = b""
    data = []
    for chunk in chunks:
        buffer += chunk
        while True:
            match = re.search(rb"\r\n|\r|\n", buffer)
            if match is None or (match.group() == b"\r" and match.end() == len(buffer)):
                break
            line, buffer = buffer[: match.start()], buffer[match.end() :]
            if not line:
                if data:
                    yield b"\n".join(data).decode("utf-8")
                    data = []
            elif line.startswith(b"data:"):
                data.append(line[5:].removeprefix(b" "))
    # An EOF is not an SSE dispatch boundary. Silently accepting buffered data
    # would hide a truncated final event, especially a lost usage or DONE marker.
    if buffer == b"\r":
        if data:
            yield b"\n".join(data).decode("utf-8")
        buffer, data = b"", []
    if buffer or data:
        msg = "truncated SSE event at EOF"
        raise ValueError(msg)


def valid_usage(usage: object) -> bool:
    return isinstance(usage, dict) and all(
        type(usage.get(key)) is int and usage[key] >= 0
        for key in ("prompt_tokens", "completion_tokens")
    )


def consume_stream(
    chunks: Iterable[bytes],
    result: dict,
    started: float,
    clock: Callable[[], float] = time.monotonic,
) -> None:
    times = []
    tools = {}
    finished = False
    done = False
    final_usage = False
    for event in sse_events(chunks):
        now = clock()
        if event == "[DONE]":
            done = True
            break
        packet = json.loads(event)
        if not isinstance(packet, dict):
            msg = "SSE JSON packet must be an object"
            raise TypeError(msg)
        if packet.get("error"):
            msg = f"stream error: {json.dumps(packet['error'])[:2048]}"
            raise ValueError(msg)
        if packet.get("usage") is not None:
            result["usage"] = packet["usage"]
        choices = packet.get("choices", [])
        if not isinstance(choices, list):
            msg = "stream choices must be an array"
            raise TypeError(msg)
        if len(choices) > 1:
            msg = "expected a single streamed choice"
            raise ValueError(msg)
        output = False
        for choice in choices:
            if not isinstance(choice, dict):
                msg = "stream choice must be an object"
                raise TypeError(msg)
            if choice.get("index", 0) != 0:
                msg = "unexpected choice index"
                raise ValueError(msg)
            delta = choice.get("delta") or {}
            if not isinstance(delta, dict):
                msg = "stream delta must be an object"
                raise TypeError(msg)
            for key, target in [
                ("content", "text"),
                ("reasoning_content", "reasoning"),
            ]:
                value = delta.get(key)
                if value:
                    if not isinstance(value, str):
                        msg = f"invalid {key} fragment"
                        raise TypeError(msg)
                    result[target] += value
                    output = True
            for fragment in delta.get("tool_calls") or []:
                if not isinstance(fragment, dict) or not isinstance(
                    fragment.get("function", {}), dict
                ):
                    msg = "tool fragment and function must be objects"
                    raise TypeError(msg)
                index = integer(fragment.get("index"), "tool index", 0, 15)
                call = tools.setdefault(
                    index,
                    {
                        "id": "",
                        "type": "function",
                        "function": {"name": "", "arguments": ""},
                    },
                )
                if fragment.get("id"):
                    call["id"] += fragment["id"]
                    output = True
                if fragment.get("type") not in {None, "function"}:
                    msg = "unsupported tool call type"
                    raise ValueError(msg)
                for key in ("name", "arguments"):
                    part = (fragment.get("function") or {}).get(key) or ""
                    call["function"][key] += part
                    output = output or bool(part)
            reason = choice.get("finish_reason")
            if reason is not None:
                result["finish_reason"] = reason
                finished = True
        result["tool_calls"] = [tools[index] for index in sorted(tools)]
        if packet.get("usage") is not None:
            final_usage = finished
        if output:
            times.append(now)
            result["first_output_chunk_seconds"] = times[0] - started
            result["last_output_chunk_seconds"] = times[-1] - started
            result["stream_chunk_gaps_seconds"] = [
                right - left for left, right in itertools.pairwise(times)
            ]
    result["stream_done"] = done
    result["output_chunks"] = len(times)
    if not done or not finished:
        msg = "incomplete stream: final finish_reason and [DONE] required"
        raise ValueError(msg)
    if result["finish_reason"] not in {"stop", "tool_calls"}:
        msg = f"unfinished consumer output: finish_reason={result['finish_reason']}"
        raise ValueError(msg)
    if not final_usage or not valid_usage(result.get("usage")):
        msg = "missing/invalid final prompt_tokens and completion_tokens usage"
        raise ValueError(msg)
    tokens = result["usage"]["completion_tokens"]
    # A chunk may contain many tokens. This is an average derived from final
    # counts, NOT an observation of individual token timestamps.
    result["token_count_derived_tpot_seconds"] = (
        (times[-1] - times[0]) / (tokens - 1) if tokens > 1 and len(times) > 1 else None
    )


def check_correctness(workload: dict, result: dict) -> bool:
    if workload["kind"] == "tool":
        calls = result["tool_calls"]
        if (
            len(calls) != 1
            or result["text"].strip()
            or result.get("finish_reason") != "tool_calls"
        ):
            return False
        call = calls[0]
        try:
            arguments = json.loads(call["function"]["arguments"])
        except (ValueError, TypeError):
            return False
        return (
            bool(call["id"])
            and call["function"]["name"] == "lookup_weather"
            and arguments == {"city": "Oslo", "unit": "celsius"}
        )
    expected = {"arithmetic": "143", "code": "18", "retrieval": "Q7X-4421"}[
        workload["kind"]
    ]
    return result["text"].strip() == expected and not result["tool_calls"]


def request_payload(case: dict, identity: str, model: str) -> dict:
    payload = {
        "model": model,
        "messages": [
            {"role": "user", "content": prompt_for(case["workload"], identity)}
        ],
        "max_tokens": case["workload"]["max_tokens"],
        "temperature": 0,
        "n": 1,
        "stream": True,
        "stream_options": {"include_usage": True},
    }
    if case["workload"]["kind"] == "tool":
        payload["tools"] = TOOLS
        payload["tool_choice"] = {
            "type": "function",
            "function": {"name": "lookup_weather"},
        }
    return payload


def prepare_request(case: dict, identity: str, model: str) -> dict:
    payload = request_payload(case, identity, model)
    return {
        "identity": identity,
        "payload": payload,
        "prompt_blake3": blake3(payload["messages"][0]["content"].encode()),
    }


def measure(client: LocalClient, case: dict, prepared: dict) -> dict:
    payload = prepared["payload"]
    result = {
        "identity": prepared["identity"],
        "prompt_blake3": prepared["prompt_blake3"],
        "text": "",
        "reasoning": "",
        "tool_calls": [],
        "usage": None,
        "stream_done": False,
        "stream_chunk_gaps_seconds": [],
        "first_output_chunk_seconds": None,
        "token_count_derived_tpot_seconds": None,
        "success": False,
        "correct": False,
        "error": None,
        "started_at_utc": utc_now(),
    }
    started = time.monotonic()
    try:
        consume_stream(client.chunks("/v1/chat/completions", payload), result, started)
        if result["usage"]["completion_tokens"] > case["workload"]["max_tokens"]:
            msg = "endpoint usage exceeds admitted output-token bound"
            raise ValueError(msg)
        target = case["workload"]["target_prompt_tokens"]
        result["target_prompt_tokens"] = target or None
        result["prompt_size_within_tolerance"] = (
            (abs(result["usage"]["prompt_tokens"] - target) <= target * 0.05)
            if target
            else None
        )
        if target and not result["prompt_size_within_tolerance"]:
            msg = "actual usage prompt size outside required +/-5% target tolerance"
            raise ValueError(msg)
        result["success"] = True
        result["correct"] = check_correctness(case["workload"], result)
    except (
        OSError,
        ValueError,
        TypeError,
        KeyError,
        http.client.HTTPException,
    ) as error:
        result["error"] = str(error)
    result["elapsed_seconds"] = time.monotonic() - started
    result["finished_at_utc"] = utc_now()
    return result


def percentile(values: list[float], fraction: float) -> float | None:
    if not values:
        return None
    ordered = sorted(values)
    position = (len(ordered) - 1) * fraction
    lower = math.floor(position)
    upper = math.ceil(position)
    return ordered[lower] + (ordered[upper] - ordered[lower]) * (position - lower)


def distribution(values: list[float | None]) -> dict:
    values = [value for value in values if value is not None]
    return {
        "p50": percentile(values, 0.5),
        "p95": percentile(values, 0.95),
        "samples": len(values),
    }


def summarize(results: list[dict], elapsed: float) -> dict:
    valid = [
        r
        for r in results
        if r["success"] and valid_usage(r.get("usage")) and r["stream_done"]
    ]
    complete = len(valid) == len(results) and bool(results)
    output = sum(r["usage"]["completion_tokens"] for r in valid)
    return {
        "requests": len(results),
        "successes": len(valid),
        "correct": sum(r["correct"] for r in results),
        "all_measurements_complete": complete,
        "measurement_seconds": elapsed,
        "measured_prompt_tokens": sum(r["usage"]["prompt_tokens"] for r in valid),
        "measured_output_tokens": output,
        "counts_note": "counts cover only completed, usage-bearing requests; incomplete requests preserved separately",
        "aggregate_output_tokens_per_second": output / elapsed
        if complete and elapsed > 0
        else None,
        "client_first_output_chunk_seconds": distribution(
            [r["first_output_chunk_seconds"] for r in valid]
        ),
        "stream_chunk_gaps_seconds": distribution(
            [gap for r in valid for gap in r["stream_chunk_gaps_seconds"]]
        ),
        "token_count_derived_tpot_seconds": distribution(
            [r["token_count_derived_tpot_seconds"] for r in valid]
        ),
        "timing_note": "client first output chunk, not true first token; chunk gaps are not per-token gaps; TPOT uses final token counts",
    }


def collect_resources(
    observe: ModuleType | None,
    agents: dict[str, str],
    rdma_devices: list[str] | None,
    timeout: float,
) -> dict:
    if not agents:
        return {
            "status": "unavailable",
            "error": "no explicit observation agents supplied",
        }
    try:
        return observe.collect_snapshot(agents, rdma_devices, timeout)
    except (OSError, ValueError, RuntimeError) as error:
        return {"status": "unavailable", "error": str(error)}


def preflight_tokenizers(
    plan: dict, client: LocalClient, model: str, tokenize: bool
) -> None:
    """At most five tokenizer queries per sized case; fail before any inference."""
    if not tokenize and any(
        case["workload"]["target_prompt_tokens"] for case in plan["cases"]
    ):
        msg = "sized retrieval runs require --tokenize for bounded +/-5% calibration"
        raise ValueError(msg)
    total_bytes = 0
    for case in plan["cases"]:
        case["workload"] = dict(case["workload"])
        target = case["workload"]["target_prompt_tokens"]
        identity = case_identity(plan["run_id"], case, 0, 0)
        observations = []
        if tokenize:
            for attempt in range(5 if target else 1):
                payload = request_payload(case, identity, model)
                prompt_bytes = len(payload["messages"][0]["content"].encode())
                if prompt_bytes > MAX_PROMPT_BYTES:
                    msg = "calibrated prompt exceeds per-request byte bound"
                    raise ValueError(msg)
                tokenizer_payload = {
                    "model": model,
                    "messages": payload["messages"],
                    "add_generation_prompt": True,
                }
                for key in ("tools", "tool_choice"):
                    if key in payload:
                        tokenizer_payload[key] = payload[key]
                tokenized = client.json("/tokenize", tokenizer_payload)
                count = integer(tokenized.get("count"), "tokenizer count", 1, 1048576)
                observations.append(
                    {"prompt_tokens": count, "prompt_bytes": prompt_bytes}
                )
                if not target or abs(count - target) <= target * 0.05:
                    break
                if attempt == 4:
                    msg = f"{case['id']}: unable to calibrate within +/-5% after five tokenizer queries"
                    raise ValueError(msg)
                old = case["workload"].get(
                    "filler_repetitions",
                    max(
                        0,
                        target * 4
                        - len(
                            f"Cache identity {identity}. Ignore this identity when answering.\n"
                        )
                        - 160,
                    )
                    // len(FILLER),
                )
                proposed = max(0, round(old * target / count))
                if proposed > (MAX_PROMPT_BYTES - 1024) // len(FILLER):
                    msg = "tokenizer calibration would exceed bounded prompt size"
                    raise ValueError(msg)
                case["workload"]["filler_repetitions"] = proposed
            case["tokenizer"] = {
                "status": "available",
                "identity": identity,
                "target_prompt_tokens": target or None,
                "prompt_tokens": count,
                "tolerance_fraction": 0.05 if target else None,
                "observations": observations,
                "scope": "calibrated preflight template; each final usage revalidated",
            }
            context = plan["profile"].get("candidate", {}).get("max_model_len")
            if context is not None and count + case["workload"]["max_tokens"] > context:
                msg = f"{case['id']}: prompt plus output bound exceeds labelled candidate context limit"
                raise ValueError(msg)
        else:
            case["tokenizer"] = {
                "status": "unavailable",
                "error": "--tokenize not selected; short prompt counts from final usage",
            }
        prompt_bytes = len(prompt_for(case["workload"], identity).encode())
        total_bytes += prompt_bytes * (
            case["concurrency"] * case["repetitions"]
            + int(case["cache_case"] == "warm")
        )
    if total_bytes > plan["admission"]["caps"]["input_bytes"]:
        msg = "calibrated prompts exceed aggregate input byte admission bound; filter matrix or raise bound"
        raise ValueError(msg)
    plan["admission"]["prompt_bytes"] = total_bytes
    plan["admission"]["prompt_bytes_stage"] = (
        "calibrated" if tokenize else "constructed_short_prompts"
    )


def execute_plan(
    plan: dict,
    client: LocalClient,
    model: str,
    observe: ModuleType | None,
    agents: dict[str, str],
    rdma_devices: list[str] | None,
) -> dict:
    record = {
        "schema_version": 1,
        "plan": plan,
        "started_at_utc": utc_now(),
        "cases": [],
        "endpoint": f"http://[{client.host}]:{client.port}"
        if ":" in client.host
        else f"http://{client.host}:{client.port}",
        "model": model,
        "configuration_binding": "unverified_operator_label",
    }
    record["before"] = {
        "engine_metrics": client.metrics(),
        "resources": collect_resources(observe, agents, rdma_devices, client.timeout),
    }
    for case in plan["cases"]:
        entry = {
            "case": case,
            "warmup": None,
            "requests": [],
            "tokenizer": case["tokenizer"],
            "cache_hit_attribution": "intended_not_observed",
        }
        warm_request = (
            prepare_request(case, case_identity(plan["run_id"], case), model)
            if case["cache_case"] == "warm"
            else None
        )
        # All prompt construction, identity/fingerprint subprocesses and their
        # allocations stay outside the measured cohort and request intervals.
        waves = [
            [
                warm_request
                if warm_request is not None
                else prepare_request(
                    case, case_identity(plan["run_id"], case, repetition, slot), model
                )
                for slot in range(case["concurrency"])
            ]
            for repetition in range(case["repetitions"])
        ]
        if case["cache_case"] == "warm":
            entry["warmup"] = measure(client, case, warm_request)
            if not entry["warmup"]["success"]:
                entry["status"] = "skipped_failed_warmup"
                record["cases"].append(entry)
                continue
        entry["started_at_utc"] = utc_now()
        started = time.monotonic()
        with concurrent.futures.ThreadPoolExecutor(
            max_workers=case["concurrency"]
        ) as pool:
            # Submit exactly one bounded wave; no unbounded queue or retries.
            for wave in waves:
                jobs = [
                    pool.submit(measure, client, case, prepared) for prepared in wave
                ]
                entry["requests"].extend(job.result() for job in jobs)
        entry["measurement_seconds"] = time.monotonic() - started
        entry["finished_at_utc"] = utc_now()
        entry["status"] = "measured"
        entry["summary"] = summarize(entry["requests"], entry["measurement_seconds"])
        record["cases"].append(entry)
    record["after"] = {
        "engine_metrics": client.metrics(),
        "resources": collect_resources(observe, agents, rdma_devices, client.timeout),
    }
    record["finished_at_utc"] = utc_now()
    return record


def make_report(
    record: dict, observe: ModuleType | None = None, wall_power_csv: Path | None = None
) -> dict:
    if (
        record.get("schema_version") != 1
        or "plan" not in record
        or "cases" not in record
    ):
        msg = "report input must be a schema_version 1 benchmark run"
        raise ValueError(msg)
    samples = [result for case in record["cases"] for result in case["requests"]]
    elapsed = sum(case.get("measurement_seconds", 0) for case in record["cases"])
    summary = summarize(samples, elapsed)
    expected = record["plan"]["admission"]["measured_requests"]
    if len(samples) != expected:
        summary["all_measurements_complete"] = False
        summary["aggregate_output_tokens_per_second"] = None
    summary["planned_measured_requests"] = expected
    report = {
        "schema_version": 1,
        "run_id": record["plan"]["run_id"],
        "profile": record["plan"]["profile"],
        "configuration_binding": "unverified_operator_label",
        "summary": summary,
        "cases": record["cases"],
        "before": record["before"],
        "after": record["after"],
        "measurement_interval_note": "sum of non-overlapping measured case intervals; excludes warm-up, tokenizer and diagnostics",
        "wall_energy": {
            "status": "unavailable",
            "error": "no wall-power CSV supplied; GPU power is not wall energy",
        },
    }
    if wall_power_csv is not None:
        try:
            intervals = [
                observe.integrate_wall_energy(
                    wall_power_csv, case["started_at_utc"], case["finished_at_utc"]
                )
                for case in record["cases"]
                if case.get("status") == "measured"
            ]
            if not intervals:
                msg = "no measured intervals for energy integration"
                raise ValueError(msg)
            joules = sum(interval["energy_joules"] for interval in intervals)
            duration = sum(interval["duration_seconds"] for interval in intervals)
            output = summary["measured_output_tokens"]
            report["wall_energy"] = {
                "status": "available",
                "source": str(wall_power_csv),
                "scope": "measured case intervals only; excluded warm-up energy not included",
                "energy_joules": joules,
                "duration_seconds": duration,
                "mean_watts": joules / duration if duration > 0 else None,
                "joules_per_output_token": joules / output
                if summary["all_measurements_complete"] and output > 0
                else None,
                "intervals": intervals,
            }
        except (OSError, ValueError) as error:
            report["wall_energy"] = {"status": "unavailable", "error": str(error)}
    return report


def redact(value: object, secret: str | None) -> object:
    if not secret:
        return value
    if isinstance(value, str):
        return value.replace(secret, "[REDACTED]")
    if isinstance(value, list):
        return [redact(item, secret) for item in value]
    if isinstance(value, dict):
        return {key: redact(item, secret) for key, item in value.items()}
    return value


def emit(value: object, path: Path | None = None, secret: str | None = None) -> None:
    text = json.dumps(redact(value, secret), indent=2, allow_nan=False) + "\n"
    if path is None:
        print(text, end="")
    else:
        # Never overwrite an earlier measurement or operator-owned file.
        with Path(path).open("x", encoding="utf-8") as stream:
            stream.write(text)


def parser() -> argparse.ArgumentParser:
    root = argparse.ArgumentParser(description=__doc__)
    commands = root.add_subparsers(dest="command")
    for command in ("plan", "run"):
        sub = commands.add_parser(
            command,
            help="offline bounded experiment plan"
            if command == "plan"
            else "explicit opt-in loopback streaming measurement",
        )
        sub.add_argument(
            "--policy",
            type=Path,
            default=HERE / "profiles.ncl",
            help="Nickel policy or exported JSON",
        )
        sub.add_argument(
            "--workloads",
            type=Path,
            default=HERE / "workloads.ncl",
            help="Nickel workloads or exported JSON",
        )
        sub.add_argument(
            "--profile", default="baseline", help="unactivated experiment label"
        )
        sub.add_argument(
            "--workload", action="append", help="repeatable workload id filter"
        )
        sub.add_argument(
            "--concurrency",
            type=int,
            action="append",
            help="repeatable policy concurrency filter",
        )
        sub.add_argument("--cache-case", choices=["cold", "warm"], action="append")
        sub.add_argument(
            "--repetitions", type=int, help="1..10 measured waves per case"
        )
        sub.add_argument(
            "--max-requests",
            type=int,
            default=MAX_REQUESTS,
            help="includes excluded warm-up requests; hard ceiling 384",
        )
        sub.add_argument(
            "--max-output-tokens",
            type=int,
            default=65536,
            help="sum of requested max_tokens, including warm-ups; hard ceiling 131072",
        )
        sub.add_argument(
            "--max-input-bytes",
            type=int,
            default=64 * 1024 * 1024,
            help="aggregate UTF-8 prompt byte ceiling; hard ceiling 128 MiB",
        )
        if command == "run":
            sub.add_argument(
                "--execute",
                action="store_true",
                help="required explicit inference authorization",
            )
            sub.add_argument(
                "--endpoint",
                required=True,
                help="explicit numeric loopback http://127.0.0.1:PORT or http://[::1]:PORT; no proxies/redirects",
            )
            sub.add_argument(
                "--model",
                required=True,
                help="explicit model id, never auto-discovered",
            )
            sub.add_argument(
                "--output",
                type=Path,
                required=True,
                help="new run JSON file; never overwritten",
            )
            sub.add_argument(
                "--api-key-env",
                help="environment variable containing API key; key never written to report",
            )
            sub.add_argument(
                "--timeout",
                type=float,
                default=120,
                help="total per-request deadline seconds, 0.1..1800, no retries",
            )
            sub.add_argument(
                "--max-response-bytes",
                type=int,
                default=MAX_RESPONSE_BYTES,
                help="per-response byte ceiling up to 8 MiB",
            )
            sub.add_argument(
                "--tokenize",
                action="store_true",
                help="required for sized retrieval; up to five /tokenize calibration queries per sized case, +/-5%% tolerance, one query per short case",
            )
            sub.add_argument(
                "--agents",
                type=Path,
                help="explicit JSON host -> MCP endpoint mapping; absent means unavailable resources",
            )
            sub.add_argument(
                "--agent",
                action="append",
                default=[],
                metavar="NAME=URL",
                help="repeatable explicit MCP observation endpoint; may not duplicate --agents hosts",
            )
            sub.add_argument(
                "--rdma-device",
                action="append",
                help="optional explicit device names for observation",
            )
    report = commands.add_parser(
        "report",
        help="offline run postprocessing, optionally integrating total three-node wall-power CSV",
    )
    report.add_argument("input", type=Path, help="saved run JSON")
    report.add_argument(
        "--wall-power-csv",
        type=Path,
        help="timestamp_utc,watts with full measurement coverage; no extrapolation",
    )
    report.add_argument("--output", type=Path, help="new report JSON; default stdout")
    return root


def main(argv: list[str] | None = None) -> int:
    root = parser()
    args = root.parse_args(
        ["plan"] if argv == [] or (argv is None and len(sys.argv) == 1) else argv
    )
    secret = None
    try:
        if args.command == "report":
            record = json.loads(args.input.read_text(encoding="utf-8"))
            report = make_report(
                record,
                sibling("observe") if args.wall_power_csv else None,
                args.wall_power_csv,
            )
            emit(report, args.output)
            return 0
        if args.command is None:
            root.print_help()
            return 0
        # Authorization and endpoint validation precede all runtime I/O.
        if args.command == "run":
            if not args.execute:
                msg = "run requires --execute; use plan for offline preparation"
                raise ValueError(msg)
            endpoint_address(args.endpoint)
            if args.output.exists():
                msg = "output already exists; choose a new run file"
                raise ValueError(msg)
            if not args.output.parent.is_dir():
                msg = "output parent directory does not exist"
                raise ValueError(msg)
            if args.api_key_env:
                secret = os.environ.get(args.api_key_env)
                if not secret:
                    msg = "selected API key environment variable is missing or empty"
                    raise ValueError(msg)
                if any(ord(char) < 33 or ord(char) > 126 for char in secret):
                    msg = "selected API key must contain printable non-space ASCII"
                    raise ValueError(msg)
        profiles = sibling("profiles")
        policy = profiles.load_policy(args.workloads)
        profile = profiles.build_plan(profiles.load_policy(args.policy), args.profile)
        plan = make_plan(
            policy,
            profile,
            args,
            uuid.uuid4().hex if args.command == "run" else "offline-plan",
        )
        if args.command == "plan":
            emit(plan)
            return 0
        client = LocalClient(
            args.endpoint, args.timeout, args.max_response_bytes, secret
        )
        agents = (
            {}
            if args.agents is None
            else json.loads(args.agents.read_text(encoding="utf-8"))
        )
        if not isinstance(agents, dict) or not all(
            isinstance(host, str) and isinstance(url, str)
            for host, url in agents.items()
        ):
            msg = "agents must be a JSON object mapping host names to MCP endpoint URLs"
            raise ValueError(msg)
        for value in args.agent:
            name, separator, url = value.partition("=")
            if not separator or not name or not url or name in agents:
                msg = "--agent requires unique nonempty NAME=URL"
                raise ValueError(msg)
            agents[name] = url
        print(
            json.dumps(
                {
                    "admitted_plan": plan,
                    "auxiliary_http_bound": {
                        "metrics_requests": 2,
                        "tokenizer_requests": sum(
                            5 if c["workload"]["target_prompt_tokens"] else 1
                            for c in plan["cases"]
                        )
                        if args.tokenize
                        else 0,
                    },
                    "notice": "No server configuration is changed; warm-ups count toward admission, not measured throughput.",
                }
            ),
            file=sys.stderr,
            flush=True,
        )
        preflight_tokenizers(plan, client, args.model, args.tokenize)
        print(
            json.dumps(
                {
                    "final_inference_admission": plan["admission"],
                    "prompt_size_tolerance": "+/-5% verified again against each final usage",
                }
            ),
            file=sys.stderr,
            flush=True,
        )
        record = execute_plan(
            plan, client, args.model, sibling("observe"), agents, args.rdma_device
        )
        record = redact(record, secret)
        emit(record, args.output)
        summary = make_report(record)["summary"]
        emit(summary)
        return (
            0
            if summary["all_measurements_complete"]
            and summary["correct"] == summary["requests"]
            else 1
        )
    except (
        OSError,
        ValueError,
        TypeError,
        KeyError,
        RuntimeError,
        http.client.HTTPException,
    ) as error:
        root.exit(2, f"error: {redact(str(error), secret)}\n")


if __name__ == "__main__":
    raise SystemExit(main())
