"""Pluggable LLM evaluation for Garmin Vitals.

Public entrypoint: ``evaluate_vitals(days: int) -> dict``.

It gathers compact JSON of the last ``days`` of daily vitals, up to 10 recent
activities and recent notes, asks the configured provider for strict JSON, saves
the result in the ``evaluations`` table and returns the saved row.

Supported ``LLM_PROVIDER`` values: ``opencode-go`` (default — uses the
OpenCode Go key/model saved via the app), ``ollama``, ``gemini``,
``openai`` and ``anthropic``.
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

    def __init__(self, message: str, status_code: int = 502) -> None:
        super().__init__(message)
        self.status_code = status_code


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
    "steps_goal",
    "floors_up",
    "floors_down",
    "intensity_moderate_min",
    "intensity_vigorous_min",
    "intensity_goal_min",
    "sleep_quality",
    "sleep_start",
    "sleep_end",
    "sleep_need_min",
    "sleep_avg_hr",
    "sleep_avg_hrv",
    "sleep_avg_respiration",
    "sleep_spo2",
    "skin_temp_c",
    "sleep_bb_change",
    "hrv_five_min_high",
    "hrv_baseline_low",
    "hrv_baseline_high",
    "readiness_level",
    "readiness_feedback",
    "acute_load",
    "chronic_load",
    "acwr_percent",
    "acwr_status",
    "training_status",
    "fitness_age",
    "respiration_min",
    "respiration_max",
    "hydration_ml",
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
    days = max(1, min(int(days), 90))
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
