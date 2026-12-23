#!/usr/bin/env python3
"""Online SQLite backup for the Garmin Vitals archive.

Uses SQLite's backup API, so it is safe to run while the backend is serving
requests (WAL mode included). Run from ``backend/``:

    python scripts/backup_db.py
    python scripts/backup_db.py --keep 14 --dir ./data/backups

Backups are written to ``<data dir>/backups/garmin_vitals-YYYYMMDD-HHMMSS.db``
by default and older files beyond ``--keep`` are pruned.
"""

from __future__ import annotations

import argparse
import sqlite3
import sys
from datetime import datetime, timezone
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from app.config import get_settings  # noqa: E402


def main() -> int:
    parser = argparse.ArgumentParser(description="Back up the Garmin Vitals SQLite database online.")
    parser.add_argument("--keep", type=int, default=14, help="How many backups to keep (default 14; 0 = keep all)")
    parser.add_argument("--dir", dest="backup_dir", default=None, help="Backup directory (default: <data>/backups)")
    args = parser.parse_args()

    settings = get_settings()
    db_path = settings.db_path
    if not db_path.exists():
        print(f"Database not found: {db_path}", file=sys.stderr)
        return 1

    out_dir = Path(args.backup_dir).expanduser() if args.backup_dir else db_path.parent / "backups"
    out_dir.mkdir(parents=True, exist_ok=True)

    stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    dest = out_dir / f"garmin_vitals-{stamp}.db"

    src = sqlite3.connect(str(db_path))
    dst = sqlite3.connect(str(dest))
    try:
        with dst:
            src.backup(dst)
    finally:
        dst.close()
        src.close()

    if args.keep > 0:
        backups = sorted(out_dir.glob("garmin_vitals-*.db"))
        for old in backups[:-args.keep]:
            try:
                old.unlink()
            except OSError as exc:
                print(f"Could not prune {old}: {exc}", file=sys.stderr)

    print(f"Backup written: {dest} ({dest.stat().st_size:,} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
