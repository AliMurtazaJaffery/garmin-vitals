"""Garmin Connect sync: cached-token auth + per-metric resilient fetching.

Design notes
------------
* Loads cached OAuth/session tokens from ``GARMIN_TOKEN_DIR`` via
  ``Garmin().login(token_dir)`` — passwords are never hardcoded here.
* Every Garmin endpoint call is wrapped individually so a Forerunner model that
  doesn't expose a field (e.g. training readiness or SpO2) yields ``None`` for
  those columns while the rest of the day still syncs.
* A small ``time.sleep(0.2)`` pause follows each per-day request to be gentle on
  Garmin's rate limits.
"""

from __future__ import annotations

import json
import logging
import time
from datetime import date, timedelta
from typing import Any, Callable

from . import db
from .config import get_settings

logger = logging.getLogger("garmin_vitals.sync")

# Pause between individual Garmin API requests (seconds).
REQUEST_PAUSE_SEC = 0.2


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
    # garminconnect <= 0.2.x exposed ``client.garth.dump(dir)``.
    garth = getattr(client, "garth", None)
    if garth is not None and hasattr(garth, "dump"):
        garth.dump(str(token_dir))
        return
    # garminconnect >= 0.3.x exposes ``client.client.dump(path_or_dir)``.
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
        return float(value)
    except (TypeError, ValueError):
        return None


def _parse_sleep(sleep_data: Any) -> dict[str, Any]:
    if not isinstance(sleep_data, dict):
        return {}
    dto = sleep_data.get("dailySleepDTO") if isinstance(sleep_data.get("dailySleepDTO"), dict) else sleep_data
    scores = _first(dto, "sleepScores") or _first(sleep_data, "sleepScores") or {}
    overall = _first(scores, "overall") if isinstance(scores, dict) else None
    score = _to_int(overall.get("value") if isinstance(overall, dict) else overall)
    if score is None:
        score = _to_int(_first(dto, "sleepScore", "overallSleepScore"))

    deep = _to_int(_first(dto, "deepSleepSeconds", "deepSleepDurationInSeconds"))
    light = _to_int(_first(dto, "lightSleepSeconds", "lightSleepDurationInSeconds"))
    rem = _to_int(_first(dto, "remSleepSeconds", "remSleepInSeconds"))
    awake = _to_int(_first(dto, "awakeSleepSeconds", "awakeSleepDurationInSeconds"))
    duration = _to_int(_first(dto, "sleepTimeSeconds", "sleepDurationInSeconds"))
    if duration is None and any(v is not None for v in (deep, light, rem)):
        duration = sum(v or 0 for v in (deep, light, rem, awake))
    return {
        "sleep_score": score,
        "sleep_duration_sec": duration,
        "sleep_deep_sec": deep,
        "sleep_light_sec": light,
        "sleep_rem_sec": rem,
        "sleep_awake_sec": awake,
    }


def _parse_hrv(hrv_data: Any) -> dict[str, Any]:
    if not isinstance(hrv_data, dict):
        return {}
    summary = hrv_data.get("hrvSummary") if isinstance(hrv_data.get("hrvSummary"), dict) else hrv_data
    status = _first(summary, "status")
    return {
        "hrv_status": str(status).upper() if status else None,
        "hrv_last_night_avg": _to_float(_first(summary, "lastNightAvg", "lastNightAverage")),
        "hrv_weekly_avg": _to_float(_first(summary, "weeklyAvg", "weeklyAverage")),
    }


def _parse_body_battery(entries: Any, day_str: str) -> dict[str, Any]:
    if isinstance(entries, dict):
        entries = entries.get("bodyBatteryValuesArray") or entries.get("dailyBodyBattery") or [entries]
    if not isinstance(entries, list) or not entries:
        return {}
    entry = next(
        (e for e in entries if isinstance(e, dict) and str(e.get("date", ""))[:10] == day_str),
        entries[0] if isinstance(entries[0], dict) else None,
    )
    if not isinstance(entry, dict):
        return {}

    values: list[int] = []
    raw_values = entry.get("bodyBatteryValuesArray")
    if isinstance(raw_values, list):
        for item in raw_values:
            candidate: Any = None
            if isinstance(item, (list, tuple)) and len(item) >= 2:
                candidate = item[1]
            elif isinstance(item, dict):
                candidate = _first(item, "value", "bodyBatteryLevel", "bodyBattery")
            elif isinstance(item, (int, float)):
                candidate = item
            if isinstance(candidate, dict):
                candidate = _first(candidate, "value", "bodyBatteryLevel")
            parsed = _to_int(candidate)
            if parsed is not None:
                values.append(parsed)

    high = max(values) if values else _to_int(_first(entry, "bodyBatteryHighestValue", "highestValue", "high"))
    low = min(values) if values else _to_int(_first(entry, "bodyBatteryLowestValue", "lowestValue", "low"))
    current = values[-1] if values else _to_int(_first(entry, "bodyBatteryMostRecentValue", "mostRecentValue", "current"))
    charged = _to_int(_first(entry, "charged", "chargedValue"))
    drained = _to_int(_first(entry, "drained", "drainedValue"))
    return {
        "body_battery_current": current,
        "body_battery_high": high,
        "body_battery_low": low,
        "body_battery_charged": charged,
        "body_battery_drained": drained,
    }


def _parse_stress(stress_data: Any) -> dict[str, Any]:
    if not isinstance(stress_data, dict):
        return {}
    return {
        "stress_avg": _to_int(_first(stress_data, "avgStressLevel", "averageStressLevel")),
        "stress_max": _to_int(_first(stress_data, "maxStressLevel")),
    }


def _parse_readiness(readiness_data: Any, day_str: str) -> int | None:
    entries = readiness_data
    if isinstance(entries, dict):
        entries = [entries]
    if not isinstance(entries, list) or not entries:
        return None
    entry = next(
        (e for e in entries if isinstance(e, dict) and str(e.get("calendarDate", ""))[:10] == day_str),
        entries[0] if isinstance(entries[0], dict) else None,
    )
    if not isinstance(entry, dict):
        return None
    score = _first(entry, "score", "value", "readinessScore")
    return _to_int(score)


def _parse_max_metrics(data: Any) -> float | None:
    """Extract VO2 max from Garmin ``get_max_metrics`` output (prefers precise value)."""
    entries = data if isinstance(data, list) else ([data] if isinstance(data, dict) else [])
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        for section in ("generic", "cycling"):
            block = entry.get(section)
            if not isinstance(block, dict):
                continue
            for field in ("vo2MaxPreciseValue", "vo2MaxValue"):
                value = _to_float(block.get(field))
                if value is not None and value > 0:
                    return round(value, 1)
    return None


def _parse_spo2(data: Any) -> float | None:
    """Extract average SpO2 from Garmin ``get_spo2_data`` output."""
    if not isinstance(data, dict):
        return None
    for key in ("averageSpO2", "avgSleepSpO2"):
        value = _to_float(data.get(key))
        if value is not None and 50 <= value <= 100:
            return round(value, 1)
    readings = data.get("spO2SingleValues")
    values: list[float] = []
    if isinstance(readings, list):
        for item in readings:
            if isinstance(item, dict):
                raw = _first(item, "spo2", "spO2", "value", "spo2Value")
            else:
                raw = item
            value = _to_float(raw)
            if value is not None and 50 <= value <= 100:
                values.append(value)
    if values:
        return round(sum(values) / len(values), 1)
    return None


def _parse_stats(stats: Any) -> dict[str, Any]:
    if not isinstance(stats, dict):
        return {}
    return {
        "resting_hr": _to_int(_first(stats, "restingHeartRate")),
        "min_hr": _to_int(_first(stats, "minHeartRate", "minHeartRateValue")),
        "max_hr": _to_int(_first(stats, "maxHeartRate")),
        "steps": _to_int(_first(stats, "totalSteps", "totalStepsValue")),
        "calories_total": _to_int(_first(stats, "totalKilocalories")),
        "calories_active": _to_int(_first(stats, "activeKilocalories")),
        "distance_m": _to_float(_first(stats, "totalDistanceMeters", "totalDistanceMetersValue")),
        "stress_avg": _to_int(_first(stats, "averageStressLevel")),
        "stress_max": _to_int(_first(stats, "maxStressLevel")),
        "spo2_avg": _to_float(_first(stats, "averageSpo2", "avgSpo2")),
        "respiration_avg": _to_float(_first(stats, "avgWakingRespirationValue", "avgRespirationValue")),
        "vo2_max": _to_float(_first(stats, "vO2MaxValue", "vo2MaxValue", "vo2Max")),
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


# ---------------------------------------------------------------------------
# Sync entrypoints
# ---------------------------------------------------------------------------


def sync_garmin_data(days: int = 14) -> dict[str, Any]:
    """Sync the last ``days`` days from Garmin Connect using cached tokens."""
    settings = get_settings()

    days = max(1, min(int(days), 90))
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
    start_day = end_day - timedelta(days=days - 1)
    synced_days = 0

    def _safe_call(fn: Callable[..., Any], *args: Any) -> Any:
        try:
            return fn(*args)
        except Exception as exc:  # noqa: BLE001 - one missing metric must not break the sync
            logger.debug("Garmin endpoint %s failed: %s", getattr(fn, "__name__", fn), exc)
            return None
        finally:
            time.sleep(REQUEST_PAUSE_SEC)

    day = start_day
    while day <= end_day:
        day_str = day.isoformat()

        stats = _safe_call(client.get_stats, day_str)
        sleep_data = _safe_call(client.get_sleep_data, day_str)
        hrv_data = _safe_call(client.get_hrv_data, day_str)
        battery_data = _safe_call(client.get_body_battery, day_str, day_str)
        stress_data = _safe_call(client.get_stress_data, day_str)
        readiness_data = _safe_call(client.get_training_readiness, day_str)
        max_metrics_data = _safe_call(client.get_max_metrics, day_str)
        spo2_data = _safe_call(client.get_spo2_data, day_str)

        record: dict[str, Any] = {"date": day_str, "synced_at": synced_at}
        record.update(_parse_stats(stats))
        record.update(_parse_sleep(sleep_data))
        record.update(_parse_hrv(hrv_data))
        record.update(_parse_body_battery(battery_data, day_str))
        record.update(_parse_stress(stress_data))
        # Fall back to stats' stress numbers when the dedicated endpoint is empty.
        if record.get("stress_avg") is None and isinstance(stats, dict):
            record["stress_avg"] = _to_int(_first(stats, "averageStressLevel"))
        if record.get("stress_max") is None and isinstance(stats, dict):
            record["stress_max"] = _to_int(_first(stats, "maxStressLevel"))
        record["training_readiness"] = _parse_readiness(readiness_data, day_str)
        vo2_value = _parse_max_metrics(max_metrics_data)
        if vo2_value is not None:
            record["vo2_max"] = vo2_value
        spo2_value = _parse_spo2(spo2_data)
        if spo2_value is not None:
            record["spo2_avg"] = spo2_value
        record["raw_json"] = {
            "stats": stats,
            "sleep": sleep_data,
            "hrv": hrv_data,
            "body_battery": battery_data,
            "stress": stress_data,
            "training_readiness": readiness_data,
            "max_metrics": max_metrics_data,
            "spo2": spo2_data,
        }

        metric_keys = (
            "resting_hr",
            "sleep_score",
            "hrv_last_night_avg",
            "body_battery_current",
            "stress_avg",
            "training_readiness",
            "steps",
            "vo2_max",
            "spo2_avg",
        )
        if any(record.get(k) is not None for k in metric_keys):
            db.upsert_daily_vital(record)
            synced_days += 1
        else:
            logger.warning("No Garmin metrics returned for %s; skipping row", day_str)

        day += timedelta(days=1)

    # Activities (recent list filtered to the requested window).
    synced_activities = 0
    activities_raw = _safe_call(client.get_activities, 0, 100)
    if isinstance(activities_raw, dict):
        activities_raw = _first(activities_raw, "activityList", "activities") or []
    if isinstance(activities_raw, list):
        for act in activities_raw:
            mapped = _map_activity(act, synced_at)
            if not mapped:
                continue
            if mapped["date"] < start_day.isoformat() or mapped["date"] > end_day.isoformat():
                continue
            db.upsert_activity(mapped)
            synced_activities += 1

    return {
        "synced_days": synced_days,
        "synced_activities": synced_activities,
        "synced_at": synced_at,
    }
