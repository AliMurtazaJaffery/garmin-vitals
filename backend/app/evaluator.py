"""Pluggable LLM evaluation for Garmin Vitals.

Public entrypoint: ``evaluate_vitals(days: int) -> dict``.

It gathers a compact JSON snapshot of the full server archive (or the last
``days`` days / explicit date range) — columnar daily vitals, every activity in
the window, notes, body composition, personal records, race predictions,
interval averages and archive totals — asks the configured provider for strict
JSON, saves the result in the ``evaluations`` table and returns the saved row.

Supported ``LLM_PROVIDER`` values: ``opencode-go`` (default — uses the
OpenCode Go key/model saved via the app), ``ollama``, ``gemini``,
``openai`` and ``anthropic``.
All network calls use ``httpx`` directly — no heavy provider SDKs.
"""

from __future__ import annotations

import json
import logging
import re
from datetime import date, timedelta
from typing import Any

import httpx

from . import db
from .config import get_settings

logger = logging.getLogger("garmin_vitals.evaluator")

SYSTEM_PROMPT = """You are Garmin Vitals, a grounded recovery and energy assistant for one person.
You interpret wearable health data (HRV, resting heart rate, Body Battery, sleep, stress, steps, activities, notes) and help the user decide how hard to push today.

Rules:
- Use ONLY the data in the JSON payload. Never invent numbers, activities, or notes.
- Always cite specific numbers, dates, or trends from the payload in your summary, observations, and recommendations.
- You are NOT a medical professional: never diagnose or treat medical conditions. If something looks concerning, suggest rest and, if it persists, consulting a qualified clinician.
- "readiness_label" must be exactly one of: "Push", "Steady", "Recover".
  - Push: recovery markers are strong and/or trending positively.
  - Steady: recovery markers are average or mixed.
  - Recover: recovery markers are clearly suppressed or trending down (low HRV, rising resting HR, poor sleep, low Body Battery, high stress).
- "summary": 2-3 sentences giving the overall picture and the most important numbers.
- "observations": 3-5 short bullets (each under ~18 words) naming concrete trends and numbers from the data.
- "recommendations": 2-4 short, actionable bullets covering focus/work and training/recovery.
- Check data_window (start_date, end_date, days_recorded, label) to know what period the snapshot covers; the payload may be your entire archive or a user-requested date range.
- daily_vitals is columnar: dates is the ordered list of days, and every array in columns aligns with dates by index. null means that metric was not recorded that day (never treat null as zero). stats gives per-column count/average/min/max/first/last.
- naps lists individual recorded daytime naps in the window (start/end local times, duration_min, source, feedback). nap_count / nap_total_sec in daily_vitals are per-day aggregates. Naps are separate from overnight sleep — Garmin's sleep duration/score/stages exclude naps, so don't merge them when quoting overnight sleep.
- activities lists every session in the window; notes are for the window. body_composition, personal_records, race_predictions, averages_by_interval and archive_totals are all-time context — use them when relevant to recovery, training or weight questions.

Return ONLY a valid JSON object (no markdown, no code fences) matching exactly this schema:
{"readiness_label": "Push | Steady | Recover", "summary": "...", "observations": ["..."], "recommendations": ["..."]}"""


class EvaluatorError(RuntimeError):
    """Raised when the configured LLM provider is misconfigured or unreachable."""

    def __init__(self, message: str, status_code: int = 502) -> None:
        super().__init__(message)
        self.status_code = status_code


# ---------------------------------------------------------------------------
# Payload
# ---------------------------------------------------------------------------

_ALL_DAILY_COLUMNS: tuple[str, ...] = tuple(k for k in db.DAILY_VITALS_FIELDS if k != "raw_json")

_ACTIVITY_SUMMARY_FIELDS = (
    "activity_id",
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
)


def _is_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def _compact_number(value: Any) -> Any:
    if not _is_number(value):
        return value
    number = float(value)
    if number != number or number in (float("inf"), float("-inf")):
        return None
    rounded = round(number, 2)
    if abs(rounded - round(rounded)) < 1e-9:
        return int(round(rounded))
    return rounded


def _compact_dict(data: dict[str, Any], keys: tuple[str, ...]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for key in keys:
        value = data.get(key)
        if value is None:
            continue
        out[key] = _compact_number(value) if not isinstance(value, str) else value
    return out


def _resolve_daily_window(
    rows: list[dict[str, Any]],
    days: int | None,
    start_date: str | None,
    end_date: str | None,
) -> tuple[list[dict[str, Any]], str | None, str | None, str]:
    """Slice daily rows by explicit dates, trailing days (anchored to latest data), or all."""
    if not rows:
        if start_date or end_date:
            return [], start_date, end_date, "selected range (no data)"
        return [], None, None, "entire archive (no data)"
    all_start = str(rows[0]["date"])
    all_end = str(rows[-1]["date"])

    if start_date or end_date:
        start = start_date or all_start
        end = end_date or all_end
        selected = [row for row in rows if start <= str(row["date"]) <= end]
        if start == end:
            label = f"on {start}"
        else:
            label = f"{start} to {end}"
        return selected, start, end, label

    requested = int(days or 0)
    if requested <= 0 or requested >= 3650:
        return rows, all_start, all_end, "entire archive"

    end_day = date.fromisoformat(all_end)
    start_iso = (end_day - timedelta(days=requested - 1)).isoformat()
    selected = [row for row in rows if str(row["date"]) >= start_iso]
    label = f"last {requested} days ({start_iso} to {all_end})"
    return selected, start_iso, all_end, label


def _columnar_daily(rows: list[dict[str, Any]]) -> dict[str, Any]:
    """Efficient columnar encoding: dates + aligned column arrays + compact stats."""
    if not rows:
        return {"dates": [], "columns": {}, "stats": {}}
    dates = [str(row["date"]) for row in rows]
    columns: dict[str, list[Any]] = {}
    stats: dict[str, dict[str, Any]] = {}
    for key in _ALL_DAILY_COLUMNS:
        values: list[Any] = []
        has_value = False
        for row in rows:
            value = row.get(key)
            if value is not None:
                value = _compact_number(value) if not isinstance(value, str) else value
                has_value = True
            values.append(value)
        if not has_value:
            continue
        columns[key] = values
        numbers = [v for v in values if _is_number(v)]
        if numbers:
            first = next((v for v in values if _is_number(v)), None)
            last = next((v for v in reversed(values) if _is_number(v)), None)
            stats[key] = {
                "n": len(numbers),
                "avg": _compact_number(sum(numbers) / len(numbers)),
                "min": _compact_number(min(numbers)),
                "max": _compact_number(max(numbers)),
                "first": _compact_number(first),
                "last": _compact_number(last),
            }
    return {"dates": dates, "columns": columns, "stats": stats}


def _compact_activity(row: dict[str, Any]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    if row.get("date"):
        out["date"] = str(row["date"])[:10]
    if row.get("activity_type"):
        out["type"] = str(row["activity_type"])
    if row.get("name"):
        out["name"] = str(row["name"])
    duration = row.get("duration_sec")
    if _is_number(duration) and duration > 0:
        out["duration_min"] = _compact_number(float(duration) / 60.0)
    distance = row.get("distance_m")
    if _is_number(distance) and distance > 0:
        out["distance_km"] = _compact_number(float(distance) / 1000.0)
    for src, dst in (
        ("avg_hr", "avg_hr"),
        ("max_hr", "max_hr"),
        ("calories", "calories"),
        ("elevation_gain_m", "elevation_m"),
    ):
        value = row.get(src)
        if value is not None:
            out[dst] = _compact_number(value)
    pace = row.get("avg_pace_sec_per_km")
    if _is_number(pace) and pace > 0:
        out["pace_sec_per_km"] = _compact_number(pace)
    return out


def _activity_summary(activities: list[dict[str, Any]]) -> list[dict[str, Any]]:
    grouped: dict[str, list[dict[str, Any]]] = {}
    for row in activities:
        key = str(row.get("activity_type") or "other")
        grouped.setdefault(key, []).append(row)
    result: list[dict[str, Any]] = []
    for key, rows in sorted(grouped.items(), key=lambda item: (-len(item[1]), item[0])):
        distances = [float(r["distance_m"]) for r in rows if _is_number(r.get("distance_m"))]
        durations = [float(r["duration_sec"]) for r in rows if _is_number(r.get("duration_sec"))]
        calories = [float(r["calories"]) for r in rows if _is_number(r.get("calories"))]
        hrs = [float(r["avg_hr"]) for r in rows if _is_number(r.get("avg_hr"))]
        result.append(
            {
                "type": key,
                "sessions": len(rows),
                "distance_km": _compact_number(sum(distances) / 1000.0),
                "duration_min": _compact_number(sum(durations) / 60.0),
                "calories": _compact_number(sum(calories)),
                "avg_hr": _compact_number(sum(hrs) / len(hrs)) if hrs else None,
            }
        )
    return result


def _compact_body_composition() -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    for row in db.get_body_composition():
        item: dict[str, Any] = {}
        for key in (
            "calendar_date",
            "weight_kg",
            "bmi",
            "body_fat_pct",
            "body_water_pct",
            "bone_mass_kg",
            "muscle_mass_kg",
            "visceral_fat",
            "metabolic_age",
            "source",
        ):
            value = row.get(key)
            if value is not None:
                item["date" if key == "calendar_date" else key] = _compact_number(value) if not isinstance(value, str) else value
        if item:
            records.append(item)
    return records


def _compact_personal_records() -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    for row in db.get_personal_records():
        item: dict[str, Any] = {}
        if row.get("label"):
            item["record"] = row["label"]
        if row.get("value") is not None:
            item["value"] = _compact_number(row["value"])
        if row.get("unit"):
            item["unit"] = row["unit"]
        if row.get("achieved_at"):
            item["achieved"] = str(row["achieved_at"])[:10]
        if row.get("activity_name"):
            item["activity"] = row["activity_name"]
        records.append(item)
    return records


def _compact_naps(start: str | None = None, end: str | None = None) -> list[dict[str, Any]]:
    """Compact individual nap records for the AI context (window-scoped)."""
    records: list[dict[str, Any]] = []
    for row in db.get_naps_for_range(start, end):
        day = str(row.get("calendar_date") or "")[:10]
        item: dict[str, Any] = {"date": day}
        start_local = row.get("start_local") or row.get("start_gmt")
        end_local = row.get("end_local") or row.get("end_gmt")
        if start_local:
            item["start"] = str(start_local)
        if end_local:
            item["end"] = str(end_local)
        duration = row.get("duration_sec")
        if _is_number(duration) and duration > 0:
            item["duration_min"] = _compact_number(float(duration) / 60.0)
        if row.get("source_label"):
            item["source"] = row["source_label"]
        if row.get("feedback"):
            item["feedback"] = row["feedback"]
        records.append(item)
        if len(records) >= 400:
            break
    return records


def _compact_race_predictions() -> dict[str, Any] | None:
    raw = db.get_meta("race_predictions")
    if not isinstance(raw, dict):
        return None
    return {
        "date": raw.get("calendarDate"),
        "5k_sec": raw.get("time5K"),
        "10k_sec": raw.get("time10K"),
        "half_marathon_sec": raw.get("timeHalfMarathon"),
        "marathon_sec": raw.get("timeMarathon"),
    }


def _compact_averages() -> list[dict[str, Any]]:
    keys = (
        "label",
        "days",
        "nights",
        "avg_sleep_duration_sec",
        "avg_sleep_score",
        "avg_deep_sec",
        "avg_rem_sec",
        "avg_awake_sec",
        "avg_sleep_need_min",
        "nap_days",
        "avg_nap_count",
        "avg_nap_duration_sec",
        "total_naps",
        "total_nap_sec",
        "total_sleep_days",
        "avg_total_sleep_sec",
        "avg_total_night_sleep_sec",
        "avg_total_nap_sec",
        "total_night_sleep_sec",
        "total_sleep_sec",
        "total_sleep_need_sec",
        "avg_hrv_last_night",
        "avg_resting_hr",
        "avg_stress",
        "avg_body_battery",
        "avg_steps",
        "avg_calories_active",
        "avg_training_readiness",
        "avg_respiration",
        "avg_vo2_max",
    )
    intervals: list[dict[str, Any]] = []
    for interval in db.get_interval_averages().get("intervals", []):
        item: dict[str, Any] = {}
        for key in keys:
            value = interval.get(key)
            if value is not None:
                item[key] = _compact_number(value) if not isinstance(value, str) else value
        intervals.append(item)
    return intervals


def build_health_payload(
    days: int = 14,
    start_date: str | None = None,
    end_date: str | None = None,
) -> dict[str, Any]:
    """Compact, complete snapshot of the server archive for the LLM.

    Daily vitals are encoded columnar (dates + aligned column arrays + per-column
    stats) so years of data stay compact. All activities in the window, notes in
    the window, body composition, personal records, race predictions, interval
    averages and all-time archive totals are included in compact form.
    """
    all_rows = db.get_daily_vitals(0)
    rows, window_start, window_end, window_label = _resolve_daily_window(
        all_rows, days, start_date, end_date
    )
    if window_start is None and all_rows:
        window_start = str(all_rows[0]["date"])
    if window_end is None and all_rows:
        window_end = str(all_rows[-1]["date"])
    if window_start is None:
        window_start = start_date or db.today_str()
    if window_end is None:
        window_end = end_date or db.today_str()

    all_activities = db.get_recent_activities(2000)  # newest first
    window_activities = [
        row
        for row in all_activities
        if str(row.get("date") or "")[:10] >= window_start
        and str(row.get("date") or "")[:10] <= window_end
    ]
    activities_payload = [_compact_activity(row) for row in reversed(window_activities)]

    all_notes = db.get_notes(days=3650, limit=200)
    window_notes = []
    for note in all_notes:
        note_day = str(note.get("date") or "")[:10]
        if note_day < window_start or note_day > window_end:
            continue
        item: dict[str, Any] = {"date": note_day}
        if note.get("source"):
            item["source"] = note["source"]
        if note.get("mood") is not None:
            item["mood"] = note["mood"]
        if note.get("energy") is not None:
            item["energy"] = note["energy"]
        item["text"] = str(note.get("text") or "")[:600]
        window_notes.append(item)
        if len(window_notes) >= 50:
            break

    try:
        archive = db.get_archive_summary()
    except Exception:  # pragma: no cover - defensive
        archive = {}

    return {
        "today": db.today_str(),
        "data_window": {
            "start_date": window_start,
            "end_date": window_end,
            "days_recorded": len(rows),
            "requested_days": int(days or 0),
            "label": window_label,
        },
        "daily_vitals": _columnar_daily(rows),
        "naps": _compact_naps(window_start, window_end),
        "activities": activities_payload,
        "activity_summary": _activity_summary(window_activities),
        "notes": window_notes,
        "body_composition": _compact_body_composition(),
        "personal_records": _compact_personal_records(),
        "race_predictions": _compact_race_predictions(),
        "averages_by_interval": _compact_averages(),
        "archive_totals": archive,
    }


def _user_prompt(payload: dict[str, Any], days: int) -> str:
    payload_json = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    window = payload.get("data_window") if isinstance(payload, dict) else {}
    label = window.get("label") if isinstance(window, dict) else None
    period = label or (f"the last {days} days" if days else "the entire archive")
    return (
        f"Evaluate my recovery and energy for {period} using only this JSON payload.\n"
        "Reminder: daily_vitals is columnar — dates[i] corresponds to columns[*][i]; null means not recorded. "
        "naps lists individual daytime naps inside the window and does not overlap overnight sleep metrics. "
        "activities, notes and daily_vitals cover the data_window; body_composition, personal_records, "
        "race_predictions, averages_by_interval and archive_totals are all-time context.\n"
        f"Payload:\n{payload_json}"
    )


# ---------------------------------------------------------------------------
# HTTP helper + providers
# ---------------------------------------------------------------------------


def _post_json(
    url: str,
    payload: dict[str, Any],
    *,
    headers: dict[str, str] | None = None,
    timeout: float = 90.0,
) -> dict[str, Any]:
    try:
        response = httpx.post(url, json=payload, headers=headers, timeout=timeout)
    except httpx.TimeoutException as exc:
        raise EvaluatorError(f"LLM request to {url} timed out after {timeout:.0f}s.") from exc
    except httpx.HTTPError as exc:
        raise EvaluatorError(f"Could not reach LLM provider at {url}: {exc}") from exc

    if response.status_code >= 400:
        snippet = response.text.strip().replace("\n", " ")[:300]
        raise EvaluatorError(f"LLM provider returned HTTP {response.status_code}: {snippet}")

    try:
        data = response.json()
    except ValueError as exc:
        raise EvaluatorError("LLM provider returned a non-JSON HTTP response.") from exc
    if not isinstance(data, dict):
        raise EvaluatorError("LLM provider returned an unexpected response shape.")
    return data


def _call_opencode_go(system_prompt: str, user_prompt: str) -> tuple[str, str]:
    from . import chat as chat_module

    try:
        return chat_module.complete_text(system_prompt, user_prompt)
    except chat_module.ChatError as exc:
        raise EvaluatorError(str(exc), exc.status_code) from exc


def _call_ollama(system_prompt: str, user_prompt: str) -> tuple[str, str]:
    settings = get_settings()
    model = settings.ollama_model
    url = f"{settings.ollama_base_url}/api/chat"
    body = {
        "model": model,
        "stream": False,
        "format": "json",
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ],
        "options": {"temperature": 0.3},
    }
    try:
        data = _post_json(url, body, timeout=180.0)
    except EvaluatorError as exc:
        raise EvaluatorError(
            f"{exc} — is Ollama running at {settings.ollama_base_url} with model '{model}'? "
            "Start it with `ollama serve`, or use another provider (the default is opencode-go in .env)."
        ) from exc
    message = data.get("message") if isinstance(data.get("message"), dict) else {}
    text = message.get("content") or data.get("response") or ""
    if not str(text).strip():
        raise EvaluatorError("Ollama returned an empty response.")
    return str(text), model


def _call_gemini(system_prompt: str, user_prompt: str) -> tuple[str, str]:
    settings = get_settings()
    if not settings.gemini_api_key:
        raise EvaluatorError(
            "GEMINI_API_KEY is not set. Add it to .env or switch LLM_PROVIDER to opencode-go/ollama.",
            400,
        )
    model = settings.gemini_model
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
    body = {
        "system_instruction": {"parts": [{"text": system_prompt}]},
        "contents": [{"role": "user", "parts": [{"text": user_prompt}]}],
        "generationConfig": {"responseMimeType": "application/json", "temperature": 0.3},
    }
    data = _post_json(url, body, headers={"x-goog-api-key": settings.gemini_api_key}, timeout=90.0)
    candidates = data.get("candidates") if isinstance(data.get("candidates"), list) else []
    parts: list[str] = []
    if candidates and isinstance(candidates[0], dict):
        content = candidates[0].get("content") or {}
        for part in content.get("parts") or []:
            if isinstance(part, dict) and isinstance(part.get("text"), str):
                parts.append(part["text"])
    text = "".join(parts).strip()
    if not text:
        raise EvaluatorError("Gemini returned an empty response (the prompt may have been blocked).")
    return text, model


def _call_openai(system_prompt: str, user_prompt: str) -> tuple[str, str]:
    settings = get_settings()
    if not settings.openai_api_key:
        raise EvaluatorError(
            "OPENAI_API_KEY is not set. Add it to .env or switch LLM_PROVIDER to opencode-go/ollama.",
            400,
        )
    model = settings.openai_model
    body = {
        "model": model,
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ],
        "response_format": {"type": "json_object"},
        "temperature": 0.3,
    }
    data = _post_json(
        "https://api.openai.com/v1/chat/completions",
        body,
        headers={"Authorization": f"Bearer {settings.openai_api_key}"},
        timeout=90.0,
    )
    choices = data.get("choices") if isinstance(data.get("choices"), list) else []
    text = ""
    if choices and isinstance(choices[0], dict):
        message = choices[0].get("message") or {}
        text = message.get("content") or ""
    if not str(text).strip():
        raise EvaluatorError("OpenAI returned an empty response.")
    return str(text), model


def _call_anthropic(system_prompt: str, user_prompt: str) -> tuple[str, str]:
    settings = get_settings()
    if not settings.anthropic_api_key:
        raise EvaluatorError(
            "ANTHROPIC_API_KEY is not set. Add it to .env or switch LLM_PROVIDER to opencode-go/ollama.",
            400,
        )
    model = settings.anthropic_model
    body = {
        "model": model,
        "max_tokens": 1024,
        "temperature": 0.3,
        "system": system_prompt,
        "messages": [
            {"role": "user", "content": user_prompt + "\n\nRespond with only the JSON object."}
        ],
    }
    data = _post_json(
        "https://api.anthropic.com/v1/messages",
        body,
        headers={
            "x-api-key": settings.anthropic_api_key,
            "anthropic-version": "2023-06-01",
            "content-type": "application/json",
        },
        timeout=90.0,
    )
    blocks = data.get("content") if isinstance(data.get("content"), list) else []
    text = "".join(
        block.get("text", "")
        for block in blocks
        if isinstance(block, dict) and block.get("type") == "text"
    ).strip()
    if not text:
        raise EvaluatorError("Anthropic returned an empty response.")
    return text, model


# ---------------------------------------------------------------------------
# JSON extraction / normalization
# ---------------------------------------------------------------------------

_FENCE_RE = re.compile(r"```(?:json)?\s*(.*?)```", re.DOTALL | re.IGNORECASE)


def _repair_json(candidate: str) -> str | None:
    """Best-effort repair for near-valid model JSON.

    Fixes trailing commas and unbalanced/mismatched closing brackets outside
    string literals (e.g. a model forgetting the final ``]`` before ``}``).
    """
    text = candidate.strip()
    if not text:
        return None
    text = re.sub(r",\s*([}\]])", r"\1", text)
    out: list[str] = []
    stack: list[str] = []
    in_string = False
    escape = False
    for ch in text:
        if in_string:
            out.append(ch)
            if escape:
                escape = False
            elif ch == "\\":
                escape = True
            elif ch == '"':
                in_string = False
            continue
        if ch == '"':
            in_string = True
            out.append(ch)
            continue
        if ch in "{[":
            stack.append("}" if ch == "{" else "]")
            out.append(ch)
            continue
        if ch in "}]":
            if stack and stack[-1] != ch:
                if ch in stack:
                    while stack and stack[-1] != ch:
                        out.append(stack.pop())
                else:
                    continue
            if stack and stack[-1] == ch:
                stack.pop()
                out.append(ch)
            continue
        out.append(ch)
    if in_string:
        out.append('"')
    while stack:
        out.append(stack.pop())
    repaired = "".join(out)
    return repaired if repaired != candidate.strip() else None


def _extract_json(raw_text: str) -> dict[str, Any] | None:
    """Parse a JSON object from raw LLM text, tolerating code fences and minor JSON slips."""
    if not raw_text:
        return None
    text = raw_text.strip()
    candidates: list[str] = []

    fence = _FENCE_RE.search(text)
    if fence:
        candidates.append(fence.group(1).strip())
    candidates.append(text)

    start, end = text.find("{"), text.rfind("}")
    if start != -1 and end > start:
        candidates.append(text[start : end + 1])

    for candidate in candidates:
        for attempt in (candidate, _repair_json(candidate)):
            if not attempt:
                continue
            try:
                parsed = json.loads(attempt)
            except (TypeError, ValueError):
                continue
            if isinstance(parsed, dict):
                return parsed
    return None


def _normalize_label(value: Any) -> str:
    text = str(value or "").strip().lower()
    if "push" in text:
        return "Push"
    if "recover" in text:
        return "Recover"
    if "steady" in text:
        return "Steady"
    return "Steady"


def _as_bullets(value: Any, limit: int = 8) -> list[str]:
    if value is None:
        return []
    if isinstance(value, str):
        items = [line.strip(" -•*\t") for line in value.splitlines() if line.strip(" -•*\t")]
    elif isinstance(value, list):
        items = []
        for item in value:
            if isinstance(item, str) and item.strip():
                items.append(item.strip())
            elif item is not None:
                items.append(str(item))
    else:
        items = [str(value)]
    return items[:limit]


def _normalize_evaluation(parsed: dict[str, Any] | None, raw_text: str) -> dict[str, Any]:
    """Shape provider output into the contract; fall back cleanly on bad JSON."""
    raw = (raw_text or "").strip()
    if not isinstance(parsed, dict):
        # Graceful fallback: keep the raw text as the summary.
        return {
            "readiness_label": "Steady",
            "summary": raw[:4000] if raw else "The model returned an empty response.",
            "observations": [],
            "recommendations": [],
        }

    summary = parsed.get("summary")
    if not isinstance(summary, str) or not summary.strip():
        summary = raw[:4000] if raw else "No summary was returned by the model."

    return {
        "readiness_label": _normalize_label(parsed.get("readiness_label")),
        "summary": summary.strip(),
        "observations": _as_bullets(parsed.get("observations")),
        "recommendations": _as_bullets(parsed.get("recommendations")),
    }


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------


def evaluate_vitals(days: int = 7) -> dict[str, Any]:
    """Evaluate the last ``days`` of vitals with the configured LLM and persist it."""
    settings = get_settings()
    requested_days = int(days or 0)
    # 0 (or the All sentinel) means the entire archive; otherwise a trailing window.
    days = 0 if requested_days <= 0 or requested_days >= 3650 else max(1, min(requested_days, 3650))
    provider = (settings.llm_provider or "opencode-go").strip().lower()

    payload = build_health_payload(days)

    call = {
        "opencode-go": _call_opencode_go,
        "ollama": _call_ollama,
        "gemini": _call_gemini,
        "openai": _call_openai,
        "anthropic": _call_anthropic,
    }.get(provider)
    if call is None:
        raise EvaluatorError(
            f"Unknown LLM_PROVIDER '{provider}'. Use one of: opencode-go, ollama, gemini, openai, anthropic.",
            400,
        )
    system_prompt = SYSTEM_PROMPT
    user_prompt = _user_prompt(payload, days)
    raw_text, model = call(system_prompt, user_prompt)
    parsed = _extract_json(raw_text)
    if parsed is None:
        logger.warning("Could not parse JSON from %s response; falling back to raw text summary", provider)
    result = _normalize_evaluation(parsed, raw_text)

    return db.save_evaluation(
        range_days=days,
        provider=provider,
        model=model,
        readiness_label=result["readiness_label"],
        summary=result["summary"],
        observations=result["observations"],
        recommendations=result["recommendations"],
        raw_response=raw_text,
    )
