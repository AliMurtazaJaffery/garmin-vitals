"""Garmin Vitals MCP server (stdio or Streamable HTTP at ``/mcp``).

Exposes the server's SQLite health archive and actions as MCP tools so
OpenCode (and Claude/Cursor) can analyze recovery, training and notes with
whatever model the client already uses — no separate Ollama/LLM setup needed
for that.

Reads/writes go straight to the same SQLite DB and backend modules as the
FastAPI app. The canonical deployment is the always-on VM: its FastAPI
backend serves this server over Streamable HTTP at ``/mcp`` (reached through
Tailscale Serve), and the repo-root ``opencode.json`` points OpenCode there.

Run standalone from ``backend/`` (stdio transport)::

    .venv/bin/python -m app.mcp_server
"""

from __future__ import annotations

import logging
from typing import Any

from mcp.server.mcpserver import MCPServer

from . import activity_analysis, db, evaluator, garmin_sync, insight_analysis
from .config import get_settings, reload_settings

mcp = MCPServer(
    "garmin-vitals",
    log_level="WARNING",
    instructions=(
        "Garmin Vitals server health archive backed by SQLite. "
        "Call get_overview first for a compact snapshot (counts, latest vitals, latest evaluation), "
        "then get_history / get_insights / get_averages / get_activities / get_notes / get_latest_evaluation / list_evaluations for detail. "
        "The server's SQLite archive keeps all available Garmin history (daily summaries, sleep stages, HRV, training load, etc.); "
        "get_history(days=3650) returns the entire archive. "
        "Actions available: add_note, sync_data (full=true backfills all history), analyze_activities (category_key='all' or e.g. 'running'), analyze_insight (scope=trend|averages|current|history|activity), run_evaluation. "
        "This is recovery/energy information only — never diagnose medical conditions; "
        "for persistent concerning symptoms, suggest consulting a qualified clinician."
    ),
)


def _clamp_days(days: int | None, default: int = 14, maximum: int = 3650) -> int:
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
    """Compact snapshot: LLM provider, Garmin connection, row counts, latest vitals, latest AI evaluation.

    Start here. Use get_today / get_history / get_activities / get_notes for details.
    """
    # Re-read repo-root .env each call so edits apply without restarting OpenCode.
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
        "llm_provider": settings.llm_provider,
        "last_sync": db.get_last_sync(),
        "has_garmin_tokens": garmin_sync.has_garmin_tokens(),
        "counts": {
            "daily_vitals": db.count_daily_vitals(),
            "activities": db.count_activities(),
            "body_composition": db.count_body_composition(),
            "personal_records": db.count_personal_records(),
            "notes": db.count_notes(),
            "naps": db.count_naps(),
            "evaluations": db.count_evaluations(),
        },
        "archive": db.get_archive_summary(),
        "latest_vitals": latest_vitals,
        "latest_evaluation": latest_eval_summary,
    }


@mcp.tool()
def get_naps(days: int = 14) -> list[dict[str, Any]]:
    """Recorded daytime naps ascending by date/start (1-3650; 0 = entire archive)."""
    return db.get_naps(_clamp_days(days, maximum=3650) if days else 0)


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
    """Daily vitals rows for the most recent `days` (1-3650; 3650 = entire archive), ascending by date.

    Each row includes: date, resting_hr, min_hr, max_hr, hrv_status, hrv_last_night_avg,
    hrv_weekly_avg, hrv_five_min_high, hrv_baseline_low/high, body_battery_current/high/low/charged/drained,
    stress_avg, stress_max, stress duration splits, sleep_score, sleep_quality, sleep_start/end,
    sleep_duration_sec, sleep_deep_sec, sleep_light_sec, sleep_rem_sec, sleep_awake_sec,
    sleep_need_min, sleep_avg_hr, sleep_avg_hrv, sleep_avg_respiration, skin_temp_c, sleep_bb_change,
    nap_count, nap_total_sec, naps (list of individual daytime naps with start/end/duration/source/feedback),
    steps, steps_goal, distance_m, floors_up/down, intensity_moderate/vigorous/goal,
    calories_total/active/resting, hydration_ml, spo2_avg, respiration_avg/min/max, vo2_max,
    training_readiness, readiness_level, readiness_feedback, acute_load, chronic_load,
    acwr_percent, acwr_status, training_status, fitness_age, raw_json, synced_at.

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
def get_insights() -> dict[str, Any]:
    """All-time archive summary, body composition / weigh-ins, personal records and race predictions."""
    return db.get_insights()


@mcp.tool()
def get_averages() -> dict[str, Any]:
    """Average sleep, HRV, resting HR, steps, readiness and more across 3D, 7D, 14D, 30D, 60D, 90D, 6M, 1Y and All intervals."""
    return db.get_interval_averages()


@mcp.tool()
def get_activities(limit: int = 20) -> list[dict[str, Any]]:
    """Recent activities (newest first), up to `limit` (1-500; 500 returns all stored activities).

    Includes activity_id, start_time, date, name, activity_type, duration_sec, distance_m,
    avg_hr, max_hr, calories, avg_pace_sec_per_km, elevation_gain_m, raw_json, synced_at.
    """
    capped = max(1, min(int(limit), 500))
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
def sync_data(days: int = 14, full: bool = False) -> dict[str, Any]:
    """Sync data now from Garmin Connect using cached tokens.

    Normal call refreshes the last `days` (clamped to 1-3650) using Garmin range
    endpoints. Pass `full=true` to discover the earliest available Garmin data and
    backfill the complete archive (requires a Garmin login inside garminconnect, so
    this can take about a minute). Existing local rows are merged, never deleted.
    If Garmin needs a fresh sign-in, returns {ok: false, error: "..."} telling the
    user to connect/reconnect in the Garmin Vitals app. On success returns
    {ok: true, synced_days, synced_activities, synced_weigh_ins, ...}.
    """
    # Pick up .env edits (e.g. GARMIN_TOKEN_DIR) without restarting OpenCode.
    reload_settings()
    try:
        result = garmin_sync.sync_garmin_data(max(1, min(int(days), 3650)), full=bool(full))
        return {"ok": True, **result}
    except garmin_sync.GarminAuthError as exc:
        return {"ok": False, "error": str(exc)}


@mcp.tool()
def analyze_activities(category_key: str = "all") -> dict[str, Any]:
    """Run a focused AI analysis on stored activities for one type (running, tennis, padel, strength, swimming, walking, ...) or "all".

    Uses the saved OpenCode Go key/model. Returns {ok: true, category_key, category_label,
    session_count, summary_stats, analysis: {summary, observations, recommendations}, provider, model}
    or {ok: false, error}.
    """
    reload_settings()
    try:
        result = activity_analysis.analyze_activities(category_key)
        return {"ok": True, **result}
    except activity_analysis.ActivityAnalysisError as exc:
        return {"ok": False, "error": str(exc)}


@mcp.tool()
def analyze_insight(
    scope: str = "trend",
    focus: str = "sleep_stages",
    days: int = 30,
    activity_id: str | None = None,
    date: str | None = None,
) -> dict[str, Any]:
    """Run a contextual AI analysis on one chart/trend, averages interval, current section, archive history or single activity.

    scope: trend (focus hrv_rhr|body_battery_stress|sleep_stages|steps|sleep_readiness|training_load|weight),
    averages (days interval e.g. 7/14/30/0), current (focus recovery|sleep|activity|cardio),
    history (all-time archive) or activity (requires activity_id). For current,
    pass an optional date (YYYY-MM-DD) to analyze that day and the prior 14 days. Uses OpenCode Go.
    """
    reload_settings()
    try:
        result = insight_analysis.analyze(scope, focus, days, activity_id=activity_id, date=date)
        return {"ok": True, **result}
    except insight_analysis.InsightAnalysisError as exc:
        return {"ok": False, "error": str(exc)}


@mcp.tool()
def run_evaluation(days: int = 7) -> dict[str, Any]:
    """Run the backend's configured AI evaluator over the last `days` (1-90), save it, and return {ok, evaluation}.

    Uses LLM_PROVIDER from the repo-root .env (opencode-go/ollama/gemini/openai/anthropic).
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
    # Standalone default: stdio (one JSON-RPC stream on stdin/stdout).
    # In the FastAPI server, main.py mounts the Streamable HTTP manager at /mcp.
    mcp.run()


if __name__ == "__main__":
    main()
