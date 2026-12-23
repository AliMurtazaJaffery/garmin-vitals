"""Contextual AI analysis for charts, trends, averages, current values, history and single activities.

Every "Analyze with AI" button sends a compact, deterministic payload built from
SQLite for its scope/focus/window to the saved OpenCode Go model and returns
structured ``{summary, observations, recommendations}``. No Garmin API calls
are made here.
"""

from __future__ import annotations

import json
import logging
from datetime import date, timedelta
from typing import Any

from . import chat, db, evaluator

logger = logging.getLogger("garmin_vitals.insight_analysis")


class InsightAnalysisError(RuntimeError):
    def __init__(self, message: str, status_code: int = 502) -> None:
        super().__init__(message)
        self.status_code = status_code


SYSTEM_PROMPT = """You are Garmin Vitals, a grounded data analyst inside the user's private Garmin health dashboard.

Analyze ONLY the JSON payload provided (one chart, metric group, averages interval, current snapshot, archive summary or single activity from the user's own local database). Use concrete numbers, dates and trends from the payload; never invent numbers or activities. If data is missing or sparse, say so plainly instead of guessing. This is fitness/recovery information only — never diagnose or treat medical conditions; for persistent symptoms suggest consulting a qualified clinician.

Return ONLY a valid JSON object (no markdown, no code fences) with exactly this schema:
{"summary": "2-3 sentences giving the main takeaway with numbers", "observations": ["3-5 short evidence-based bullets with numbers"], "recommendations": ["2-4 short actionable suggestions"]}"""

TREND_FOCUS: dict[str, dict[str, Any]] = {
    "hrv_rhr": {
        "title": "HRV & Resting HR",
        "fields": (
            "resting_hr",
            "min_hr",
            "max_hr",
            "hrv_status",
            "hrv_last_night_avg",
            "hrv_weekly_avg",
            "hrv_five_min_high",
            "hrv_baseline_low",
            "hrv_baseline_high",
            "sleep_score",
            "training_readiness",
        ),
    },
    "body_battery_stress": {
        "title": "Body Battery & Stress",
        "fields": (
            "body_battery_current",
            "body_battery_high",
            "body_battery_low",
            "body_battery_charged",
            "body_battery_drained",
            "stress_avg",
            "stress_max",
            "stress_rest_sec",
            "stress_low_sec",
            "stress_medium_sec",
            "stress_high_sec",
            "stress_activity_sec",
            "sleep_score",
            "sleep_duration_sec",
        ),
    },
    "sleep_stages": {
        "title": "Sleep Stages",
        "fields": (
            "sleep_score",
            "sleep_quality",
            "sleep_duration_sec",
            "sleep_deep_sec",
            "sleep_light_sec",
            "sleep_rem_sec",
            "sleep_awake_sec",
            "sleep_need_min",
            "sleep_start",
            "sleep_end",
            "sleep_avg_hr",
            "sleep_avg_hrv",
            "sleep_avg_respiration",
            "sleep_bb_change",
            "nap_count",
            "nap_total_sec",
            "hrv_last_night_avg",
            "resting_hr",
            "training_readiness",
        ),
    },
    "steps": {
        "title": "Steps & Activity",
        "fields": (
            "steps",
            "steps_goal",
            "distance_m",
            "calories_active",
            "calories_total",
            "floors_up",
            "floors_down",
            "intensity_moderate_min",
            "intensity_vigorous_min",
            "intensity_goal_min",
        ),
    },
    "sleep_readiness": {
        "title": "Sleep Score & Training Readiness",
        "fields": (
            "sleep_score",
            "sleep_duration_sec",
            "sleep_quality",
            "training_readiness",
            "readiness_level",
            "readiness_feedback",
            "acute_load",
            "chronic_load",
            "acwr_percent",
            "hrv_last_night_avg",
            "resting_hr",
            "body_battery_current",
        ),
    },
    "training_load": {
        "title": "Training Load",
        "fields": (
            "acute_load",
            "chronic_load",
            "acwr_percent",
            "acwr_status",
            "training_status",
            "training_readiness",
            "readiness_level",
            "readiness_feedback",
            "resting_hr",
            "hrv_last_night_avg",
        ),
    },
    "weight": {
        "title": "Weight & Body Composition",
        "fields": ("weight_kg", "bmi", "body_fat_pct"),
    },
    "environment": {
        "title": "Environment & Air Quality",
        "fields": (
            "stress_avg",
            "resting_hr",
            "sleep_score",
            "hrv_last_night_avg",
            "training_readiness",
            "steps",
        ),
    },
}

CURRENT_FOCUS: dict[str, dict[str, Any]] = {
    "recovery": {
        "title": "Recovery & Training",
        "fields": (
            "resting_hr",
            "min_hr",
            "max_hr",
            "hrv_status",
            "hrv_last_night_avg",
            "hrv_weekly_avg",
            "hrv_five_min_high",
            "hrv_baseline_low",
            "hrv_baseline_high",
            "body_battery_current",
            "body_battery_high",
            "body_battery_low",
            "body_battery_charged",
            "body_battery_drained",
            "stress_avg",
            "stress_max",
            "stress_rest_sec",
            "stress_low_sec",
            "stress_medium_sec",
            "stress_high_sec",
            "stress_activity_sec",
            "training_readiness",
            "readiness_level",
            "readiness_feedback",
            "training_status",
            "acute_load",
            "chronic_load",
            "acwr_percent",
            "acwr_status",
        ),
    },
    "sleep": {
        "title": "Sleep",
        "fields": (
            "sleep_score",
            "sleep_quality",
            "sleep_duration_sec",
            "sleep_start",
            "sleep_end",
            "sleep_need_min",
            "sleep_deep_sec",
            "sleep_light_sec",
            "sleep_rem_sec",
            "sleep_awake_sec",
            "sleep_avg_hr",
            "sleep_avg_hrv",
            "sleep_avg_respiration",
            "sleep_spo2",
            "skin_temp_c",
            "sleep_bb_change",
            "nap_count",
            "nap_total_sec",
            "hrv_status",
        ),
    },
    "activity": {
        "title": "Activity & Energy",
        "fields": (
            "steps",
            "steps_goal",
            "distance_m",
            "floors_up",
            "floors_down",
            "intensity_moderate_min",
            "intensity_vigorous_min",
            "intensity_goal_min",
            "calories_active",
            "calories_total",
            "resting_calories",
            "hydration_ml",
            "hydration_goal_ml",
            "body_battery_high",
            "body_battery_low",
        ),
    },
    "cardio": {
        "title": "Cardio, Oxygen & Body",
        "fields": (
            "vo2_max",
            "spo2_avg",
            "respiration_avg",
            "respiration_min",
            "respiration_max",
            "skin_temp_c",
            "fitness_age",
        ),
    },
}

AVERAGE_SLEEP_FIELDS: tuple[str, ...] = (
    "sleep_score",
    "sleep_quality",
    "sleep_duration_sec",
    "sleep_need_min",
    "sleep_deep_sec",
    "sleep_light_sec",
    "sleep_rem_sec",
    "sleep_awake_sec",
    "sleep_start",
    "sleep_end",
    "sleep_avg_hr",
    "sleep_avg_hrv",
    "sleep_avg_respiration",
    "sleep_spo2",
    "sleep_bb_change",
    "nap_count",
    "nap_total_sec",
    "hrv_status",
    "hrv_last_night_avg",
    "hrv_weekly_avg",
    "resting_hr",
    "training_readiness",
    "stress_avg",
    "body_battery_current",
)

_RAW_ACTIVITY_KEYS: tuple[str, ...] = (
    "aerobicTrainingEffect",
    "anaerobicTrainingEffect",
    "activityTrainingLoad",
    "avgPower",
    "maxPower",
    "normPower",
    "avgRunningCadenceInStepsPerMinute",
    "maxRunningCadenceInStepsPerMinute",
    "avgStrideLength",
    "avgVerticalOscillation",
    "avgGroundContactTime",
    "avgVerticalRatio",
    "maxSpeed",
    "avgSpeed",
    "movingDuration",
    "elapsedDuration",
    "moderateIntensityMinutes",
    "vigorousIntensityMinutes",
    "minTemperature",
    "maxTemperature",
    "elevationLoss",
    "maxElevation",
    "minElevation",
    "hrTimeInZone_1",
    "hrTimeInZone_2",
    "hrTimeInZone_3",
    "hrTimeInZone_4",
    "hrTimeInZone_5",
)


def _compact(value: Any) -> Any:
    return evaluator._compact_number(value)


def _window(days: int) -> tuple[list[dict[str, Any]], str, str, str]:
    all_rows = db.get_daily_vitals(0)
    if not all_rows:
        today = db.today_str()
        return [], today, today, "no data yet"
    latest = date.fromisoformat(str(all_rows[-1]["date"]))
    if days <= 0 or days >= 3650:
        return all_rows, str(all_rows[0]["date"]), latest.isoformat(), "entire archive"
    start = (latest - timedelta(days=days - 1)).isoformat()
    rows = [row for row in all_rows if str(row["date"]) >= start]
    return rows, start, latest.isoformat(), f"last {days} days"


def _columnar(rows: list[dict[str, Any]], fields: tuple[str, ...] | None = None) -> dict[str, Any]:
    full = evaluator._columnar_daily(rows)
    if fields is None:
        return full
    wanted = set(fields)
    return {
        "dates": full["dates"],
        "columns": {key: values for key, values in full["columns"].items() if key in wanted},
        "stats": {key: stats for key, stats in full["stats"].items() if key in wanted},
    }


def _compact_row(row: dict[str, Any] | None) -> dict[str, Any]:
    if not row:
        return {}
    skip = {"raw_json", "synced_at", "date"}
    out: dict[str, Any] = {"date": row.get("date")}
    for key, value in row.items():
        if key in skip or value is None:
            continue
        out[key] = _compact(value) if not isinstance(value, str) else value
    return out


def _compact_weigh_ins(start: str | None = None, end: str | None = None) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    for row in db.get_body_composition():
        day = str(row.get("calendar_date") or "")
        if start and day < start:
            continue
        if end and day > end:
            continue
        item: dict[str, Any] = {"date": day}
        for key in ("weight_kg", "bmi", "body_fat_pct", "body_water_pct", "muscle_mass_kg", "visceral_fat", "metabolic_age", "source"):
            value = row.get(key)
            if value is not None:
                item[key] = _compact(value) if not isinstance(value, str) else value
        if len(item) > 1:
            items.append(item)
    return items


def _compact_activity(row: dict[str, Any]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for key, value in evaluator._compact_activity(row).items():
        out[key] = value
    return out


def _compact_single_activity(row: dict[str, Any]) -> dict[str, Any]:
    out = _compact_activity(row)
    raw_text = row.get("raw_json")
    raw: dict[str, Any] = {}
    if isinstance(raw_text, str) and raw_text:
        try:
            parsed = json.loads(raw_text)
            if isinstance(parsed, dict):
                raw = parsed
        except ValueError:
            raw = {}
    metrics: dict[str, Any] = {}
    for key in _RAW_ACTIVITY_KEYS:
        value = raw.get(key)
        if value is None:
            continue
        metrics[key] = _compact(value) if not isinstance(value, str) else value
    if raw.get("hrTimeInZone_1") is not None or raw.get("hrTimeInZone_5") is not None:
        zones = {str(i): _compact(raw.get(f"hrTimeInZone_{i}")) for i in range(1, 6) if raw.get(f"hrTimeInZone_{i}") is not None}
        if zones:
            metrics["hr_zone_seconds"] = zones
    if metrics:
        out["advanced_metrics"] = metrics
    return out


def _interval_row(days: int) -> dict[str, Any] | None:
    target = 0 if days <= 0 or days >= 3650 else int(days)
    intervals = db.get_interval_averages().get("intervals", [])
    for interval in intervals:
        if int(interval.get("days", -1)) == target:
            return interval
    return None


def _current_window(days: int, anchor_date: str | None) -> tuple[list[dict[str, Any]], str, str, str]:
    """Window for the Current Values scope, optionally anchored to a historical day."""
    if not anchor_date:
        rows, start, end, _ = _window(days)
        return rows, start, end, "latest readings + last 14 days"
    try:
        anchor_day = date.fromisoformat(anchor_date.strip())
    except ValueError as exc:
        raise InsightAnalysisError("date must be YYYY-MM-DD.", 400) from exc
    anchor = anchor_day.isoformat()
    all_rows = db.get_daily_vitals(0)
    eligible = [row for row in all_rows if str(row.get("date") or "") <= anchor]
    if not eligible:
        return [], anchor, anchor, f"no readings on or before {anchor}"
    if days <= 0 or days >= 3650:
        rows = eligible
        start = str(rows[0]["date"])
        label = f"archive through {anchor}"
    else:
        start = (anchor_day - timedelta(days=days - 1)).isoformat()
        rows = [row for row in eligible if str(row.get("date") or "") >= start]
        label = f"readings as of {anchor} + prior {days} days"
    return rows, start, anchor, label


def build_payload(
    scope: str,
    focus: str,
    days: int,
    activity_id: str | None = None,
    anchor_date: str | None = None,
) -> tuple[dict[str, Any], str, dict[str, Any]]:
    """Return ``(payload, title, window)`` for the requested analysis scope."""
    scope = (scope or "trend").strip().lower()
    focus = (focus or "all").strip().lower()

    if scope == "trend":
        meta = TREND_FOCUS.get(focus, TREND_FOCUS["hrv_rhr"])
        rows, start, end, label = _window(days)
        title = f"{meta['title']} · {App_label(days)}"
        window = {"start_date": start, "end_date": end, "days_recorded": len(rows), "label": label}
        if focus == "weight":
            payload: dict[str, Any] = {
                "scope": "trend",
                "focus": meta["title"],
                "data_window": window,
                "body_composition": _compact_weigh_ins(start, end),
                "all_time_weigh_ins_count": len(_compact_weigh_ins()),
                "notes": "Weigh-ins come from Garmin Connect scale entries or manual logs; sparse datasets are expected.",
            }
            return payload, title, window
        if focus == "environment":
            from . import environment  # local import; environment only depends on db/config

            env = environment.get_environment(days=days if days else 400)
            env_rows = env.get("days") or []
            environment_daily = []
            for row in env_rows:
                compact = {
                    key: row.get(key)
                    for key in (
                        "date",
                        "temp_max_c",
                        "temp_min_c",
                        "apparent_temp_mean_c",
                        "humidity_mean",
                        "precip_mm",
                        "wind_max_kmh",
                        "pm25",
                        "us_aqi",
                        "european_aqi",
                        "pollen_index",
                        "stress_avg",
                        "resting_hr",
                        "sleep_score",
                        "hrv_last_night_avg",
                        "training_readiness",
                    )
                    if row.get(key) is not None
                }
                environment_daily.append(compact)
            activity_weather = []
            for activity in (env.get("activity_weather") or [])[:10]:
                weather = activity.get("weather") or {}
                activity_weather.append(
                    {
                        "date": activity.get("date"),
                        "name": activity.get("name"),
                        "type": activity.get("activity_type"),
                        "avg_pace_sec_per_km": activity.get("avg_pace_sec_per_km"),
                        **{
                            key: weather.get(key)
                            for key in (
                                "temperature_c",
                                "apparent_temperature_c",
                                "humidity_pct",
                                "pm25",
                                "us_aqi",
                                "pollen_index",
                                "heat_penalty_pct",
                                "adjusted_pace_sec_per_km",
                            )
                            if weather.get(key) is not None
                        },
                    }
                )
            payload = {
                "scope": "trend",
                "focus": meta["title"],
                "data_window": {**window, "days_recorded": len(env_rows)},
                "location": (env.get("location") or {}).get("name"),
                "environment_daily": environment_daily,
                "correlations": env.get("correlations") or [],
                "activity_weather": activity_weather,
                "pollen_note": env.get("pollen_note"),
                "notes": "pm25 is daily mean µg/m³; us_aqi/european_aqi are daily max values; pollen_index may be null outside Europe. Heat-adjusted pace is a first-order estimate for walking/running from feels-like temperature (~0.35%/°C above 12°C, capped at 12%). Correlations are exploratory, not causal, and not medical advice.",
            }
            return payload, title, window
        payload = {
            "scope": "trend",
            "focus": meta["title"],
            "data_window": window,
            "daily_vitals": _columnar(rows, meta["fields"]),
            "notes": "daily_vitals is columnar: dates[i] aligns with every column array at index i; null = not recorded.",
        }
        if focus in {"sleep_stages", "sleep_readiness"}:
            payload["naps"] = evaluator._compact_naps(start, end)
            payload["notes"] += " naps lists individual daytime naps in the window; they are separate from overnight sleep metrics."
        return payload, title, window

    if scope == "averages":
        interval = _interval_row(days)
        if interval is None:
            raise InsightAnalysisError("That averages interval is not available.", 404)
        interval_days = int(interval.get("days", 0))
        rows, start, end, label = _window(interval_days if interval_days > 0 else 0)
        compact_interval = {
            k: (_compact(v) if not isinstance(v, str) else v)
            for k, v in interval.items()
            if v is not None and k not in ("window_start", "window_end")
        }
        window = {
            "start_date": interval.get("window_start") or start,
            "end_date": interval.get("window_end") or end,
            "days_recorded": len(rows),
            "label": f"{interval.get('label', label)} averages",
        }
        title = f"Sleep & Recovery Averages · {interval.get('label', label)}"
        payload = {
            "scope": "averages",
            "focus": "average sleep, sleep stages and associated recovery metrics",
            "data_window": window,
            "interval_averages": compact_interval,
            "daily_vitals": _columnar(rows, AVERAGE_SLEEP_FIELDS),
            "naps": evaluator._compact_naps(start, end),
            "notes": "interval_averages is computed over recorded nights/days; daily_vitals shows each day in the interval (columnar, null = not recorded). naps lists individual daytime naps separately from overnight sleep.",
        }
        return payload, title, window

    if scope == "current":
        meta = CURRENT_FOCUS.get(focus, CURRENT_FOCUS["recovery"])
        rows, start, end, label = _current_window(14, anchor_date)
        latest = _compact_row(rows[-1] if rows else None)
        window = {"start_date": start, "end_date": end, "days_recorded": len(rows), "label": label}
        title = f"Current Values · {meta['title']}"
        payload: dict[str, Any] = {
            "scope": "current",
            "focus": meta["title"],
            "data_window": window,
            "latest_day": latest,
            "daily_vitals": _columnar(rows, meta["fields"]),
        }
        if anchor_date and anchor_date.strip():
            payload["as_of"] = end
        if focus == "cardio":
            payload["body_composition"] = _compact_weigh_ins(end=end if anchor_date else None)
        if focus == "sleep":
            payload["naps"] = evaluator._compact_naps(start, end)
        if focus == "activity":
            activities = db.get_recent_activities(2000)
            if anchor_date:
                activities = [
                    row for row in activities
                    if str(row.get("date") or row.get("start_time") or "")[:10] <= end
                ]
            recent = [_compact_activity(row) for row in activities[:8]]
            payload["recent_activities"] = recent
        return payload, title, window

    if scope == "history":
        archive = db.get_archive_summary()
        window = {"start_date": archive.get("first_date"), "end_date": archive.get("last_date"), "label": "entire archive"}
        payload = {
            "scope": "history",
            "focus": "all-time archive summary, records, race predictions, weight history and interval averages",
            "data_window": window,
            "archive_totals": archive,
            "personal_records": evaluator._compact_personal_records(),
            "race_predictions": evaluator._compact_race_predictions(),
            "body_composition": _compact_weigh_ins(),
            "averages_by_interval": evaluator._compact_averages(),
        }
        return payload, "History & Records · All-Time Archive", window


    if scope == "activity":
        if not activity_id:
            raise InsightAnalysisError("Missing activity_id.", 400)
        rows = db.get_recent_activities(2000)
        row = next((r for r in rows if str(r.get("activity_id")) == str(activity_id)), None)
        if row is None:
            raise InsightAnalysisError("That activity is not in the local archive.", 404)
        same_type_key = str(row.get("activity_type") or "other")
        related = [r for r in rows if str(r.get("activity_type") or "other") == same_type_key and str(r.get("activity_id")) != str(activity_id)][:8]
        window = {"start_date": row.get("date"), "end_date": row.get("date"), "label": f"activity on {row.get('date')}"}
        payload = {
            "scope": "activity",
            "focus": "single recorded activity session",
            "activity": _compact_single_activity(row),
            "recent_same_type_sessions": [_compact_activity(r) for r in related],
            "notes": "advanced_metrics come from the activity's raw Garmin payload (when present). related sessions are the most recent other sessions of the same sport for context.",
        }
        name = str(row.get("name") or row.get("activity_type") or "Activity")
        return payload, f"{name} · {row.get('date')}", window

    raise InsightAnalysisError(f"Unknown analysis scope '{scope}'.", 400)


def App_label(days: int) -> str:
    if days <= 0 or days >= 3650:
        return "All"
    if days == 365:
        return "1Y"
    if days == 180:
        return "6M"
    return f"{days}D"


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


def analyze(
    scope: str,
    focus: str = "all",
    days: int = 0,
    activity_id: str | None = None,
    date: str | None = None,
) -> dict[str, Any]:
    payload, title, window = build_payload(scope, focus, days, activity_id, anchor_date=date)
    payload_json = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    user_prompt = (
        f"Analyze this data for the user ({title}) with only the JSON payload below. "
        "Give a concise data-backed takeaway and practical next steps.\n"
        f"Payload:\n{payload_json}"
    )
    try:
        raw_text, model = chat.complete_text(SYSTEM_PROMPT, user_prompt)
    except chat.ChatError as exc:
        raise InsightAnalysisError(str(exc), exc.status_code) from exc

    parsed = evaluator._extract_json(raw_text)
    summary = ""
    observations: list[str] = []
    recommendations: list[str] = []
    if isinstance(parsed, dict):
        summary = str(parsed.get("summary") or "").strip()
        observations = _as_text_list(parsed.get("observations"), 6)
        recommendations = _as_text_list(parsed.get("recommendations") or parsed.get("suggestions"), 5)
    if not summary:
        summary = raw_text.strip()[:1500]

    return {
        "scope": scope,
        "focus": focus,
        "title": title,
        "data_window": window,
        "analysis": {
            "summary": summary,
            "observations": observations,
            "recommendations": recommendations,
        },
        "provider": "opencode-go",
        "model": model,
    }
