#!/usr/bin/env python3
"""Bounded Radicle 1.10.3 control-socket connection readiness."""
# r[impl onix.radicle_ci.seed_readiness]

from __future__ import annotations

import json
import socket
import sys
import time

READINESS_SECONDS = 17
CONNECT_SECONDS = 5
RETRY_DELAY_SECONDS = 1
ATTEMPTS = READINESS_SECONDS // RETRY_DELAY_SECONDS + 1
MAX_REPLY_BYTES = 4096
NANOSECONDS_PER_SECOND = 1_000_000_000
# A 17s overall deadline fits alongside the existing 60s bot gate and 30s
# fetch timeout within the unchanged 120s unit deadline. Fast refusals must
# not consume the readiness window early. Each attempt is also capped at 5s.


class ControlReplyError(ValueError):
    """A bounded native control reply cannot establish readiness."""


def connection_established(reply: object) -> bool:
    # Native ConnectResult, not the CLI exit status (which is also zero when
    # the native result is Disconnected). Unknown protocol shapes fail closed.
    return reply == {"status": "connected"}


def connect_once(control_socket: str, seed: str, deadline: float) -> bool:
    now = time.monotonic()
    deadline = min(deadline, now + CONNECT_SECONDS)
    timeout_nanos = max(0, int((deadline - now) * NANOSECONDS_PER_SECOND))
    seconds, nanos = divmod(timeout_nanos, NANOSECONDS_PER_SECOND)
    request = {
        "command": "connect",
        "addr": seed,
        "opts": {"persistent": False, "timeout": {"secs": seconds, "nanos": nanos}},
    }
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as control:
        control.settimeout(max(0, deadline - time.monotonic()))
        control.connect(control_socket)
        control.settimeout(max(0, deadline - time.monotonic()))
        control.sendall(json.dumps(request).encode() + b"\n")
        reply = bytearray()
        while b"\n" not in reply:
            control.settimeout(max(0, deadline - time.monotonic()))
            chunk = control.recv(MAX_REPLY_BYTES + 1 - len(reply))
            if not chunk:
                raise ControlReplyError
            reply.extend(chunk)
            if len(reply) > MAX_REPLY_BYTES:
                raise ControlReplyError
        try:
            return connection_established(json.loads(reply.split(b"\n", 1)[0]))
        except (ValueError, RecursionError) as error:
            raise ControlReplyError from error


def main(control_socket: str, seed: str) -> int:
    deadline = time.monotonic() + READINESS_SECONDS
    for attempt in range(ATTEMPTS):
        if time.monotonic() >= deadline:
            break
        try:
            if connect_once(control_socket, seed, deadline):
                return 0
        except (OSError, ControlReplyError):
            # Connection refusal, deadline, malformed or truncated native reply
            # cannot admit a fetch. No raw control response is logged.
            pass
        if attempt + 1 < ATTEMPTS:
            time.sleep(min(RETRY_DELAY_SECONDS, max(0, deadline - time.monotonic())))
    print(f"Radicle CI pinned seed did not become ready: {seed}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1], sys.argv[2]))
