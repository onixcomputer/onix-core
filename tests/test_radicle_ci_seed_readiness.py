"""Native loopback regressions for the Radicle CI pinned-seed gate."""

from __future__ import annotations

import importlib.util
import json
import os
import signal
import socket
import subprocess
import threading
import time
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = Path(
    os.environ.get(
        "RADICLE_CI_READINESS_SCRIPT",
        ROOT / "modules/radicle-ci-runner/seed-readiness.py",
    )
)
FIXTURE_TIMEOUT_SECONDS = 30
GATE_TIMEOUT_SECONDS = 25  # Production bound is 17s; allow fixture scheduling overhead.
DELAYED_SEED_SECONDS = 3.5  # Longer than three immediately refused connections.


@pytest.fixture
def readiness_module():
    spec = importlib.util.spec_from_file_location("radicle_seed_readiness", SCRIPT)
    assert spec is not None
    assert spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


# r[verify onix.radicle_ci.seed_readiness]
def test_only_native_connected_result_admits_readiness(readiness_module):
    assert readiness_module.connection_established({"status": "connected"})
    for refused in [
        {"status": "disconnected", "reason": "connection reset"},
        {"error": "connection timeout"},
        {"status": "connected", "error": "invalid response"},
        {"status": "connecting"},
        "connected",
        None,
    ]:
        assert not readiness_module.connection_established(refused)


# r[verify onix.radicle_ci.seed_readiness]
@pytest.mark.parametrize(
    "reply",
    [b"\xff\n", b" " * 4096 + b'{"status":"connected"}\n', b'{"status":'],
    ids=["invalid-json", "oversized", "truncated"],
)
def test_invalid_control_reply_cannot_admit_readiness(
    readiness_module, tmp_path, reply
):
    address = str(tmp_path / "control.sock")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as server:
        server.bind(address)
        server.listen(1)
        server.settimeout(5)

        def respond():
            with server.accept()[0] as connection:
                connection.recv(4096)
                connection.sendall(reply)

        worker = threading.Thread(target=respond)
        worker.start()
        try:
            with pytest.raises(readiness_module.ControlReplyError):
                readiness_module.connect_once(
                    address, "fixture-peer@127.0.0.1:1", time.monotonic() + 5
                )
        finally:
            worker.join(timeout=5)
        assert not worker.is_alive()


@pytest.fixture
def native_nodes(tmp_path: Path):
    package = os.environ.get("RADICLE_TEST_PACKAGE")
    if package is None:
        pytest.skip(
            "Run the radicle-ci-seed-readiness Nix check for pinned native nodes"
        )
    rad = str(Path(package) / "bin/rad")
    node = str(Path(package) / "bin/radicle-node")
    processes = []
    logs = []

    def identity(alias):
        home = tmp_path / alias
        home.mkdir(mode=0o700)
        env = {
            "PATH": os.environ["PATH"],
            "HOME": str(home),
            "RAD_HOME": str(home),
            "RAD_PASSPHRASE": "",
        }
        subprocess.run(
            [rad, "auth", "--alias", alias],
            env=env,
            check=True,
            capture_output=True,
            text=True,
            timeout=FIXTURE_TIMEOUT_SECONDS,
        )
        config_path = home / "config.json"
        config = json.loads(config_path.read_text())
        config["preferredSeeds"] = []
        config["node"].update(
            {
                "network": "test",
                "peers": {"type": "static"},
                "connect": [],
                "relay": "never",
            }
        )
        config_path.write_text(json.dumps(config))
        nid = subprocess.run(
            [rad, "self", "--nid"],
            env=env,
            check=True,
            capture_output=True,
            text=True,
            timeout=FIXTURE_TIMEOUT_SECONDS,
        ).stdout.strip()
        return home, env, nid

    def start(identity, port=0):
        home, env, _ = identity
        log = (home / "fixture-node.log").open("w")
        logs.append(log)
        process = subprocess.Popen(
            [node, "--force", "--listen", f"127.0.0.1:{port}"],
            env=env,
            stdout=log,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        processes.append(process)
        deadline = time.monotonic() + FIXTURE_TIMEOUT_SECONDS
        while not (home / "node/control.sock").is_socket():
            if process.poll() is not None or time.monotonic() >= deadline:
                pytest.fail((home / "fixture-node.log").read_text())
            time.sleep(0.02)
        return process

    try:
        yield identity, start
    finally:
        for process in reversed(processes):
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait(timeout=5)
        for log in logs:
            log.close()


def gate(seed, env):
    return subprocess.Popen(
        [
            "python3",
            str(SCRIPT),
            str(Path(env["RAD_HOME"]) / "node/control.sock"),
            seed,
        ],
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        start_new_session=True,
    )


def finish(process):
    try:
        return process.communicate(timeout=GATE_TIMEOUT_SECONDS)
    finally:
        if process.poll() is None:
            os.killpg(process.pid, signal.SIGKILL)
            process.communicate(timeout=5)


# r[verify onix.radicle_ci.seed_readiness]
def test_delayed_seed_requires_native_connection_then_accepts_existing_connection(
    native_nodes,
):
    identity, start = native_nodes
    bot, seed = identity("fixture-bot"), identity("fixture-seed")
    start(bot)
    with socket.socket() as reserved:
        reserved.bind(("127.0.0.1", 0))
        port = reserved.getsockname()[1]
        endpoint = f"{seed[2]}@127.0.0.1:{port}"
        process = gate(endpoint, bot[1])
        try:
            # A bound but non-listening seed must not admit a fetch yet.
            with pytest.raises(subprocess.TimeoutExpired):
                process.communicate(timeout=DELAYED_SEED_SECONDS)
            reserved.close()
            start(seed, port)
            out, err = finish(process)
            assert process.returncode == 0, out + err
            assert (
                f"Connected to {bot[2]}" in (seed[0] / "fixture-node.log").read_text()
            )
            existing = gate(endpoint, bot[1])
            out, err = finish(existing)
            assert existing.returncode == 0, out + err
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.communicate(timeout=5)


# r[verify onix.radicle_ci.seed_readiness]
def test_unavailable_seed_refuses_within_budget_without_fetch(native_nodes):
    identity, start = native_nodes
    bot, seed = identity("fixture-bot"), identity("unavailable-seed")
    start(bot)
    with socket.socket() as reserved:
        reserved.bind(("127.0.0.1", 0))
        endpoint = f"{seed[2]}@127.0.0.1:{reserved.getsockname()[1]}"
        started = time.monotonic()
        process = gate(endpoint, bot[1])
        out, err = finish(process)
        assert process.returncode == 1, out + err
        assert "Radicle CI pinned seed did not become ready" in err
        assert time.monotonic() - started < GATE_TIMEOUT_SECONDS
        assert (
            "Received command Fetch(" not in (bot[0] / "fixture-node.log").read_text()
        )
