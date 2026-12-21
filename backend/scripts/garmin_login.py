#!/usr/bin/env python3
"""One-time interactive Garmin Connect login (supports MFA/2FA).

Run from the ``backend/`` directory:

    python scripts/garmin_login.py

* Prompts for email/password (or reads ``GARMIN_EMAIL`` / ``GARMIN_PASSWORD``
  from the repo-root ``.env``).
* Handles Garmin MFA/2FA interactively via ``input()`` when Garmin asks for a code.
* Saves OAuth/session tokens to ``GARMIN_TOKEN_DIR`` so ``garmin_sync.py`` can
  authenticate silently with ``Garmin().login(token_dir)`` afterwards.

Tokens are sensitive: the directory is git-ignored and written with owner-only
permissions by the garminconnect library. Never commit ``.env`` or tokens.
"""

from __future__ import annotations

import getpass
import sys
from pathlib import Path

# Allow running as `python scripts/garmin_login.py` from backend/.
BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.config import REPO_ROOT, get_settings  # noqa: E402
from app.garmin_auth import remember_account_email  # noqa: E402
from app.garmin_sync import GarminAuthError, dump_tokens, make_garmin_client  # noqa: E402


def _prompt_mfa() -> str:
    """Called by garminconnect when Garmin requests a 2FA/MFA code."""
    while True:
        code = input("Garmin MFA/2FA code: ").strip()
        if code:
            return code
        print("Please enter the code from your authenticator app, SMS or email.")


def main() -> int:
    settings = get_settings()
    print("Garmin Connect login for Garmin Vitals")
    print(f"Token directory: {settings.garmin_token_dir}\n")

    email = settings.garmin_email or input("Garmin email: ").strip()
    if not email:
        print("Error: an email address is required (or set GARMIN_EMAIL in .env).")
        return 1

    password = settings.garmin_password or getpass.getpass("Garmin password: ")
    if not password:
        print("Error: a password is required (or set GARMIN_PASSWORD in .env).")
        return 1

    try:
        client = make_garmin_client(email, password, prompt_mfa=_prompt_mfa)
    except GarminAuthError as exc:
        print(f"Error: {exc}")
        return 1

    try:
        print("Logging in to Garmin Connect…")
        result = client.login()
        # garminconnect 0.3.x returns (mfa_status, client_state); older versions return None.
        if isinstance(result, tuple) and result and result[0] == "needs_mfa":
            print(
                "Garmin requires MFA but the installed garminconnect did not prompt interactively.\n"
                "Upgrade with: pip install -U garminconnect"
            )
            return 1
    except Exception as exc:  # noqa: BLE001 - show a clean CLI error
        print(f"\nLogin failed: {exc}")
        print("Check your credentials / MFA code and try again.")
        return 1

    token_dir = settings.garmin_token_dir
    token_dir.mkdir(parents=True, exist_ok=True)
    try:
        dump_tokens(client, str(token_dir))
    except Exception as exc:  # noqa: BLE001
        print(f"\nLogged in, but failed to save tokens: {exc}")
        return 1
    remember_account_email(email)

    print(f"\n✓ Logged in. Garmin tokens saved to: {token_dir}")
    print("  Next: if the backend is already running, restart it (it reads .env at startup),")
    print("  then click Sync in Garmin Vitals. You can also connect from the app directly.")
    print(f"  .env lives at: {REPO_ROOT / '.env'}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        print("\nCancelled.")
        raise SystemExit(130)
