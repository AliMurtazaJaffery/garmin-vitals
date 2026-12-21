"""Activity breakdown helpers + AI analysis for one activity type (or all).

The Activities tab groups sessions into canonical categories (Running, Tennis,
Padel, Strength, Swimming, Walking, ...), computes local stats in Swift and can
ask the AI model for a focused analysis of the selected category. This module
builds a compact, grounded payload from the local SQLite archive and calls the
configured OpenCode Go model (same saved key/model as chat and AI briefs).
"""

from __future__ import annotations

import json
import logging
import re
from typing import Any

from . import chat, db, evaluator

logger = logging.getLogger("garmin_vitals.activity_analysis")

PACE_KEYS = {"running", "walking", "hiking"}

_CATEGORY_LABELS: dict[str, str] = {
    "running": "Running",
    "tennis": "Tennis",
    "padel": "Padel",
    "strength": "Strength",
    "swimming": "Swimming",
    "walking": "Walking",
    "cycling": "Cycling",
    "rowing": "Rowing",
    "yoga": "Yoga",
    "other": "Other",
}

SYSTEM_PROMPT = """You are Garmin Vitals, a grounded training analyst inside the user's private Garmin health dashboard.

Analyze ONLY the activity data in this JSON payload (one activity category or all activities). Use concrete numbers from the payload (session count, distance, duration, pace, heart rate, calories, dates). Do not invent numbers; if a metric is missing, zero or not applicable for that sport, say so or omit it. This is fitness/recovery information only — never diagnose medical conditions; suggest consulting a qualified professional for persistent symptoms.

Return ONLY a valid JSON object (no markdown, no code fences) with exactly this schema:
{"summary": "2-4 sentences giving the overall picture and standout numbers", "observations": ["3-5 short evidence-based bullets naming numbers"], "recommendations": ["2-4 short actionable training suggestions"]}"""


class ActivityAnalysisError(RuntimeError):
    """Raised when activity analysis cannot be produced (bad request or AI error)."""

    def __init__(self, message: str, status_code: int = 502) -> None:
        super().__init__(message)
        self.status_code = status_code


def activity_category_key(activity_type: Any) -> str:
    """Normalize a Garmin activity type key into a display category key."""
    text = str(activity_type or "").strip().lower()
    if not text:
        return "other"
    if "run" in text:
        return "running"
    if "tennis" in text:
        return "tennis"
    if "paddel" in text or "padel" in text:
        return "padel"
    if any(token in text for token in ("strength", "weight", "train")):
        return "strength"
    if "swim" in text:
        return "swimming"
    if "walk" in text or "hik" in text:
        return "walking"
    if "cycl" in text or "bik" in text:
        return "cycling"
    if "row" in text:
        return "rowing"
    if "yoga" in text:
        return "yoga"
    cleaned = re.sub(r"[^a-z0-9]+", "_", text).strip("_")
    return cleaned or "other"


def activity_category_label(key: str) -> str:
    return _CATEGORY_LABELS.get(key, key.replace("_", " ").title())


def _num(value: Any) -> float:
    if value is None or isinstance(value, bool):
        return 0.0
    try:
        return float(value)
    except (TypeError, ValueError):
        return 0.0


def _round_opt(value: float | None, digits: int = 1) -> float | None:
    if value is None:
        return None
    return round(value, digits)


def _format_pace(seconds_per_km: float | None) -> str | None:
    if not seconds_per_km or seconds_per_km <= 0:
        return None
    total = int(round(seconds_per_km))
    return f"{total // 60}:{total % 60:02d} /km"


def summarize_activities(rows: list[dict[str, Any]], key: str) -> dict[str, Any]:
    """Deterministic summary stats used both for the AI payload and tests."""
    count = len(rows)
    total_distance_m = sum(_num(a.get("distance_m")) for a in rows)
    total_duration_sec = sum(_num(a.get("duration_sec")) for a in rows)
    total_calories = sum(_num(a.get("calories")) for a in rows)
    total_elevation_m = sum(_num(a.get("elevation_gain_m")) for a in rows)
    avg_hrs = [float(a["avg_hr"]) for a in rows if a.get("avg_hr") is not None]
    max_hrs = [float(a["max_hr"]) for a in rows if a.get("max_hr") is not None]
    distances = [float(a["distance_m"]) for a in rows if a.get("distance_m") is not None]
    durations = [float(a["duration_sec"]) for a in rows if a.get("duration_sec") is not None]
    dates = sorted(str(a["date"]) for a in rows if a.get("date"))

    avg_pace: float | None = None
    if key in PACE_KEYS and total_distance_m > 500 and total_duration_sec > 0:
        avg_pace = total_duration_sec / (total_distance_m / 1000.0)

    return {
        "sessions": count,
        "total_distance_m": round(total_distance_m, 1),
        "total_duration_sec": round(total_duration_sec, 1),
        "total_calories": round(total_calories, 0),
        "total_elevation_gain_m": round(total_elevation_m, 1),
        "avg_hr": _round_opt(sum(avg_hrs) / len(avg_hrs), 1) if avg_hrs else None,
        "avg_max_hr": _round_opt(sum(max_hrs) / len(max_hrs), 1) if max_hrs else None,
        "avg_pace_sec_per_km": _round_opt(avg_pace, 1),
        "avg_session_duration_sec": _round_opt(total_duration_sec / count, 1) if count else None,
        "avg_session_distance_m": _round_opt(total_distance_m / count, 1) if count else None,
        "avg_session_calories": _round_opt(total_calories / count, 1) if count else None,
        "longest_distance_m": _round_opt(max(distances), 1) if distances else None,
        "longest_duration_sec": _round_opt(max(durations), 1) if durations else None,
        "first_date": dates[0] if dates else None,
        "last_date": dates[-1] if dates else None,
    }


def _select_activities(category: str) -> tuple[str, list[dict[str, Any]]]:
    key = (category or "all").strip().lower() or "all"
    rows = db.get_recent_activities(2000)
    if key == "all":
        return key, rows
    return key, [row for row in rows if activity_category_key(row.get("activity_type")) == key]


def _session_payload(row: dict[str, Any], key: str) -> dict[str, Any]:
    distance_m = _num(row.get("distance_m"))
    duration_sec = _num(row.get("duration_sec"))
    pace = row.get("avg_pace_sec_per_km")
    if pace is None and key in PACE_KEYS and distance_m > 0 and duration_sec > 0:
        pace = duration_sec / (distance_m / 1000.0)
    payload: dict[str, Any] = {
        "date": row.get("date"),
        "name": row.get("name"),
        "type": row.get("activity_type"),
        "duration_min": round(duration_sec / 60.0, 1) if duration_sec else None,
        "calories": row.get("calories"),
        "avg_hr": row.get("avg_hr"),
        "max_hr": row.get("max_hr"),
    }
    if distance_m > 0:
        payload["distance_km"] = round(distance_m / 1000.0, 2)
    if pace:
        payload["pace"] = _format_pace(float(pace))
    if row.get("elevation_gain_m") not in (None, 0, 0.0):
        payload["elevation_gain_m"] = round(_num(row.get("elevation_gain_m")), 1)
    return payload


def _as_text_list(value: Any, limit: int = 6) -> list[str]:
    if value is None:
        return []
    if isinstance(value, str):
        items = [part.strip() for part in value.splitlines() if part.strip()]
    elif isinstance(value, list):
        items = [str(part).strip() for part in value if str(part).strip()]
    else:
        items = []
    return items[:limit]


def analyze_activities(category: str = "all") -> dict[str, Any]:
    """Ask the saved OpenCode Go model to analyze activities for one category (or all)."""
    key, rows = _select_activities(category)
    if not rows:
        label = "activities" if key == "all" else activity_category_label(key)
        raise ActivityAnalysisError(f"No {label} sessions found in the local archive yet.", 404)

    label = "All activities" if key == "all" else activity_category_label(key)
    stats = summarize_activities(rows, key)
    signed_rows = sorted(rows, key=lambda row: str(row.get("start_time") or ""), reverse=True)
    payload = {
        "category_key": key,
        "category_label": label,
        "today": db.today_str(),
        "summary": stats,
        "sessions": [_session_payload(row, key) for row in signed_rows[:60]],
    }
    payload_json = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    user_prompt = (
        f"Analyze these {label} sessions ({stats['sessions']} sessions, "
        f"{stats.get('first_date') or 'unknown start'} to {stats.get('last_date') or 'unknown end'} "
        "using only this JSON payload. Give training insights and practical suggestions.\n"
        f"Payload:\n{payload_json}"
    )
    try:
        raw_text, model = chat.complete_text(SYSTEM_PROMPT, user_prompt)
    except chat.ChatError as exc:
        raise ActivityAnalysisError(str(exc), exc.status_code) from exc

    parsed = evaluator._extract_json(raw_text)
    summary = ""
    observations: list[str] = []
    recommendations: list[str] = []
    if isinstance(parsed, dict):
        summary = str(parsed.get("summary") or "").strip()
        observations = _as_text_list(parsed.get("observations"), 6)
        recommendations = _as_text_list(
            parsed.get("recommendations") or parsed.get("suggestions"), 5
        )
    if not summary:
        summary = raw_text.strip()[:1500]

    return {
        "category_key": key,
        "category_label": label,
        "session_count": stats["sessions"],
        "summary_stats": stats,
        "analysis": {
            "summary": summary,
            "observations": observations,
            "recommendations": recommendations,
        },
        "provider": "opencode-go",
        "model": model,
    }
