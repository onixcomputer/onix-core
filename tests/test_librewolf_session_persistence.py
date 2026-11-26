"""Exercise login persistence with an isolated, real LibreWolf profile."""

import contextlib
import http.server
import itertools
import json
import os
import shutil
import socket
import subprocess
import tempfile
import threading
import time
import unittest
from pathlib import Path


class Marionette:
    def __init__(self, connection):
        self.connection = connection
        self.stream = connection.makefile("rb")
        self.ids = itertools.count(1)
        self.receive()  # Initial protocol greeting.
        self.command("WebDriver:NewSession", {"capabilities": {}})

    def receive(self):
        length = bytearray()
        while (byte := self.stream.read(1)) != b":":
            if not byte:
                message = "LibreWolf closed its Marionette connection"
                raise ConnectionError(message)
            length.extend(byte)
        return json.loads(self.stream.read(int(length)))

    def command(self, name, parameters):
        request_id = next(self.ids)
        body = json.dumps([0, request_id, name, parameters]).encode()
        self.connection.sendall(str(len(body)).encode() + b":" + body)
        kind, response_id, error, result = self.receive()
        if kind != 1 or response_id != request_id or error is not None:
            message = f"{name}: unexpected response {(kind, response_id, error)!r}"
            raise RuntimeError(message)
        return result

    def script(self, script):
        return self.command(
            "WebDriver:ExecuteScript",
            {"script": script, "args": [], "newSandbox": True},
        )["value"]

    def close(self):
        self.stream.close()
        self.connection.close()


@contextlib.contextmanager
def browser(binary, root):
    home = root / "home"
    profile = root / "profile"
    home.mkdir(exist_ok=True)
    profile.mkdir(exist_ok=True)
    with socket.socket() as reservation:
        reservation.bind(("127.0.0.1", 0))
        port = reservation.getsockname()[1]
    # Recommended automation preferences must not mask shutdown sanitization.
    (profile / "user.js").write_text(
        f'user_pref("marionette.port", {port});\n'
        'user_pref("marionette.prefs.recommended", false);\n'
        'user_pref("browser.startup.homepage", "about:blank");\n'
        'user_pref("browser.shell.checkDefaultBrowser", false);\n'
    )
    config_home = home / ".config"
    overrides = os.environ.get("LIBREWOLF_OVERRIDES")
    if overrides:
        override_directory = config_home / "librewolf" / "librewolf"
        override_directory.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(overrides, override_directory / "librewolf.overrides.cfg")
    environment = {
        **os.environ,
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(config_home),
        "XDG_CACHE_HOME": str(home / ".cache"),
        "XDG_DATA_HOME": str(home / ".local" / "share"),
        "XDG_STATE_HOME": str(home / ".local" / "state"),
        "MOZ_HOME": str(home / ".mozilla"),
        "MOZ_HEADLESS": "1",
        "MOZ_ENABLE_WAYLAND": "0",
        "MOZ_NO_REMOTE": "1",
    }
    with (root / "browser.log").open("ab") as log:
        process = subprocess.Popen(
            [
                binary,
                "--headless",
                "--no-remote",
                "--marionette",
                "--profile",
                str(profile),
            ],
            env=environment,
            stdout=log,
            stderr=subprocess.STDOUT,
        )
        client = None
        try:
            deadline = time.monotonic() + 60
            while True:
                if process.poll() is not None or time.monotonic() >= deadline:
                    raise RuntimeError(
                        (root / "browser.log").read_text(errors="replace")
                    )
                try:
                    connection = socket.create_connection(
                        ("127.0.0.1", port), timeout=1
                    )
                    break
                except OSError:
                    time.sleep(0.05)
            connection.settimeout(30)
            client = Marionette(connection)
            yield client
            client.command("Marionette:Quit", {"flags": ["eAttemptQuit"]})
            if process.wait(timeout=30) != 0:
                raise RuntimeError((root / "browser.log").read_text(errors="replace"))
        finally:
            if client is not None:
                client.close()
            if process.poll() is None:
                process.kill()
                process.wait()


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = b"<!doctype html><title>Isolated login persistence check</title>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_args):
        pass


class LoginPersistence(unittest.TestCase):
    @unittest.skipUnless(
        os.environ.get("LIBREWOLF_BINARY"), "Requires a managed LibreWolf executable"
    )
    def test_cookie_and_site_storage_survive_clean_restart(self):
        binary = os.environ["LIBREWOLF_BINARY"]
        with tempfile.TemporaryDirectory(prefix="librewolf-session-") as temporary:
            root = Path(temporary)
            with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page) as server:
                thread = threading.Thread(target=server.serve_forever, daemon=True)
                thread.start()
                url = f"http://127.0.0.1:{server.server_port}/"
                try:
                    with browser(binary, root) as client:
                        client.command("WebDriver:Navigate", {"url": url})
                        client.script(
                            'document.cookie = "login=persisted; Max-Age=86400; Path=/; SameSite=Lax";'
                            'localStorage.setItem("login", "persisted");'
                        )
                    with browser(binary, root) as client:
                        client.command("WebDriver:Navigate", {"url": url})
                        state = client.script(
                            'return [document.cookie, localStorage.getItem("login")];'
                        )
                        assert state == ["login=persisted", "persisted"], (
                            "Persistent login cookie and site storage must survive browser exit"
                        )
                finally:
                    server.shutdown()
                    thread.join()


if __name__ == "__main__":
    unittest.main()
