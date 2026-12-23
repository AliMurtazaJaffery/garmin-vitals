"""Per-activity details (GPS track, splits/laps, HR zones, weather) + best efforts.

Garmin Connect exposes more per-activity data than the activity list returns:
``get_activity_splits`` (laps), ``get_activity_hr_in_timezones`` (HR zones) and
``get_activity_polyline`` (encoded GPS track). This module fetches those once
per activity and stores the normalized results in ``activity_details`` so the
app can draw a route map, a lap table, HR zone breakdowns and weather context.

It also derives **best efforts** (fastest continuous 1 km, 5 km, 10 km, half
marathon and marathon) from the stored running laps, all-time and over the last
90 days — the same idea as Strava/Loopback "best efforts", computed on the server.
"""

from __future__ import annotations

import json
import logging
import time
from datetime import date, timedelta
from typing import Any, Callable

from . import db
from .activity_analysis import activity_category_key

logger = logging.getLogger("garmin_vitals.activity_details")

REQUEST_PAUSE_SEC = 0.2

_ZONE_LABELS: dict[int, str] = {
    1: "Z1 Recovery",
    2: "Z2 Aerobic",
    3: "Z3 Tempo",
    4: "Z4 Threshold",
    5: "Z5 Max",
}

# (key, label, distance in metres)
BEST_EFFORT_TARGETS: tuple[tuple[str, str, float], ...] = (
    ("1k", "1 km", 1000.0),
    ("5k", "5 km", 5000.0),
    ("10k", "10 km", 10000.0),
    ("half", "Half marathon", 21097.5),
    ("marathon", "Marathon", 42195.0),
)
BEST_EFFORT_RECENT_DAYS = 90
# Plausible running pace window (s/km) used to discard GPS/lap glitches.
_MIN_PACE_SEC_PER_KM = 120.0
_MAX_PACE_SEC_PER_KM = 1800.0


class ActivityDetailsError(RuntimeError):
    """Raised when an activity detail request cannot be fulfilled."""

    def __init__(self, message: str, status_code: int = 404) -> None:
        super().__init__(message)
        self.status_code = status_code


# ---------------------------------------------------------------------------
# Defensive parsing helpers
# ---------------------------------------------------------------------------


def _to_float(value: Any) -> float | None:
    if value is None or isinstance(value, bool):
        return None
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return number if number == number else None


def _to_int(value: Any) -> int | None:
    number = _to_float(value)
    return int(round(number)) if number is not None else None


def _round_opt(value: Any, digits: int = 1) -> float | None:
    number = _to_float(value)
    return round(number, digits) if number is not None else None


# ---------------------------------------------------------------------------
# Mapping Garmin responses to normalized rows
# ---------------------------------------------------------------------------


def map_splits(raw: Any) -> list[dict[str, Any]]:
    """Normalize ``get_activity_splits`` lapDTOs into compact split rows."""
    if not isinstance(raw, dict):
        return []
    laps = raw.get("lapDTOs")
    if not isinstance(laps, list):
        return []
    splits: list[dict[str, Any]] = []
    for idx, lap in enumerate(laps, start=1):
        if not isinstance(lap, dict):
            continue
        distance = _to_float(lap.get("distance"))
        duration = _to_float(lap.get("duration"))
        pace: float | None = None
        if distance and distance >= 50 and duration and duration > 0:
            pace = round(duration / (distance / 1000.0), 1)
        splits.append(
            {
                "index": idx,
                "distance_m": round(distance, 1) if distance is not None else None,
                "duration_sec": round(duration, 1) if duration is not None else None,
                "moving_duration_sec": _round_opt(lap.get("movingDuration"), 1),
                "pace_sec_per_km": pace,
                "speed_mps": _round_opt(lap.get("averageSpeed"), 3),
                "avg_hr": _to_int(lap.get("averageHR")),
                "max_hr": _to_int(lap.get("maxHR")),
                "elevation_gain_m": _round_opt(lap.get("elevationGain"), 1),
                "elevation_loss_m": _round_opt(lap.get("elevationLoss"), 1),
                "calories": _round_opt(lap.get("calories"), 0),
                "avg_temp_c": _round_opt(lap.get("averageTemperature"), 1),
                "cadence": _round_opt(lap.get("averageRunCadence"), 1),
                "power_w": _round_opt(lap.get("averagePower"), 0),
            }
        )
    return splits


def map_hr_zones(
    raw: Any,
    *,
    max_hr: int | None = None,
    fallback_raw: dict[str, Any] | None = None,
) -> list[dict[str, Any]]:
    """Normalize HR time-in-zones into zone rows with bpm boundaries + percent.

    Uses ``get_activity_hr_in_timezones`` when available and falls back to the
    ``hrTimeInZone_1..5`` seconds stored on the activity list payload.
    """
    entries: list[dict[str, Any]] = []
    if isinstance(raw, list):
        for item in raw:
            if not isinstance(item, dict):
                continue
            zone = _to_int(item.get("zoneNumber"))
            seconds = _to_float(item.get("secsInZone"))
            if zone is None or seconds is None:
                continue
            entries.append(
                {
                    "zone": zone,
                    "seconds": seconds,
                    "low": _to_int(item.get("zoneLowBoundary")),
                }
            )
    if not entries and isinstance(fallback_raw, dict):
        for zone in range(1, 6):
            seconds = _to_float(fallback_raw.get(f"hrTimeInZone_{zone}"))
            if seconds is None:
                continue
            entries.append({"zone": zone, "seconds": seconds, "low": None})

    entries.sort(key=lambda item: item["zone"])
    total = sum(max(item["seconds"] or 0.0, 0.0) for item in entries)
    zones: list[dict[str, Any]] = []
    for position, entry in enumerate(entries):
        low = entry.get("low")
        next_low = next(
            (later.get("low") for later in entries[position + 1 :] if later.get("low") is not None),
            None,
        )
        if next_low is not None:
            high = next_low - 1
        else:
            # Top zone: only show an upper bound when the activity's max HR
            # actually reached the zone boundary (otherwise it is "≥ low bpm").
            high = max_hr if (max_hr is not None and (low is None or max_hr >= low)) else None
        if low is not None and high is not None and high < low:
            high = None
        seconds = round(max(entry["seconds"] or 0.0, 0.0), 1)
        zones.append(
            {
                "zone": entry["zone"],
                "label": _ZONE_LABELS.get(entry["zone"], f"Z{entry['zone']}"),
                "low_bpm": low,
                "high_bpm": high,
                "seconds": seconds,
                "percent": round(seconds / total * 100.0, 1) if total > 0 else 0.0,
            }
        )
    return zones


def decode_polyline(encoded: Any, max_points: int = 6000) -> list[list[float]]:
    """Decode a Google encoded polyline (precision 5) into ``[[lat, lon], ...]``."""
    if not isinstance(encoded, str) or not encoded:
        return []
    coordinates: list[list[float]] = []
    index = 0
    lat = 0
    lon = 0
    length = len(encoded)

    def _next_delta(cursor: int) -> tuple[int, int] | None:
        result = 0
        shift = 0
        while True:
            if cursor >= length:
                return None
            byte = ord(encoded[cursor]) - 63
            cursor += 1
            result |= (byte & 0x1F) << shift
            shift += 5
            if byte < 0x20:
                break
        delta = ~(result >> 1) if (result & 1) else (result >> 1)
        return delta, cursor

    while index < length:
        lat_step = _next_delta(index)
        if lat_step is None:
            break
        dlat, index = lat_step
        lon_step = _next_delta(index)
        if lon_step is None:
            break
        dlon, index = lon_step
        lat += dlat
        lon += dlon
        coordinates.append([round(lat * 1e-5, 6), round(lon * 1e-5, 6)])

    if len(coordinates) > max_points:
        stride = max(1, (len(coordinates) + max_points - 1) // max_points)
        thinned = coordinates[::stride]
        if thinned and thinned[-1] != coordinates[-1]:
            thinned.append(coordinates[-1])
        return thinned
    return coordinates


def _extract_polyline(raw_polyline: Any, raw_details: Any = None) -> list[list[float]]:
    """Pull the encoded track out of ``get_activity_polyline``/details payloads."""
    if isinstance(raw_polyline, dict):
        block = raw_polyline.get("gPolyline") if isinstance(raw_polyline.get("gPolyline"), dict) else raw_polyline
        if isinstance(block, dict) and isinstance(block.get("encodedSamples"), str):
            return decode_polyline(block["encodedSamples"])
        if isinstance(raw_polyline.get("encodedSamples"), str):
            return decode_polyline(raw_polyline["encodedSamples"])
    if isinstance(raw_polyline, str) and raw_polyline:
        return decode_polyline(raw_polyline)
    if isinstance(raw_details, dict):
        geo = raw_details.get("geoPolylineDTO") if isinstance(raw_details.get("geoPolylineDTO"), dict) else None
        if isinstance(geo, dict):
            points = geo.get("polyline")
            if isinstance(points, list):
                coords = [[p.get("lat"), p.get("lon")] for p in points if isinstance(p, dict) and p.get("lat") is not None]
                if coords:
                    return coords
    return []


# ---------------------------------------------------------------------------
# Syncing details from Garmin (called with a logged-in client by garmin_sync)
# ---------------------------------------------------------------------------


def _safe_call(fn: Callable[..., Any], *args: Any) -> Any:
    try:
        return fn(*args)
    except Exception as exc:  # noqa: BLE001 - one endpoint failure must not abort the sync
        logger.debug("Garmin activity detail call %s failed: %s", getattr(fn, "__name__", fn), exc)
        return None
    finally:
        time.sleep(REQUEST_PAUSE_SEC)


def sync_details_for_client(
    client: Any,
    activity_ids: list[str] | None = None,
    *,
    force: bool = False,
) -> dict[str, Any]:
    """Fetch splits, HR zones and GPS track for activities missing them."""
    activities = db.get_recent_activities(2000)
    by_id = {str(a["activity_id"]): a for a in activities}
    existing = db.get_all_activity_details()
    if activity_ids is None:
        targets = list(by_id.values())
    else:
        targets = [by_id[str(aid)] for aid in activity_ids if str(aid) in by_id]

    synced = 0
    skipped = 0
    failed: list[str] = []
    for activity in targets:
        activity_id = str(activity["activity_id"])
        if not force and (existing.get(activity_id) or {}).get("details_synced_at"):
            skipped += 1
            continue

        raw_splits = _safe_call(client.get_activity_splits, activity_id)
        raw_zones = _safe_call(client.get_activity_hr_in_timezones, activity_id)
        raw_polyline = _safe_call(client.get_activity_polyline, activity_id)

        splits = map_splits(raw_splits)
        fallback_raw: dict[str, Any] = {}
        if activity.get("raw_json"):
            try:
                parsed = json.loads(activity["raw_json"]) if isinstance(activity["raw_json"], str) else activity["raw_json"]
                if isinstance(parsed, dict):
                    fallback_raw = parsed
            except (TypeError, ValueError):
                fallback_raw = {}
        hr_zones = map_hr_zones(raw_zones, max_hr=activity.get("max_hr"), fallback_raw=fallback_raw)
        track = _extract_polyline(raw_polyline)

        if not splits and not hr_zones and not track:
            failed.append(activity_id)
            continue
        db.upsert_activity_details(
            activity_id,
            splits=splits if splits else None,
            hr_zones=hr_zones if hr_zones else None,
            track=track if track else None,
            details_synced=True,
        )
        synced += 1

    return {
        "synced": synced,
        "skipped": skipped,
        "failed": failed,
        "total": len(targets),
    }


def sync_activity_details(activity_ids: list[str] | None = None, *, force: bool = False) -> dict[str, Any]:
    """Log in to Garmin Connect (cached tokens) and sync per-activity details."""
    from . import garmin_sync  # local import avoids a circular import at module load

    settings = garmin_sync.get_settings()
    if not garmin_sync.has_garmin_tokens():
        raise garmin_sync.GarminAuthError(
            "No Garmin account is connected. Open Garmin Vitals and click Connect Garmin to sign in."
        )
    client = garmin_sync.make_garmin_client()
    try:
        client.login(str(settings.garmin_token_dir))
    except Exception as exc:  # noqa: BLE001
        detail = str(exc).strip().replace("\n", " ")[:300]
        raise garmin_sync.GarminAuthError(
            "Your Garmin session could not be restored (the cached token may have expired). "
            f"Reconnect Garmin in the app and try again. Details: {detail}"
        ) from exc
    summary = sync_details_for_client(client, activity_ids, force=force)
    summary["synced_at"] = db.now_iso()
    return summary


# ---------------------------------------------------------------------------
# Reading details
# ---------------------------------------------------------------------------


def _clean_hr_zones(zones: list[dict[str, Any]], max_hr: int | None) -> list[dict[str, Any]]:
    """Drop meaningless upper bounds (e.g. top zone shown as 176–176 bpm)."""
    cleaned: list[dict[str, Any]] = []
    for zone in zones:
        if not isinstance(zone, dict):
            continue
        item = dict(zone)
        low = _to_int(item.get("low_bpm"))
        high = _to_int(item.get("high_bpm"))
        if low is not None and high is not None and high <= low:
            item["high_bpm"] = None
        elif max_hr is not None and low is not None and high is not None and low > max_hr:
            item["high_bpm"] = None
        cleaned.append(item)
    return cleaned


def get_activity_detail(activity_id: str) -> dict[str, Any]:
    activity = db.get_activity(activity_id)
    if activity is None:
        raise ActivityDetailsError(f"Activity {activity_id} was not found in the archive.", 404)
    details = db.get_activity_details(activity_id) or {}
    return {
        "activity": activity,
        "splits": details.get("splits") or [],
        "hr_zones": _clean_hr_zones(details.get("hr_zones") or [], _to_int(activity.get("max_hr"))),
        "track": details.get("track") or [],
        "weather": details.get("weather"),
        "details_synced_at": details.get("details_synced_at"),
        "weather_synced_at": details.get("weather_synced_at"),
        "has_details": bool(details.get("details_synced_at")),
        "has_track": bool(details.get("track")),
    }


# ---------------------------------------------------------------------------
# Best efforts (fastest 1k / 5k / 10k / half / marathon from laps)
# ---------------------------------------------------------------------------


def best_effort_for_splits(splits: list[dict[str, Any]], target_m: float) -> float | None:
    """Fastest continuous segment of at least ``target_m`` within one activity.

    Walks every consecutive run of laps whose cumulative distance covers the
    target and trims the excess distance beyond the target at the pace of the
    final lap, so 1 km auto-laps give exact lap times for 1 km and exact sums
    for 5 km/10 km, while longer targets use the partial last lap fairly.
    """
    laps: list[tuple[float, float]] = []
    for split in splits:
        if not isinstance(split, dict):
            continue
        distance = _to_float(split.get("distance_m"))
        duration = _to_float(split.get("duration_sec"))
        if distance and distance > 0 and duration and duration > 0:
            laps.append((distance, duration))
    if not laps or sum(d for d, _ in laps) < target_m:
        return None

    count = len(laps)
    cumulative_distance = [0.0]
    cumulative_time = [0.0]
    for distance, duration in laps:
        cumulative_distance.append(cumulative_distance[-1] + distance)
        cumulative_time.append(cumulative_time[-1] + duration)

    best: float | None = None
    for start in range(count):
        for end in range(start + 1, count + 1):
            segment_distance = cumulative_distance[end] - cumulative_distance[start]
            if segment_distance < target_m - 1e-6:
                continue
            segment_time = cumulative_time[end] - cumulative_time[start]
            if segment_distance > target_m:
                last_distance, last_time = laps[end - 1]
                excess = segment_distance - target_m
                segment_time -= excess * (last_time / last_distance)
            pace = segment_time / target_m * 1000.0
            if pace < _MIN_PACE_SEC_PER_KM or pace > _MAX_PACE_SEC_PER_KM:
                break
            if best is None or segment_time < best:
                best = segment_time
            break
    return best


def compute_best_efforts() -> dict[str, Any]:
    """Best efforts across all running activities, all-time and last 90 days."""
    activities = db.get_recent_activities(2000)
    details = db.get_all_activity_details()
    running = [a for a in activities if activity_category_key(a.get("activity_type")) == "running"]
    with_splits = [
        a for a in running if (details.get(str(a["activity_id"])) or {}).get("splits")
    ]
    cutoff = (date.today() - timedelta(days=BEST_EFFORT_RECENT_DAYS - 1)).isoformat()

    targets: list[dict[str, Any]] = []
    for key, label, distance_m in BEST_EFFORT_TARGETS:
        best_all: dict[str, Any] | None = None
        best_recent: dict[str, Any] | None = None
        for activity in with_splits:
            activity_id = str(activity["activity_id"])
            splits = (details.get(activity_id) or {}).get("splits") or []
            time_sec = best_effort_for_splits(splits, distance_m)
            if time_sec is None:
                continue
            entry = {
                "time_sec": round(time_sec, 1),
                "pace_sec_per_km": round(time_sec / distance_m * 1000.0, 1),
                "activity_id": activity_id,
                "activity_name": activity.get("name"),
                "activity_type": activity.get("activity_type"),
                "date": activity.get("date"),
            }
            if best_all is None or entry["time_sec"] < best_all["time_sec"]:
                best_all = entry
            if (activity.get("date") or "") >= cutoff:
                if best_recent is None or entry["time_sec"] < best_recent["time_sec"]:
                    best_recent = entry
        targets.append(
            {
                "key": key,
                "label": label,
                "distance_m": distance_m,
                "all_time": best_all,
                "recent": best_recent,
            }
        )

    return {
        "generated_at": db.now_iso(),
        "targets": targets,
        "source": "laps",
        "recent_days": BEST_EFFORT_RECENT_DAYS,
        "running_activities": len(running),
        "activities_with_splits": len(with_splits),
    }
