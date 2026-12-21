"""Garmin Vitals MCP server (stdio transport).

Exposes the local SQLite health data and actions as MCP tools so OpenCode
(and Claude/Cursor) can analyze recovery, training and notes with whatever
model the client already uses — no separate Ollama/LLM setup needed for that.

Reads/writes go straight to the same SQLite DB and backend modules as the
FastAPI app. With DEMO_MODE=true the rows are deterministic mock data; the
get_overview tool reports which mode is active.

Run from ``backend/``::

    .venv/bin/python -m app.mcp_server

Registered for OpenCode in the repo-root ``opencode.json`` under
``mcp.servers.garmin-vitals``.
"""

from __future__ import annotations

import logging
from typing import Any

from mcp.server.mcpserver import MCPServer

from . import db, evaluator, garmin_sync
from .config import get_settings, reload_settings

mcp = MCPServer(
    "garmin-vitals",
    log_level="WARNING",
    instructions=(
        "Local Garmin Vitals health dashboard backed by SQLite. "
        "Call get_overview first for a compact snapshot (mode, counts, latest vitals, latest evaluation), "
        "then get_history / get_activities / get_notes / get_latest_evaluation / list_evaluations for detail. "
        "When demo_mode is true the rows are deterministic mock data, not readings from a real watch. "
        "Actions available: add_note, sync_data, run_evaluation. "
        "This is recovery/energy information only — never diagnose medical conditions; "
        "for persistent concerning symptoms, suggest consulting a qualified clinician."
    ),
)


def _clamp_days(days: int | None, default: int = 14, maximum: int = 365) -> int:
    try:
        value = int(days) if days is not None else default
    except (TypeError, ValueError):
        value = default
    return max(1, min(value, maximum))


# ---------------------------------------------------------------------------
# Read tools
# ---------------------------------------------------------------------------


@mcp.tool()
def get_overview() -> dict[str, Any]:
    """Compact snapshot: demo mode, LLM provider, row counts, latest vitals, latest AI evaluation.

    Start here. Use get_today / get_history / get_activities / get_notes for details.
    """
    # Re-read repo-root .env each call so live/demo switches apply without restarting OpenCode.
    reload_settings()
    settings = get_settings()
    latest_vitals = db.get_latest_vitals()
    evaluation = db.get_latest_evaluation()

    latest_eval_summary: dict[str, Any] | None = None
    if evaluation:
        latest_eval_summary = {
            key: evaluation.get(key)
            for key in (
                "id",
                "created_at",
                "range_days",
                "provider",
                "model",
                "readiness_label",
                "summary",
                "observations",
                "recommendations",
            )
        }

    return {
        "demo_mode": settings.demo_mode,
        "llm_provider": settings.llm_provider,
        "last_sync": db.get_last_sync(),
        "has_garmin_tokens": garmin_sync.has_garmin_tokens(),
        "counts": {
            "daily_vitals": db.count_daily_vitals(),
            "activities": db.count_activities(),
            "notes": db.count_notes(),
            "evaluations": db.count_evaluations(),
        },
        "latest_vitals": latest_vitals,
        "latest_evaluation": latest_eval_summary,
    }


@mcp.tool()
def get_today() -> dict[str, Any]:
    """Latest day's daily_vitals row + today's notes + latest AI evaluation (same shape as GET /api/today)."""
    day = db.today_str()
    return {
        "date": day,
        "vitals": db.get_latest_vitals(),
        "notes": db.get_notes_for_date(day),
        "evaluation": db.get_latest_evaluation(),
    }


@mcp.tool()
def get_history(days: int = 14, fields: str | None = None) -> list[dict[str, Any]]:
    """Daily vitals rows for the most recent `days` (1-365), ascending by date.

    Each row includes: date, resting_hr, min_hr, max_hr, hrv_status, hrv_last_night_avg,
    hrv_weekly_avg, body_battery_current/high/low/charged/drained, stress_avg, stress_max,
    sleep_score, sleep_duration_sec, sleep_deep_sec, sleep_light_sec, sleep_rem_sec,
    sleep_awake_sec, steps, calories_total, calories_active, distance_m, spo2_avg,
    respiration_avg, vo2_max, training_readiness, raw_json, synced_at.

    Pass `fields` as a comma-separated column list to slim the output, e.g.
    "date,resting_hr,hrv_last_night_avg,hrv_status,sleep_score,body_battery_current,stress_avg,steps".
    """
    rows = db.get_daily_vitals(_clamp_days(days))
    if fields:
        wanted = [part.strip() for part in fields.split(",") if part.strip()]
        if wanted:
            rows = [{key: row.get(key) for key in wanted if key in row} for row in rows]
    return rows


@mcp.tool()
def get_activities(limit: int = 20) -> list[dict[str, Any]]:
    """Recent activities (newest first), up to `limit` (1-200).

    Includes activity_id, start_time, date, name, activity_type, duration_sec, distance_m,
    avg_hr, max_hr, calories, avg_pace_sec_per_km, elevation_gain_m, raw_json, synced_at.
    """
    capped = max(1, min(int(limit), 200))
    return db.get_recent_activities(capped)


@mcp.tool()
def get_notes(days: int = 7) -> list[dict[str, Any]]:
    """Notes from the last `days` days (1-365), newest first (id, created_at, date, source, mood, energy, text)."""
    return db.get_notes(days=_clamp_days(days, default=7))


@mcp.tool()
def get_latest_evaluation() -> dict[str, Any] | None:
    """Most recent AI evaluation row (readiness_label, summary, observations, recommendations, provider/model, created_at), or null."""
    return db.get_latest_evaluation()


@mcp.tool()
def list_evaluations(limit: int = 5) -> list[dict[str, Any]]:
    """Most recent AI evaluations, newest first, up to `limit` (1-100)."""
    capped = max(1, min(int(limit), 100))
    return db.get_evaluations(capped)


# ---------------------------------------------------------------------------
# Action tools
# ---------------------------------------------------------------------------


@mcp.tool()
def add_note(text: str, mood: int | None = None, energy: int | None = None, source: str = "opencode") -> dict[str, Any]:
    """Save a note for today. `mood` and `energy` are optional integers from 1 (low) to 5 (high).

    Returns {ok: true, note: {...}} on success, or {ok: false, error: "..."} for invalid input.
    """
    cleaned = (text or "").strip()
    if not cleaned:
        return {"ok": False, "error": "text must not be blank"}
    if mood is not None and not 1 <= int(mood) <= 5:
        return {"ok": False, "error": "mood must be between 1 and 5"}
    if energy is not None and not 1 <= int(energy) <= 5:
        return {"ok": False, "error": "energy must be between 1 and 5"}
    try:
        note = db.add_note(
            text=cleaned[:4000],
            mood=int(mood) if mood is not None else None,
            energy=int(energy) if energy is not None else None,
            source=(source or "opencode").strip().lower()[:32] or "opencode",
        )
    except Exception as exc:  # noqa: BLE001 - surface a clean tool error
        return {"ok": False, "error": str(exc)}
    return {"ok": True, "note": note}


@mcp.tool()
def sync_data(days: int = 14) -> dict[str, Any]:
    """Sync data now: in demo mode reseeds 30 deterministic mock days; in live mode pulls from Garmin Connect using cached tokens.

    `days` is clamped to 1-90 (demo mode always ensures 30 days). Returns {ok, synced_days, synced_activities, synced_at}
    or {ok: false, error} for auth/configuration problems.
    """
    # Pick up DEMO_MODE / Garmin credential edits from .env without restarting OpenCode.
    reload_settings()
    try:
        result = garmin_sync.sync_garmin_data(max(1, min(int(days), 90)))
        return {"ok": True, **result}
    except garmin_sync.GarminAuthError as exc:
        return {"ok": False, "error": str(exc)}


@mcp.tool()
def run_evaluation(days: int = 7) -> dict[str, Any]:
    """Run the backend's configured AI evaluator over the last `days` (1-90), save it, and return {ok, evaluation}.

    Uses LLM_PROVIDER from the repo-root .env (mock/ollama/gemini/openai/anthropic).
    Note: this uses the backend's configured provider, not the MCP client's model — for analysis with the
    OpenCode model itself, read the data with get_overview/get_history/get_activities/get_notes instead.
    """
    # Pick up LLM_PROVIDER / API key edits from .env without restarting OpenCode.
    reload_settings()
    try:
        evaluation = evaluator.evaluate_vitals(max(1, min(int(days), 90)))
        return {"ok": True, "evaluation": evaluation}
    except evaluator.EvaluatorError as exc:
        return {"ok": False, "error": str(exc)}


def main() -> None:
    # Default transport is stdio (one JSON-RPC message stream on stdin/stdout).
    mcp.run()


if __name__ == "__main__":
    main()
