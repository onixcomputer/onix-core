"""Tests for tailnet identity access to the private Kagi engine.

Run with the searxng kagi package and its dependencies on PYTHONPATH, as the
`searxng-kagi-session` check does.
"""

import os
import unittest
from types import SimpleNamespace

from flask import Flask
from searx.kagi_unlock import (
    TAILSCALE_LOGIN_HEADER,
    configured_tailscale_logins,
    install_kagi_auto_unlock,
    trusted_tailscale_login,
)
from searx.preferences import Preferences

ALLOWED = frozenset({"britton@example.com"})


class TrustedLoginTest(unittest.TestCase):
    def test_only_an_allowlisted_login_from_the_local_proxy_is_trusted(self):
        self.assertTrue(
            trusted_tailscale_login("127.0.0.1", None, "britton@example.com", ALLOWED)
        )
        self.assertTrue(
            trusted_tailscale_login("::1", None, "BRITTON@example.com", ALLOWED)
        )
        self.assertTrue(
            trusted_tailscale_login(
                " ::ffff:127.0.0.1 ", None, " britton@example.com ", ALLOWED
            )
        )
        # SearXNG rewrites the address from X-Forwarded-For behind a trusted proxy.
        self.assertTrue(
            trusted_tailscale_login(
                "100.110.43.11", "100.110.43.11", "britton@example.com", ALLOWED
            )
        )
        self.assertFalse(
            trusted_tailscale_login("100.64.0.2", None, "britton@example.com", ALLOWED)
        )
        self.assertFalse(
            trusted_tailscale_login("127.0.0.1", None, "other@example.com", ALLOWED)
        )
        self.assertFalse(trusted_tailscale_login("127.0.0.1", None, None, ALLOWED))
        self.assertFalse(
            trusted_tailscale_login(
                "127.0.0.1", None, "britton@example.com", frozenset()
            )
        )

    def test_configured_logins_parse_commas_semicolons_and_case(self):
        previous = os.environ.get("KAGI_TAILSCALE_LOGINS")
        try:
            os.environ["KAGI_TAILSCALE_LOGINS"] = " A@x.com, b@y.com ;c@z.com "
            self.assertEqual(
                configured_tailscale_logins(),
                frozenset({"a@x.com", "b@y.com", "c@z.com"}),
            )
            os.environ["KAGI_TAILSCALE_LOGINS"] = ""
            self.assertEqual(configured_tailscale_logins(), frozenset())
        finally:
            if previous is None:
                os.environ.pop("KAGI_TAILSCALE_LOGINS", None)
            else:
                os.environ["KAGI_TAILSCALE_LOGINS"] = previous


class GateTest(unittest.TestCase):
    def setUp(self):
        self.app = Flask(__name__)
        self.engine = SimpleNamespace(name="kagi-private", tokens=["configured-token"])
        self.other_engine = SimpleNamespace(name="other", tokens=["configured-token"])
        install_kagi_auto_unlock(ALLOWED)
        self.preferences = SimpleNamespace(tokens=SimpleNamespace(values=set()))

    def request(self, addr, login):
        headers = {TAILSCALE_LOGIN_HEADER: login} if login is not None else {}
        return self.app.test_request_context(
            "/", headers=headers, environ_base={"REMOTE_ADDR": addr}
        )

    def test_trusted_tailnet_request_passes_without_a_token(self):
        with self.request("127.0.0.1", "britton@example.com"):
            self.assertTrue(Preferences.validate_token(self.preferences, self.engine))

    def test_untrusted_request_falls_back_to_the_token_cookie(self):
        with self.request("100.64.0.2", "britton@example.com"):
            self.assertFalse(Preferences.validate_token(self.preferences, self.engine))
        with self.request("127.0.0.1", "other@example.com"):
            self.assertFalse(Preferences.validate_token(self.preferences, self.engine))
        self.preferences.tokens.values.add("configured-token")
        with self.request("100.64.0.2", None):
            self.assertTrue(Preferences.validate_token(self.preferences, self.engine))

    def test_other_engines_are_untouched(self):
        with self.request("127.0.0.1", "britton@example.com"):
            self.assertFalse(
                Preferences.validate_token(self.preferences, self.other_engine)
            )


if __name__ == "__main__":
    unittest.main()
