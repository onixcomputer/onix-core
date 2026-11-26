#!/usr/bin/env python3
"""Opt-in read-only Spark MCP observations and total three-node wall energy.

Nothing is contacted at import time. ``collect_snapshot`` is the only network
entry point; its URLs must name the host agents' existing JSON-RPC MCP endpoints.
GPU power is a device diagnostic, never a substitute for external wall power.
"""

from __future__ import annotations

import csv
import http.client
import io
import itertools
import json
import math
import re
import urllib.parse
import urllib.request
from datetime import UTC, datetime
from pathlib import Path

_UTC = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|\+00:00)\Z")
_STAMP = re.compile(r"\[([^\s\]]+) ([^\]]+)\] ([^\n]+)\n(.*)", re.DOTALL)
_MAX_RESPONSE_BYTES = 256 * 1024
_GPU_COLUMNS = {
    "utilization.gpu [%]": ("utilization_percent", "%"),
    "clocks.current.sm [MHz]": ("sm_clock_mhz", "MHz"),
    "temperature.gpu": ("temperature_celsius", ""),
    "power.draw [W]": ("gpu_power_watts", "W"),
    "memory.total [MiB]": ("memory_total_mib", "MiB"),
    "memory.used [MiB]": ("memory_used_mib", "MiB"),
}
_MISSING = {"N/A", "[N/A]", "[Not Supported]", "Not Supported"}


def _utc(value: str) -> datetime:
    if not isinstance(value, str) or not _UTC.fullmatch(value):
        msg = "timestamp must be ISO-8601 UTC (Z or +00:00), with at most six fractional digits"
        raise ValueError(msg)
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def _now() -> str:
    return datetime.now(UTC).isoformat()


def _nonnegative(value: str) -> float:
    number = float(value)
    if not math.isfinite(number) or number < 0:
        msg = "measurement must be finite and nonnegative"
        raise ValueError(msg)
    return number


def integrate_wall_energy(csv_path: Path, start_utc: str, end_utc: str) -> dict:
    """Integrate total three-node wall watts over exactly [start, end].

    CSV must contain exactly ``timestamp_utc,watts`` (either column order).
    All rows, even outside the run, must be valid and strictly time ordered.
    Boundary power is linearly interpolated, never extrapolated. Invalid input
    raises ValueError; missing/unreadable files raise OSError for the runner to
    report as unavailable. The caller attests that watts covers all three nodes.
    """
    start, end = _utc(start_utc), _utc(end_utc)
    if end <= start:
        msg = "run end must be strictly after start"
        raise ValueError(msg)
    samples = []
    with Path(csv_path).open(newline="", encoding="utf-8") as stream:
        rows = csv.reader(stream, strict=True)
        try:
            header = next(rows, None)
            if header is None or sorted(header) != ["timestamp_utc", "watts"]:
                msg = "wall-power CSV requires exactly timestamp_utc,watts columns"
                raise ValueError(msg)
            time_index, watts_index = (
                header.index("timestamp_utc"),
                header.index("watts"),
            )
            for line, row in enumerate(rows, 2):
                if len(row) != 2:
                    msg = f"wall-power CSV row {line}: expected two fields"
                    raise ValueError(msg)
                try:
                    timestamp, watts = (
                        _utc(row[time_index]),
                        _nonnegative(row[watts_index]),
                    )
                except ValueError as exc:
                    msg = f"wall-power CSV row {line}: {exc}"
                    raise ValueError(msg) from exc
                if samples and timestamp <= samples[-1][0]:
                    msg = f"wall-power CSV row {line}: timestamps must be strictly increasing"
                    raise ValueError(msg)
                samples.append((timestamp, watts))
        except csv.Error as exc:
            msg = f"invalid wall-power CSV: {exc}"
            raise ValueError(msg) from exc
    if len(samples) < 2 or samples[0][0] > start or samples[-1][0] < end:
        msg = "wall-power CSV does not cover both run boundaries; extrapolation is forbidden"
        raise ValueError(msg)
    areas = []
    for (left, watts_left), (right, watts_right) in itertools.pairwise(samples):
        low, high = max(left, start), min(right, end)
        if high <= low:
            continue
        seconds = (right - left).total_seconds()
        # Weighted interpolation avoids overflow in (watts_right - watts_left).
        low_fraction = (low - left).total_seconds() / seconds
        high_fraction = (high - left).total_seconds() / seconds
        low_watts = watts_left * (1 - low_fraction) + watts_right * low_fraction
        high_watts = watts_left * (1 - high_fraction) + watts_right * high_fraction
        areas.append((low_watts / 2 + high_watts / 2) * (high - low).total_seconds())
    try:
        energy = math.fsum(areas)
    except OverflowError as exc:
        msg = "wall energy exceeds finite numeric range"
        raise ValueError(msg) from exc
    if not math.isfinite(energy):
        msg = "wall energy exceeds finite numeric range"
        raise ValueError(msg)
    duration = (end - start).total_seconds()
    return {
        "energy_joules": energy,
        "duration_seconds": duration,
        "mean_watts": energy / duration,
        "source": str(csv_path),
        "scope": "total_three_node_wall_power",
        "start_utc": start.isoformat(),
        "end_utc": end.isoformat(),
        "integration": "piecewise_linear_trapezoids_no_extrapolation",
    }


def _parse_gpu(body: str) -> tuple[dict, list[str]]:
    rows = list(csv.reader(io.StringIO(body), strict=True))
    if len(rows) < 2:
        msg = "GPU query returned no CSV measurements"
        raise ValueError(msg)
    header = [field.strip() for field in rows[0]]
    # nvidia-smi names this field clocks.current.sm for --query-gpu=clocks.sm.
    header = [
        "clocks.current.sm [MHz]" if name == "clocks.sm [MHz]" else name
        for name in header
    ]
    if len(set(header)) != len(header) or set(header) != {"name", *_GPU_COLUMNS}:
        msg = "GPU query CSV has unexpected or duplicate columns"
        raise ValueError(msg)
    devices, errors = [], []
    for index, row in enumerate(rows[1:]):
        if len(row) != len(header):
            msg = f"GPU CSV row {index + 2} has wrong field count"
            raise ValueError(msg)
        values = dict(zip(header, (field.strip() for field in row), strict=False))
        if not values["name"]:
            msg = "GPU CSV device name is empty"
            raise ValueError(msg)
        device = {"name": values["name"]}
        for column, (key, unit) in _GPU_COLUMNS.items():
            text = values[column]
            device[key] = None
            if text in _MISSING:
                errors.append(f"GPU {index} {key}: unavailable ({text})")
                continue
            if unit and text.endswith(" " + unit):
                text = text[: -(len(unit) + 1)].strip()
            try:
                number = _nonnegative(text)
                if key == "utilization_percent" and number > 100:
                    msg = "utilization exceeds 100 percent"
                    raise ValueError(msg)
                device[key] = number
            except ValueError as exc:
                errors.append(f"GPU {index} {key}: {exc}")
        devices.append(device)
    return {
        "devices": devices,
        "power_scope": "gpu_device_only_not_wall_power",
        "power_source": "nvidia_smi_driver_reported",
    }, errors


def _parse_meminfo(body: str) -> tuple[dict, list[str]]:
    byte_fields, count_fields, errors = {}, {}, []
    seen = set()
    for line in body.splitlines():
        match = re.fullmatch(r"([A-Za-z_()0-9]+):\s+(\d+)(?:\s+(kB))?\s*", line)
        if not match:
            errors.append(f"invalid meminfo line: {line}")
            continue
        key, value, unit = match.groups()
        if key in seen:
            msg = f"duplicate meminfo field {key}"
            raise ValueError(msg)
        seen.add(key)
        (byte_fields if unit else count_fields)[key] = int(value) * (
            1024 if unit else 1
        )
    if not byte_fields:
        msg = "no memory byte measurements available"
        raise ValueError(msg)
    for required in ("MemTotal", "MemAvailable"):
        if required not in byte_fields:
            errors.append(f"{required}: unavailable")
    return {"bytes": byte_fields, "counts": count_fields}, errors


def _parse_rdma(body: str) -> tuple[dict, list[str]]:
    devices, errors = {}, []
    counters = None
    for line in body.splitlines():
        group = re.fullmatch(r"# ([^/\s]+)/(counters|hw_counters)", line)
        if group:
            device, name = group.groups()
            groups = devices.setdefault(device, {})
            if name in groups:
                msg = f"duplicate RDMA group {device}/{name}"
                raise ValueError(msg)
            counters = groups[name] = {}
            continue
        if counters is None or " = " not in line:
            errors.append(f"invalid RDMA line: {line}")
            continue
        name, value = line.split(" = ", 1)
        if not re.fullmatch(r"[A-Za-z0-9_]+", name) or name in counters:
            msg = "invalid or duplicate RDMA counter name"
            raise ValueError(msg)
        if re.fullmatch(r"\d+", value):
            counters[name] = int(value)
        else:
            counters[name] = None
            errors.append(f"RDMA {name}: unavailable ({value})")
    if not any(
        value is not None
        for groups in devices.values()
        for group in groups.values()
        for value in group.values()
    ):
        msg = "no RDMA counters available"
        raise ValueError(msg)
    return {
        "devices": devices,
        "counter_scope": "lifetime_totals_not_rates",
        "units": "raw_agent_counter_units_not_converted_to_bytes",
    }, errors


def parse_observation(tool: str, text: str) -> dict:
    """Parse the existing agent's timestamped tool text, retaining raw evidence.

    ``ok`` means parsed without missing fields; ``partial`` has usable values and
    explicit errors; ``unavailable`` has no trustworthy parsed measurement.
    The agent timestamp is reported separately from local request timestamps.
    """
    result = {"status": "unavailable", "raw": text, "parsed": None, "errors": []}
    try:
        match = _STAMP.fullmatch(text)
        if not match:
            msg = "missing or malformed agent timestamp header"
            raise ValueError(msg)
        host, timestamp, source, body = match.groups()
        result.update(
            reported_host=host,
            observed_at_utc=_utc(timestamp).isoformat(),
            source=source,
        )
        if "[truncated at " in body:
            msg = "agent output is truncated"
            raise ValueError(msg)
        if body.startswith("("):
            raise ValueError(body)
        parsers = {
            "gpu": _parse_gpu,
            "meminfo": _parse_meminfo,
            "rdma_counters": _parse_rdma,
        }
        if tool not in parsers:
            msg = f"unsupported observation tool: {tool}"
            raise ValueError(msg)
        parser = parsers[tool]
        result["parsed"], result["errors"] = parser(body)
        result["status"] = "partial" if result["errors"] else "ok"
    except (ValueError, csv.Error) as exc:
        result["errors"].append(str(exc))
    return result


class _ToolError(ValueError):
    def __init__(self, text: str) -> None:
        super().__init__(f"MCP tool error: {text}")
        self.raw = text


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(
        self, req: object, fp: object, code: int, msg: str, headers: object, newurl: str
    ) -> None:
        return None


def _call_tool(endpoint: str, tool: str, arguments: dict, timeout: float) -> str:
    parts = urllib.parse.urlsplit(endpoint)
    if (
        parts.scheme not in ("http", "https")
        or not parts.hostname
        or parts.username
        or parts.password
        or parts.fragment
    ):
        msg = "agent endpoint must be an explicit HTTP(S) URL without credentials or fragment"
        raise ValueError(msg)
    request = urllib.request.Request(
        endpoint,
        data=json.dumps(
            {
                "jsonrpc": "2.0",
                "id": 1,
                "method": "tools/call",
                "params": {"name": tool, "arguments": arguments},
            }
        ).encode(),
        headers={"Content-Type": "application/json", "Accept": "application/json"},
        method="POST",
    )
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), _NoRedirect())
    with opener.open(request, timeout=timeout) as response:
        payload = response.read(_MAX_RESPONSE_BYTES + 1)
    if len(payload) > _MAX_RESPONSE_BYTES:
        msg = "MCP response exceeds size limit"
        raise ValueError(msg)
    reply = json.loads(payload)
    if (
        not isinstance(reply, dict)
        or reply.get("jsonrpc") != "2.0"
        or type(reply.get("id")) is not int
        or reply["id"] != 1
    ):
        msg = "invalid MCP JSON-RPC response or request id"
        raise ValueError(msg)
    if "error" in reply:
        msg = f"MCP JSON-RPC error: {reply['error']}"
        raise ValueError(msg)
    result = reply.get("result")
    if not isinstance(result, dict):
        msg = "MCP response is missing a tool result"
        raise TypeError(msg)
    content = result.get("content")
    if (
        not isinstance(content, list)
        or not content
        or any(
            not isinstance(block, dict)
            or block.get("type") != "text"
            or not isinstance(block.get("text"), str)
            for block in content
        )
    ):
        msg = "MCP result must contain text blocks"
        raise ValueError(msg)
    text = "\n".join(block["text"] for block in content)
    if result.get("isError"):
        raise _ToolError(text)
    return text


def collect_snapshot(
    agents: dict[str, str], rdma_devices: list[str] | None = None, timeout: float = 10.0
) -> dict:
    """Explicitly read GPU, memory and RDMA diagnostics from supplied agents.

    ``timeout`` is per MCP request. ``None`` requests all RDMA devices using the
    agent's empty selector; an empty list skips RDMA. Calls are sequential, so
    timestamps delimit each observation, not an asserted simultaneous sample.
    Transport, tool and parsing failures are preserved per tool without hiding
    other hosts' observations. Empty agents is explicitly unavailable, not zero.
    """
    if not math.isfinite(timeout) or timeout <= 0:
        msg = "timeout must be finite and positive"
        raise ValueError(msg)
    if rdma_devices is not None:
        if any(
            not isinstance(device, str) or not re.fullmatch(r"[A-Za-z0-9_.:-]+", device)
            for device in rdma_devices
        ) or len(set(rdma_devices)) != len(rdma_devices):
            msg = "RDMA devices must be unique nonempty device names"
            raise ValueError(msg)
    snapshot = {
        "started_at_utc": _now(),
        "hosts": {},
        "errors": [],
        "status": "unavailable",
    }
    if not agents:
        snapshot["errors"].append("no agent endpoints supplied")
    for host, endpoint in agents.items():
        records = {}
        calls = [("gpu", "gpu", {"args": "query"}), ("meminfo", "meminfo", {})]
        calls.extend(
            (f"rdma_counters:{device or '*'}", "rdma_counters", {"device": device})
            for device in ([""] if rdma_devices is None else rdma_devices)
        )
        for key, tool, arguments in calls:
            started = _now()
            try:
                text = _call_tool(endpoint, tool, arguments, timeout)
                record = parse_observation(tool, text)
            except (OSError, ValueError, TypeError, http.client.HTTPException) as exc:
                record = {
                    "status": "error",
                    "raw": getattr(exc, "raw", None),
                    "parsed": None,
                    "errors": [f"{type(exc).__name__}: {exc}"],
                }
            record.update(started_at_utc=started, finished_at_utc=_now())
            records[key] = record
        if rdma_devices == []:
            records["rdma_counters"] = {
                "status": "unavailable",
                "raw": None,
                "parsed": None,
                "errors": ["RDMA observation not requested"],
            }
        statuses = [record["status"] for record in records.values()]
        status = (
            "ok"
            if all(value == "ok" for value in statuses)
            else "partial"
            if any(value in ("ok", "partial") for value in statuses)
            else "unavailable"
        )
        snapshot["hosts"][host] = {"status": status, "observations": records}
    statuses = [host["status"] for host in snapshot["hosts"].values()]
    if statuses:
        snapshot["status"] = (
            "ok"
            if all(value == "ok" for value in statuses)
            else "partial"
            if any(value in ("ok", "partial") for value in statuses)
            else "unavailable"
        )
    snapshot["finished_at_utc"] = _now()
    return snapshot
