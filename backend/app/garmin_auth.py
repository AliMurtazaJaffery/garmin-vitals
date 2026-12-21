"""Interactive Garmin Connect sign-in for the UI (two-step, MFA-capable).

The Web UI / macOS app never needs a terminal: they POST credentials to
``/api/garmin/login``. If Garmin requires a verification code, the response is
``{"status": "mfa_required", "login_id": ...}`` and the app POSTs the code to
``/api/garmin/login/mfa``. On success tokens are written to
``GARMIN_TOKEN_DIR`` (via ``garmin_sync.dump_tokens``) and the account email is
remembered in ``email.txt`` there for prefilling the form next time.

Passwords are only held in memory for the duration of the login attempt and
are never written to disk or logged. Pending MFA sessions live in memory for
at most 10 minutes and are discarded after success/expiry.
"""

from __future__ import annotations

import logging
import secrets
import threading
import time
from dataclasses import dataclass, field
from typing import Any

from . import garmin_sync
from .config import get_settings

logger = logging.getLogger("garmin_vitals.garmin_auth")

PENDING_TTL_SEC = 10 * 60
MAX_PENDING_SESSIONS = 10


class GarminLoginError(RuntimeError):
    """Friendly error for failed Garmin sign-in / MFA. Carries an HTTP status."""

    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.status_code = status_code


@dataclass
class _PendingLogin:
    client: Any
    client_state: Any
    email: str
    expires_at: float
    lock: threading.Lock = field(default_factory=threading.Lock)


_pending: dict[str, _PendingLogin] = {}
_pending_lock = threading.Lock()


# ---------------------------------------------------------------------------
# Account email helpers (non-secret, used only to prefill the sign-in form)
# ---------------------------------------------------------------------------


def _email_path():
    return get_settings().garmin_token_dir / "email.txt"


def load_account_email() -> str | None:
    try:
        email = _email_path().read_text(encoding="utf-8").strip()
    except OSError:
        return None
    return email or None


def _save_account_email(email: str) -> None:
    try:
        token_dir = get_settings().garmin_token_dir
        token_dir.mkdir(parents=True, exist_ok=True)
        path = token_dir / "email.txt"
        path.write_text(email, encoding="utf-8")
        try:
            path.chmod(0o600)
        except OSError:
            pass
    except OSError:  # pragma: no cover - best effort only
        logger.debug("Could not persist Garmin account email", exc_info=True)


# ---------------------------------------------------------------------------
# Pending-session bookkeeping
# ---------------------------------------------------------------------------


def _cleanup_expired() -> None:
    now = time.time()
    with _pending_lock:
        expired = [key for key, value in _pending.items() if value.expires_at <= now]
        for key in expired:
            _pending.pop(key, None)


def has_pending_login() -> bool:
    _cleanup_expired()
    with _pending_lock:
        return bool(_pending)


# ---------------------------------------------------------------------------
# Error classification
# ---------------------------------------------------------------------------


def _classify_error(exc: Exception, *, during_mfa: bool) -> GarminLoginError:
    name = type(exc).__name__
    text = (str(exc).strip() or name).replace("\n", " ")
    lower = text.lower()
    name_lower = name.lower()

    if "toomanyrequests" in name_lower or "too many" in lower or "429" in lower or "427" in lower:
        return GarminLoginError(
            "Too many Garmin sign-in attempts. Wait a few minutes, then try again.", 429
        )

    if during_mfa:
        code_words = (
            "code",
            "mfa",
            "verification",
            "invalid",
            "incorrect",
            "expired",
            "authentication",
            "unauthorized",
        )
        if any(word in lower for word in code_words):
            return GarminLoginError(
                "That verification code wasn't accepted. Check the newest code from Garmin and try again.",
                400,
            )
        return GarminLoginError(f"Could not verify the code with Garmin: {text[:280]}", 502)

    connection_words = ("connection", "timeout", "timed out", "network", "resolve", "unreachable")
    if "auth" not in name_lower and (
        any(word in name_lower for word in connection_words)
        or any(word in lower for word in connection_words)
    ):
        return GarminLoginError(f"Could not reach Garmin Connect: {text[:280]}", 502)

    auth_words = (
        "401",
        "unauthorized",
        "authentication",
        "invalid",
        "incorrect",
        "credential",
        "password",
        "username",
    )
    if any(word in name_lower for word in ("authentication", "unauthorized")) or any(
        word in lower for word in auth_words
    ):
        return GarminLoginError(
            "Garmin rejected that email or password. Check them and try again. "
            f"({text[:240]})",
            400,
        )

    return GarminLoginError(f"Garmin sign-in failed: {text[:280]}", 400)


def _login_outcome(result: Any) -> tuple[bool, Any]:
    """Return ``(needs_mfa, client_state)`` from a Garmin.login() result."""
    if isinstance(result, tuple) and len(result) >= 2:
        status, state = result[0], result[1]
        if isinstance(status, str) and "mfa" in status.lower():
            return True, state
    return False, None


def _finish_login(client: Any, email: str) -> None:
    token_dir = get_settings().garmin_token_dir
    try:
        token_dir.mkdir(parents=True, exist_ok=True)
        garmin_sync.dump_tokens(client, str(token_dir))
    except Exception as exc:  # noqa: BLE001 - surface a clean error to the UI
        raise GarminLoginError(
            f"Signed in to Garmin, but saving the session tokens failed: {str(exc)[:240]}", 500
        ) from exc
    _save_account_email(email)


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------


def start_login(email: str, password: str) -> dict[str, Any]:
    """Begin a sign-in. Returns ``{"status": "ok"}`` or an MFA challenge."""
    cleaned_email = (email or "").strip()
    if (
        "@" not in cleaned_email
        or len(cleaned_email) < 5
        or cleaned_email.startswith("@")
        or cleaned_email.endswith("@")
    ):
        raise GarminLoginError("Enter a valid Garmin email address.", 400)
    if not password:
        raise GarminLoginError("Enter your Garmin password.", 400)

    _cleanup_expired()

    try:
        client = garmin_sync.make_garmin_client(
            cleaned_email,
            password,
            prompt_mfa=None,
            return_on_mfa=True,
        )
    except garmin_sync.GarminAuthError as exc:
        raise GarminLoginError(str(exc), 502) from exc

    try:
        result = client.login()
    except Exception as exc:  # noqa: BLE001 - mapped to a friendly error below
        raise _classify_error(exc, during_mfa=False) from exc

    needs_mfa, client_state = _login_outcome(result)
    if needs_mfa:
        login_id = secrets.token_urlsafe(24)
        pending = _PendingLogin(
            client=client,
            client_state=client_state,
            email=cleaned_email,
            expires_at=time.time() + PENDING_TTL_SEC,
        )
        with _pending_lock:
            if len(_pending) >= MAX_PENDING_SESSIONS:
                oldest_key = min(_pending, key=lambda k: _pending[k].expires_at)
                _pending.pop(oldest_key, None)
            _pending[login_id] = pending
        logger.info("Garmin sign-in requires an MFA code for %s", cleaned_email)
        return {
            "status": "mfa_required",
            "login_id": login_id,
            "message": (
                "Garmin needs a verification code. Enter the code from your "
                "authenticator app, SMS or email."
            ),
        }

    _finish_login(client, cleaned_email)
    logger.info("Garmin account connected for %s", cleaned_email)
    return {"status": "ok"}


def complete_mfa(login_id: str, code: str) -> dict[str, Any]:
    """Finish a sign-in with the Garmin verification code."""
    session_id = (login_id or "").strip()
    cleaned_code = "".join((code or "").split())
    if not session_id:
        raise GarminLoginError("Missing verification session. Please sign in again.", 400)
    if not cleaned_code:
        raise GarminLoginError("Enter the verification code from Garmin.", 400)

    _cleanup_expired()
    with _pending_lock:
        pending = _pending.get(session_id)
    if pending is None:
        raise GarminLoginError(
            "This verification session expired or was already used. Please sign in again.", 400
        )

    with pending.lock:
        if pending.expires_at <= time.time():
            with _pending_lock:
                _pending.pop(session_id, None)
            raise GarminLoginError("This verification session expired. Please sign in again.", 400)

        try:
            result = pending.client.resume_login(pending.client_state, cleaned_code)
        except Exception as exc:  # noqa: BLE001 - mapped to a friendly error below
            # Keep the pending session on a wrong code so the user can retry;
            # garminconnect leaves its MFA state intact for that.
            raise _classify_error(exc, during_mfa=True) from exc

        needs_mfa_again, _ = _login_outcome(result)
        if needs_mfa_again:
            raise GarminLoginError(
                "That verification code wasn't accepted. Check the newest code from Garmin and try again.",
                400,
            )

        with _pending_lock:
            _pending.pop(session_id, None)
        _finish_login(pending.client, pending.email)

    logger.info("Garmin MFA completed for %s", pending.email)
    return {"status": "ok"}


def remember_account_email(email: str) -> None:
    """Remember the account email (non-secret) for prefilling the in-app sign-in form."""
    cleaned = (email or "").strip()
    if cleaned:
        _save_account_email(cleaned)


def auth_status() -> dict[str, Any]:
    """Non-secret status used by the app's Garmin account screen."""
    settings = get_settings()
    return {
        "has_tokens": garmin_sync.has_garmin_tokens(),
        "email": load_account_email(),
        "pending_login": has_pending_login(),
        "demo_mode": settings.demo_mode,
    }
