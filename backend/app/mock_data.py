"""Deterministic 30-day demo data generator.

Used when ``DEMO_MODE=true`` so the Web UI and macOS app have realistic data
immediately, with no Garmin login or network access required.

Everything is derived from fixed seeds keyed by the day index (0 = oldest,
29 = today), so repeated calls or server restarts produce identical values.
Only the calendar dates shift to end on "today".
"""

from __future__ import annotations

import json
import math
import random
from datetime import date, timedelta

from . import db

MOCK_DAYS = 30
MOCK_ACTIVITY_COUNT = 12
MOCK_SEED = 20250101


def _clamp(value: float, low: float, high: float) -> float:
    return max(low, min(high, value))


def _weekday_boost(day_index: int) -> int:
    """Slightly more steps mid-week, fewer on the mock 'weekend'."""
    return 900 if day_index % 7 in (1, 2, 3, 4) else -300


def _hrv_status(last_night: float, weekly: float) -> str:
    if weekly <= 0:
        return "BALANCED"
    ratio = last_night / weekly
    if ratio < 0.82:
        return "POOR"
    if ratio < 0.90:
        return "LOW"
    if ratio > 1.12:
        return "UNBALANCED"
    return "BALANCED"


# (days_ago, activity_type, name, hour, minute, distance_km, duration_min, elevation_m)
_ACTIVITY_PLAN: tuple[tuple[int, str, str, int, int, float | None, float, int | None], ...] = (
    (0, "running", "Morning Run", 7, 10, 5.2, 29.5, 48),
    (2, "strength", "Strength Training", 18, 30, None, 45.0, None),
    (4, "running", "Tempo Run", 6, 50, 7.4, 35.5, 62),
    (7, "walking", "Evening Walk", 19, 5, 3.4, 36.0, 22),
    (9, "running", "Easy Recovery Run", 7, 25, 4.6, 27.5, 35),
    (12, "strength", "Core & Mobility", 18, 15, None, 32.0, None),
    (14, "cycling", "Weekend Ride", 9, 20, 22.5, 52.0, 210),
    (17, "running", "Interval Session", 6, 45, 6.2, 28.5, 30),
    (19, "walking", "Lunch Walk", 12, 40, 2.6, 26.0, 14),
    (22, "running", "Weekend Long Run", 8, 0, 12.4, 70.0, 104),
    (25, "strength", "Strength Training", 18, 20, None, 48.0, None),
    (27, "running", "Easy Run", 7, 15, 5.8, 33.0, 41),
)


def build_mock_dataset(today: date | None = None) -> tuple[list[dict], list[dict]]:
    """Return ``(daily_vitals, activities)`` rows for the last 30 days."""
    end_day = today or date.today()
    start_day = end_day - timedelta(days=MOCK_DAYS - 1)
    synced_at = db.now_iso()

    # First pass: per-day primary metrics that need rolling averages.
    raw_days: list[dict] = []
    hrv_last_values: list[float] = []
    for i in range(MOCK_DAYS):
        rng = random.Random(MOCK_SEED + i * 97)
        trend = i / (MOCK_DAYS - 1)  # 0 -> 1 gentle improvement over the month

        resting_hr = round(_clamp(55 - 1.8 * trend + 1.6 * math.sin(i / 3.2) + rng.uniform(-1.2, 1.2), 48, 64))
        min_hr = resting_hr - rng.randint(4, 8)
        max_hr = int(_clamp(171 + rng.randint(-14, 16), 150, 190))

        hrv_last = round(60 + 7 * trend + 6 * math.sin(i / 2.8 + 0.4) + rng.uniform(-3.5, 3.5), 1)
        hrv_last_values.append(hrv_last)

        sleep_score = int(_clamp(round(79 + 6 * trend + 6 * math.sin(i / 2.6 + 0.3) + rng.uniform(-4, 4)), 58, 96))
        sleep_hours = _clamp(6.55 + 0.035 * (sleep_score - 60) + rng.uniform(-0.3, 0.3), 6.0, 8.7)
        sleep_total = int(round(sleep_hours * 3600))
        deep = int(round(sleep_total * rng.uniform(0.14, 0.21)))
        rem = int(round(sleep_total * rng.uniform(0.19, 0.25)))
        awake = int(round(sleep_total * rng.uniform(0.03, 0.07)))
        light = sleep_total - deep - rem - awake

        bb_low = rng.randint(18, 42)
        bb_charged = rng.randint(66, 92)
        bb_high = min(100, bb_low + bb_charged)
        bb_charged = bb_high - bb_low
        bb_current = int(round(bb_low + (bb_high - bb_low) * rng.uniform(0.55, 0.92)))
        bb_drained = bb_high - bb_current

        stress_avg = int(_clamp(round(32 - 4 * trend + 7 * math.sin(i / 2.4 + 0.8) + rng.uniform(-3, 3)), 17, 52))
        stress_max = int(_clamp(stress_avg + rng.randint(26, 44), 45, 99))

        steps = int(
            _clamp(
                8500 + 1700 * math.sin(i / 2.2 + 0.5) + _weekday_boost(i) + rng.randint(-1400, 2400),
                4200,
                16500,
            )
        )
        distance_m = round(steps * rng.uniform(0.72, 0.80), 1)
        calories_active = int(round(steps * 0.045 + rng.uniform(70, 190)))
        calories_total = int(round(1780 + calories_active + rng.uniform(0, 130)))

        spo2_avg = None if i == 9 else round(rng.uniform(95.2, 98.4), 1)
        respiration_avg = round(rng.uniform(13.4, 15.9), 1)
        vo2_max = round(47.5 + 2.2 * trend + rng.uniform(-0.5, 0.5), 1)
        training_readiness = None if i in (6, 17) else int(
            _clamp(round(72 + 12 * math.sin(i / 2.6 + 0.9) + 6 * trend + rng.uniform(-6, 6)), 42, 96)
        )

        raw_days.append(
            {
                "day_index": i,
                "resting_hr": resting_hr,
                "min_hr": min_hr,
                "max_hr": max_hr,
                "hrv_last_night_avg": hrv_last,
                "body_battery_current": bb_current,
                "body_battery_high": bb_high,
                "body_battery_low": bb_low,
                "body_battery_charged": bb_charged,
                "body_battery_drained": bb_drained,
                "stress_avg": stress_avg,
                "stress_max": stress_max,
                "sleep_score": sleep_score,
                "sleep_duration_sec": sleep_total,
                "sleep_deep_sec": deep,
                "sleep_light_sec": light,
                "sleep_rem_sec": rem,
                "sleep_awake_sec": awake,
                "steps": steps,
                "calories_total": calories_total,
                "calories_active": calories_active,
                "distance_m": distance_m,
                "spo2_avg": spo2_avg,
                "respiration_avg": respiration_avg,
                "vo2_max": vo2_max,
                "training_readiness": training_readiness,
            }
        )

    # Second pass: rolling 7-day HRV average + status, build final rows.
    vitals_rows: list[dict] = []
    for i, metrics in enumerate(raw_days):
        window = hrv_last_values[max(0, i - 6) : i + 1]
        hrv_weekly = round(sum(window) / len(window), 1)
        day_str = (start_day + timedelta(days=i)).isoformat()
        row = {
            "date": day_str,
            **metrics,
            "hrv_weekly_avg": hrv_weekly,
            "hrv_status": _hrv_status(metrics["hrv_last_night_avg"], hrv_weekly),
            "raw_json": json.dumps(
                {"source": "mock", "day_index": i, "device": "Forerunner (demo)"},
                separators=(",", ":"),
            ),
            "synced_at": synced_at,
        }
        row.pop("day_index", None)
        vitals_rows.append(row)

    # Activities
    activity_rows: list[dict] = []
    for idx, (days_ago, act_type, name, hour, minute, distance_km, duration_min, elevation_m) in enumerate(
        _ACTIVITY_PLAN[:MOCK_ACTIVITY_COUNT]
    ):
        rng = random.Random(MOCK_SEED + 500 + idx * 31)
        day = end_day - timedelta(days=days_ago)
        day_str = day.isoformat()
        start_time = f"{day_str}T{hour:02d}:{minute:02d}:00"
        duration_sec = round(duration_min * 60 + rng.uniform(-30, 30), 1)
        distance_m = round(distance_km * 1000, 1) if distance_km is not None else None

        if act_type == "running":
            avg_hr = 146 + rng.randint(-7, 9)
            max_hr = avg_hr + rng.randint(15, 26)
            calories = int(round((distance_km or 0) * rng.uniform(62, 72)))
            elevation = elevation_m if elevation_m is not None else rng.randint(25, 110)
        elif act_type == "walking":
            avg_hr = 104 + rng.randint(-5, 6)
            max_hr = avg_hr + rng.randint(12, 22)
            calories = int(round((distance_km or 0) * rng.uniform(50, 60)))
            elevation = elevation_m if elevation_m is not None else rng.randint(10, 45)
        elif act_type == "cycling":
            avg_hr = 132 + rng.randint(-6, 6)
            max_hr = avg_hr + rng.randint(16, 28)
            calories = int(round((distance_km or 0) * rng.uniform(28, 34)))
            elevation = elevation_m if elevation_m is not None else rng.randint(140, 310)
        else:  # strength
            avg_hr = 114 + rng.randint(-6, 8)
            max_hr = avg_hr + rng.randint(20, 35)
            calories = int(round(duration_min * rng.uniform(5.2, 6.8)))
            elevation = None

        if act_type in ("running", "walking") and distance_km:
            avg_pace = round(duration_sec / distance_km, 1)
        else:
            avg_pace = None

        activity_rows.append(
            {
                "activity_id": f"mock-act-{idx + 1:02d}",
                "start_time": start_time,
                "date": day_str,
                "name": name,
                "activity_type": act_type,
                "duration_sec": duration_sec,
                "distance_m": distance_m,
                "avg_hr": avg_hr,
                "max_hr": max_hr,
                "calories": calories,
                "avg_pace_sec_per_km": avg_pace,
                "elevation_gain_m": elevation,
                "raw_json": json.dumps({"source": "mock", "plan_index": idx}, separators=(",", ":")),
                "synced_at": synced_at,
            }
        )

    return vitals_rows, activity_rows


def ensure_mock_data(today: date | None = None) -> dict:
    """Upsert the deterministic demo dataset and return sync-style counts."""
    vitals_rows, activity_rows = build_mock_dataset(today)
    db.upsert_daily_vitals(vitals_rows)
    db.upsert_activities(activity_rows)
    return {
        "synced_days": len(vitals_rows),
        "synced_activities": len(activity_rows),
        "synced_at": db.now_iso(),
    }
