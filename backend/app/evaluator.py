"""Pluggable LLM evaluation for Garmin Vitals.

Public entrypoint: ``evaluate_vitals(days: int) -> dict``.

It gathers compact JSON of the last ``days`` of daily vitals, up to 10 recent
activities and recent notes, asks the configured provider for strict JSON, saves
the result in the ``evaluations`` table and returns the saved row.

Supported ``LLM_PROVIDER`` values: ``ollama``, ``gemini``, ``openai``,
``anthropic`` and ``mock`` (deterministic, derived from real DB averages).
All network calls use ``httpx`` directly — no heavy provider SDKs.
"""

from __future__ import annotations

import json
import logging
import re
from typing import Any

import httpx

from . import db
from .config import get_settings

logger = logging.getLogger("garmin_vitals.evaluator")

READINESS_LABELS = ("Push", "Steady", "Recover")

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

Return ONLY a valid JSON object (no markdown, no code fences) matching exactly this schema:
{"readiness_label": "Push | Steady | Recover", "summary": "...", "observations": ["..."], "recommendations": ["..."]}"""


class EvaluatorError(RuntimeError):
    """Raised when the configured LLM provider is misconfigured or unreachable."""


def _num(value: Any) -> float | None:
    if value is None or isinstance(value, bool):
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


# ---------------------------------------------------------------------------
# Payload
# ---------------------------------------------------------------------------

_VITAL_KEYS = (
    "date",
    "resting_hr",
    "min_hr",
    "max_hr",
    "hrv_status",
    "hrv_last_night_avg",
    "hrv_weekly_avg",
    "body_battery_current",
    "body_battery_high",
    "body_battery_low",
    "body_battery_charged",
    "body_battery_drained",
    "stress_avg",
    "stress_max",
    "sleep_score",
    "sleep_duration_sec",
    "sleep_deep_sec",
    "sleep_light_sec",
    "sleep_rem_sec",
    "sleep_awake_sec",
    "steps",
    "calories_total",
    "calories_active",
    "distance_m",
    "spo2_avg",
    "respiration_avg",
    "vo2_max",
    "training_readiness",
)

_ACTIVITY_KEYS = (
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


def build_health_payload(days: int) -> dict[str, Any]:
    """Compact JSON snapshot of the last ``days`` of vitals, activities and notes.

    Shared by the evaluator and the in-app chat so both ground answers in the
    same real database fields.
    """
    vitals = db.get_daily_vitals(days)
    activities = db.get_recent_activities(10)
    notes = db.get_notes(days=days, limit=20)

    compact_vitals = [{k: row.get(k) for k in _VITAL_KEYS if row.get(k) is not None} for row in vitals]
    compact_activities = [
        {k: row.get(k) for k in _ACTIVITY_KEYS if row.get(k) is not None} for row in activities
    ]
    compact_notes = [
        {
            "date": n.get("date"),
            "source": n.get("source"),
            **({"mood": n["mood"]} if n.get("mood") is not None else {}),
            **({"energy": n["energy"]} if n.get("energy") is not None else {}),
            "text": str(n.get("text") or "")[:600],
        }
        for n in notes
    ]

    return {
        "period_days": days,
        "today": db.today_str(),
        "daily_vitals": compact_vitals,
        "recent_activities": compact_activities,
        "recent_notes": compact_notes,
    }


def _user_prompt(payload: dict[str, Any], days: int) -> str:
    payload_json = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    return (
        f"Evaluate my recovery and energy over the last {days} days using only this JSON payload.\n"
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
            "Start it with `ollama serve`, or set LLM_PROVIDER=mock in .env."
        ) from exc
    message = data.get("message") if isinstance(data.get("message"), dict) else {}
    text = message.get("content") or data.get("response") or ""
    if not str(text).strip():
        raise EvaluatorError("Ollama returned an empty response.")
    return str(text), model


def _call_gemini(system_prompt: str, user_prompt: str) -> tuple[str, str]:
    settings = get_settings()
    if not settings.gemini_api_key:
        raise EvaluatorError("GEMINI_API_KEY is not set. Add it to .env or switch LLM_PROVIDER to mock/ollama.")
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
        raise EvaluatorError("OPENAI_API_KEY is not set. Add it to .env or switch LLM_PROVIDER to mock/ollama.")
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
        raise EvaluatorError("ANTHROPIC_API_KEY is not set. Add it to .env or switch LLM_PROVIDER to mock/ollama.")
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


def _extract_json(raw_text: str) -> dict[str, Any] | None:
    """Parse a JSON object from raw LLM text, tolerating markdown code fences."""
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
        try:
            parsed = json.loads(candidate)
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
# Deterministic mock provider
# ---------------------------------------------------------------------------


def _avg(rows: list[dict[str, Any]], key: str, digits: int = 1) -> float | None:
    values = [float(v) for r in rows if (v := _num(r.get(key))) is not None]
    if not values:
        return None
    return round(sum(values) / len(values), digits)


def _half_delta(rows: list[dict[str, Any]], key: str) -> float | None:
    """Difference between the second-half and first-half averages (trend)."""
    if len(rows) < 2:
        return None
    mid = len(rows) // 2
    first = [float(v) for r in rows[:mid] if (v := _num(r.get(key))) is not None]
    second = [float(v) for r in rows[mid:] if (v := _num(r.get(key))) is not None]
    if not first or not second:
        return None
    return round(sum(second) / len(second) - sum(first) / len(first), 1)


def _mock_evaluation(payload: dict[str, Any]) -> tuple[dict[str, Any], str]:
    """Deterministic evaluation derived from the actual DB averages in ``payload``."""
    model = "mock-v1"
    days = int(payload.get("period_days") or 7)
    vitals: list[dict[str, Any]] = payload.get("daily_vitals") or []
    activities: list[dict[str, Any]] = payload.get("recent_activities") or []
    notes: list[dict[str, Any]] = payload.get("recent_notes") or []

    if not vitals:
        return (
            {
                "readiness_label": "Steady",
                "summary": (
                    f"No daily vitals are stored for the last {days} days yet. "
                    "Run a Sync to pull data from Garmin Connect (or connect your Garmin account in the app), then run the evaluation again."
                ),
                "observations": ["No vitals rows were found in the selected range."],
                "recommendations": [
                    "Call POST /api/sync to populate daily vitals and activities.",
                    "Re-run the evaluation once at least a few days of data are available.",
                ],
            },
            model,
        )

    latest = vitals[-1]
    hrv_avg = _avg(vitals, "hrv_last_night_avg", 1)
    hrv_latest = _num(latest.get("hrv_last_night_avg"))
    hrv_weekly = _num(latest.get("hrv_weekly_avg"))
    hrv_status = str(latest.get("hrv_status") or "UNKNOWN").upper()
    hrv_delta = _half_delta(vitals, "hrv_last_night_avg")

    rhr_avg = _avg(vitals, "resting_hr", 0)
    rhr_delta = _half_delta(vitals, "resting_hr")

    bb_avg = _avg(vitals, "body_battery_current", 0)
    bb_latest = _num(latest.get("body_battery_current"))
    sleep_score_avg = _avg(vitals, "sleep_score", 0)
    sleep_hours = [
        float(v) / 3600.0 for r in vitals if (v := _num(r.get("sleep_duration_sec"))) is not None and v > 0
    ]
    sleep_h_avg = round(sum(sleep_hours) / len(sleep_hours), 1) if sleep_hours else None

    deep_secs = sum(_num(r.get("sleep_deep_sec")) or 0.0 for r in vitals)
    stage_secs = sum(
        (_num(r.get("sleep_deep_sec")) or 0.0)
        + (_num(r.get("sleep_light_sec")) or 0.0)
        + (_num(r.get("sleep_rem_sec")) or 0.0)
        for r in vitals
    )
    deep_pct = round(100 * deep_secs / stage_secs) if stage_secs else None

    stress_avg = _avg(vitals, "stress_avg", 0)
    stress_values = [v for r in vitals if (v := _num(r.get("stress_max"))) is not None]
    stress_peak = max(stress_values) if stress_values else None
    steps_avg = _avg(vitals, "steps", 0)
    readiness_avg = _avg(vitals, "training_readiness", 0)
    vo2_latest = _num(latest.get("vo2_max"))

    low_note = any(
        (n.get("mood") is not None and int(n["mood"]) <= 2)
        or (n.get("energy") is not None and int(n["energy"]) <= 2)
        for n in notes
        if isinstance(n, dict)
    )

    # --- Deterministic scoring -------------------------------------------------
    score = 0
    if sleep_score_avg is not None:
        if sleep_score_avg >= 82:
            score += 2
        elif sleep_score_avg >= 72:
            score += 1
        elif sleep_score_avg < 64:
            score -= 1
    if hrv_status == "BALANCED":
        score += 1
    elif hrv_status in ("LOW", "POOR"):
        score -= 2
    elif hrv_status == "UNBALANCED":
        score -= 1
    if hrv_delta is not None:
        if hrv_delta >= 2:
            score += 1
        elif hrv_delta <= -3:
            score -= 1
    if rhr_delta is not None:
        if rhr_delta <= -1:
            score += 1
        elif rhr_delta >= 2:
            score -= 1
    if bb_avg is not None:
        if bb_avg >= 70:
            score += 1
        elif bb_avg < 50:
            score -= 1
    if stress_avg is not None:
        if stress_avg <= 30:
            score += 1
        elif stress_avg >= 42:
            score -= 1
    if readiness_avg is not None:
        if readiness_avg >= 75:
            score += 1
        elif readiness_avg < 55:
            score -= 1
    if low_note:
        score -= 1

    if score >= 4:
        label = "Push"
    elif score <= -1:
        label = "Recover"
    else:
        label = "Steady"

    # --- Summary (2-3 sentences grounded in the numbers) -----------------------
    trend_rhr = ""
    if rhr_delta is not None:
        if rhr_delta <= -1:
            trend_rhr = f" (down {abs(rhr_delta):.0f} bpm across the window)"
        elif rhr_delta >= 1:
            trend_rhr = f" (up {rhr_delta:.0f} bpm across the window)"
        else:
            trend_rhr = " (stable across the window)"

    sentences: list[str] = []
    if hrv_avg is not None and rhr_avg is not None:
        sentences.append(
            f"Over the last {len(vitals)} days your HRV averaged {hrv_avg:.0f} ms with a "
            f"{hrv_status.title()} status, while resting HR averaged {rhr_avg:.0f} bpm{trend_rhr}."
        )
    elif hrv_avg is not None:
        sentences.append(f"Over the last {len(vitals)} days your HRV averaged {hrv_avg:.0f} ms ({hrv_status.title()}).")
    elif rhr_avg is not None:
        sentences.append(f"Over the last {len(vitals)} days resting HR averaged {rhr_avg:.0f} bpm{trend_rhr}.")

    if sleep_score_avg is not None or bb_avg is not None or stress_avg is not None:
        pieces: list[str] = []
        if sleep_score_avg is not None and sleep_h_avg is not None:
            pieces.append(f"sleep averaged {sleep_h_avg:.1f} hours (score {sleep_score_avg:.0f}/100)")
        elif sleep_score_avg is not None:
            pieces.append(f"the sleep score averaged {sleep_score_avg:.0f}/100")
        if bb_avg is not None:
            pieces.append(f"Body Battery averaged {bb_avg:.0f}")
        if stress_avg is not None:
            pieces.append(f"stress averaged {stress_avg:.0f}")
        if len(pieces) == 1:
            joined = pieces[0]
        elif len(pieces) == 2:
            joined = f"{pieces[0]} and {pieces[1]}"
        else:
            joined = f"{pieces[0]}, {pieces[1]} and {pieces[2]}"
        activity_word = "activity" if len(activities) == 1 else "activities"
        sentences.append(f"Meanwhile {joined}, alongside {len(activities)} logged {activity_word}.")

    closing = {
        "Push": "Those signals add up to a Push day — you have the recovery headroom for a demanding session or deep work block.",
        "Steady": "The mix points to a Steady day — normal training and focus are fine as long as you avoid stacking hard efforts back-to-back.",
        "Recover": "That combination reads as a Recover day — prioritize sleep, easy movement and lighter cognitive load.",
    }[label]
    sentences.append(closing)
    summary = " ".join(sentences[:3])

    # --- Observations ----------------------------------------------------------
    observations: list[str] = []
    if hrv_avg is not None:
        detail = f"HRV averaged {hrv_avg:.1f} ms across {len(vitals)} days"
        if hrv_latest is not None:
            detail += f", with last night at {hrv_latest:.1f} ms"
            if hrv_weekly is not None:
                detail += f" vs a {hrv_weekly:.1f} ms weekly average"
        detail += f" ({hrv_status.title()} status)."
        observations.append(detail)
    if rhr_avg is not None:
        if rhr_delta is not None and rhr_delta <= -1:
            trend = f"trended down {abs(rhr_delta):.0f} bpm across the window"
        elif rhr_delta is not None and rhr_delta >= 1:
            trend = f"trended up {rhr_delta:.0f} bpm across the window"
        else:
            trend = "held steady across the window"
        observations.append(f"Resting HR averaged {rhr_avg:.0f} bpm and {trend}.")
    if sleep_score_avg is not None and sleep_h_avg is not None:
        detail = f"Sleep averaged {sleep_h_avg:.1f} h (score {sleep_score_avg:.0f}/100"
        detail += f", {deep_pct}% deep)" if deep_pct is not None else ")"
        if bb_avg is not None and bb_latest is not None:
            detail += f"; Body Battery averaged {bb_avg:.0f} and ended at {bb_latest:.0f}"
        observations.append(detail + ".")
    if stress_avg is not None and steps_avg is not None:
        peak = f" (peak {stress_peak:.0f})" if stress_peak is not None else ""
        observations.append(
            f"Stress averaged {stress_avg:.0f}{peak} while steps averaged {steps_avg:,.0f}/day, "
            f"with {len(activities)} activities and {len(notes)} note{'s' if len(notes) != 1 else ''} logged."
        )
    if len(observations) < 3 and readiness_avg is not None:
        observations.append(f"Training readiness averaged {readiness_avg:.0f}/100 over the window.")
    if len(observations) < 3 and vo2_latest is not None:
        observations.append(f"VO2 Max's latest reading is {vo2_latest:.1f}.")
    if len(observations) < 3 and low_note:
        observations.append("A recent note flagged low mood or energy.")
    if len(observations) < 3:
        observations.append(f"{len(vitals)} days of vitals were available in the selected range.")

    # --- Recommendations -------------------------------------------------------
    by_label = {
        "Push": [
            "Schedule your hardest focus block or key workout while recovery is high.",
            "Protect tonight's HRV by keeping bedtime within about 30 minutes of your recent average.",
            "Take a 5-minute walk or breathing break between deep-work blocks to keep stress from spiking.",
        ],
        "Steady": [
            "Train as planned but keep intensity moderate and avoid back-to-back hard sessions.",
            "Front-load demanding work earlier in the day and start winding down on time.",
            "Aim for 7.5-8 hours of sleep tonight to nudge HRV toward the top of your baseline.",
        ],
        "Recover": [
            "Swap intensity for recovery today: an easy walk, mobility, or light zone-2 movement only.",
            "Prioritize sleep and hydration, and keep high-stress work blocks short.",
            "Re-check HRV and Body Battery tomorrow before returning to hard training.",
        ],
    }
    recommendations = list(by_label[label])
    if low_note:
        recommendations.insert(
            0,
            f"A recent note flagged low mood or energy — keep today's workload light and check in with yourself later.",
        )

    return (
        {
            "readiness_label": label,
            "summary": summary,
            "observations": observations[:5],
            "recommendations": recommendations[:4],
        },
        model,
    )


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------


def evaluate_vitals(days: int = 7) -> dict[str, Any]:
    """Evaluate the last ``days`` of vitals with the configured LLM and persist it."""
    settings = get_settings()
    days = max(1, min(int(days), 90))
    provider = (settings.llm_provider or "ollama").strip().lower()

    payload = build_health_payload(days)

    if provider == "mock":
        result, model = _mock_evaluation(payload)
        raw_text = json.dumps(result, ensure_ascii=False)
    else:
        call = {
            "ollama": _call_ollama,
            "gemini": _call_gemini,
            "openai": _call_openai,
            "anthropic": _call_anthropic,
        }.get(provider)
        if call is None:
            raise EvaluatorError(
                f"Unknown LLM_PROVIDER '{provider}'. Use one of: ollama, gemini, openai, anthropic, mock."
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
