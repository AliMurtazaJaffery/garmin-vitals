#!/usr/bin/env python3
"""Sync Garmin Connect into the local SQLite archive (non-interactive).

Used by the systemd timer on the always-on server. Run from ``backend/``:

    python scripts/sync_job.py 14
    python scripts/sync_job.py 0 --full

Exits non-zero and prints a clear message when Garmin tokens are missing or
expired (re-run ``scripts/garmin_login.py`` to reconnect).
"""

from __future__ import annotations

import argparse
import json
import logging
import sys
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.garmin_sync import GarminAuthError, sync_garmin_data  # noqa: E402


def main() -> int:
    parser = argparse.ArgumentParser(description="Sync Garmin Connect data into the server archive.")
    parser.add_argument("days", nargs="?", type=int, default=14, help="Recent days to refresh (default 14)")
    parser.add_argument("--full", action="store_true", help="Backfill the entire available Garmin history")
    args = parser.parse_args()

    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )
    try:
        result = sync_garmin_data(days=args.days, full=args.full)
    except GarminAuthError as exc:
        print(f"Garmin authentication needed: {exc}", file=sys.stderr)
        return 2
    except Exception as exc:  # noqa: BLE001 - clean CLI error for logs
        print(f"Sync failed: {exc}", file=sys.stderr)
        return 1

    print(json.dumps(result, indent=2, default=str))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
