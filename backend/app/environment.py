"""Weather, air-quality and pollen context via Open-Meteo (free, no API key).

Open-Meteo endpoints used (all keyless):
* Forecast API — recent daily/hourly weather (up to ~92 days in the past + forecast).
* Archive API — older historical weather (up to yesterday).
* Air Quality API — hourly PM2.5/PM10, European/US AQI and pollen species.
* BigDataCloud reverse geocoder — friendly place name for the detected coordinates.

Location defaults to the start coordinates of the most recent Garmin activity
(or ``WEATHER_LAT``/``WEATHER_LON`` in ``.env``). Daily rows are stored in
``environment_daily``; per-activity conditions (temperature, feels-like, AQI and
a transparent heat pace adjustment) are merged into ``activity_details``.

Informational context only — never medical advice.
"""

from __future__ import annotations

import json
import logging
import math
import statistics
from collections import defaultdict
from datetime import date, datetime, timedelta, timezone
from typing import Any

import httpx

from . import db
from .activity_analysis import activity_category_key
from .config import get_settings

logger = logging.getLogger("garmin_vitals.environment")

FORECAST_URL = "https://api.open-meteo.com/v1/forecast"
ARCHIVE_URL = "https://archive-api.open-meteo.com/v1/archive"
AIR_URL = "https://air-quality-api.open-meteo.com/v1/air-quality"
REVERSE_URL = "https://api.bigdatacloud.net/data/reverse-geocode-client"
GEOCODE_URL = "https://geocoding-api.open-meteo.com/v1/search"
# Keyless IP geolocation providers (tried in order). City-level accuracy is plenty for weather/AQI.
IP_GEOLOCATE_URLS: tuple[str, ...] = (
    "https://ipwho.is/",
    "https://freeipapi.com/api/json",
)
# How long an automatically detected (IP-based) location is trusted before re-checking.
IP_LOCATION_TTL_SECONDS = 24 * 3600

DAILY_VARS = (
    "temperature_2m_mean,temperature_2m_max,temperature_2m_min,"
    "apparent_temperature_mean,relative_humidity_2m_mean,precipitation_sum,"
    "wind_speed_10m_max,weather_code"
)
HOURLY_VARS = (
    "temperature_2m,apparent_temperature,relative_humidity_2m,"
    "precipitation,wind_speed_10m,weather_code"
)
AIR_HOURLY_VARS = (
    "pm10,pm2_5,european_aqi,us_aqi,alder_pollen,birch_pollen,"
    "grass_pollen,mugwort_pollen,olive_pollen,ragweed_pollen"
)
POLLEN_KEYS: tuple[str, ...] = (
    "alder_pollen",
    "birch_pollen",
    "grass_pollen",
    "mugwort_pollen",
    "olive_pollen",
    "ragweed_pollen",
)
POLLEN_LABELS: dict[str, str] = {
    "alder_pollen": "Alder",
    "birch_pollen": "Birch",
    "grass_pollen": "Grass",
    "mugwort_pollen": "Mugwort",
    "olive_pollen": "Olive",
    "ragweed_pollen": "Ragweed",
}

WEATHER_CODES: dict[int, str] = {
    0: "Clear sky",
    1: "Mainly clear",
    2: "Partly cloudy",
    3: "Overcast",
    45: "Fog",
    48: "Rime fog",
    51: "Light drizzle",
    53: "Drizzle",
    55: "Dense drizzle",
    56: "Freezing drizzle",
    57: "Freezing drizzle",
    61: "Light rain",
    63: "Rain",
    65: "Heavy rain",
    66: "Freezing rain",
    67: "Freezing rain",
    71: "Light snow",
    73: "Snow",
    75: "Heavy snow",
    77: "Snow grains",
    80: "Light showers",
    81: "Showers",
    82: "Violent showers",
    85: "Snow showers",
    86: "Snow showers",
    95: "Thunderstorm",
    96: "Thunderstorm with hail",
    99: "Thunderstorm with hail",
}

# --- Heat pace adjustment (transparent, first-order approximation) ----------
# Running/walking pace slows roughly ~0.3-0.5% per °C once it feels warmer than
# ~12°C. We use a simple linear model on "feels like" temperature, capped at 12%.
HEAT_NEUTRAL_C = 12.0
HEAT_PENALTY_PER_C = 0.35
MAX_HEAT_PENALTY_PCT = 12.0
PACE_SPORTS = {"running", "walking"}

POLLEN_UNAVAILABLE_NOTE = (
    "Pollen data is not available for this location: Open-Meteo's pollen model covers Europe only. "
    "Weather and air quality (PM2.5 / AQI) context is shown instead."
)


class EnvironmentSyncError(RuntimeError):
    """Raised when environment data cannot be fetched or computed."""

    def __init__(self, message: str, status_code: int = 502) -> None:
        super().__init__(message)
        self.status_code = status_code


# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------


def _to_float(value: Any) -> float | None:
    if value is None or isinstance(value, bool):
        return None
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return number if number == number else None


def _round_opt(value: Any, digits: int = 1) -> float | None:
    number = _to_float(value)
    return round(number, digits) if number is not None else None


def _service_host(url: str) -> str:
    parts = url.split("/")
    return parts[2] if len(parts) > 2 else url


def _http_get_json(url: str, params: dict[str, Any] | None, timeout: float = 30.0) -> dict[str, Any]:
    host = _service_host(url)
    try:
        with httpx.Client(timeout=timeout, follow_redirects=True) as client:
            response = client.get(url, params=params, headers={"User-Agent": "GarminVitals/1.0"})
    except httpx.HTTPError as exc:
        raise EnvironmentSyncError(f"Could not reach {host} ({exc.__class__.__name__}).", 502) from exc
    if response.status_code >= 400:
        reason = ""
        try:
            body = response.json()
            reason = str(body.get("reason") or body.get("error") or body.get("message") or "")[:180]
        except ValueError:
            reason = response.text[:180]
        raise EnvironmentSyncError(f"{host} returned HTTP {response.status_code}: {reason}", 502)
    try:
        payload = response.json()
    except ValueError as exc:
        raise EnvironmentSyncError(f"{host} returned an unreadable response.", 502) from exc
    if not isinstance(payload, dict):
        raise EnvironmentSyncError(f"{host} returned an unexpected payload.", 502)
    return payload


# ---------------------------------------------------------------------------
# Location
# ---------------------------------------------------------------------------


def _coords_from_raw(raw: Any) -> tuple[float, float] | None:
    """Extract valid start GPS coordinates from an activity's raw JSON."""
    data: Any = raw
    if isinstance(raw, str):
        try:
            data = json.loads(raw)
        except (TypeError, ValueError):
            return None
    if not isinstance(data, dict):
        return None
    lat = _to_float(data.get("startLatitude"))
    lon = _to_float(data.get("startLongitude"))
    if lat is None or lon is None:
        return None
    if not (-90 <= lat <= 90 and -180 <= lon <= 180):
        return None
    if lat == 0 and lon == 0:
        return None
    return lat, lon


def _activity_coords(activity: dict[str, Any]) -> tuple[float, float] | None:
    return _coords_from_raw(activity.get("raw_json"))


def _coords_from_latest_activity() -> tuple[float, float] | None:
    for activity in db.get_recent_activities(2000):
        coords = _activity_coords(activity)
        if coords is not None:
            return round(coords[0], 4), round(coords[1], 4)
    return None


def _reverse_geocode(lat: float, lon: float) -> str | None:
    try:
        payload = _http_get_json(
            REVERSE_URL,
            {"latitude": lat, "longitude": lon, "localityLanguage": "en"},
            timeout=8.0,
        )
    except EnvironmentSyncError:
        return None
    parts: list[str] = []
    for key in ("city", "locality", "principalSubdivision", "countryName"):
        value = str(payload.get(key) or "").strip()
        if value and value not in parts:
            parts.append(value)
    return ", ".join(parts[:3]) if parts else None


def _place_name(city: Any, region: Any, country: Any) -> str:
    parts: list[str] = []
    for value in (city, region, country):
        text = str(value or "").strip()
        if text and text not in parts:
            parts.append(text)
    return ", ".join(parts[:3])


def _ip_geolocate() -> dict[str, Any] | None:
    """City-level location from the public IP address (keyless providers)."""
    for url in IP_GEOLOCATE_URLS:
        try:
            payload = _http_get_json(url, None, timeout=8.0)
        except EnvironmentSyncError as exc:
            logger.debug("IP geolocation via %s failed: %s", _service_host(url), exc)
            continue
        if payload.get("success") is False:
            continue
        if url.startswith("https://ipwho.is"):
            lat = _to_float(payload.get("latitude"))
            lon = _to_float(payload.get("longitude"))
            name = _place_name(payload.get("city"), payload.get("region"), payload.get("country"))
            tz = payload.get("timezone")
            tz_id = tz.get("id") if isinstance(tz, dict) else tz
        else:  # freeipapi.com
            lat = _to_float(payload.get("latitude"))
            lon = _to_float(payload.get("longitude"))
            name = _place_name(payload.get("cityName"), payload.get("regionName"), payload.get("countryName"))
            tz = (payload.get("timeZones") or [None])[0] if isinstance(payload.get("timeZones"), list) else None
            tz_id = tz
        if lat is None or lon is None or not (-90 <= lat <= 90 and -180 <= lon <= 180):
            continue
        if lat == 0 and lon == 0:
            continue
        return {
            "latitude": round(lat, 4),
            "longitude": round(lon, 4),
            "name": name or f"{lat:.2f}°, {lon:.2f}°",
            "source": "ip",
            "timezone": str(tz_id) if tz_id else "auto",
            "resolved_at": db.now_iso(),
        }
    return None


def _geocode_results(query: str, count: int = 1) -> list[dict[str, Any]]:
    """Open-Meteo geocoding (keyless): resolve a city name to coordinates."""
    text = (query or "").strip()
    if not text:
        return []
    payload = _http_get_json(
        GEOCODE_URL,
        {"name": text, "count": max(1, min(int(count), 20)), "language": "en", "format": "json"},
        timeout=12.0,
    )
    results = payload.get("results") if isinstance(payload.get("results"), list) else []
    out: list[dict[str, Any]] = []
    for item in results:
        if not isinstance(item, dict):
            continue
        lat = _to_float(item.get("latitude"))
        lon = _to_float(item.get("longitude"))
        if lat is None or lon is None:
            continue
        label = _place_name(item.get("name"), item.get("admin1"), item.get("country"))
        out.append(
            {
                "name": str(item.get("name") or label),
                "admin1": str(item.get("admin1")) if item.get("admin1") else None,
                "country": str(item.get("country")) if item.get("country") else None,
                "latitude": round(lat, 4),
                "longitude": round(lon, 4),
                "timezone": str(item.get("timezone")) if item.get("timezone") else None,
                "label": label,
            }
        )
    return out


def _geocode_city(query: str) -> dict[str, Any] | None:
    try:
        results = _geocode_results(query, 1)
    except EnvironmentSyncError as exc:
        logger.debug("Geocoding %r failed: %s", query, exc)
        return None
    if not results:
        return None
    top = results[0]
    return {
        "latitude": top["latitude"],
        "longitude": top["longitude"],
        "name": top.get("label") or top["name"],
        "timezone": top.get("timezone") or "auto",
    }


def _age_seconds(iso: Any) -> float | None:
    if not isinstance(iso, str) or not iso:
        return None
    try:
        moment = datetime.fromisoformat(iso.replace("Z", "+00:00"))
    except ValueError:
        return None
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return max(0.0, (datetime.now(timezone.utc) - moment).total_seconds())


def _valid_location(value: Any) -> bool:
    return (
        isinstance(value, dict)
        and value.get("latitude") is not None
        and value.get("longitude") is not None
    )


def resolve_location(*, allow_network: bool = True, refresh: bool = False) -> dict[str, Any] | None:
    """Location for daily environment lookups.

    Priority:
      1. ``WEATHER_LAT``/``WEATHER_LON`` in .env (explicit override).
      2. ``WEATHER_CITY`` in .env (geocoded once via Open-Meteo, cached).
      3. A location chosen by the user in the app (source ``user``).
      4. Automatic: IP-based city location (source ``ip``), refreshed every 24h
         or when ``refresh=True``.
      5. Fallback: GPS start of the most recent Garmin activity (source ``activity``).
    """
    settings = get_settings()
    if settings.weather_lat is not None and settings.weather_lon is not None:
        lat, lon = settings.weather_lat, settings.weather_lon
        name = settings.weather_location_name or f"{lat:.2f}°, {lon:.2f}°"
        return {"latitude": lat, "longitude": lon, "name": name, "source": "env"}

    if settings.weather_city:
        key = settings.weather_city.strip().lower()
        cache = db.get_meta("environment_city_cache")
        cached = cache.get(key) if isinstance(cache, dict) else None
        if _valid_location(cached):
            location = dict(cached)
            location["source"] = "env_city"
            if settings.weather_location_name:
                location["name"] = settings.weather_location_name
            return location
        if allow_network:
            geocoded = _geocode_city(settings.weather_city)
            if geocoded is not None:
                location = {
                    **geocoded,
                    "source": "env_city",
                    "resolved_at": db.now_iso(),
                }
                if settings.weather_location_name:
                    location["name"] = settings.weather_location_name
                cache = dict(cache) if isinstance(cache, dict) else {}
                cache[key] = location
                db.set_meta("environment_city_cache", cache)
                return location

    stored = db.get_meta("environment_location")
    if _valid_location(stored):
        if stored.get("source") == "user" or not allow_network:
            return stored
        age = _age_seconds(stored.get("resolved_at"))
        if not refresh and age is not None and age < IP_LOCATION_TTL_SECONDS:
            return stored
        ip_location = _ip_geolocate()
        if ip_location is not None:
            db.set_meta("environment_location", ip_location)
            return ip_location
        return stored

    if not allow_network:
        coords = _coords_from_latest_activity()
        if coords is None:
            return None
        lat, lon = coords
        location = {
            "latitude": lat,
            "longitude": lon,
            "name": settings.weather_location_name or f"{lat:.2f}°, {lon:.2f}°",
            "source": "activity",
            "timezone": "auto",
            "resolved_at": db.now_iso(),
        }
        db.set_meta("environment_location", location)
        return location

    ip_location = _ip_geolocate()
    if ip_location is not None:
        db.set_meta("environment_location", ip_location)
        return ip_location

    coords = _coords_from_latest_activity()
    if coords is None:
        return None
    lat, lon = coords
    name = settings.weather_location_name or f"{lat:.2f}°, {lon:.2f}°"
    if not settings.weather_location_name:
        resolved = _reverse_geocode(lat, lon)
        if resolved:
            name = resolved
    location = {
        "latitude": lat,
        "longitude": lon,
        "name": name,
        "source": "activity",
        "timezone": "auto",
        "resolved_at": db.now_iso(),
    }
    db.set_meta("environment_location", location)
    return location


def search_locations(query: str, limit: int = 6) -> list[dict[str, Any]]:
    """City search for the location picker (Open-Meteo geocoding, keyless)."""
    text = (query or "").strip()
    if not text:
        return []
    return _geocode_results(text, limit)


def set_user_location(latitude: float, longitude: float, name: str | None = None) -> dict[str, Any]:
    """Store an explicit location chosen by the user (overrides IP auto-detection)."""
    lat = float(latitude)
    lon = float(longitude)
    if not (-90 <= lat <= 90 and -180 <= lon <= 180):
        raise EnvironmentSyncError("Latitude must be -90…90 and longitude -180…180.", 400)
    label = (name or "").strip() or f"{lat:.2f}°, {lon:.2f}°"
    location = {
        "latitude": round(lat, 4),
        "longitude": round(lon, 4),
        "name": label,
        "source": "user",
        "timezone": "auto",
        "resolved_at": db.now_iso(),
    }
    db.set_meta("environment_location", location)
    db.clear_environment_daily()
    return location


def set_user_location_city(city: str) -> dict[str, Any]:
    """Resolve a city name via Open-Meteo geocoding and store it as the user's location."""
    text = (city or "").strip()
    if not text:
        raise EnvironmentSyncError("Enter a city name to search for.", 400)
    geocoded = _geocode_city(text)
    if geocoded is None:
        raise EnvironmentSyncError(f"Could not find a city named '{text}'. Try adding the country, e.g. 'Lahore, Pakistan'.", 404)
    return set_user_location(
        float(geocoded["latitude"]),
        float(geocoded["longitude"]),
        geocoded.get("name") or text,
    )


def reset_location() -> dict[str, Any] | None:
    """Forget the stored (auto or user) location and auto-detect again (IP first)."""
    db.set_meta("environment_location", None)
    db.clear_environment_daily()
    return resolve_location(allow_network=True, refresh=True)


# ---------------------------------------------------------------------------
# Open-Meteo fetching
# ---------------------------------------------------------------------------


def _parse_daily_weather(payload: dict[str, Any]) -> dict[str, dict[str, Any]]:
    daily = payload.get("daily") if isinstance(payload.get("daily"), dict) else None
    if not isinstance(daily, dict):
        return {}
    times = daily.get("time") if isinstance(daily.get("time"), list) else []

    def at(key: str, index: int) -> Any:
        values = daily.get(key)
        return values[index] if isinstance(values, list) and index < len(values) else None

    out: dict[str, dict[str, Any]] = {}
    for index, raw_day in enumerate(times):
        day = str(raw_day)[:10]
        if not day:
            continue
        out[day] = {
            "date": day,
            "temp_mean_c": _round_opt(at("temperature_2m_mean", index), 1),
            "temp_max_c": _round_opt(at("temperature_2m_max", index), 1),
            "temp_min_c": _round_opt(at("temperature_2m_min", index), 1),
            "apparent_temp_mean_c": _round_opt(at("apparent_temperature_mean", index), 1),
            "humidity_mean": _round_opt(at("relative_humidity_2m_mean", index), 1),
            "precip_mm": _round_opt(at("precipitation_sum", index), 1),
            "wind_max_kmh": _round_opt(at("wind_speed_10m_max", index), 1),
            "weather_code": int(at("weather_code", index)) if at("weather_code", index) is not None else None,
        }
    return out


def _fetch_daily_weather(lat: float, lon: float, start: date, end: date) -> dict[str, dict[str, Any]]:
    today = date.today()
    out: dict[str, dict[str, Any]] = {}

    recent_start = max(start, today - timedelta(days=89))
    recent_end = min(end, today + timedelta(days=1))
    if recent_start <= recent_end:
        payload = _http_get_json(
            FORECAST_URL,
            {
                "latitude": lat,
                "longitude": lon,
                "start_date": recent_start.isoformat(),
                "end_date": recent_end.isoformat(),
                "daily": DAILY_VARS,
                "timezone": "auto",
            },
            timeout=40.0,
        )
        out.update(_parse_daily_weather(payload))

    archive_end = min(end, today - timedelta(days=1), recent_start - timedelta(days=1))
    cursor = start
    while cursor <= archive_end:
        chunk_end = min(archive_end, cursor + timedelta(days=364))
        try:
            payload = _http_get_json(
                ARCHIVE_URL,
                {
                    "latitude": lat,
                    "longitude": lon,
                    "start_date": cursor.isoformat(),
                    "end_date": chunk_end.isoformat(),
                    "daily": DAILY_VARS,
                    "timezone": "auto",
                },
                timeout=40.0,
            )
            for day, values in _parse_daily_weather(payload).items():
                out.setdefault(day, values)
        except EnvironmentSyncError as exc:
            logger.warning("Open-Meteo archive weather failed for %s..%s: %s", cursor, chunk_end, exc)
        cursor = chunk_end + timedelta(days=1)
    return out


def _parse_hourly_weather(payload: dict[str, Any]) -> dict[str, dict[str, Any]]:
    hourly = payload.get("hourly") if isinstance(payload.get("hourly"), dict) else None
    if not isinstance(hourly, dict):
        return {}
    times = hourly.get("time") if isinstance(hourly.get("time"), list) else []

    def at(key: str, index: int) -> Any:
        values = hourly.get(key)
        return values[index] if isinstance(values, list) and index < len(values) else None

    out: dict[str, dict[str, Any]] = {}
    for index, raw_time in enumerate(times):
        key = str(raw_time)[:13]
        if not key:
            continue
        code = at("weather_code", index)
        out[key] = {
            "temperature_c": _round_opt(at("temperature_2m", index), 1),
            "apparent_temperature_c": _round_opt(at("apparent_temperature", index), 1),
            "humidity_pct": _round_opt(at("relative_humidity_2m", index), 1),
            "precipitation_mm": _round_opt(at("precipitation", index), 2),
            "wind_speed_kmh": _round_opt(at("wind_speed_10m", index), 1),
            "weather_code": int(code) if code is not None else None,
        }
    return out


def _fetch_hourly_weather(lat: float, lon: float, start: date, end: date) -> dict[str, dict[str, Any]]:
    """Hourly weather keyed by ``YYYY-MM-DDTHH`` (local wall-clock)."""
    today = date.today()
    out: dict[str, dict[str, Any]] = {}

    recent_start = max(start, today - timedelta(days=89))
    recent_end = min(end, today + timedelta(days=1))
    if recent_start <= recent_end:
        try:
            payload = _http_get_json(
                FORECAST_URL,
                {
                    "latitude": lat,
                    "longitude": lon,
                    "start_date": recent_start.isoformat(),
                    "end_date": recent_end.isoformat(),
                    "hourly": HOURLY_VARS,
                    "timezone": "auto",
                },
                timeout=40.0,
            )
            out.update(_parse_hourly_weather(payload))
        except EnvironmentSyncError as exc:
            logger.warning("Open-Meteo hourly weather failed for %s..%s: %s", recent_start, recent_end, exc)

    archive_end = min(end, today - timedelta(days=1), recent_start - timedelta(days=1))
    cursor = start
    while cursor <= archive_end:
        chunk_end = min(archive_end, cursor + timedelta(days=120))
        try:
            payload = _http_get_json(
                ARCHIVE_URL,
                {
                    "latitude": lat,
                    "longitude": lon,
                    "start_date": cursor.isoformat(),
                    "end_date": chunk_end.isoformat(),
                    "hourly": HOURLY_VARS,
                    "timezone": "auto",
                },
                timeout=40.0,
            )
            for key, values in _parse_hourly_weather(payload).items():
                out.setdefault(key, values)
        except EnvironmentSyncError as exc:
            logger.warning("Open-Meteo archive hourly failed for %s..%s: %s", cursor, chunk_end, exc)
        cursor = chunk_end + timedelta(days=1)
    return out


def _parse_air_hourly(payload: dict[str, Any]) -> dict[str, dict[str, Any]]:
    hourly = payload.get("hourly") if isinstance(payload.get("hourly"), dict) else None
    if not isinstance(hourly, dict):
        return {}
    times = hourly.get("time") if isinstance(hourly.get("time"), list) else []

    def at(key: str, index: int) -> Any:
        values = hourly.get(key)
        return values[index] if isinstance(values, list) and index < len(values) else None

    out: dict[str, dict[str, Any]] = {}
    for index, raw_time in enumerate(times):
        key = str(raw_time)[:13]
        if not key:
            continue
        record: dict[str, Any] = {}
        for source_key, dest_key in (
            ("pm2_5", "pm25"),
            ("pm10", "pm10"),
            ("european_aqi", "european_aqi"),
            ("us_aqi", "us_aqi"),
        ):
            value = _round_opt(at(source_key, index), 1)
            if value is not None:
                record[dest_key] = value
        pollen: dict[str, float] = {}
        for pollen_key in POLLEN_KEYS:
            value = _round_opt(at(pollen_key, index), 1)
            if value is not None:
                pollen[pollen_key] = value
        if pollen:
            record["pollen"] = pollen
        if record:
            out[key] = record
    return out


def _fetch_air_hourly(lat: float, lon: float, start: date, end: date) -> dict[str, dict[str, Any]]:
    out: dict[str, dict[str, Any]] = {}
    cursor = start
    while cursor <= end:
        chunk_end = min(end, cursor + timedelta(days=364))
        payload = _http_get_json(
            AIR_URL,
            {
                "latitude": lat,
                "longitude": lon,
                "start_date": cursor.isoformat(),
                "end_date": chunk_end.isoformat(),
                "hourly": AIR_HOURLY_VARS,
                "timezone": "auto",
            },
            timeout=45.0,
        )
        out.update(_parse_air_hourly(payload))
        cursor = chunk_end + timedelta(days=1)
    return out


def _aggregate_air_daily(hourly: dict[str, dict[str, Any]]) -> dict[str, dict[str, Any]]:
    per_day: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for key, record in hourly.items():
        day = key[:10]
        if day:
            per_day[day].append(record)

    out: dict[str, dict[str, Any]] = {}
    for day, records in per_day.items():
        def mean(key: str) -> float | None:
            values = [float(r[key]) for r in records if r.get(key) is not None]
            return round(sum(values) / len(values), 1) if values else None

        def maximum(key: str) -> float | None:
            values = [float(r[key]) for r in records if r.get(key) is not None]
            return round(max(values), 1) if values else None

        pollen_values: dict[str, list[float]] = defaultdict(list)
        for record in records:
            for species, value in (record.get("pollen") or {}).items():
                pollen_values[species].append(float(value))
        pollen = {
            species: round(sum(values) / len(values), 1)
            for species, values in pollen_values.items()
            if values
        }
        out[day] = {
            "date": day,
            "pm25": mean("pm25"),
            "pm10": mean("pm10"),
            "european_aqi": maximum("european_aqi"),
            "us_aqi": maximum("us_aqi"),
            "pollen_index": round(max(pollen.values()), 1) if pollen else None,
            "pollen": pollen or None,
        }
    return out


# ---------------------------------------------------------------------------
# Per-activity weather context + heat-adjusted pace
# ---------------------------------------------------------------------------


def heat_penalty_pct(apparent_c: float | None, temp_c: float | None = None) -> float | None:
    """First-order heat slowdown estimate (percent) from feels-like temperature."""
    feels = apparent_c if apparent_c is not None else temp_c
    if feels is None:
        return None
    if feels <= HEAT_NEUTRAL_C:
        return 0.0
    return round(min(MAX_HEAT_PENALTY_PCT, (feels - HEAT_NEUTRAL_C) * HEAT_PENALTY_PER_C), 1)


def _nearest_hour(mapping: dict[str, dict[str, Any]], start_time: str) -> dict[str, Any] | None:
    """Find the hourly record matching an activity's local start (or ±1 hour)."""
    if not start_time or len(start_time) < 13:
        return None
    base_key = start_time[:13]
    if base_key in mapping:
        return mapping[base_key]
    try:
        moment = datetime.strptime(start_time[:19], "%Y-%m-%dT%H:%M:%S")
    except ValueError:
        return None
    for delta in (timedelta(hours=-1), timedelta(hours=1)):
        key = (moment + delta).strftime("%Y-%m-%dT%H")
        if key in mapping:
            return mapping[key]
    return None


def _pace_for_activity(activity: dict[str, Any]) -> float | None:
    pace = _to_float(activity.get("avg_pace_sec_per_km"))
    if pace is not None and pace > 0:
        return pace
    distance = _to_float(activity.get("distance_m"))
    duration = _to_float(activity.get("duration_sec"))
    if distance and distance > 500 and duration and duration > 0:
        return duration / (distance / 1000.0)
    return None


def _activity_weather_context(
    activity: dict[str, Any],
    hourly_weather: dict[str, dict[str, Any]],
    hourly_air: dict[str, dict[str, Any]],
) -> dict[str, Any] | None:
    start_time = str(activity.get("start_time") or "")
    weather = _nearest_hour(hourly_weather, start_time)
    air = _nearest_hour(hourly_air, start_time)
    if weather is None and air is None:
        return None

    weather = weather or {}
    air = air or {}
    temp_c = weather.get("temperature_c")
    apparent_c = weather.get("apparent_temperature_c")
    code = weather.get("weather_code")
    condition = WEATHER_CODES.get(int(code)) if code is not None else None

    penalty: float | None = None
    adjusted_pace: float | None = None
    category = activity_category_key(activity.get("activity_type"))
    if category in PACE_SPORTS:
        penalty = heat_penalty_pct(apparent_c, temp_c)
        pace = _pace_for_activity(activity)
        if penalty is not None and pace and pace > 0:
            # Pace you would likely have run in ~12°C feels-like conditions.
            adjusted_pace = round(pace / (1.0 + penalty / 100.0), 1)

    pollen = air.get("pollen") if isinstance(air.get("pollen"), dict) else None
    pollen_index = round(max(pollen.values()), 1) if pollen else None

    return {
        "temperature_c": temp_c,
        "apparent_temperature_c": apparent_c,
        "humidity_pct": weather.get("humidity_pct"),
        "wind_speed_kmh": weather.get("wind_speed_kmh"),
        "precipitation_mm": weather.get("precipitation_mm"),
        "weather_code": int(code) if code is not None else None,
        "condition": condition,
        "pm25": air.get("pm25"),
        "pm10": air.get("pm10"),
        "us_aqi": air.get("us_aqi"),
        "european_aqi": air.get("european_aqi"),
        "pollen_index": pollen_index,
        "heat_penalty_pct": penalty,
        "adjusted_pace_sec_per_km": adjusted_pace,
        "fetched_at": db.now_iso(),
    }


def _sync_activity_weather(
    home_lat: float,
    home_lon: float,
    start: date,
    end: date,
    home_hourly_air: dict[str, dict[str, Any]],
    *,
    force: bool = False,
) -> int:
    """Weather context per activity, using each activity's own GPS start location.

    Activities are grouped by rounded coordinates (about 1 km) so a normal week at
    home needs just one weather + air-quality request, while sessions recorded in
    other cities (travel, races) get conditions for where they actually happened.
    """
    activities = [
        a
        for a in db.get_recent_activities(2000)
        if a.get("date") and str(a["date"])[:10] >= start.isoformat() and str(a["date"])[:10] <= end.isoformat()
    ]
    existing = db.get_all_activity_details()
    pending = [
        a
        for a in activities
        if force or not ((existing.get(str(a["activity_id"])) or {}).get("weather_synced_at"))
    ]
    if not pending:
        return 0

    groups: dict[tuple[float, float], list[dict[str, Any]]] = {}
    for activity in pending:
        coords = _activity_coords(activity)
        lat, lon = coords if coords is not None else (home_lat, home_lon)
        key = (round(lat, 2), round(lon, 2))
        groups.setdefault(key, []).append(activity)

    updated = 0
    for (group_lat, group_lon), group in groups.items():
        dates = sorted(str(a["date"])[:10] for a in group if a.get("date"))
        if not dates:
            continue
        try:
            group_start, group_end = date.fromisoformat(dates[0]), date.fromisoformat(dates[-1])
        except ValueError:
            continue
        hourly_weather = _fetch_hourly_weather(group_lat, group_lon, group_start, group_end)
        is_home = abs(group_lat - home_lat) < 0.02 and abs(group_lon - home_lon) < 0.02
        if is_home and home_hourly_air:
            hourly_air = home_hourly_air
        else:
            try:
                hourly_air = _fetch_air_hourly(group_lat, group_lon, group_start, group_end)
            except EnvironmentSyncError as exc:
                logger.warning("Activity air quality failed for %s,%s: %s", group_lat, group_lon, exc)
                hourly_air = {}
        for activity in group:
            context = _activity_weather_context(activity, hourly_weather, hourly_air)
            if context is None:
                continue
            db.upsert_activity_details(str(activity["activity_id"]), weather=context, weather_synced=True)
            updated += 1
    return updated


# ---------------------------------------------------------------------------
# Sync entrypoint
# ---------------------------------------------------------------------------


def sync_environment(
    start_date: str | None = None,
    end_date: str | None = None,
    days: int | None = None,
    *,
    force: bool = False,
    refresh_location: bool = False,
) -> dict[str, Any]:
    """Fetch Open-Meteo weather + air quality for a date range and activity conditions.

    Daily context uses the resolved home location (IP/geocoded/user/env);
    per-activity conditions use each activity's own GPS coordinates. Set
    ``refresh_location=True`` to re-detect the automatic IP location now.
    """
    location = resolve_location(allow_network=True, refresh=refresh_location)
    if location is None:
        raise EnvironmentSyncError(
            "No location available yet. Could not detect a location from your network connection or activities. "
            "Set WEATHER_CITY in .env, or choose a city in the app's Settings.",
            400,
        )
    today = date.today()
    if days is not None and int(days) > 0:
        end = today
        start = today - timedelta(days=min(int(days), 3650) - 1)
    else:
        try:
            end = date.fromisoformat(end_date) if end_date else today
            if start_date:
                start = date.fromisoformat(start_date)
            else:
                archive = db.get_archive_summary()
                candidates: list[date] = []
                if archive.get("first_date"):
                    candidates.append(date.fromisoformat(str(archive["first_date"])[:10]))
                if archive.get("first_activity"):
                    candidates.append(date.fromisoformat(str(archive["first_activity"])[:10]))
                start = min(candidates) if candidates else (end - timedelta(days=30))
        except ValueError as exc:
            raise EnvironmentSyncError("Dates must use YYYY-MM-DD.", 400) from exc
        if start > end:
            start, end = end, start
        if (end - start).days > 3650:
            start = end - timedelta(days=3650)

    lat, lon = float(location["latitude"]), float(location["longitude"])
    warnings: list[str] = []
    weather_daily: dict[str, dict[str, Any]] = {}
    air_daily: dict[str, dict[str, Any]] = {}
    hourly_air: dict[str, dict[str, Any]] = {}

    try:
        weather_daily = _fetch_daily_weather(lat, lon, start, end)
        if not weather_daily:
            warnings.append("No daily weather was returned for this range.")
    except EnvironmentSyncError as exc:
        warnings.append(f"Weather: {exc}")

    try:
        hourly_air = _fetch_air_hourly(lat, lon, start, end)
        air_daily = _aggregate_air_daily(hourly_air)
    except EnvironmentSyncError as exc:
        warnings.append(f"Air quality: {exc}")

    if not weather_daily and not air_daily:
        raise EnvironmentSyncError(
            "Open-Meteo could not be reached for weather or air quality. " + " ".join(warnings),
            502,
        )

    # A location change (auto IP moved, env override, user pick) must not leave
    # rows from the previous place mixed into the same daily series.
    latest_existing = db.get_environment_daily(1)
    previous_name = latest_existing[-1].get("location_name") if latest_existing else None
    if previous_name and location.get("name") and previous_name != location["name"]:
        db.clear_environment_daily()

    merged: dict[str, dict[str, Any]] = {}
    for day, values in weather_daily.items():
        row = merged.setdefault(day, {"date": day, "location_name": location.get("name")})
        row.update(values)
    for day, values in air_daily.items():
        row = merged.setdefault(day, {"date": day, "location_name": location.get("name")})
        row.update(values)

    days_written = db.upsert_environment_daily(
        [{"date": day, **{k: v for k, v in row.items() if k != "date"}} for day, row in merged.items()]
    )

    activities_updated = 0
    try:
        activities_updated = _sync_activity_weather(lat, lon, start, end, hourly_air, force=force)
    except EnvironmentSyncError as exc:
        warnings.append(f"Activity weather: {exc}")

    coverage = db.get_environment_coverage()
    return {
        "days_synced": days_written,
        "first_date": coverage.get("first_date"),
        "last_date": coverage.get("last_date"),
        "activities_updated": activities_updated,
        "location": location,
        "pollen_available": any(row.get("pollen_index") is not None for row in merged.values()),
        "warnings": warnings,
        "synced_at": db.now_iso(),
    }


# ---------------------------------------------------------------------------
# Read helpers for the app + AI
# ---------------------------------------------------------------------------

_VITAL_KEYS_FOR_JOIN: tuple[str, ...] = (
    "stress_avg",
    "resting_hr",
    "sleep_score",
    "hrv_last_night_avg",
    "training_readiness",
    "steps",
)

_ENV_DAY_KEYS: tuple[str, ...] = (
    "date",
    "temp_mean_c",
    "temp_max_c",
    "temp_min_c",
    "apparent_temp_mean_c",
    "humidity_mean",
    "precip_mm",
    "wind_max_kmh",
    "weather_code",
    "pm25",
    "pm10",
    "european_aqi",
    "us_aqi",
    "pollen_index",
)

# (id, title, env_key, env_label, env_phrase, health_key, health_label, unit, min_n)
_CORRELATION_SPECS: tuple[tuple[str, str, str, str, str, str, str, str, int], ...] = (
    ("pm25_stress", "PM2.5 & Stress", "pm25", "PM2.5 (µg/m³)", "PM2.5", "stress_avg", "Stress", "pts", 8),
    ("us_aqi_stress", "Air Quality & Stress", "us_aqi", "US AQI", "US AQI", "stress_avg", "Stress", "pts", 8),
    ("pm25_rhr", "PM2.5 & Resting HR", "pm25", "PM2.5 (µg/m³)", "PM2.5", "resting_hr", "Resting HR", "bpm", 8),
    ("pm25_sleep", "PM2.5 & Sleep Score", "pm25", "PM2.5 (µg/m³)", "PM2.5", "sleep_score", "Sleep score", "pts", 8),
    ("temp_rhr", "Max Temp & Resting HR", "temp_max_c", "Max temp (°C)", "max temperature", "resting_hr", "Resting HR", "bpm", 8),
    ("temp_sleep", "Max Temp & Sleep Score", "temp_max_c", "Max temp (°C)", "max temperature", "sleep_score", "Sleep score", "pts", 8),
    ("temp_hrv", "Max Temp & HRV", "temp_max_c", "Max temp (°C)", "max temperature", "hrv_last_night_avg", "HRV", "ms", 8),
    ("pollen_stress", "Pollen & Stress", "pollen_index", "Pollen index", "pollen", "stress_avg", "Stress", "pts", 6),
    ("pollen_rhr", "Pollen & Resting HR", "pollen_index", "Pollen index", "pollen", "resting_hr", "Resting HR", "bpm", 6),
    ("pollen_sleep", "Pollen & Sleep Score", "pollen_index", "Pollen index", "pollen", "sleep_score", "Sleep score", "pts", 6),
)


def _pearson(pairs: list[tuple[float, float]]) -> float | None:
    n = len(pairs)
    if n < 3:
        return None
    xs = [p[0] for p in pairs]
    ys = [p[1] for p in pairs]
    mean_x = sum(xs) / n
    mean_y = sum(ys) / n
    sxx = sum((x - mean_x) ** 2 for x in xs)
    syy = sum((y - mean_y) ** 2 for y in ys)
    if sxx <= 1e-12 or syy <= 1e-12:
        return None
    sxy = sum((x - mean_x) * (y - mean_y) for x, y in pairs)
    return max(-1.0, min(1.0, sxy / math.sqrt(sxx * syy)))


def _strength_label(r: float) -> str:
    magnitude = abs(r)
    if magnitude >= 0.5:
        return "Strong"
    if magnitude >= 0.3:
        return "Moderate"
    if magnitude >= 0.15:
        return "Weak"
    return "Negligible"


def _correlations(day_rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
    results: list[dict[str, Any]] = []
    for cid, title, env_key, env_label, env_phrase, health_key, health_label, unit, min_n in _CORRELATION_SPECS:
        pairs: list[tuple[float, float]] = []
        env_values: list[float] = []
        for row in day_rows:
            env_value = _to_float(row.get(env_key))
            health_value = _to_float(row.get(health_key))
            if env_value is None or health_value is None:
                continue
            pairs.append((env_value, health_value))
            env_values.append(env_value)
        if len(pairs) < min_n:
            continue
        r = _pearson(pairs)
        if r is None:
            continue
        median = statistics.median(env_values)
        high = [health for env_value, health in pairs if env_value >= median]
        low = [health for env_value, health in pairs if env_value < median]
        high_avg = round(sum(high) / len(high), 1) if high else None
        low_avg = round(sum(low) / len(low), 1) if low else None
        high_env = [env_value for env_value, _ in pairs if env_value >= median]
        low_env = [env_value for env_value, _ in pairs if env_value < median]
        high_env_avg = round(sum(high_env) / len(high_env), 1) if high_env else None
        low_env_avg = round(sum(low_env) / len(low_env), 1) if low_env else None
        diff = (high_avg - low_avg) if (high_avg is not None and low_avg is not None) else None
        if diff is None:
            text = f"{health_label} vs {env_phrase}: not enough complete days."
        elif abs(diff) < 0.05:
            text = f"No clear difference in {health_label} between days with higher {env_phrase} and lower days."
        else:
            direction = "higher" if diff > 0 else "lower"
            text = (
                f"On days with higher {env_phrase}, {health_label} averages "
                f"{high_avg:.1f} vs {low_avg:.1f} {unit} on lower days ({direction} by {abs(diff):.1f})."
            )
        results.append(
            {
                "id": cid,
                "title": title,
                "env_key": env_key,
                "env_label": env_label,
                "health_key": health_key,
                "health_label": health_label,
                "r": round(r, 2),
                "n": len(pairs),
                "strength": _strength_label(r),
                "high_avg": high_avg,
                "low_avg": low_avg,
                "high_env_avg": high_env_avg,
                "low_env_avg": low_env_avg,
                "text": text,
            }
        )
    results.sort(key=lambda item: abs(item.get("r") or 0.0), reverse=True)
    return results


def _activity_weather_rows(limit: int = 20) -> list[dict[str, Any]]:
    activities = db.get_recent_activities(2000)
    details = db.get_all_activity_details()
    rows: list[dict[str, Any]] = []
    for activity in activities:
        detail = details.get(str(activity["activity_id"])) or {}
        weather = detail.get("weather")
        if not isinstance(weather, dict):
            continue
        rows.append(
            {
                "activity_id": activity["activity_id"],
                "name": activity.get("name"),
                "date": activity.get("date"),
                "activity_type": activity.get("activity_type"),
                "category_key": activity_category_key(activity.get("activity_type")),
                "distance_m": activity.get("distance_m"),
                "duration_sec": activity.get("duration_sec"),
                "avg_pace_sec_per_km": activity.get("avg_pace_sec_per_km"),
                "weather": weather,
            }
        )
        if len(rows) >= limit:
            break
    return rows


def get_environment(days: int = 400) -> dict[str, Any]:
    """Environment context for the app: daily rows joined with vitals + correlations."""
    coverage = db.get_environment_coverage()
    env_rows = db.get_environment_daily(days)
    vitals_by_day = {str(row["date"]): row for row in db.get_daily_vitals(0)}

    day_rows: list[dict[str, Any]] = []
    for env in env_rows:
        day = env["date"]
        vitals = vitals_by_day.get(day) or {}
        row = {key: env.get(key) for key in _ENV_DAY_KEYS}
        row["pollen"] = env.get("pollen")
        for key in _VITAL_KEYS_FOR_JOIN:
            row[key] = vitals.get(key)
        day_rows.append(row)

    pollen_available = any(row.get("pollen_index") is not None for row in day_rows)
    latest = None
    if day_rows:
        today_iso = db.today_str()
        latest = next((row for row in reversed(day_rows) if row["date"] == today_iso), day_rows[-1])

    return {
        "location": resolve_location(allow_network=False),
        "latest": latest,
        "days": day_rows,
        "correlations": _correlations(day_rows),
        "pollen_available": pollen_available,
        "pollen_note": None if pollen_available else POLLEN_UNAVAILABLE_NOTE,
        "activity_weather": _activity_weather_rows(20),
        "coverage": coverage,
    }
