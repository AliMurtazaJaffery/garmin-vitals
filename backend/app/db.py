"""SQLite schema and CRUD helpers for Garmin Vitals.

Uses only the standard library ``sqlite3`` module. WAL mode is enabled, rows use
``sqlite3.Row`` (dict-like access), dates are stored as ``YYYY-MM-DD`` and
timestamps as UTC ISO-8601 strings (e.g. ``2026-01-31T07:15:00Z``).
"""

from __future__ import annotations

import json
import sqlite3
from contextlib import contextmanager
from datetime import date, datetime, timedelta, timezone
from typing import Any, Iterator

from .config import get_settings

# ---------------------------------------------------------------------------
# Schema (see blueprint section 3)
# ---------------------------------------------------------------------------

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS daily_vitals (
    date TEXT PRIMARY KEY,
    resting_hr INTEGER,
    min_hr INTEGER,
    max_hr INTEGER,
    hrv_status TEXT,                -- e.g., BALANCED, UNBALANCED, LOW, POOR
    hrv_last_night_avg REAL,
    hrv_weekly_avg REAL,
    body_battery_current INTEGER,
    body_battery_high INTEGER,
    body_battery_low INTEGER,
    body_battery_charged INTEGER,
    body_battery_drained INTEGER,
    stress_avg INTEGER,
    stress_max INTEGER,
    sleep_score INTEGER,
    sleep_duration_sec INTEGER,
    sleep_deep_sec INTEGER,
    sleep_light_sec INTEGER,
    sleep_rem_sec INTEGER,
    sleep_awake_sec INTEGER,
    steps INTEGER,
    calories_total INTEGER,
    calories_active INTEGER,
    distance_m REAL,
    spo2_avg REAL,
    respiration_avg REAL,
    vo2_max REAL,
    training_readiness INTEGER,
    raw_json TEXT,
    synced_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS activities (
    activity_id TEXT PRIMARY KEY,
    start_time TEXT NOT NULL,
    date TEXT NOT NULL,
    name TEXT,
    activity_type TEXT,             -- running, cycling, walking, strength, etc.
    duration_sec REAL,
    distance_m REAL,
    avg_hr INTEGER,
    max_hr INTEGER,
    calories INTEGER,
    avg_pace_sec_per_km REAL,
    elevation_gain_m REAL,
    raw_json TEXT,
    synced_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS evaluations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    created_at TEXT NOT NULL,
    range_days INTEGER NOT NULL,
    provider TEXT NOT NULL,
    model TEXT NOT NULL,
    readiness_label TEXT,           -- e.g., Push, Steady, Recover
    summary TEXT NOT NULL,
    observations_json TEXT,         -- JSON array of short bullet strings
    recommendations_json TEXT,      -- JSON array of short bullet strings
    raw_response TEXT
);

-- Ready for Phase 2 (iPhone 16 Pro Max Action Button Shortcut notes)
CREATE TABLE IF NOT EXISTS notes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    created_at TEXT NOT NULL,
    date TEXT NOT NULL,
    source TEXT DEFAULT 'iphone',   -- iphone | mac | web
    mood INTEGER,                   -- optional 1-5
    energy INTEGER,                 -- optional 1-5
    text TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_activities_start_time ON activities (start_time DESC);
CREATE INDEX IF NOT EXISTS idx_activities_date ON activities (date);
CREATE INDEX IF NOT EXISTS idx_evaluations_created_at ON evaluations (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notes_date ON notes (date);
"""

DAILY_VITALS_FIELDS: tuple[str, ...] = (
    "resting_hr",
    "min_hr",
    "max_hr",
    "hrv_status",
    "hrv_last_night_avg",
    "hrv_weekly_avg",
    "body_battery_current",
    "body_battery_high",
    "body_battery_low",
    "body_battery_charged",
    "body_battery_drained",
    "stress_avg",
    "stress_max",
    "sleep_score",
    "sleep_duration_sec",
    "sleep_deep_sec",
    "sleep_light_sec",
    "sleep_rem_sec",
    "sleep_awake_sec",
    "steps",
    "calories_total",
    "calories_active",
    "distance_m",
    "spo2_avg",
    "respiration_avg",
    "vo2_max",
    "training_readiness",
    "raw_json",
)

ACTIVITY_FIELDS: tuple[str, ...] = (
    "activity_id",
    "start_time",
    "date",
    "name",
    "activity_type",
    "duration_sec",
    "distance_m",
    "avg_hr",
    "max_hr",
    "calories",
    "avg_pace_sec_per_km",
    "elevation_gain_m",
    "raw_json",
)

# ---------------------------------------------------------------------------
# Time / date helpers
# ---------------------------------------------------------------------------


def now_iso() -> str:
    """Current UTC time as ISO-8601, e.g. ``2026-01-31T07:15:00Z``."""
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def today_str() -> str:
    """Today's local date as ``YYYY-MM-DD``."""
    return date.today().isoformat()


def date_days_ago(days: int) -> str:
    """Local date ``days`` days before today as ``YYYY-MM-DD``."""
    return (date.today() - timedelta(days=max(0, int(days)))).isoformat()


# ---------------------------------------------------------------------------
# Connection helpers
# ---------------------------------------------------------------------------


def get_connection() -> sqlite3.Connection:
    settings = get_settings()
    settings.db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(settings.db_path), timeout=30.0, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA busy_timeout = 5000")
    return conn


@contextmanager
def connection() -> Iterator[sqlite3.Connection]:
    """Yield a committed/rolled-back connection and always close it."""
    conn = get_connection()
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def init_db() -> None:
    """Create the database file/schema if needed and enable WAL mode."""
    with connection() as conn:
        conn.execute("PRAGMA journal_mode = WAL")
        conn.executescript(SCHEMA_SQL)


def _json_dumps(value: Any) -> str | None:
    if value is None:
        return None
    if isinstance(value, str):
        return value
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def _json_list(raw: Any) -> list:
    """Parse a JSON array column, returning ``[]`` on missing/invalid data."""
    if raw is None or raw == "":
        return []
    if isinstance(raw, list):
        return raw
    try:
        parsed = json.loads(raw)
    except (TypeError, ValueError):
        return []
    if isinstance(parsed, list):
        return parsed
    if parsed is None:
        return []
    return [parsed]


# ---------------------------------------------------------------------------
# daily_vitals
# ---------------------------------------------------------------------------


def upsert_daily_vital(record: dict[str, Any]) -> None:
    """Insert or replace one day's vitals keyed by ``date``."""
    if not record.get("date"):
        raise ValueError("daily_vitals record requires a 'date'")
    columns = ["date", *DAILY_VITALS_FIELDS, "synced_at"]
    values: list[Any] = []
    for col in columns:
        if col == "date":
            values.append(str(record["date"]))
        elif col == "synced_at":
            values.append(record.get("synced_at") or now_iso())
        elif col == "raw_json":
            values.append(_json_dumps(record.get(col)))
        else:
            values.append(record.get(col))

    placeholders = ", ".join("?" for _ in columns)
    updates = ", ".join(f"{col} = excluded.{col}" for col in columns if col != "date")
    sql = (
        f"INSERT INTO daily_vitals ({', '.join(columns)}) VALUES ({placeholders}) "
        f"ON CONFLICT(date) DO UPDATE SET {updates}"
    )
    with connection() as conn:
        conn.execute(sql, values)


def upsert_daily_vitals(records: list[dict[str, Any]]) -> int:
    for record in records:
        upsert_daily_vital(record)
    return len(records)


def get_daily_vitals(days: int = 14) -> list[dict[str, Any]]:
    """Return the most recent ``days`` daily_vitals rows, ascending by date."""
    limit = max(1, min(int(days), 3650))
    with connection() as conn:
        rows = conn.execute(
            "SELECT * FROM daily_vitals ORDER BY date DESC LIMIT ?", (limit,)
        ).fetchall()
    return [dict(row) for row in reversed(rows)]


def get_latest_vitals() -> dict[str, Any] | None:
    with connection() as conn:
        row = conn.execute("SELECT * FROM daily_vitals ORDER BY date DESC LIMIT 1").fetchone()
    return dict(row) if row else None


def get_vital_by_date(day: str) -> dict[str, Any] | None:
    with connection() as conn:
        row = conn.execute("SELECT * FROM daily_vitals WHERE date = ?", (day,)).fetchone()
    return dict(row) if row else None


def count_daily_vitals() -> int:
    with connection() as conn:
        row = conn.execute("SELECT COUNT(*) AS c FROM daily_vitals").fetchone()
    return int(row["c"]) if row else 0


# ---------------------------------------------------------------------------
# activities
# ---------------------------------------------------------------------------


def upsert_activity(record: dict[str, Any]) -> None:
    """Insert or replace one activity keyed by ``activity_id``."""
    if not record.get("activity_id") or not record.get("start_time") or not record.get("date"):
        raise ValueError("activity record requires 'activity_id', 'start_time' and 'date'")
    columns = [*ACTIVITY_FIELDS, "synced_at"]
    values: list[Any] = []
    for col in columns:
        if col == "synced_at":
            values.append(record.get("synced_at") or now_iso())
        elif col == "raw_json":
            values.append(_json_dumps(record.get(col)))
        elif col == "activity_id":
            values.append(str(record[col]))
        else:
            values.append(record.get(col))

    placeholders = ", ".join("?" for _ in columns)
    updates = ", ".join(f"{col} = excluded.{col}" for col in columns if col != "activity_id")
    sql = (
        f"INSERT INTO activities ({', '.join(columns)}) VALUES ({placeholders}) "
        f"ON CONFLICT(activity_id) DO UPDATE SET {updates}"
    )
    with connection() as conn:
        conn.execute(sql, values)


def upsert_activities(records: list[dict[str, Any]]) -> int:
    for record in records:
        upsert_activity(record)
    return len(records)


def get_recent_activities(limit: int = 20) -> list[dict[str, Any]]:
    """Most recent activities first (descending ``start_time``)."""
    capped = max(1, min(int(limit), 500))
    with connection() as conn:
        rows = conn.execute(
            "SELECT * FROM activities ORDER BY start_time DESC, activity_id DESC LIMIT ?",
            (capped,),
        ).fetchall()
    return [dict(row) for row in rows]


def count_activities() -> int:
    with connection() as conn:
        row = conn.execute("SELECT COUNT(*) AS c FROM activities").fetchone()
    return int(row["c"]) if row else 0


def count_notes() -> int:
    with connection() as conn:
        row = conn.execute("SELECT COUNT(*) AS c FROM notes").fetchone()
    return int(row["c"]) if row else 0


def count_evaluations() -> int:
    with connection() as conn:
        row = conn.execute("SELECT COUNT(*) AS c FROM evaluations").fetchone()
    return int(row["c"]) if row else 0


# ---------------------------------------------------------------------------
# evaluations
# ---------------------------------------------------------------------------


def _serialize_evaluation(row: sqlite3.Row | dict[str, Any]) -> dict[str, Any]:
    data = dict(row)
    data["observations"] = _json_list(data.get("observations_json"))
    data["recommendations"] = _json_list(data.get("recommendations_json"))
    return data


def save_evaluation(
    *,
    range_days: int,
    provider: str,
    model: str,
    readiness_label: str | None,
    summary: str,
    observations: list[str],
    recommendations: list[str],
    raw_response: str | None = None,
    created_at: str | None = None,
) -> dict[str, Any]:
    """Insert an evaluation and return the serialized row (with parsed lists)."""
    created = created_at or now_iso()
    with connection() as conn:
        cur = conn.execute(
            """
            INSERT INTO evaluations
                (created_at, range_days, provider, model, readiness_label, summary,
                 observations_json, recommendations_json, raw_response)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                created,
                int(range_days),
                provider,
                model,
                readiness_label,
                summary,
                json.dumps(observations, ensure_ascii=False),
                json.dumps(recommendations, ensure_ascii=False),
                raw_response,
            ),
        )
        eval_id = cur.lastrowid
        row = conn.execute("SELECT * FROM evaluations WHERE id = ?", (eval_id,)).fetchone()
    if row is None:  # pragma: no cover - defensive
        raise RuntimeError("Failed to load saved evaluation")
    return _serialize_evaluation(row)


def get_evaluation(eval_id: int) -> dict[str, Any] | None:
    with connection() as conn:
        row = conn.execute("SELECT * FROM evaluations WHERE id = ?", (eval_id,)).fetchone()
    return _serialize_evaluation(row) if row else None


def get_latest_evaluation() -> dict[str, Any] | None:
    with connection() as conn:
        row = conn.execute(
            "SELECT * FROM evaluations ORDER BY created_at DESC, id DESC LIMIT 1"
        ).fetchone()
    return _serialize_evaluation(row) if row else None


def get_evaluations(limit: int = 5) -> list[dict[str, Any]]:
    """Most recent evaluations, newest first."""
    capped = max(1, min(int(limit), 100))
    with connection() as conn:
        rows = conn.execute(
            "SELECT * FROM evaluations ORDER BY created_at DESC, id DESC LIMIT ?",
            (capped,),
        ).fetchall()
    return [_serialize_evaluation(row) for row in rows]


# ---------------------------------------------------------------------------
# notes
# ---------------------------------------------------------------------------


def add_note(
    *,
    text: str,
    mood: int | None = None,
    energy: int | None = None,
    source: str = "iphone",
    date_str: str | None = None,
    created_at: str | None = None,
) -> dict[str, Any]:
    """Insert a note for today (or ``date_str``) and return the stored row."""
    note_date = date_str or today_str()
    created = created_at or now_iso()
    clean_source = (source or "iphone").strip().lower() or "iphone"
    with connection() as conn:
        cur = conn.execute(
            """
            INSERT INTO notes (created_at, date, source, mood, energy, text)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            (created, note_date, clean_source, mood, energy, text),
        )
        note_id = cur.lastrowid
        row = conn.execute("SELECT * FROM notes WHERE id = ?", (note_id,)).fetchone()
    if row is None:  # pragma: no cover - defensive
        raise RuntimeError("Failed to load saved note")
    return dict(row)


def get_notes_for_date(day: str) -> list[dict[str, Any]]:
    with connection() as conn:
        rows = conn.execute(
            "SELECT * FROM notes WHERE date = ? ORDER BY created_at DESC, id DESC", (day,)
        ).fetchall()
    return [dict(row) for row in rows]


def get_notes(days: int = 7, limit: int = 100) -> list[dict[str, Any]]:
    """Notes from the last ``days`` days, newest first."""
    window = max(1, int(days))
    cutoff = date_days_ago(window - 1)
    capped = max(1, min(int(limit), 500))
    with connection() as conn:
        rows = conn.execute(
            """
            SELECT * FROM notes
            WHERE date >= ?
            ORDER BY created_at DESC, id DESC
            LIMIT ?
            """,
            (cutoff, capped),
        ).fetchall()
    return [dict(row) for row in rows]


# ---------------------------------------------------------------------------
# Cross-table helpers
# ---------------------------------------------------------------------------


def get_last_sync() -> str | None:
    """Most recent ``synced_at`` timestamp across vitals and activities."""
    with connection() as conn:
        row = conn.execute(
            """
            SELECT MAX(ts) AS ts FROM (
                SELECT MAX(synced_at) AS ts FROM daily_vitals
                UNION ALL
                SELECT MAX(synced_at) AS ts FROM activities
            )
            """
        ).fetchone()
    return row["ts"] if row and row["ts"] else None


def delete_mock_rows() -> dict[str, int]:
    """Remove demo rows created by mock_data (``raw_json`` has ``"source":"mock"``).

    Called by live sync once Garmin authentication succeeds so old demo data
    never gets mixed with real readings.
    """
    mock_like = '%"source":"mock"%'
    with connection() as conn:
        vitals = conn.execute(
            "DELETE FROM daily_vitals WHERE raw_json LIKE ?", (mock_like,)
        ).rowcount
        activities = conn.execute(
            "DELETE FROM activities WHERE raw_json LIKE ?", (mock_like,)
        ).rowcount
    return {"daily_vitals": vitals, "activities": activities}
