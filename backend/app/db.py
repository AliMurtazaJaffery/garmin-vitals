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
    steps_goal INTEGER,
    floors_up INTEGER,
    floors_down INTEGER,
    intensity_moderate_min INTEGER,
    intensity_vigorous_min INTEGER,
    intensity_goal_min INTEGER,
    resting_calories INTEGER,
    stress_rest_sec INTEGER,
    stress_low_sec INTEGER,
    stress_medium_sec INTEGER,
    stress_high_sec INTEGER,
    stress_activity_sec INTEGER,
    hydration_ml INTEGER,
    hydration_goal_ml INTEGER,
    respiration_min REAL,
    respiration_max REAL,
    sleep_quality TEXT,
    sleep_start TEXT,
    sleep_end TEXT,
    sleep_need_min INTEGER,
    sleep_avg_hr REAL,
    sleep_avg_hrv REAL,
    sleep_avg_respiration REAL,
    sleep_spo2 REAL,
    skin_temp_c REAL,
    sleep_bb_change INTEGER,
    hrv_five_min_high REAL,
    hrv_baseline_low REAL,
    hrv_baseline_high REAL,
    hrv_feedback TEXT,
    readiness_level TEXT,
    readiness_feedback TEXT,
    acute_load REAL,
    chronic_load REAL,
    acwr_percent REAL,
    acwr_status TEXT,
    training_status TEXT,
    fitness_age REAL,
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

CREATE TABLE IF NOT EXISTS body_composition (
    sample_id TEXT PRIMARY KEY,
    calendar_date TEXT NOT NULL,
    measured_at TEXT,
    weight_kg REAL,
    bmi REAL,
    body_fat_pct REAL,
    body_water_pct REAL,
    bone_mass_kg REAL,
    muscle_mass_kg REAL,
    visceral_fat REAL,
    metabolic_age INTEGER,
    source TEXT,
    raw_json TEXT,
    synced_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS personal_records (
    record_id TEXT PRIMARY KEY,
    type_id INTEGER,
    activity_type TEXT,
    label TEXT NOT NULL,
    value REAL,
    unit TEXT,
    activity_id TEXT,
    activity_name TEXT,
    achieved_at TEXT,
    status TEXT,
    raw_json TEXT,
    synced_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS app_meta (
    key TEXT PRIMARY KEY,
    value TEXT,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_activities_start_time ON activities (start_time DESC);
CREATE INDEX IF NOT EXISTS idx_activities_date ON activities (date);
CREATE INDEX IF NOT EXISTS idx_evaluations_created_at ON evaluations (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notes_date ON notes (date);
CREATE INDEX IF NOT EXISTS idx_body_composition_date ON body_composition (calendar_date);
CREATE INDEX IF NOT EXISTS idx_personal_records_type ON personal_records (type_id);
"""

# Columns added after the initial release. ``init_db`` adds any missing ones to
# existing databases with idempotent ``ALTER TABLE`` statements so upgrading
# never loses history.
DAILY_VITALS_COLUMN_TYPES: dict[str, str] = {
    "steps_goal": "INTEGER",
    "floors_up": "INTEGER",
    "floors_down": "INTEGER",
    "intensity_moderate_min": "INTEGER",
    "intensity_vigorous_min": "INTEGER",
    "intensity_goal_min": "INTEGER",
    "resting_calories": "INTEGER",
    "stress_rest_sec": "INTEGER",
    "stress_low_sec": "INTEGER",
    "stress_medium_sec": "INTEGER",
    "stress_high_sec": "INTEGER",
    "stress_activity_sec": "INTEGER",
    "hydration_ml": "INTEGER",
    "hydration_goal_ml": "INTEGER",
    "respiration_min": "REAL",
    "respiration_max": "REAL",
    "sleep_quality": "TEXT",
    "sleep_start": "TEXT",
    "sleep_end": "TEXT",
    "sleep_need_min": "INTEGER",
    "sleep_avg_hr": "REAL",
    "sleep_avg_hrv": "REAL",
    "sleep_avg_respiration": "REAL",
    "sleep_spo2": "REAL",
    "skin_temp_c": "REAL",
    "sleep_bb_change": "INTEGER",
    "hrv_five_min_high": "REAL",
    "hrv_baseline_low": "REAL",
    "hrv_baseline_high": "REAL",
    "hrv_feedback": "TEXT",
    "readiness_level": "TEXT",
    "readiness_feedback": "TEXT",
    "acute_load": "REAL",
    "chronic_load": "REAL",
    "acwr_percent": "REAL",
    "acwr_status": "TEXT",
    "training_status": "TEXT",
    "fitness_age": "REAL",
}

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
    "steps_goal",
    "floors_up",
    "floors_down",
    "intensity_moderate_min",
    "intensity_vigorous_min",
    "intensity_goal_min",
    "resting_calories",
    "stress_rest_sec",
    "stress_low_sec",
    "stress_medium_sec",
    "stress_high_sec",
    "stress_activity_sec",
    "hydration_ml",
    "hydration_goal_ml",
    "respiration_min",
    "respiration_max",
    "sleep_quality",
    "sleep_start",
    "sleep_end",
    "sleep_need_min",
    "sleep_avg_hr",
    "sleep_avg_hrv",
    "sleep_avg_respiration",
    "sleep_spo2",
    "skin_temp_c",
    "sleep_bb_change",
    "hrv_five_min_high",
    "hrv_baseline_low",
    "hrv_baseline_high",
    "hrv_feedback",
    "readiness_level",
    "readiness_feedback",
    "acute_load",
    "chronic_load",
    "acwr_percent",
    "acwr_status",
    "training_status",
    "fitness_age",
    "raw_json",
)

BODY_COMPOSITION_FIELDS: tuple[str, ...] = (
    "sample_id",
    "calendar_date",
    "measured_at",
    "weight_kg",
    "bmi",
    "body_fat_pct",
    "body_water_pct",
    "bone_mass_kg",
    "muscle_mass_kg",
    "visceral_fat",
    "metabolic_age",
    "source",
    "raw_json",
)

PERSONAL_RECORD_FIELDS: tuple[str, ...] = (
    "record_id",
    "type_id",
    "activity_type",
    "label",
    "value",
    "unit",
    "activity_id",
    "activity_name",
    "achieved_at",
    "status",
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
        # Migrate older databases in place: add any columns introduced after
        # their daily_vitals table was first created.
        existing = {row["name"] for row in conn.execute("PRAGMA table_info(daily_vitals)")}
        for column, column_type in DAILY_VITALS_COLUMN_TYPES.items():
            if column not in existing:
                conn.execute(f"ALTER TABLE daily_vitals ADD COLUMN {column} {column_type}")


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
    """Return daily_vitals rows ascending by date.

    ``days > 0`` returns the most recent ``days`` rows; ``days <= 0`` returns
    the complete archive (up to a safety cap of 10 years of days).
    """
    with connection() as conn:
        if days is None or int(days) <= 0:
            rows = conn.execute(
                "SELECT * FROM daily_vitals ORDER BY date DESC LIMIT ?", (3650,)
            ).fetchall()
        else:
            limit = max(1, min(int(days), 3650))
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
    capped = max(1, min(int(limit), 2000))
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
# body_composition
# ---------------------------------------------------------------------------


def upsert_body_composition(record: dict[str, Any]) -> None:
    """Insert or replace one weigh-in keyed by Garmin ``samplePk``."""
    if not record.get("sample_id") or not record.get("calendar_date"):
        raise ValueError("body_composition record requires 'sample_id' and 'calendar_date'")
    columns = [*BODY_COMPOSITION_FIELDS, "synced_at"]
    values: list[Any] = []
    for col in columns:
        if col == "synced_at":
            values.append(record.get("synced_at") or now_iso())
        elif col == "raw_json":
            values.append(_json_dumps(record.get(col)))
        elif col == "sample_id":
            values.append(str(record[col]))
        else:
            values.append(record.get(col))
    placeholders = ", ".join("?" for _ in columns)
    updates = ", ".join(f"{col} = excluded.{col}" for col in columns if col != "sample_id")
    sql = (
        f"INSERT INTO body_composition ({', '.join(columns)}) VALUES ({placeholders}) "
        f"ON CONFLICT(sample_id) DO UPDATE SET {updates}"
    )
    with connection() as conn:
        conn.execute(sql, values)


def get_body_composition() -> list[dict[str, Any]]:
    """All weigh-ins, oldest first (ascending by calendar date / measurement)."""
    with connection() as conn:
        rows = conn.execute(
            "SELECT * FROM body_composition ORDER BY calendar_date ASC, measured_at ASC LIMIT 5000"
        ).fetchall()
    return [dict(row) for row in rows]


def count_body_composition() -> int:
    with connection() as conn:
        row = conn.execute("SELECT COUNT(*) AS c FROM body_composition").fetchone()
    return int(row["c"]) if row else 0


# ---------------------------------------------------------------------------
# personal_records
# ---------------------------------------------------------------------------


def replace_personal_records(records: list[dict[str, Any]]) -> int:
    """Replace the stored Garmin personal-record set with a freshly fetched one."""
    columns = [*PERSONAL_RECORD_FIELDS, "synced_at"]
    placeholders = ", ".join("?" for _ in columns)
    sql = f"INSERT INTO personal_records ({', '.join(columns)}) VALUES ({placeholders})"
    with connection() as conn:
        conn.execute("DELETE FROM personal_records")
        for record in records:
            values: list[Any] = []
            for col in columns:
                if col == "synced_at":
                    values.append(record.get("synced_at") or now_iso())
                elif col == "raw_json":
                    values.append(_json_dumps(record.get(col)))
                elif col == "record_id":
                    values.append(str(record["record_id"]))
                else:
                    values.append(record.get(col))
            conn.execute(sql, values)
    return len(records)


def get_personal_records() -> list[dict[str, Any]]:
    """Personal records ordered by Garmin record type then id."""
    with connection() as conn:
        rows = conn.execute(
            "SELECT * FROM personal_records ORDER BY COALESCE(type_id, 9999) ASC, record_id ASC"
        ).fetchall()
    return [dict(row) for row in rows]


def count_personal_records() -> int:
    with connection() as conn:
        row = conn.execute("SELECT COUNT(*) AS c FROM personal_records").fetchone()
    return int(row["c"]) if row else 0


# ---------------------------------------------------------------------------
# app_meta (small JSON blobs: race predictions, last full backfill, ...)
# ---------------------------------------------------------------------------


def set_meta(key: str, value: Any) -> None:
    payload = json.dumps(value, ensure_ascii=False, separators=(",", ":"))
    with connection() as conn:
        conn.execute(
            """
            INSERT INTO app_meta (key, value, updated_at) VALUES (?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
            """,
            (key, payload, now_iso()),
        )


def get_meta(key: str) -> Any:
    with connection() as conn:
        row = conn.execute("SELECT value FROM app_meta WHERE key = ?", (key,)).fetchone()
    if not row or row["value"] is None:
        return None
    try:
        return json.loads(row["value"])
    except (TypeError, ValueError):
        return None


# ---------------------------------------------------------------------------
# Archive summary + insights (history totals, PRs, race predictions, weight)
# ---------------------------------------------------------------------------


def get_archive_summary() -> dict[str, Any]:
    """All-time totals and coverage across the local archive."""
    with connection() as conn:
        row = conn.execute(
            """
            SELECT
                COUNT(*) AS total_days,
                MIN(date) AS first_date,
                MAX(date) AS last_date,
                COALESCE(SUM(steps), 0) AS total_steps,
                COALESCE(SUM(distance_m), 0) AS total_distance_m,
                COALESCE(SUM(calories_active), 0) AS total_calories_active,
                COALESCE(SUM(calories_total), 0) AS total_calories_total,
                COALESCE(SUM(sleep_duration_sec), 0) AS total_sleep_sec,
                COALESCE(SUM(CASE WHEN sleep_duration_sec IS NOT NULL AND sleep_duration_sec > 0 THEN 1 ELSE 0 END), 0) AS sleep_nights,
                COALESCE(SUM(CASE WHEN training_readiness IS NOT NULL THEN 1 ELSE 0 END), 0) AS readiness_days,
                COALESCE(SUM(CASE WHEN vo2_max IS NOT NULL THEN 1 ELSE 0 END), 0) AS vo2_days,
                COALESCE(SUM(CASE WHEN hrv_last_night_avg IS NOT NULL THEN 1 ELSE 0 END), 0) AS hrv_days
            FROM daily_vitals
            """
        ).fetchone()
        acts = conn.execute(
            """
            SELECT
                COUNT(*) AS total_activities,
                MIN(start_time) AS first_activity,
                MAX(start_time) AS last_activity,
                COALESCE(SUM(distance_m), 0) AS total_activity_distance_m,
                COALESCE(SUM(duration_sec), 0) AS total_activity_duration_sec,
                COALESCE(SUM(calories), 0) AS total_activity_calories
            FROM activities
            """
        ).fetchone()
        weigh_ins = conn.execute("SELECT COUNT(*) AS c FROM body_composition").fetchone()
        records = conn.execute("SELECT COUNT(*) AS c FROM personal_records").fetchone()
    summary = dict(row)
    summary.update(dict(acts))
    summary["total_weigh_ins"] = int(weigh_ins["c"]) if weigh_ins else 0
    summary["total_personal_records"] = int(records["c"]) if records else 0
    summary["last_full_sync"] = get_meta("last_full_sync")
    return summary


AVERAGE_INTERVALS: tuple[tuple[int, str], ...] = (
    (7, "7D"),
    (14, "14D"),
    (30, "30D"),
    (60, "60D"),
    (90, "90D"),
    (180, "6M"),
    (365, "1Y"),
    (0, "All"),
)

_AVERAGE_SELECT = """
    SELECT
        COUNT(*) AS days_recorded,
        MIN(date) AS first_date,
        MAX(date) AS last_date,
        COALESCE(SUM(CASE WHEN sleep_duration_sec > 0 THEN 1 ELSE 0 END), 0) AS nights,
        AVG(CASE WHEN sleep_duration_sec > 0 THEN sleep_duration_sec END) AS avg_sleep_duration_sec,
        AVG(sleep_score) AS avg_sleep_score,
        AVG(CASE WHEN sleep_duration_sec > 0 THEN sleep_deep_sec END) AS avg_deep_sec,
        AVG(CASE WHEN sleep_duration_sec > 0 THEN sleep_light_sec END) AS avg_light_sec,
        AVG(CASE WHEN sleep_duration_sec > 0 THEN sleep_rem_sec END) AS avg_rem_sec,
        AVG(CASE WHEN sleep_duration_sec > 0 THEN sleep_awake_sec END) AS avg_awake_sec,
        AVG(sleep_need_min) AS avg_sleep_need_min,
        AVG(sleep_avg_hr) AS avg_sleep_avg_hr,
        AVG(sleep_avg_hrv) AS avg_sleep_avg_hrv,
        AVG(sleep_avg_respiration) AS avg_sleep_avg_respiration,
        AVG(sleep_bb_change) AS avg_sleep_bb_change,
        AVG(hrv_last_night_avg) AS avg_hrv_last_night,
        AVG(hrv_weekly_avg) AS avg_hrv_weekly,
        AVG(resting_hr) AS avg_resting_hr,
        AVG(stress_avg) AS avg_stress,
        AVG(body_battery_current) AS avg_body_battery,
        AVG(body_battery_high) AS avg_body_battery_high,
        AVG(body_battery_low) AS avg_body_battery_low,
        AVG(steps) AS avg_steps,
        AVG(calories_active) AS avg_calories_active,
        AVG(training_readiness) AS avg_training_readiness,
        AVG(respiration_avg) AS avg_respiration,
        AVG(vo2_max) AS avg_vo2_max
    FROM daily_vitals
"""


def _round_averages(row: sqlite3.Row | dict[str, Any]) -> dict[str, Any]:
    data = dict(row)
    for key, value in data.items():
        if key in {"days_recorded", "nights", "first_date", "last_date"}:
            continue
        if isinstance(value, float):
            data[key] = round(value, 2)
    data["days_recorded"] = int(data.get("days_recorded") or 0)
    data["nights"] = int(data.get("nights") or 0)
    return data


def get_interval_averages() -> dict[str, Any]:
    """Average health metrics for 7D/14D/30D/60D/90D/6M/1Y and the full archive.

    Rolling windows are anchored to the latest recorded day in the local
    archive (not the wall clock), so averages stay meaningful even before the
    day's sync has run.
    """
    intervals: list[dict[str, Any]] = []
    with connection() as conn:
        latest_row = conn.execute("SELECT MAX(date) AS latest FROM daily_vitals").fetchone()
        latest_text = latest_row["latest"] if latest_row is not None and latest_row["latest"] else None
        try:
            end = date.fromisoformat(latest_text) if latest_text else date.today()
        except ValueError:
            end = date.today()
        today_iso = end.isoformat()
        for days, label in AVERAGE_INTERVALS:
            if days <= 0:
                row = conn.execute(_AVERAGE_SELECT).fetchone()
                window_start = None
            else:
                start_iso = (end - timedelta(days=days - 1)).isoformat()
                row = conn.execute(
                    _AVERAGE_SELECT + " WHERE date >= ? AND date <= ?",
                    (start_iso, today_iso),
                ).fetchone()
                window_start = start_iso
            item = _round_averages(row) if row is not None else {"days_recorded": 0, "nights": 0}
            if window_start is None:
                window_start = item.get("first_date")
            intervals.append(
                {
                    "days": days,
                    "label": label,
                    "window_start": window_start,
                    "window_end": today_iso,
                    **item,
                }
            )
    return {"end_date": today_iso, "intervals": intervals}


def _public_race_predictions() -> dict[str, Any] | None:
    raw = get_meta("race_predictions")
    if not isinstance(raw, dict):
        return None
    return {
        "date": raw.get("calendarDate"),
        # Keep keys without an underscore before a digit: Swift's
        # convertFromSnakeCase maps time_5k -> time5K, not time5k.
        "time5k": raw.get("time5K"),
        "time10k": raw.get("time10K"),
        "time_half_marathon": raw.get("timeHalfMarathon"),
        "time_marathon": raw.get("timeMarathon"),
    }


def get_insights() -> dict[str, Any]:
    """Everything the History & Records section needs in one response."""
    return {
        "archive": get_archive_summary(),
        "body_composition": get_body_composition(),
        "personal_records": get_personal_records(),
        "race_predictions": _public_race_predictions(),
    }


# ---------------------------------------------------------------------------
# Cross-table helpers
# ---------------------------------------------------------------------------


def get_last_sync() -> str | None:
    """Most recent ``synced_at`` timestamp across vitals, activities and extras."""
    with connection() as conn:
        row = conn.execute(
            """
            SELECT MAX(ts) AS ts FROM (
                SELECT MAX(synced_at) AS ts FROM daily_vitals
                UNION ALL
                SELECT MAX(synced_at) AS ts FROM activities
                UNION ALL
                SELECT MAX(synced_at) AS ts FROM body_composition
                UNION ALL
                SELECT MAX(synced_at) AS ts FROM personal_records
            )
            """
        ).fetchone()
    return row["ts"] if row and row["ts"] else None
