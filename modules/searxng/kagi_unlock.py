"""Same-origin form adapter for one private engine's cookie.

The existing SearXNG preferences object reads cookies. Only its token cookie
is updated here. The normal search engine gate remains authoritative.
"""

import os
from collections.abc import Mapping
from http import HTTPStatus
from secrets import compare_digest, token_urlsafe
from typing import Any

from flask import Flask, Response, jsonify, redirect, session, url_for
from searx.extended_types import sxng_request
from searx.kagi_session_core import admit_access_token

ENGINE_NAME = "kagi-private"
FORM_NONCE_BYTES = 32
FORM_NONCE_KEY = "kagi_form_nonce"
# The Tailscale Serve proxy dials SearXNG over loopback and adds the identity
# header; Tailscale strips any client-supplied copy of it. A request that is
# not from the local proxy cannot be trusted with that header.
TAILSCALE_LOGIN_HEADER = "Tailscale-User-Login"
TAILSCALE_LOGINS_ENV = "KAGI_TAILSCALE_LOGINS"
TRUSTED_PROXY_ADDRESSES = frozenset({"127.0.0.1", "::1", "::ffff:127.0.0.1"})


def configured_tailscale_logins() -> frozenset[str]:
    """Logins from ``KAGI_TAILSCALE_LOGINS`` (comma or semicolon separated)."""

    raw = os.environ.get(TAILSCALE_LOGINS_ENV, "")
    return frozenset(part.strip().lower() for part in raw.replace(";", ",").split(",") if part.strip())


def came_through_local_proxy(remote_addr: object, forwarded_for: object) -> bool:
    """Whether the request reached the loopback listener through Tailscale Serve.

    Serve connects from loopback, so ``remote_addr`` is loopback for a plain
    proxied request. SearXNG's bot detection rewrites the address from
    ``X-Forwarded-For`` when the proxy is trusted, so a proxied request can
    arrive with the client's tailnet address instead; the forwarded header is
    then the evidence that the local proxy handled it.
    """

    if str(remote_addr or "").strip() in TRUSTED_PROXY_ADDRESSES:
        return True
    return isinstance(forwarded_for, str) and bool(forwarded_for.strip())


def trusted_tailscale_login(
    remote_addr: object,
    forwarded_for: object,
    login: object,
    allowed: frozenset[str],
) -> bool:
    """Whether a proxied request carries an allowlisted tailnet identity."""

    if not allowed or not isinstance(login, str):
        return False
    if not came_through_local_proxy(remote_addr, forwarded_for):
        return False
    return login.strip().lower() in allowed


def install_kagi_auto_unlock(allowed: frozenset[str] | None = None) -> None:
    """Admit the private engine for allowlisted tailnet users without a token.

    The gate stays in place for everyone else: the engine token cookie, the
    unlock form, and the private-engine configuration are unchanged. This only
    short-circuits ``Preferences.validate_token`` for the named engine when the
    request came through the local Tailscale Serve proxy as an allowlisted
    login, so no secret is stored in a browser and nothing expires.

    The engine is matched by name: ``searx.engines.engines`` is empty when
    ``webapp`` installs this, and is filled later.
    """

    allowed = configured_tailscale_logins() if allowed is None else allowed
    if not allowed:
        return

    from searx.preferences import Preferences

    current = Preferences.validate_token
    if getattr(current, "_kagi_auto_unlock", False):
        return

    def validate_token(self, engine):
        headers = sxng_request.headers or {}
        if getattr(engine, "name", None) == ENGINE_NAME and trusted_tailscale_login(
            getattr(sxng_request, "remote_addr", None),
            headers.get("X-Forwarded-For"),
            headers.get(TAILSCALE_LOGIN_HEADER),
            allowed,
        ):
            return True
        return current(self, engine)

    validate_token._kagi_auto_unlock = True  # type: ignore[attr-defined]
    Preferences.validate_token = validate_token


def install_kagi_unlock(app: Flask, engines: Mapping[str, Any]) -> None:
    """Install a POST-only endpoint without exposing account credentials."""

    app.config.update(
        SESSION_COOKIE_NAME="__Host-kagi_form",
        SESSION_COOKIE_SECURE=True,
        SESSION_COOKIE_HTTPONLY=True,
        SESSION_COOKIE_SAMESITE="Strict",
        SESSION_COOKIE_PATH="/",
    )

    @app.context_processor
    def form_context() -> dict[str, str]:
        if FORM_NONCE_KEY not in session:
            session[FORM_NONCE_KEY] = token_urlsafe(FORM_NONCE_BYTES)
        return {FORM_NONCE_KEY: session[FORM_NONCE_KEY]}

    @app.post("/kagi-access", endpoint="kagi_unlock")
    def unlock() -> Response:
        origin = sxng_request.headers.get("Origin")
        fetch_site = sxng_request.headers.get("Sec-Fetch-Site")
        expected_origin = sxng_request.host_url.rstrip("/")
        # Reject explicit cross-origin metadata, but do not require headers
        # that privacy-preserving browsers can omit. The signed session
        # and unpredictable hidden form nonce provide the CSRF boundary.
        origin_consistent = origin in (
            None,
            "null",
            expected_origin,
        ) and fetch_site in (None, "same-origin")
        expected_nonce = session.get(FORM_NONCE_KEY)
        submitted_nonce = sxng_request.form.get(FORM_NONCE_KEY)
        nonce_valid = (
            isinstance(expected_nonce, str)
            and isinstance(submitted_nonce, str)
            and bool(expected_nonce)
            and compare_digest(expected_nonce.encode(), submitted_nonce.encode())
        )
        if not origin_consistent or not nonce_valid:
            return Response(
                "The unlock form expired or its browser cookie is missing. Reload Preferences and try again.",
                status=HTTPStatus.FORBIDDEN,
                mimetype="text/plain",
            )
        engine = engines.get(ENGINE_NAME)
        if engine is None:
            return Response(
                "The Kagi engine is unavailable.",
                status=HTTPStatus.SERVICE_UNAVAILABLE,
                mimetype="text/plain",
            )
        tokens = sxng_request.preferences.tokens
        updated = admit_access_token(
            frozenset(tokens.values),
            sxng_request.form.get("kagi_engine_token"),
            frozenset(engine.tokens),
        )
        accepted = updated is not None and not tokens.locked
        outcome = "saved" if accepted else "rejected"
        if sxng_request.accept_mimetypes.best == "application/json":
            response = jsonify(outcome=outcome)
        else:
            response = redirect(
                url_for("preferences", kagi_unlock=outcome),
                code=HTTPStatus.SEE_OTHER,
            )
        response.headers["Cache-Control"] = "no-store"
        if accepted:
            assert updated is not None
            tokens.values = set(updated)
            tokens.save("tokens", response)
        return response
