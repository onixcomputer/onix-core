"""Measurement boundaries, parsing failures and local MCP protocol behavior."""

from __future__ import annotations

import importlib.util
import json
import socket
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from types import ModuleType

import pytest

SCRIPT = (
    Path(__file__).resolve().parent.parent / "scripts/spark-optimization/observe.py"
)


@pytest.fixture(scope="module")
def observe() -> ModuleType:
    spec = importlib.util.spec_from_file_location(
        "spark_optimization_observe_tests", SCRIPT
    )
    assert spec is not None
    assert spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def stamped(body: str, timestamp: str = "2026-10-27T12:00:00Z") -> str:
    return f"[spark-e442 {timestamp}] diagnostic source\n{body}"


def gpu_csv() -> str:
    return (
        "name, utilization.gpu [%], clocks.current.sm [MHz], temperature.gpu, "
        "power.draw [W], memory.total [MiB], memory.used [MiB]\n"
        '"NVIDIA, GB10", 95 %, 2197 MHz, 61, 104.5 W, [N/A], N/A\n'
    )


def wall_csv(tmp_path: Path, rows: str) -> Path:
    path = tmp_path / "three-node-wall.csv"
    path.write_text("timestamp_utc,watts\n" + rows, encoding="utf-8")
    return path


def test_wall_integrates_interpolated_boundaries_and_interior_knots(observe, tmp_path):
    path = wall_csv(
        tmp_path,
        "2026-10-27T12:00:00Z,0\n2026-10-27T12:00:02Z,100\n2026-10-27T12:00:10Z,20\n",
    )
    result = observe.integrate_wall_energy(
        path, "2026-10-27T12:00:01Z", "2026-10-27T12:00:06Z"
    )
    assert result["energy_joules"] == pytest.approx(395)
    assert result["duration_seconds"] == 5
    assert result["mean_watts"] == pytest.approx(79)


def test_wall_exact_sample_boundaries_exclude_adjacent_intervals(observe, tmp_path):
    path = wall_csv(
        tmp_path,
        "2026-10-27T11:59:59Z,99999\n"
        "2026-10-27T12:00:00.250000Z,300\n"
        "2026-10-27T12:00:00.750000Z,500\n"
        "2026-10-27T12:00:02Z,99999\n",
    )
    result = observe.integrate_wall_energy(
        path, "2026-10-27T12:00:00.250000+00:00", "2026-10-27T12:00:00.750000Z"
    )
    assert result["energy_joules"] == pytest.approx(200)
    assert result["duration_seconds"] == 0.5


@pytest.mark.parametrize("watts", ["nan", "inf", "-inf", "-0.1", "", "300 W"])
def test_wall_rejects_invalid_power_even_outside_run(observe, tmp_path, watts):
    path = wall_csv(
        tmp_path,
        f"2026-10-27T11:59:59Z,{watts}\n"
        "2026-10-27T12:00:00Z,300\n"
        "2026-10-27T12:00:01Z,400\n",
    )
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        observe.integrate_wall_energy(
            path, "2026-10-27T12:00:00Z", "2026-10-27T12:00:01Z"
        )


@pytest.mark.parametrize(
    "rows",
    [
        "2026-10-27T12:00:00Z,300\n2026-10-27T12:00:00+00:00,400\n",
        "2026-10-27T12:00:01Z,300\n2026-10-27T12:00:00Z,400\n",
        "2026-10-27T12:00:00,300\n2026-10-27T12:00:01Z,400\n",
        "2026-10-27T12:00:00+01:00,300\n2026-10-27T12:00:01Z,400\n",
        "2026-10-27 12:00:00Z,300\n2026-10-27T12:00:01Z,400\n",
        "2026-10-27T12:00:00.1234567Z,300\n2026-10-27T12:00:01Z,400\n",
        "2026-10-27T12:00:00Z,300,extra\n2026-10-27T12:00:01Z,400\n",
    ],
)
def test_wall_rejects_ambiguous_or_unordered_samples(observe, tmp_path, rows):
    path = wall_csv(tmp_path, rows)
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        observe.integrate_wall_energy(
            path, "2026-10-27T12:00:00Z", "2026-10-27T12:00:01Z"
        )


@pytest.mark.parametrize(
    ("start", "end"),
    [
        ("2026-10-27T11:59:59Z", "2026-10-27T12:00:01Z"),
        ("2026-10-27T12:00:00Z", "2026-10-27T12:00:02Z"),
        ("2026-10-27T12:00:00Z", "2026-10-27T12:00:00Z"),
        ("2026-10-27T12:00:01Z", "2026-10-27T12:00:00Z"),
    ],
)
def test_wall_never_extrapolates_or_integrates_empty_runs(
    observe, tmp_path, start, end
):
    path = wall_csv(tmp_path, "2026-10-27T12:00:00Z,300\n2026-10-27T12:00:01Z,400\n")
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        observe.integrate_wall_energy(path, start, end)


@pytest.mark.parametrize(
    "content",
    [
        "timestamp_utc,watts\n",
        "timestamp_utc,watts\n2026-10-27T12:00:00Z,300\n",
        "timestamp_utc,gpu_watts\n2026-10-27T12:00:00Z,300\n",
        "timestamp_utc,watts,watts\n2026-10-27T12:00:00Z,300,300\n",
    ],
)
def test_wall_requires_total_power_schema_and_boundary_coverage(
    observe, tmp_path, content
):
    path = tmp_path / "bad.csv"
    path.write_text(content, encoding="utf-8")
    with pytest.raises(ValueError, check=lambda error: type(error) is ValueError):
        observe.integrate_wall_energy(
            path, "2026-10-27T12:00:00Z", "2026-10-27T12:00:01Z"
        )


def test_missing_wall_file_does_not_become_zero_energy(observe, tmp_path):
    with pytest.raises(FileNotFoundError):
        observe.integrate_wall_energy(
            tmp_path / "missing.csv", "2026-10-27T12:00:00Z", "2026-10-27T12:00:01Z"
        )


def test_gpu_keeps_unavailable_memory_distinct_from_zero_and_preserves_timestamp(
    observe,
):
    text = stamped(gpu_csv(), "2026-10-27T12:00:00.123456+00:00")
    result = observe.parse_observation("gpu", text)
    device = result["parsed"]["devices"][0]
    assert result["status"] == "partial"
    assert result["raw"] == text
    assert result["observed_at_utc"] == "2026-10-27T12:00:00.123456+00:00"
    assert device["name"] == "NVIDIA, GB10"
    assert device["sm_clock_mhz"] == 2197
    assert device["gpu_power_watts"] == 104.5
    assert device["memory_total_mib"] is None
    assert device["memory_used_mib"] is None
    assert any("memory_used_mib" in error for error in result["errors"])


@pytest.mark.parametrize("value", ["nan", "inf", "-10 W", "107 %"])
def test_gpu_rejects_invalid_measurements_without_inventing_zero(observe, value):
    text = gpu_csv().replace("95 %", value)
    result = observe.parse_observation("gpu", stamped(text))
    assert result["parsed"]["devices"][0]["utilization_percent"] is None
    assert any("utilization_percent" in error for error in result["errors"])


def test_meminfo_separates_kibibytes_from_unitless_counts(observe):
    result = observe.parse_observation(
        "meminfo",
        stamped("MemTotal: 1024 kB\nMemAvailable: 0 kB\nHugePages_Total: 7\n"),
    )
    assert result["status"] == "ok"
    assert result["parsed"]["bytes"] == {"MemTotal": 1048576, "MemAvailable": 0}
    assert result["parsed"]["counts"] == {"HugePages_Total": 7}
    partial = observe.parse_observation(
        "meminfo", stamped("MemTotal: 1024 kB\nMemAvailable: not readable\n")
    )
    assert "MemAvailable" not in partial["parsed"]["bytes"]
    assert partial["status"] == "partial"


def test_rdma_keeps_counter_identity_integer_precision_and_read_failures(observe):
    result = observe.parse_observation(
        "rdma_counters",
        stamped(
            "# mlx5_0/counters\nport_xmit_data = 18446744073709551615\nport_rcv_data = 0\n# mlx5_0/hw_counters\nrx_write_requests = (/sys/path: PermissionError)\n# mlx5_1/counters\nport_xmit_data = 17\n"
        ),
    )
    devices = result["parsed"]["devices"]
    assert devices["mlx5_0"]["counters"]["port_xmit_data"] == 18446744073709551615
    assert devices["mlx5_0"]["counters"]["port_rcv_data"] == 0
    assert devices["mlx5_0"]["hw_counters"]["rx_write_requests"] is None
    assert devices["mlx5_1"]["counters"]["port_xmit_data"] == 17
    assert result["status"] == "partial"


@pytest.mark.parametrize(
    ("tool", "text"),
    [
        ("meminfo", "MemTotal: 1024 kB\n"),
        ("meminfo", stamped("MemTotal: 1024 kB", "2026-10-27T12:00:00")),
        ("meminfo", stamped("MemTotal: 1 kB\nMemTotal: 2 kB\n")),
        ("gpu", stamped("(nvidia-smi is not installed on spark-e442)")),
        ("gpu", stamped("name, power.draw [W]\nGB10, 100 W\n")),
        ("rdma_counters", stamped("(no infiniband devices)")),
        ("rdma_counters", stamped("# mlx5_0/counters\nx = 1\nx = 2\n")),
        (
            "rdma_counters",
            stamped("# mlx5_0/counters\nx = 1\n\n[truncated at 65536 bytes of 70000]"),
        ),
    ],
)
def test_untrusted_or_missing_observations_are_explicitly_unavailable(
    observe, tool, text
):
    result = observe.parse_observation(tool, text)
    assert result["status"] == "unavailable"
    assert result["parsed"] is None
    assert result["errors"]
    assert result["raw"] == text


@pytest.fixture
def agent_server():
    requested_paths = []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            requested_paths.append(self.path)
            request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            tool = request["params"]["name"]
            if self.path == "/redirect":
                self.send_response(307)
                self.send_header("Location", "/must-not-follow")
                self.end_headers()
                return
            if self.path == "/broken":
                payload = {
                    "jsonrpc": "2.0",
                    "id": 1,
                    "error": {"message": "agent unavailable"},
                }
            else:
                bodies = {
                    "gpu": gpu_csv(),
                    "meminfo": "MemTotal: 4096 kB\nMemAvailable: 2048 kB\n",
                    "rdma_counters": "(no infiniband devices)",
                }
                payload = {
                    "jsonrpc": "2.0",
                    "id": 1,
                    "result": {
                        "content": [{"type": "text", "text": stamped(bodies[tool])}],
                        "isError": False,
                    },
                }
                if self.path == "/wrong-id":
                    payload["id"] = 2
                if self.path == "/tool-error":
                    payload["result"]["isError"] = True
            data = json.dumps(payload).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield f"http://127.0.0.1:{server.server_port}", requested_paths
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


def test_collect_reads_local_agent_and_preserves_partial_availability(
    observe, agent_server, monkeypatch
):
    # A configured environment proxy must not receive explicit diagnostics.
    monkeypatch.setenv("http_proxy", "http://127.0.0.1:1")
    monkeypatch.setenv("no_proxy", "")
    endpoint, _ = agent_server
    result = observe.collect_snapshot(
        {"head": endpoint + "/mcp", "failed": endpoint + "/broken"}
    )
    assert result["status"] == "partial"
    observations = result["hosts"]["head"]["observations"]
    assert observations["gpu"]["parsed"]["devices"][0]["gpu_power_watts"] == 104.5
    assert observations["meminfo"]["parsed"]["bytes"]["MemAvailable"] == 2097152
    assert observations["rdma_counters:*"]["status"] == "unavailable"
    assert observations["rdma_counters:*"]["parsed"] is None
    assert (
        result["started_at_utc"]
        <= observations["gpu"]["started_at_utc"]
        <= observations["gpu"]["finished_at_utc"]
        <= result["finished_at_utc"]
    )
    assert result["hosts"]["failed"]["status"] == "unavailable"
    assert (
        "agent unavailable"
        in result["hosts"]["failed"]["observations"]["gpu"]["errors"][0]
    )


@pytest.mark.parametrize("path", ["/redirect", "/wrong-id", "/tool-error"])
def test_collect_rejects_redirects_mismatched_replies_and_tool_errors(
    observe, agent_server, path
):
    endpoint, requested_paths = agent_server
    result = observe.collect_snapshot({"host": endpoint + path}, rdma_devices=[])
    gpu = result["hosts"]["host"]["observations"]["gpu"]
    assert gpu["status"] == "error"
    assert gpu["parsed"] is None
    assert gpu["errors"]
    assert "/must-not-follow" not in requested_paths
    if path == "/tool-error":
        assert "NVIDIA" in gpu["raw"]


def test_import_and_empty_snapshot_never_open_network(monkeypatch):
    def forbidden(*args, **kwargs):
        pytest.fail("import or empty observations contacted the network")

    monkeypatch.setattr(socket, "create_connection", forbidden)
    spec = importlib.util.spec_from_file_location("spark_observe_offline_tests", SCRIPT)
    assert spec is not None
    assert spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    result = module.collect_snapshot({})
    assert result["status"] == "unavailable"
    assert result["hosts"] == {}
    assert result["errors"]
