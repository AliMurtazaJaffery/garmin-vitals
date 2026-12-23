"""Garmin Connect sync: cached-token auth + efficient range-based history sync.

Design notes
------------
* Loads cached OAuth/session tokens from ``GARMIN_TOKEN_DIR`` via
  ``Garmin().login(token_dir)`` — passwords are never hardcoded or stored here.
* Uses Garmin's **range endpoints** (daily summaries, sleep, HRV, VO2 max,
  readiness, health status, training status, body composition) instead of one
  bundle of calls per day. A full-history backfill therefore needs only a
  handful of requests; a normal sync only refreshes the recent window.
* Every range call is wrapped individually so a metric the watch/account does
  not expose (e.g. SpO2 on this watch) yields ``None``/no rows while the rest of
  the sync continues. A small pause follows each request to stay well within
  Garmin's rate limits.
* Existing rows are merged (non-null values overwrite, old fields are kept if a
  source temporarily fails), so the server's SQLite archive never shrinks because
  of a partial sync.
* The archive stores every returned field in normalized columns plus a per-day
  ``raw_json`` (raw Garmin payloads) and full activity/weigh-in raw payloads.
"""

from __future__ import annotations

import json
import logging
import time
from collections import defaultdict
from datetime import date, datetime, timedelta, timezone
from typing import Any, Callable, Iterator

from . import activity_details, db, environment
from .config import get_settings

logger = logging.getLogger("garmin_vitals.sync")

# Pause between individual Garmin API requests (seconds).
REQUEST_PAUSE_SEC = 0.2

# Garmin range endpoints generally accept up to ~1 year (some only 28-31 days).
# 350-day chunks stay safely under the limit for every endpoint.
_RANGE_CHUNK_DAYS = 350

# How many 365-day windows to search backwards for the earliest data on a full
# backfill (keeps a full sync bounded even for very old accounts).
_MAX_DISCOVERY_WINDOWS = 10

# Personal-record type metadata (Garmin `pr.label.*` keys). Values are stored in
# the units listed here; formatting happens in the app.
_PR_TYPE_META: dict[int, tuple[str, str]] = {
    1: ("1 km", "seconds"),
    2: ("1 mile", "seconds"),
    3: ("5 km", "seconds"),
    4: ("10 km", "seconds"),
    5: ("Half marathon", "seconds"),
    6: ("Marathon", "seconds"),
    7: ("Longest run", "meters"),
    8: ("Longest ride", "meters"),
    9: ("Max elevation", "meters"),
    10: ("Max power", "watts"),
    11: ("40 km cycle", "seconds"),
    12: ("Most steps in a day", "steps"),
    13: ("Most steps in a week", "steps"),
    14: ("Most steps in a month", "steps"),
    15: ("Longest step streak", "days"),
    16: ("Current step streak", "days"),
    17: ("Longest pool swim", "meters"),
    18: ("100 m pool swim", "seconds"),
    19: ("100 yd pool swim", "seconds"),
    20: ("400 m pool swim", "seconds"),
    21: ("500 yd pool swim", "seconds"),
    22: ("750 m pool swim", "seconds"),
    23: ("1000 m pool swim", "seconds"),
    24: ("1000 yd pool swim", "seconds"),
    25: ("1500 m pool swim", "seconds"),
    26: ("1650 yd pool swim", "seconds"),
}

# Fields whose presence means a day has real data worth storing.
_METRIC_KEYS = (
    "resting_hr",
    "sleep_score",
    "hrv_last_night_avg",
    "body_battery_current",
    "stress_avg",
    "training_readiness",
    "steps",
    "vo2_max",
    "spo2_avg",
    "sleep_duration_sec",
    "calories_total",
    "training_status",
    "hrv_status",
)


class GarminAuthError(RuntimeError):
    """Raised when live sync cannot authenticate with cached Garmin tokens."""


# ---------------------------------------------------------------------------
# Token helpers
# ---------------------------------------------------------------------------


def has_garmin_tokens() -> bool:
    """True when ``GARMIN_TOKEN_DIR`` exists and contains at least one token file."""
    token_dir = get_settings().garmin_token_dir
    try:
        return token_dir.is_dir() and any(p.is_file() for p in token_dir.iterdir())
    except OSError:
        return False


def dump_tokens(client: Any, token_dir: str) -> None:
    """Persist session tokens, supporting both garminconnect 0.3.x and older garth."""
    garth = getattr(client, "garth", None)
    if garth is not None and hasattr(garth, "dump"):
        garth.dump(str(token_dir))
        return
    inner = getattr(client, "client", None)
    if inner is not None and hasattr(inner, "dump"):
        inner.dump(str(token_dir))
        return
    raise RuntimeError("Unsupported garminconnect client: no token dump method found")


def make_garmin_client(
    email: str | None = None,
    password: str | None = None,
    prompt_mfa: Callable[[], str] | None = None,
    return_on_mfa: bool = False,
) -> Any:
    """Construct a ``Garmin`` client across library versions."""
    try:
        from garminconnect import Garmin  # imported lazily: optional at runtime
    except ImportError as exc:  # pragma: no cover - dependency is in requirements
        raise GarminAuthError(
            "The 'garminconnect' package is not installed. Run: pip install -r requirements.txt"
        ) from exc

    try:
        return Garmin(
            email,
            password,
            prompt_mfa=prompt_mfa,
            return_on_mfa=return_on_mfa,
        )
    except TypeError:  # older garminconnect signatures
        try:
            return Garmin(email, password, prompt_mfa=prompt_mfa)
        except TypeError:
            return Garmin(email, password)


# ---------------------------------------------------------------------------
# Defensive parsing helpers
# ---------------------------------------------------------------------------


def _first(mapping: Any, *keys: str) -> Any:
    if not isinstance(mapping, dict):
        return None
    for key in keys:
        value = mapping.get(key)
        if value is not None:
            return value
    return None


def _to_int(value: Any) -> int | None:
    if value is None or isinstance(value, bool):
        return None
    try:
        return int(round(float(value)))
    except (TypeError, ValueError):
        return None


def _to_float(value: Any) -> float | None:
    if value is None or isinstance(value, bool):
        return None
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return number if number == number else None  # reject NaN


def _round1(value: Any) -> float | None:
    number = _to_float(value)
    return round(number, 1) if number is not None else None


def _ms_to_local_iso(value: Any) -> str | None:
    """Garmin local wall-clock encoded as epoch millis; decode as naive UTC ISO."""
    millis = _to_float(value)
    if millis is None or millis <= 0:
        return None
    try:
        moment = datetime.fromtimestamp(millis / 1000.0, tz=timezone.utc)
    except (OverflowError, OSError, ValueError):
        return None
    return moment.strftime("%Y-%m-%dT%H:%M:%S")


def _ms_to_sec_int(value: Any) -> int | None:
    millis = _to_float(value)
    if millis is None:
        return None
    return int(round(millis / 1000.0))


def _humanize_code(raw: Any) -> str | None:
    """Turn Garmin enum keys like ``GOOD_RECOVERY`` / ``PRODUCTIVE_3`` into text."""
    if raw is None:
        return None
    text = str(raw).strip()
    if not text:
        return None
    parts = [p for p in text.split("_") if p]
    if len(parts) > 1 and parts[-1].isdigit():
        parts = parts[:-1]
    if not parts:
        return None
    words = [p.lower() for p in parts]
    joined = " ".join(words)
    return joined[:1].upper() + joined[1:] if joined else None


def _training_status_title(phrase: Any) -> str | None:
    if phrase is None:
        return None
    text = str(phrase).strip().upper()
    if not text or text.startswith("NO_STATUS") or text in {"UNKNOWN", "NONE"}:
        return None
    head = text.split("_")[0]
    if head in {"UNKNOWN", "NONE"}:
        return None
    return head.capitalize()


def _parse_summary(entry: Any) -> dict[str, Any]:
    """Map the /v2/dailysummaries entry to daily_vitals columns."""
    if not isinstance(entry, dict):
        return {}
    movement = entry.get("movement") if isinstance(entry.get("movement"), dict) else {}
    steps = movement.get("steps") if isinstance(movement.get("steps"), dict) else {}
    floors_up = movement.get("floorsAscended") if isinstance(movement.get("floorsAscended"), dict) else {}
    floors_down = movement.get("floorsDescended") if isinstance(movement.get("floorsDescended"), dict) else {}
    calories = entry.get("calories") if isinstance(entry.get("calories"), dict) else {}
    heart = entry.get("heartRate") if isinstance(entry.get("heartRate"), dict) else {}
    intensity = entry.get("intensityMinutes") if isinstance(entry.get("intensityMinutes"), dict) else {}
    stress = entry.get("stress") if isinstance(entry.get("stress"), dict) else {}
    battery = entry.get("bodyBattery") if isinstance(entry.get("bodyBattery"), dict) else {}
    respiration = entry.get("respiration") if isinstance(entry.get("respiration"), dict) else {}
    hydration = entry.get("hydration") if isinstance(entry.get("hydration"), dict) else {}

    return {
        "resting_hr": _to_int(heart.get("restingValue")),
        "min_hr": _to_int(heart.get("minValue")),
        "max_hr": _to_int(heart.get("maxValue")),
        "steps": _to_int(steps.get("value")),
        "steps_goal": _to_int(steps.get("goal")),
        "distance_m": _to_float(steps.get("distanceInMeters")),
        "floors_up": _to_int(floors_up.get("value")),
        "floors_down": _to_int(floors_down.get("value")),
        "calories_total": _to_int(calories.get("burnedTotal")),
        "calories_active": _to_int(calories.get("burnedActive")),
        "resting_calories": _to_int(calories.get("burnedResting")),
        "intensity_moderate_min": _to_int(intensity.get("moderate")),
        "intensity_vigorous_min": _to_int(intensity.get("vigorous")),
        "intensity_goal_min": _to_int(intensity.get("goal")),
        "stress_avg": _to_int(stress.get("avgLevel")),
        "stress_max": _to_int(stress.get("maxLevel")),
        "stress_rest_sec": _ms_to_sec_int(stress.get("restDurationInMillis")),
        "stress_low_sec": _ms_to_sec_int(stress.get("lowStressDurationInMillis")),
        "stress_medium_sec": _ms_to_sec_int(stress.get("mediumStressDurationInMillis")),
        "stress_high_sec": _ms_to_sec_int(stress.get("highStressDurationInMillis")),
        "stress_activity_sec": _ms_to_sec_int(stress.get("activityDurationInMillis")),
        "body_battery_current": _to_int(battery.get("latestValue")),
        "body_battery_high": _to_int(battery.get("maxValue")),
        "body_battery_low": _to_int(battery.get("minValue")),
        "body_battery_charged": _to_int(battery.get("chargedValue")),
        "body_battery_drained": _to_int(battery.get("drainedValue")),
        "respiration_avg": _round1(respiration.get("avgValue")),
        "respiration_min": _round1(respiration.get("minValue")),
        "respiration_max": _round1(respiration.get("maxValue")),
        "hydration_ml": _to_int(hydration.get("consumedInMl")),
        "hydration_goal_ml": _to_int(hydration.get("goalInMl")),
    }


def _parse_sleep_values(values: Any) -> dict[str, Any]:
    if not isinstance(values, dict):
        return {}
    spo2 = _to_float(values.get("spO2"))
    if spo2 is not None and not (50 <= spo2 <= 100):
        spo2 = None
    hrv_status = values.get("hrvStatus")
    return {
        "sleep_score": _to_int(values.get("sleepScore")),
        "sleep_quality": str(values.get("sleepScoreQuality")) if values.get("sleepScoreQuality") else None,
        "sleep_duration_sec": _to_int(values.get("totalSleepTimeInSeconds")),
        "sleep_deep_sec": _to_int(values.get("deepTime")),
        "sleep_light_sec": _to_int(values.get("lightTime")),
        "sleep_rem_sec": _to_int(values.get("remTime")),
        "sleep_awake_sec": _to_int(values.get("awakeTime")),
        "sleep_start": _ms_to_local_iso(values.get("localSleepStartTimeInMillis")),
        "sleep_end": _ms_to_local_iso(values.get("localSleepEndTimeInMillis")),
        "sleep_need_min": _to_int(values.get("sleepNeed")),
        "sleep_avg_hr": _round1(values.get("avgHeartRate")),
        "sleep_avg_hrv": _round1(values.get("avgOvernightHrv")),
        "sleep_avg_respiration": _round1(values.get("respiration")),
        "sleep_spo2": _round1(spo2),
        "skin_temp_c": _round1(values.get("skinTempC")),
        "sleep_bb_change": _to_int(values.get("bodyBatteryChange")),
        "hrv_status": str(hrv_status).upper() if hrv_status and str(hrv_status).upper() != "NONE" else None,
    }


def _normalize_gmt_timestamp(value: Any) -> str | None:
    """Normalize a Garmin naive GMT timestamp to ``YYYY-MM-DDTHH:MM:SS``."""
    if value is None:
        return None
    text = str(value).strip().replace(" ", "T")
    if not text:
        return None
    if text.endswith("Z"):
        text = text[:-1]
    if "." in text:
        text = text.split(".", 1)[0]
    try:
        moment = datetime.fromisoformat(text)
    except ValueError:
        return text[:19] or None
    return moment.strftime("%Y-%m-%dT%H:%M:%S")


def _local_from_gmt(gmt_text: str | None, offset_min: Any) -> str | None:
    """Apply Garmin's minutes-from-GMT offset to a naive GMT nap timestamp."""
    if not gmt_text:
        return None
    try:
        moment = datetime.fromisoformat(gmt_text)
    except ValueError:
        return gmt_text
    offset = _to_int(offset_min)
    if offset is not None:
        moment = moment + timedelta(minutes=offset)
    return moment.strftime("%Y-%m-%dT%H:%M:%S")


def _map_nap(item: Any, synced_at: str) -> dict[str, Any] | None:
    """Map one item from ``client.get_naps(date)`` to a ``naps`` row."""
    if not isinstance(item, dict):
        return None
    start_gmt = _normalize_gmt_timestamp(item.get("napStartTimestampGMT"))
    end_gmt = _normalize_gmt_timestamp(item.get("napEndTimestampGMT"))
    calendar_date = str(item.get("calendarDate") or "")[:10] or (
        start_gmt[:10] if start_gmt else None
    )
    if not calendar_date:
        return None
    duration = _to_int(item.get("napTimeSec"))
    if duration is None and start_gmt and end_gmt:
        try:
            duration = int(
                (datetime.fromisoformat(end_gmt) - datetime.fromisoformat(start_gmt)).total_seconds()
            )
        except ValueError:
            duration = None
    if duration is None or duration <= 0:
        return None
    start_offset = _to_int(item.get("napStartTimeOffset"))
    end_offset = _to_int(item.get("napEndTimeOffset"))
    start_local = _local_from_gmt(start_gmt, start_offset) if start_gmt else None
    end_local = _local_from_gmt(end_gmt, end_offset) if end_gmt else None
    feedback_raw = item.get("napFeedback")
    feedback = str(feedback_raw).strip() if feedback_raw else None
    if feedback and feedback.upper() == "NONE":
        feedback = None
    source = _to_int(item.get("napSource"))
    nap_id = f"{calendar_date}:{start_gmt or start_local or ''}:{end_gmt or end_local or ''}"
    return {
        "nap_id": nap_id,
        "calendar_date": calendar_date,
        "start_gmt": start_gmt,
        "end_gmt": end_gmt,
        "start_local": start_local,
        "end_local": end_local,
        "start_offset_min": start_offset,
        "end_offset_min": end_offset,
        "duration_sec": duration,
        "feedback": feedback,
        "source": source,
        "raw_json": item,
        "synced_at": synced_at,
    }


def _parse_hrv_item(item: Any) -> dict[str, Any]:
    if not isinstance(item, dict):
        return {}
    status = item.get("status")
    normalized_status = str(status).upper() if status and str(status).upper() != "NONE" else None
    baseline = item.get("baseline") if isinstance(item.get("baseline"), dict) else {}
    low = _round1(_first(baseline, "balancedLow", "lowUpper"))
    high = _round1(_first(baseline, "balancedUpper"))
    return {
        "hrv_status": normalized_status,
        "hrv_last_night_avg": _round1(item.get("lastNightAvg")),
        "hrv_weekly_avg": _round1(item.get("weeklyAvg")),
        "hrv_five_min_high": _round1(item.get("lastNight5MinHigh")),
        "hrv_feedback": _humanize_code(item.get("feedbackPhrase")),
        "hrv_baseline_low": low if low and low > 0 else None,
        "hrv_baseline_high": high if high and high > 0 else None,
    }


def _parse_readiness_entry(entry: Any) -> dict[str, Any]:
    if not isinstance(entry, dict):
        return {}
    score = _to_int(entry.get("score"))
    return {
        "training_readiness": score,
        "readiness_level": _humanize_code(entry.get("level")),
        "readiness_feedback": _humanize_code(entry.get("feedbackShort")),
        "acute_load": _to_float(entry.get("acuteLoad")),
    }


def _parse_max_metrics_entry(entry: Any) -> tuple[str | None, dict[str, Any]]:
    if not isinstance(entry, dict):
        return None, {}
    generic = entry.get("generic") if isinstance(entry.get("generic"), dict) else None
    cycling = entry.get("cycling") if isinstance(entry.get("cycling"), dict) else None
    block = generic or cycling
    if not isinstance(block, dict):
        return None, {}
    day_str = str(block.get("calendarDate") or "")[:10] or None
    vo2 = _round1(_first(block, "vo2MaxPreciseValue", "vo2MaxValue"))
    fitness_age = _round1(block.get("fitnessAge"))
    return day_str, {"vo2_max": vo2, "fitness_age": fitness_age}


def _parse_health_status(entry: Any) -> dict[str, Any]:
    if not isinstance(entry, dict):
        return {}
    result: dict[str, Any] = {}
    metrics = entry.get("metrics")
    if not isinstance(metrics, list):
        return result
    for metric in metrics:
        if not isinstance(metric, dict):
            continue
        kind = str(metric.get("type") or "").upper()
        value = _to_float(metric.get("value"))
        if kind == "SPO2" and value is not None and 50 <= value <= 100:
            result["sleep_spo2"] = round(value, 1)
        elif kind == "SKIN_TEMP_C" and value is not None:
            result["skin_temp_c"] = round(value, 1)
        elif kind == "HRV":
            low = _to_float(metric.get("baselineLowerLimit"))
            high = _to_float(metric.get("baselineUpperLimit"))
            if low is not None and low > 0:
                result["hrv_baseline_low"] = round(low, 1)
            if high is not None and high > 0:
                result["hrv_baseline_high"] = round(high, 1)
    return result


def _parse_training_status_entry(entry: Any) -> dict[str, Any]:
    if not isinstance(entry, dict):
        return {}
    dto = entry.get("acuteTrainingLoadDTO") if isinstance(entry.get("acuteTrainingLoadDTO"), dict) else {}
    return {
        "training_status": _training_status_title(entry.get("trainingStatusFeedbackPhrase")),
        "acute_load": _to_float(dto.get("dailyTrainingLoadAcute")),
        "chronic_load": _to_float(dto.get("dailyTrainingLoadChronic")),
        "acwr_percent": _to_float(dto.get("acwrPercent")),
        "acwr_status": _humanize_code(dto.get("acwrStatus")),
    }


def _map_activity(act: Any, synced_at: str) -> dict[str, Any] | None:
    if not isinstance(act, dict):
        return None
    activity_id = _first(act, "activityId", "activityID", "id")
    # Prefer the watch's local start time (shown in the app); fall back to GMT.
    start = _first(act, "startTimeLocal", "startTimeGMT", "startTime")
    if activity_id is None or not start:
        return None
    start_time = str(start).strip().replace(" ", "T")

    raw_type = _first(act, "activityType")
    if isinstance(raw_type, dict):
        activity_type = _first(raw_type, "typeKey", "typeId", "typeName")
    else:
        activity_type = raw_type
    activity_type = str(activity_type).lower() if activity_type else "other"

    duration_sec = _to_float(_first(act, "duration", "elapsedDuration", "movingDuration"))
    distance_m = _to_float(_first(act, "distance"))
    avg_pace: float | None = None
    if (
        duration_sec
        and distance_m
        and distance_m > 0
        and any(k in activity_type for k in ("run", "walk", "hik"))
    ):
        avg_pace = round(duration_sec / (distance_m / 1000.0), 1)

    name = _first(act, "activityName", "name")
    return {
        "activity_id": str(activity_id),
        "start_time": start_time,
        "date": start_time[:10],
        "name": str(name) if name else (str(activity_type).title() if activity_type else "Activity"),
        "activity_type": activity_type,
        "duration_sec": duration_sec,
        "distance_m": distance_m,
        "avg_hr": _to_int(_first(act, "averageHR", "avgHR")),
        "max_hr": _to_int(_first(act, "maxHR")),
        "calories": _to_int(_first(act, "calories", "activeCalories")),
        "avg_pace_sec_per_km": avg_pace,
        "elevation_gain_m": _to_float(_first(act, "elevationGain", "elevationGainCorrected", "totalElevationGain")),
        "raw_json": act,
        "synced_at": synced_at,
    }


def _map_body_composition(item: Any, synced_at: str) -> dict[str, Any] | None:
    if not isinstance(item, dict):
        return None
    calendar_date = str(item.get("calendarDate") or "")[:10]
    if not calendar_date:
        return None
    sample_pk = _first(item, "samplePk", "sampleId", "id")
    if sample_pk is None:
        sample_pk = _first(item, "timestampGMT", "date")
    if sample_pk is None:
        sample_pk = f"{calendar_date}-{_first(item, 'date', 'timestampGMT') or ''}"
    weight = _to_float(item.get("weight"))
    if weight is None:
        raw_weight = _to_float(item.get("weightInGrams"))
        weight = raw_weight / 1000.0 if raw_weight is not None else None
    elif weight > 500:  # Garmin returns grams in this endpoint
        weight = weight / 1000.0
    measured_ms = _to_float(_first(item, "date", "timestampGMT"))
    measured_at = _ms_to_local_iso(measured_ms) if measured_ms is not None else None
    return {
        "sample_id": str(sample_pk),
        "calendar_date": calendar_date,
        "measured_at": measured_at,
        "weight_kg": round(weight, 2) if weight is not None else None,
        "bmi": _round1(item.get("bmi")),
        "body_fat_pct": _round1(item.get("bodyFat")),
        "body_water_pct": _round1(item.get("bodyWater")),
        "bone_mass_kg": _round1(item.get("boneMass")),
        "muscle_mass_kg": _round1(item.get("muscleMass")),
        "visceral_fat": _to_float(item.get("visceralFat")),
        "metabolic_age": _to_int(item.get("metabolicAge")),
        "source": str(item.get("sourceType")) if item.get("sourceType") else None,
        "raw_json": item,
        "synced_at": synced_at,
    }


def _map_personal_records(items: Any, synced_at: str) -> list[dict[str, Any]] | None:
    if not isinstance(items, list):
        return None
    records: list[dict[str, Any]] = []
    for item in items:
        if not isinstance(item, dict):
            continue
        type_id = _to_int(item.get("typeId"))
        label, unit = _PR_TYPE_META.get(type_id or -1, (f"Record #{type_id}", ""))
        activity_id = item.get("activityId")
        record_id = item.get("id")
        if record_id is None:
            record_id = f"{type_id}:{activity_id or item.get('activityStartDateTimeLocalFormatted') or len(records)}"
        achieved = _first(item, "activityStartDateTimeLocalFormatted", "prStartTimeGmtFormatted")
        records.append(
            {
                "record_id": str(record_id),
                "type_id": type_id,
                "activity_type": str(item.get("activityType")) if item.get("activityType") else None,
                "label": label,
                "value": _to_float(item.get("value")),
                "unit": unit,
                "activity_id": str(activity_id) if activity_id is not None else None,
                "activity_name": str(item.get("activityName")) if item.get("activityName") else None,
                "achieved_at": str(achieved)[:19] if achieved else None,
                "status": str(item.get("status")) if item.get("status") else None,
                "raw_json": item,
                "synced_at": synced_at,
            }
        )
    return records


# ---------------------------------------------------------------------------
# Range / request helpers
# ---------------------------------------------------------------------------


def _chunk_ranges(start_day: date, end_day: date, chunk_days: int = _RANGE_CHUNK_DAYS) -> Iterator[tuple[date, date]]:
    cursor = start_day
    while cursor <= end_day:
        chunk_end = min(end_day, cursor + timedelta(days=chunk_days - 1))
        yield cursor, chunk_end
        cursor = chunk_end + timedelta(days=1)


def _safe_call(fn: Callable[..., Any], *args: Any) -> Any:
    """Call a Garmin endpoint, returning None on error (one metric must not break sync)."""
    try:
        return fn(*args)
    except Exception as exc:  # noqa: BLE001
        logger.debug("Garmin endpoint %s failed: %s", getattr(fn, "__name__", fn), exc)
        return None
    finally:
        time.sleep(REQUEST_PAUSE_SEC)


def _discover_full_history(client: Any, end_day: date) -> tuple[date | None, list[tuple[date, date, list[dict[str, Any]]]]]:
    """Walk backwards year windows until two empty years, returning summary rows."""
    windows: list[tuple[date, date, list[dict[str, Any]]]] = []
    earliest: date | None = None
    cursor_end = end_day
    empty_streak = 0
    for _ in range(_MAX_DISCOVERY_WINDOWS):
        window_start = cursor_end - timedelta(days=364)
        data = _safe_call(client.get_daily_summaries, window_start.isoformat(), cursor_end.isoformat())
        rows = data.get("data") if isinstance(data, dict) else (data if isinstance(data, list) else None)
        dates: list[date] = []
        clean_rows: list[dict[str, Any]] = []
        for row in rows or []:
            if not isinstance(row, dict):
                continue
            cal = str(row.get("calendarDate") or "")[:10]
            try:
                parsed_day = date.fromisoformat(cal)
            except ValueError:
                continue
            clean_rows.append(row)
            dates.append(parsed_day)
        if dates:
            windows.append((window_start, cursor_end, clean_rows))
            earliest = min(dates) if earliest is None else min(earliest, min(dates))
            empty_streak = 0
        else:
            empty_streak += 1
        cursor_end = window_start - timedelta(days=1)
        if empty_streak >= 2:
            break
    return earliest, windows


def _fetch_summaries(client: Any, start_day: date, end_day: date) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    for chunk_start, chunk_end in _chunk_ranges(start_day, end_day):
        data = _safe_call(client.get_daily_summaries, chunk_start.isoformat(), chunk_end.isoformat())
        chunk_rows = data.get("data") if isinstance(data, dict) else (data if isinstance(data, list) else None)
        if isinstance(chunk_rows, list):
            rows.extend(row for row in chunk_rows if isinstance(row, dict))
    return rows


def _fetch_all_activities(client: Any) -> list[dict[str, Any]]:
    collected: list[dict[str, Any]] = []
    offset = 0
    while offset < 5000:
        page = _safe_call(client.get_activities, offset, 100)
        if isinstance(page, dict):
            page = _first(page, "activityList", "activities") or []
        if not isinstance(page, list) or not page:
            break
        collected.extend(item for item in page if isinstance(item, dict))
        if len(page) < 100:
            break
        offset += 100
    return collected


# ---------------------------------------------------------------------------
# Sync entrypoint
# ---------------------------------------------------------------------------


def sync_garmin_data(days: int = 14, full: bool = False) -> dict[str, Any]:
    """Sync Garmin Connect data using cached tokens.

    ``full=True`` discovers the earliest available Garmin data and backfills the
    entire archive (daily summaries, sleep, HRV, VO2 max, readiness, health
    status, training load, weight, personal records, race predictions and every
    activity). Otherwise the most recent ``days`` days are refreshed.
    Existing days are merged, never deleted.
    """
    settings = get_settings()

    days = max(1, min(int(days), 3650))
    token_dir = settings.garmin_token_dir
    if not has_garmin_tokens():
        raise GarminAuthError(
            "No Garmin account is connected (no cached tokens in "
            f"{token_dir}). Open Garmin Vitals and click Connect Garmin to sign in. "
            "(You can also run `python scripts/garmin_login.py` from backend/.)"
        )

    client = make_garmin_client()
    try:
        client.login(str(token_dir))
    except Exception as exc:  # noqa: BLE001 - surface a friendly auth error
        detail = str(exc).strip().replace("\n", " ")[:300]
        raise GarminAuthError(
            "Your Garmin session could not be restored (the cached token may have expired). "
            "Open Garmin Vitals and click Reconnect Garmin to sign in again. "
            f"Details: {detail}"
        ) from exc

    synced_at = db.now_iso()
    end_day = date.today()

    # ---- 1. Determine date window and fetch daily summaries + activities -----
    activities_raw: list[dict[str, Any]] = []
    summary_rows: list[dict[str, Any]] = []

    if full:
        earliest_summary, windows = _discover_full_history(client, end_day)
        activities_raw = _fetch_all_activities(client)
        activity_dates: list[date] = []
        for act in activities_raw:
            start = _first(act, "startTimeLocal", "startTimeGMT", "startTime")
            try:
                activity_dates.append(date.fromisoformat(str(start)[:10]))
            except (TypeError, ValueError):
                continue
        candidates = [d for d in [earliest_summary, *([min(activity_dates)] if activity_dates else [])] if d is not None]
        start_day = min(candidates) if candidates else (end_day - timedelta(days=29))
        for window_start, window_end, rows in windows:
            if window_end >= start_day:
                summary_rows.extend(
                    row for row in rows if str(row.get("calendarDate") or "")[:10] >= start_day.isoformat()
                )
        if not windows:
            # No daily summaries exist at all; still try a recent window.
            if start_day > end_day:
                start_day = end_day - timedelta(days=29)
            summary_rows = _fetch_summaries(client, start_day, end_day)
    else:
        start_day = end_day - timedelta(days=days - 1)
        summary_rows = _fetch_summaries(client, start_day, end_day)
        fetched = _safe_call(client.get_activities_by_date, start_day.isoformat(), end_day.isoformat())
        if isinstance(fetched, list):
            activities_raw = fetched
        elif fetched is None:
            # Older garminconnect or a transient failure on the date-range call:
            # fall back to the paginated recent list filtered to the window.
            fallback = _safe_call(client.get_activities, 0, 100)
            if isinstance(fallback, dict):
                fallback = _first(fallback, "activityList", "activities") or []
            if isinstance(fallback, list):
                activities_raw = fallback

    start_iso = start_day.isoformat()
    end_iso = end_day.isoformat()

    daily: dict[str, dict[str, Any]] = {}
    raw_by_day: dict[str, dict[str, Any]] = defaultdict(dict)

    def day_record(day_str: str) -> dict[str, Any]:
        if day_str not in daily:
            daily[day_str] = {"date": day_str}
        return daily[day_str]

    def merge(day_str: str, updates: dict[str, Any], raw_key: str | None = None, raw_value: Any = None) -> None:
        if not day_str:
            return
        record = day_record(day_str)
        for key, value in updates.items():
            if value is not None:
                record[key] = value
        if raw_key is not None and raw_value is not None:
            raw_by_day[day_str][raw_key] = raw_value

    # ---- 2. Daily summaries ---------------------------------------------------
    for entry in summary_rows:
        day_str = str(entry.get("calendarDate") or "")[:10]
        if not day_str or day_str < start_iso or day_str > end_iso:
            continue
        merge(day_str, _parse_summary(entry), "summary", entry)

    # ---- 3. Sleep (range call handles 28-day chunking internally) ------------
    sleep_rows = _safe_call(client.get_sleep_daily, start_iso, end_iso)
    if isinstance(sleep_rows, list):
        for entry in sleep_rows:
            if not isinstance(entry, dict):
                continue
            day_str = str(entry.get("calendarDate") or "")[:10]
            if not day_str or day_str < start_iso or day_str > end_iso:
                continue
            values = entry.get("values") if isinstance(entry.get("values"), dict) else None
            if values is None:
                continue
            merge(day_str, _parse_sleep_values(values), "sleep", entry)

    # ---- 4. HRV, VO2 max, readiness, health status, training status ----------
    hrv_by_day: dict[str, list[dict[str, Any]]] = defaultdict(list)
    readiness_by_day: dict[str, tuple[str, dict[str, Any]]] = {}
    health_by_day: dict[str, tuple[str, dict[str, Any]]] = {}
    training_by_day: dict[str, tuple[str, dict[str, Any]]] = {}
    body_synced = 0

    for chunk_start, chunk_end in _chunk_ranges(start_day, end_day):
        c_start, c_end = chunk_start.isoformat(), chunk_end.isoformat()

        hrv_resp = _safe_call(client.get_hrv_data_range, c_start, c_end)
        summaries = hrv_resp.get("hrvSummaries") if isinstance(hrv_resp, dict) else None
        if isinstance(summaries, list):
            for item in summaries:
                if isinstance(item, dict) and item.get("calendarDate"):
                    hrv_by_day[str(item["calendarDate"])[:10]].append(item)

        max_resp = _safe_call(client.get_max_metrics_range, c_start, c_end)
        max_entries = max_resp if isinstance(max_resp, list) else (
            max_resp.get("data") if isinstance(max_resp, dict) and isinstance(max_resp.get("data"), list) else []
        )
        for entry in max_entries:
            day_str, parsed = _parse_max_metrics_entry(entry)
            if day_str and parsed:
                merge(day_str, parsed, "max_metrics", entry)

        readiness = _safe_call(client.get_training_readiness_range, c_start, c_end)
        if isinstance(readiness, list):
            for entry in readiness:
                if not isinstance(entry, dict):
                    continue
                day_str = str(entry.get("calendarDate") or "")[:10]
                if not day_str:
                    continue
                sort_key = str(entry.get("timestampLocal") or entry.get("timestamp") or "")
                if day_str not in readiness_by_day or sort_key >= readiness_by_day[day_str][0]:
                    readiness_by_day[day_str] = (sort_key, entry)

        health = _safe_call(client.get_health_status_range, c_start, c_end)
        if isinstance(health, list):
            for entry in health:
                if not isinstance(entry, dict):
                    continue
                day_str = str(entry.get("calendarDate") or "")[:10]
                if not day_str:
                    continue
                sort_key = str(entry.get("updateTimestampUTC") or entry.get("createTimestampUTC") or "")
                if day_str not in health_by_day or sort_key >= health_by_day[day_str][0]:
                    health_by_day[day_str] = (sort_key, entry)

        training = _safe_call(client.get_weekly_training_status, c_start, c_end)
        if isinstance(training, dict):
            report = training.get("reportData") if isinstance(training.get("reportData"), dict) else {}
            device_lists = [v for v in report.values() if isinstance(v, list) and v]
            entries = device_lists[0] if device_lists else []
            for entry in entries:
                if not isinstance(entry, dict):
                    continue
                day_str = str(entry.get("calendarDate") or "")[:10]
                if not day_str:
                    continue
                sort_key = str(entry.get("timestamp") or "")
                if day_str not in training_by_day or sort_key >= training_by_day[day_str][0]:
                    training_by_day[day_str] = (sort_key, entry)

        # ---- 5. Body composition --------------------------------------------
        composition = _safe_call(client.get_body_composition, c_start, c_end)
        if isinstance(composition, dict):
            for item in composition.get("dateWeightList") or []:
                mapped = _map_body_composition(item, synced_at)
                if mapped is not None:
                    db.upsert_body_composition(mapped)
                    body_synced += 1
        elif isinstance(composition, list):
            for item in composition:
                mapped = _map_body_composition(item, synced_at)
                if mapped is not None:
                    db.upsert_body_composition(mapped)
                    body_synced += 1

    for day_str, (_, entry) in health_by_day.items():
        if day_str < start_iso or day_str > end_iso:
            continue
        merge(day_str, _parse_health_status(entry), "health_status", entry)

    for day_str, items in hrv_by_day.items():
        if day_str < start_iso or day_str > end_iso:
            continue
        chosen = sorted(items, key=lambda x: str(x.get("createTimeStamp") or ""))[-1]
        merge(day_str, _parse_hrv_item(chosen), "hrv", chosen)

    for day_str, (_, entry) in readiness_by_day.items():
        if day_str < start_iso or day_str > end_iso:
            continue
        parsed = _parse_readiness_entry(entry)
        merge(day_str, parsed, "readiness", entry)

    for day_str, (_, entry) in training_by_day.items():
        if day_str < start_iso or day_str > end_iso:
            continue
        merge(day_str, _parse_training_status_entry(entry), "training_status", entry)

    # ---- 6. Merge + upsert daily rows without erasing earlier fields ---------
    existing_rows = {row["date"]: row for row in db.get_daily_vitals(0)}
    synced_days = 0
    for day_str in sorted(daily):
        incoming = daily[day_str]
        if not any(incoming.get(key) is not None for key in _METRIC_KEYS):
            continue
        existing = existing_rows.get(day_str)
        record: dict[str, Any] = {"date": day_str}
        old_raw: dict[str, Any] = {}
        if existing:
            record.update({k: v for k, v in existing.items() if k not in ("date", "raw_json", "synced_at")})
            raw_text = existing.get("raw_json")
            if raw_text:
                try:
                    parsed_raw = json.loads(raw_text) if isinstance(raw_text, str) else raw_text
                    if isinstance(parsed_raw, dict):
                        old_raw = parsed_raw
                except (TypeError, ValueError):
                    old_raw = {}
        record.update({k: v for k, v in incoming.items() if k != "date"})
        # SpO2 fallback: use sleep/health-status reading if the daily summary
        # did not have one (the watch only records it with Pulse Ox enabled).
        if record.get("spo2_avg") is None and record.get("sleep_spo2") is not None:
            record["spo2_avg"] = record["sleep_spo2"]
        raw = dict(old_raw)
        raw.update(raw_by_day.get(day_str, {}))
        if raw:
            record["raw_json"] = raw
        record["synced_at"] = synced_at
        db.upsert_daily_vital(record)
        synced_days += 1

    # ---- 6b. Naps (Garmin exposes naps per calendar day, not as a range) -----
    synced_nap_days = 0
    synced_naps = 0
    nap_failures = 0
    if hasattr(client, "get_naps"):
        cursor = start_day
        while cursor <= end_day:
            day_iso = cursor.isoformat()
            raw_naps = _safe_call(client.get_naps, day_iso)
            if raw_naps is None:
                nap_failures += 1
            else:
                if isinstance(raw_naps, dict):
                    raw_items = raw_naps.get("naps") or raw_naps.get("dailyNapDTOS") or []
                elif isinstance(raw_naps, list):
                    raw_items = raw_naps
                else:
                    raw_items = []
                mapped_naps: list[dict[str, Any]] = []
                for item in raw_items:
                    mapped_nap = _map_nap(item, synced_at)
                    if mapped_nap is not None:
                        mapped_naps.append(mapped_nap)
                db.replace_naps_for_date(day_iso, mapped_naps, synced_at=synced_at)
                synced_naps += len(mapped_naps)
                if mapped_naps:
                    synced_nap_days += 1
            cursor += timedelta(days=1)

    # ---- 7. Activities --------------------------------------------------------
    synced_activities = 0
    synced_activity_ids: list[str] = []
    for act in activities_raw:
        mapped = _map_activity(act, synced_at)
        if not mapped:
            continue
        if not full:
            if mapped["date"] < start_iso or mapped["date"] > end_iso:
                continue
        db.upsert_activity(mapped)
        synced_activities += 1
        synced_activity_ids.append(mapped["activity_id"])

    # ---- 7b. Per-activity details + environment context -----------------------
    synced_activity_details = 0
    synced_environment_days = 0
    try:
        detail_ids = None if full else synced_activity_ids
        details_summary = activity_details.sync_details_for_client(client, detail_ids, force=False)
        synced_activity_details = int(details_summary.get("synced") or 0)
    except Exception as exc:  # noqa: BLE001 - detail sync must not break the core sync
        logger.warning("Activity detail sync failed: %s", exc)
    try:
        if full:
            env_summary = environment.sync_environment()
        else:
            env_summary = environment.sync_environment(start_date=start_iso, end_date=end_iso)
        synced_environment_days = int(env_summary.get("days_synced") or 0)
    except Exception as exc:  # noqa: BLE001 - Open-Meteo issues must not break the Garmin sync
        logger.warning("Environment sync failed: %s", exc)

    # ---- 8. Personal records + race predictions ------------------------------
    synced_records = 0
    records_raw = _safe_call(client.get_personal_record)
    mapped_records = _map_personal_records(records_raw, synced_at)
    if mapped_records is not None:
        synced_records = db.replace_personal_records(mapped_records)

    race_predictions = _safe_call(client.get_race_predictions)
    if isinstance(race_predictions, dict):
        db.set_meta("race_predictions", race_predictions)

    if full:
        db.set_meta("last_full_sync", synced_at)

    archive = db.get_archive_summary()
    return {
        "synced_days": synced_days,
        "synced_activities": synced_activities,
        "synced_weigh_ins": body_synced,
        "synced_personal_records": synced_records,
        "synced_naps": synced_naps,
        "synced_nap_days": synced_nap_days,
        "synced_nap_failures": nap_failures,
        "synced_activity_details": synced_activity_details,
        "synced_environment_days": synced_environment_days,
        "synced_at": synced_at,
        "full": full,
        "history_start": archive.get("first_date"),
        "history_end": archive.get("last_date"),
        "total_days": archive.get("total_days"),
        "total_activities": archive.get("total_activities"),
    }
