"""OpenCode Go streaming chat for the Garmin Vitals app.

Uses OpenCode Go's OpenAI-compatible inference API:
    POST {base}/openai/v1/chat/completions   (base: https://opencode.ai/inference/go)
Authentication is a Console personal API key (``oc_sk_...``) with Models-only
permission. Such keys are covered by an active Go subscription and draw from
the same 5-hour / weekly / monthly allowance.

The API key is stored on the server in ``CHAT_CONFIG_PATH`` (default
``data/chat_config.json``, git-ignored, 0600) or supplied via the
``OPENCODE_API_KEY`` / ``OPENCODE_GO_MODEL`` environment variables. Keys are
never returned by the API (only a masked hint) and never logged.
"""

from __future__ import annotations

import json
import logging
import re
import secrets
import threading
import time
from datetime import date, timedelta
from typing import Any, Iterator

import httpx

from . import db, evaluator
from .config import get_settings

logger = logging.getLogger("garmin_vitals.chat")

PROVIDER = "opencode-go"
DEFAULT_BASE_URL = "https://opencode.ai/inference/go"
DEFAULT_MODEL = "deepseek-v4.1-flash"
USER_AGENT = "GarminVitals/1.0"

MAX_HISTORY_MESSAGES = 20
MAX_MESSAGE_CHARS = 8000
USAGE_CACHE_TTL = 20.0
MODELS_CACHE_TTL = 3600.0

# Minimal fallback shown if the public Go models endpoint cannot be reached.
_FALLBACK_MODELS: list[dict[str, Any]] = [
    {"id": DEFAULT_MODEL, "name": "DeepSeek V4.1 Flash 1214", "context": 1_000_000, "description": "Default Go chat model"},
    {"id": "deepseek-v4-pro", "name": "DeepSeek V4 Pro", "context": None, "description": ""},
    {"id": "glm-5.3", "name": "GLM-5.3", "context": None, "description": ""},
    {"id": "kimi-k3", "name": "Kimi K3", "context": None, "description": ""},
    {"id": "claude-haiku-5-5", "name": "Claude Haiku 5.5", "context": None, "description": ""},
    {"id": "gpt-5.6-luna", "name": "GPT-5.6 Luna", "context": None, "description": ""},
]

CHAT_SYSTEM_PROMPT = """You are Garmin Vitals, a grounded recovery and energy assistant inside the user's private Garmin health dashboard.

You receive a JSON snapshot of the user's Garmin Vitals server archive for {window} (ending {today}) — daily vitals, every activity and note in that window, all-time body composition, personal records, race predictions, interval averages and archive totals, plus optionally their latest AI recovery brief — followed by the conversation. Follow these rules strictly:
- Use ONLY the facts in the health data snapshot and the conversation. Never invent numbers, dates, activities, notes, or trends.
- Ground your answer in the user's actual numbers and dates. Cite specific values (for example HRV, resting HR, sleep score/hours, Body Battery, stress, steps, training readiness, activities) when relevant.
- The daily_vitals section is columnar: dates is the ordered list of days and every array in columns aligns with dates by index. null means that metric was not recorded that day; never treat missing as zero. stats gives count/average/min/max/first/last per column. naps lists individual recorded daytime naps in the window (times, duration_min, source, feedback); nap_count/nap_total_sec in daily_vitals are per-day aggregates and naps are separate from overnight sleep (Garmin's sleep duration/score/stages exclude naps). activities lists every session in the window; body_composition, personal_records, race_predictions, averages_by_interval and archive_totals are all-time context — use them when relevant.
- If the snapshot does not contain what the user asks about (for example a period outside data_window), say what window is included and suggest naming a period explicitly (for example "in September 2026", "last 60 days", "all time") or changing the AI context tabs.
- Be concise, warm, and practical: focus on training, focus/work and recovery choices. Default to under 180 words unless the user asks for more detail. For whole-archive questions give a structured but compact answer.
- Write plain text with short paragraphs or simple "- " bullet lines. Do not use markdown tables, headings, or code blocks.
- You are NOT a medical professional. Never diagnose or treat conditions or claim to detect illness. If the user reports persistent or concerning symptoms, suggest resting and consulting a qualified clinician."""


class ChatError(RuntimeError):
    """Error that maps directly to an HTTP status + friendly message."""

    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.status_code = status_code


# ---------------------------------------------------------------------------
# Local config (saved file takes precedence; env is the fallback)
# ---------------------------------------------------------------------------

_usage_cache: dict[str, tuple[float, dict[str, Any] | None]] = {}
_usage_lock = threading.Lock()

_models_cache: tuple[float, list[dict[str, Any]]] | None = None
_models_lock = threading.Lock()


def _config_path():
    return get_settings().chat_config_path


def _read_saved_config() -> dict[str, str]:
    try:
        data = json.loads(_config_path().read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    if not isinstance(data, dict):
        return {}
    out: dict[str, str] = {}
    for key in ("api_key", "model"):
        value = data.get(key)
        if isinstance(value, str) and value.strip():
            out[key] = value.strip()
    return out


def _write_saved_config(*, api_key: str | None, model: str | None) -> None:
    path = _config_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    payload: dict[str, str] = {}
    if api_key and api_key.strip():
        payload["api_key"] = api_key.strip()
    if model and model.strip():
        payload["model"] = model.strip()
    path.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    try:
        path.chmod(0o600)
    except OSError:
        logger.debug("Could not chmod chat config", exc_info=True)


def _base_url() -> str:
    return (get_settings().opencode_go_base_url or DEFAULT_BASE_URL).rstrip("/")


def effective_config() -> dict[str, Any]:
    saved = _read_saved_config()
    settings = get_settings()
    if saved.get("api_key"):
        api_key: str | None = saved["api_key"]
        source = "saved"
    elif settings.opencode_api_key:
        api_key = settings.opencode_api_key
        source = "env"
    else:
        api_key = None
        source = None
    model = saved.get("model") or settings.opencode_go_model or DEFAULT_MODEL
    return {"api_key": api_key, "model": model, "source": source, "base_url": _base_url()}


def _key_hint(api_key: str | None) -> str | None:
    if not api_key:
        return None
    tail = api_key[-4:] if len(api_key) >= 4 else api_key
    prefix = "oc_sk_" if api_key.startswith("oc_sk_") else ""
    return f"{prefix}••••{tail}"


def _headers(api_key: str, session_id: str | None = None, *, accept: str = "application/json") -> dict[str, str]:
    headers = {
        "Authorization": f"Bearer {api_key}",
        "Content-Type": "application/json",
        "Accept": accept,
        "User-Agent": USER_AGENT,
    }
    if session_id:
        headers["x-opencode-session"] = session_id
    return headers


def _client(timeout: httpx.Timeout | float = 30.0) -> httpx.Client:
    """HTTP client for OpenCode Go that prefers IPv4 to avoid IPv6-fallback stalls."""
    try:
        transport = httpx.HTTPTransport(local_address="0.0.0.0")
    except Exception:  # pragma: no cover - fall back if IPv4 binding isn't available
        transport = httpx.HTTPTransport()
    return httpx.Client(transport=transport, timeout=timeout)


# ---------------------------------------------------------------------------
# Usage / key validation
# ---------------------------------------------------------------------------


def _clean_meter(raw: Any) -> dict[str, Any] | None:
    if not isinstance(raw, dict):
        return None
    meter: dict[str, Any] = {}
    if isinstance(raw.get("status"), str):
        meter["status"] = raw["status"]
    percent = raw.get("percent")
    if isinstance(percent, (int, float)) and not isinstance(percent, bool):
        meter["percent"] = int(round(percent))
    if isinstance(raw.get("resetsAt"), str):
        meter["resetsAt"] = raw["resetsAt"]
    return meter or None


def _parse_usage_payload(data: Any) -> dict[str, Any] | None:
    if not isinstance(data, dict):
        return None
    raw = data.get("usage") if isinstance(data.get("usage"), dict) else None
    if not raw:
        return None
    usage: dict[str, Any] = {}
    for name in ("rolling", "weekly", "monthly"):
        meter = _clean_meter(raw.get(name))
        if meter:
            usage[name] = meter
    return usage or None


def _cache_usage(api_key: str, base_url: str, usage: dict[str, Any] | None) -> None:
    if not api_key:
        return
    with _usage_lock:
        _usage_cache[f"{base_url}|{api_key[-8:]}"] = (time.time(), usage)


def _fetch_usage_raw(api_key: str, base_url: str, *, timeout: float = 10.0) -> tuple[int, dict[str, Any] | None, str]:
    """Return (http_status, parsed_usage, error_text). Raises ChatError on network failure."""
    url = f"{base_url}/v1/usage"
    headers = {"Authorization": f"Bearer {api_key}", "Accept": "application/json", "User-Agent": USER_AGENT}
    try:
        with _client(timeout) as client:
            response = client.get(url, headers=headers)
    except httpx.TimeoutException as exc:
        raise ChatError("OpenCode Go took too long to answer while checking your key. Try again.", 504) from exc
    except httpx.HTTPError as exc:
        raise ChatError(f"Could not reach OpenCode Go: {exc}", 502) from exc
    if response.status_code == 200:
        try:
            payload = response.json()
        except ValueError:
            payload = None
        return 200, _parse_usage_payload(payload), ""
    return response.status_code, None, _error_text_from_response(response)


def _validate_key(api_key: str, base_url: str) -> dict[str, Any] | None:
    status, usage, detail = _fetch_usage_raw(api_key, base_url)
    if status == 200:
        _cache_usage(api_key, base_url, usage)
        return usage
    if status == 401:
        raise ChatError(
            "OpenCode Go rejected that API key. Check it was copied completely and hasn't expired or been revoked.",
            401,
        )
    if status == 403:
        message = (
            "That API key isn't covered by an active OpenCode Go subscription. Use a personal API key from the "
            "workspace that has Go (Console → API keys), or check your Go subscription."
        )
        if detail:
            message += f" OpenCode said: {detail}"
        raise ChatError(message, 403)
    raise ChatError(f"Could not verify the key with OpenCode Go (HTTP {status}). {detail}".strip(), 502)


def fetch_usage_cached(api_key: str, base_url: str, *, force: bool = False, timeout: float = 6.0) -> dict[str, Any] | None:
    key = f"{base_url}|{api_key[-8:]}"
    now = time.time()
    with _usage_lock:
        cached = _usage_cache.get(key)
        if cached and not force and now - cached[0] < USAGE_CACHE_TTL:
            return cached[1]
    try:
        status, usage, _detail = _fetch_usage_raw(api_key, base_url, timeout=timeout)
    except ChatError:
        return None
    result = usage if status == 200 else None
    _cache_usage(api_key, base_url, result)
    return result


# ---------------------------------------------------------------------------
# Models list (public endpoint)
# ---------------------------------------------------------------------------


def _filter_hidden_models(models: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Apply the optional OPENCODE_HIDDEN_MODELS allow/deny list to the picker."""
    hidden = {m.strip().lower() for m in get_settings().opencode_hidden_models if m and m.strip()}
    if not hidden:
        return models
    visible = [model for model in models if str(model.get("id", "")).strip().lower() not in hidden]
    if not visible:
        logger.warning("OPENCODE_HIDDEN_MODELS hides every model; ignoring the filter")
        return models
    return visible


def fetch_models(*, force: bool = False) -> dict[str, Any]:
    """Return ``{models: [...], fallback: bool, default: str}`` for the model picker.

    Models listed in the local ``OPENCODE_HIDDEN_MODELS`` env variable are
    omitted from the returned list (and therefore from the app's dropdown).
    """
    global _models_cache
    now = time.time()
    with _models_lock:
        if _models_cache and not force and now - _models_cache[0] < MODELS_CACHE_TTL:
            return {"models": _filter_hidden_models(_models_cache[1]), "fallback": False, "default_model": DEFAULT_MODEL}

    url = f"{_base_url()}/v1/models"
    try:
        with _client(12.0) as client:
            response = client.get(url, headers={"Accept": "application/json", "User-Agent": USER_AGENT})
        response.raise_for_status()
        payload = response.json()
    except Exception as exc:  # noqa: BLE001 - fall back gracefully
        logger.warning("Could not fetch OpenCode Go models: %s", exc)
        with _models_lock:
            if _models_cache:
                return {"models": _filter_hidden_models(_models_cache[1]), "fallback": False, "default_model": DEFAULT_MODEL}
        return {"models": _filter_hidden_models(_FALLBACK_MODELS), "fallback": True, "default_model": DEFAULT_MODEL}

    raw_models = payload.get("data") if isinstance(payload, dict) else None
    models: list[dict[str, Any]] = []
    if isinstance(raw_models, list):
        for item in raw_models:
            if not isinstance(item, dict):
                continue
            model_type = item.get("type")
            if model_type not in (None, "chat"):
                continue
            model_id = item.get("id")
            if not isinstance(model_id, str) or not model_id:
                continue
            limit = item.get("limit") if isinstance(item.get("limit"), dict) else {}
            go = item.get("go") if isinstance(item.get("go"), dict) else {}
            context = limit.get("context")
            models.append(
                {
                    "id": model_id,
                    "name": str(item.get("name") or model_id),
                    "family": item.get("family") if isinstance(item.get("family"), str) else None,
                    "context": int(context) if isinstance(context, (int, float)) and not isinstance(context, bool) else None,
                    "description": item.get("description") if isinstance(item.get("description"), str) else "",
                    "zdr": go.get("zdr") if isinstance(go.get("zdr"), bool) else None,
                }
            )
    if not models:
        return {"models": _filter_hidden_models(_FALLBACK_MODELS), "fallback": True, "default_model": DEFAULT_MODEL}

    with _models_lock:
        _models_cache = (now, models)
    return {"models": _filter_hidden_models(models), "fallback": False, "default_model": DEFAULT_MODEL}


# ---------------------------------------------------------------------------
# Status / configuration API
# ---------------------------------------------------------------------------


def chat_status() -> dict[str, Any]:
    cfg = effective_config()
    configured = bool(cfg["api_key"])
    usage = fetch_usage_cached(cfg["api_key"], cfg["base_url"]) if configured else None
    return {
        "configured": configured,
        "provider": PROVIDER,
        "model": cfg["model"],
        "source": cfg["source"],
        "key_hint": _key_hint(cfg["api_key"]) if configured else None,
        "usage": usage,
        "default_model": DEFAULT_MODEL,
    }


def save_chat_config(api_key: str | None, model: str | None) -> dict[str, Any]:
    """Validate and save the Go key/model, then return the public status."""
    cfg = effective_config()
    base_url = cfg["base_url"]
    new_key = (api_key or "").strip() or None
    requested_model = (model or "").strip() or cfg["model"] or DEFAULT_MODEL

    if new_key is not None:
        if not new_key.startswith("oc_sk_") or len(new_key) < 16:
            raise ChatError("That doesn't look like an OpenCode API key — it should start with oc_sk_.", 400)
        _validate_key(new_key, base_url)
    elif not cfg["api_key"]:
        raise ChatError("Enter your OpenCode Go API key.", 400)

    models_payload = fetch_models()
    model_ids = {m["id"] for m in models_payload["models"]}
    if not models_payload.get("fallback") and requested_model not in model_ids:
        raise ChatError(
            f"'{requested_model}' isn't in the OpenCode Go model list. Pick one of the available models.",
            400,
        )
    if not requested_model or len(requested_model) > 128:
        raise ChatError("Choose a valid OpenCode Go model.", 400)

    saved = _read_saved_config()
    # Keep an existing saved key when only the model changes. If the current key
    # comes only from env, write just the model and let env keep supplying the key.
    key_to_store = new_key if new_key is not None else saved.get("api_key")
    _write_saved_config(api_key=key_to_store, model=requested_model)
    logger.info(
        "OpenCode Go chat config saved (model: %s, source: %s)",
        requested_model,
        "saved" if (key_to_store or new_key) else "env",
    )
    return chat_status()


def disconnect_chat_config() -> dict[str, Any]:
    """Remove the server-saved key/model (env-provided settings remain)."""
    path = _config_path()
    try:
        path.unlink()
    except FileNotFoundError:
        pass
    except OSError as exc:
        raise ChatError(f"Could not remove the saved OpenCode Go key: {exc}", 500) from exc
    with _usage_lock:
        _usage_cache.clear()
    return chat_status()


# ---------------------------------------------------------------------------
# Grounded snapshot + messages
# ---------------------------------------------------------------------------


def _normalize_session_id(session_id: str | None) -> str:
    raw = (session_id or "").strip()
    if raw:
        cleaned = re.sub(r"[^A-Za-z0-9_-]", "", raw)[:96]
        if cleaned:
            return cleaned if cleaned.startswith("ses_") else f"ses_{cleaned}"
    return f"ses_{secrets.token_hex(12)}"


def _clean_history(messages: Any) -> list[dict[str, str]]:
    if not isinstance(messages, list) or not messages:
        raise ChatError("Ask a question first.", 400)
    cleaned: list[dict[str, str]] = []
    for item in messages[-MAX_HISTORY_MESSAGES:]:
        if not isinstance(item, dict):
            continue
        role = item.get("role")
        content = item.get("content")
        if role not in ("user", "assistant") or not isinstance(content, str):
            continue
        text = content.strip()
        if not text:
            continue
        cleaned.append({"role": role, "content": text[:MAX_MESSAGE_CHARS]})
    if not cleaned:
        raise ChatError("Ask a question first.", 400)
    if cleaned[-1]["role"] != "user":
        raise ChatError("The last message must be a question from you.", 400)
    # A conversation must start with a user turn for the upstream APIs.
    while cleaned and cleaned[0]["role"] != "user":
        cleaned.pop(0)
    if not cleaned:
        raise ChatError("Ask a question first.", 400)
    return cleaned


_MONTH_NUMBERS: dict[str, int] = {
    "january": 1, "jan": 1,
    "february": 2, "feb": 2,
    "march": 3, "mar": 3,
    "april": 4, "apr": 4,
    "may": 5,
    "june": 6, "jun": 6,
    "july": 7, "jul": 7,
    "august": 8, "aug": 8,
    "september": 9, "sep": 9, "sept": 9,
    "october": 10, "oct": 10,
    "november": 11, "nov": 11,
    "december": 12, "dec": 12,
}

_MONTH_PATTERN = r"(january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|nov|dec)"


def _month_end(year: int, month: int) -> date:
    if month == 12:
        return date(year, 12, 31)
    return date(year, month + 1, 1) - timedelta(days=1)


def resolve_natural_language_range(text: str | None, today: date | None = None) -> dict[str, Any] | None:
    """Detect a date/period mentioned in a chat message.

    Returns ``{"start_date", "end_date", "label", "all_time"}`` when the message
    names a period (e.g. "last 60 days", "in September", "between 2026-09-01
    and 2026-09-15", "all time"), otherwise ``None`` so the AI context window
    tabs remain in control.
    """
    if not text:
        return None
    low = " ".join(str(text).lower().split())
    today = today or date.today()

    def result(start: date | None, end: date | None, label: str, *, all_time: bool = False) -> dict[str, Any]:
        return {
            "start_date": start.isoformat() if start else None,
            "end_date": end.isoformat() if end else (None if all_time else today.isoformat()),
            "label": label,
            "all_time": all_time,
        }

    # 1. Explicit "all data" phrasing
    if re.search(
        r"\b(all[- ]time|entire history|full history|whole history|entire archive|whole archive|"
        r"all (?:my |the )?data|everything|since the beginning|from the beginning|all records|all history)\b",
        low,
    ):
        return result(None, None, "entire archive", all_time=True)

    # 2. ISO date range / since / single ISO date
    m = re.search(
        r"\b(20\d{2}-\d{2}-\d{2})\b\s*(?:to|through|until|and|[–—-])\s*(20\d{2}-\d{2}-\d{2})\b",
        low,
    )
    if m:
        try:
            start = date.fromisoformat(m.group(1))
            end = date.fromisoformat(m.group(2))
            if start <= end:
                return result(start, end, f"{start.isoformat()} to {end.isoformat()}")
        except ValueError:
            pass
    m = re.search(r"\b(?:since|after|from)\s+(20\d{2}-\d{2}-\d{2})\b", low)
    if m:
        try:
            start = date.fromisoformat(m.group(1))
            return result(start, today, f"{start.isoformat()} to today")
        except ValueError:
            pass
    m = re.search(r"\b(20\d{2}-\d{2}-\d{2})\b", low)
    if m:
        try:
            day = date.fromisoformat(m.group(1))
            return result(day, day, day.isoformat())
        except ValueError:
            pass

    # 3. Month name, optionally with year: "in September", "September 2026", "during Oct"
    m = re.search(r"(?:\b(?:in|for|during|of|from)\s+|\b)" + _MONTH_PATTERN + r"(?:\s+(20\d{2}))?\b", low)
    if m:
        month_word = m.group(1)
        explicit_phrase = re.search(
            r"\b(?:in|for|during|of|from)\s+" + month_word + r"\b|\b" + month_word + r"\s+20\d{2}\b",
            low,
        )
        # "may" is also a normal verb; only treat it as May with an explicit period cue.
        if month_word != "may" or explicit_phrase:
            month = _MONTH_NUMBERS[month_word]
            year_text = m.group(2)
            year = int(year_text) if year_text else (today.year if month <= today.month else today.year - 1)
            try:
                start = date(year, month, 1)
                end = _month_end(year, month)
                return result(start, end, start.strftime("%B %Y"))
            except ValueError:
                pass

    # 4. "last/past N days|weeks|months|years"
    m = re.search(r"\b(?:last|past|previous)\s+(\d{1,3})\s*(day|week|month|year)s?\b", low)
    if m:
        count = max(1, int(m.group(1)))
        unit = m.group(2)
        if unit == "day":
            start = today - timedelta(days=count - 1)
        elif unit == "week":
            start = today - timedelta(days=count * 7 - 1)
        elif unit == "month":
            start = today - timedelta(days=count * 30 - 1)
        else:
            try:
                start = today.replace(year=max(1, today.year - count))
            except ValueError:  # Feb 29
                start = today.replace(year=max(1, today.year - count), day=28)
            start = start + timedelta(days=1)
        return result(start, today, f"last {count} {unit}{'s' if count != 1 else ''}")

    # 5. "last 7d" / "30-day" shorthand
    m = re.search(r"\b(?:last|past)\s+(\d{1,4})\s*d(?:ays?)?\b", low)
    if m:
        count = max(1, int(m.group(1)))
        return result(today - timedelta(days=count - 1), today, f"last {count} days")

    # 6. Named relative periods
    if re.search(r"\byesterday\b", low):
        day = today - timedelta(days=1)
        return result(day, day, "yesterday")
    if re.search(r"\btoday\b", low):
        return result(today, today, "today")
    if re.search(r"\bthis week\b", low):
        start = today - timedelta(days=today.weekday())
        return result(start, today, "this week")
    if re.search(r"\blast week\b", low):
        start = today - timedelta(days=today.weekday() + 7)
        end = start + timedelta(days=6)
        return result(start, end, "last week")
    if re.search(r"\bthis month\b", low):
        return result(today.replace(day=1), today, today.strftime("%B %Y"))
    if re.search(r"\b(?:last|past) month\b", low):
        return result(today - timedelta(days=29), today, "last 30 days")
    if re.search(r"\bthis year\b", low):
        return result(date(today.year, 1, 1), today, str(today.year))
    if re.search(r"\blast year\b", low):
        return result(date(today.year - 1, 1, 1), date(today.year - 1, 12, 31), str(today.year - 1))
    return None


def build_snapshot(
    days: int,
    start_date: str | None = None,
    end_date: str | None = None,
) -> dict[str, Any]:
    payload = evaluator.build_health_payload(days, start_date=start_date, end_date=end_date)
    latest = db.get_latest_evaluation()
    if latest:
        payload["latest_evaluation"] = {
            "created_at": latest.get("created_at"),
            "range_days": latest.get("range_days"),
            "readiness_label": latest.get("readiness_label"),
            "summary": latest.get("summary"),
            "observations": latest.get("observations"),
            "recommendations": latest.get("recommendations"),
        }
    else:
        payload["latest_evaluation"] = None
    return payload


def prepare_chat(
    messages: Any,
    days: int = 14,
    session_id: str | None = None,
    *,
    stream: bool = False,
) -> dict[str, Any]:
    """Validate config/input and build the upstream request. Raises ChatError.

    The data window defaults to the AI context tabs (``days``; 0 or >= 3650
    means the entire archive). If the latest user message names a period
    (e.g. "last 60 days", "in September 2026", "all time"), that period
    overrides the default for this turn.
    """
    cfg = effective_config()
    if not cfg["api_key"]:
        raise ChatError("Connect OpenCode Go to start chatting.", 400)
    requested_days = int(days or 0)
    snapshot_days = 0 if requested_days <= 0 or requested_days >= 3650 else max(1, min(requested_days, 3650))
    history = _clean_history(messages)
    session = _normalize_session_id(session_id)
    latest_user_text = next((m["content"] for m in reversed(history) if m.get("role") == "user"), "")
    natural = resolve_natural_language_range(latest_user_text)
    if natural is not None:
        if natural.get("all_time"):
            snapshot = build_snapshot(0)
        else:
            snapshot = build_snapshot(
                snapshot_days,
                start_date=natural.get("start_date"),
                end_date=natural.get("end_date"),
            )
        window = dict(snapshot.get("data_window") or {})
        window["label"] = natural.get("label") or window.get("label")
        window["matched_from_message"] = True
        snapshot["data_window"] = window
        window_description = natural.get("label") or window.get("label") or "the requested period"
    else:
        snapshot = build_snapshot(snapshot_days)
        window = dict(snapshot.get("data_window") or {})
        window["matched_from_message"] = False
        snapshot["data_window"] = window
        window_description = window.get("label") or (
            "the entire archive" if snapshot_days == 0 else f"the last {snapshot_days} days"
        )
    snapshot_json = json.dumps(snapshot, ensure_ascii=False, separators=(",", ":"))
    system_prompt = CHAT_SYSTEM_PROMPT.format(window=window_description, today=db.today_str())
    system_content = f"{system_prompt}\n\nHealth data snapshot (JSON):\n{snapshot_json}"
    payload: dict[str, Any] = {
        "model": cfg["model"],
        "messages": [{"role": "system", "content": system_content}, *history],
        "stream": bool(stream),
    }
    if stream:
        payload["stream_options"] = {"include_usage": True}
    return {
        "api_key": cfg["api_key"],
        "base_url": cfg["base_url"],
        "model": cfg["model"],
        "session_id": session,
        "payload": payload,
        "days": snapshot_days,
        "window": window,
    }


# ---------------------------------------------------------------------------
# Usage + upstream errors
# ---------------------------------------------------------------------------


def _error_text_from_response(response: httpx.Response) -> str:
    try:
        data = response.json()
    except ValueError:
        data = None
    if isinstance(data, dict):
        err = data.get("error")
        if isinstance(err, dict) and isinstance(err.get("message"), str):
            return err["message"].replace("\n", " ").strip()[:300]
        if isinstance(err, str):
            return err.replace("\n", " ").strip()[:300]
        if isinstance(data.get("message"), str):
            return data["message"].replace("\n", " ").strip()[:300]
        if isinstance(data.get("detail"), str):
            return data["detail"].replace("\n", " ").strip()[:300]
    return (response.text or "").strip().replace("\n", " ")[:300]


def _normalize_completion_usage(raw: Any) -> dict[str, Any] | None:
    if not isinstance(raw, dict):
        return None
    out: dict[str, Any] = {}
    for source, target in (
        ("prompt_tokens", "prompt_tokens"),
        ("completion_tokens", "completion_tokens"),
        ("total_tokens", "total_tokens"),
        ("cost", "cost"),
    ):
        value = raw.get(source)
        if isinstance(value, (int, float)) and not isinstance(value, bool):
            out[target] = value
    oc = raw.get("opencode")
    if isinstance(oc, dict):
        for source in ("allowance", "list_cost"):
            value = oc.get(source)
            if isinstance(value, (int, float)) and not isinstance(value, bool):
                out[source] = value
        if isinstance(oc.get("billing_source"), str):
            out["billing_source"] = oc["billing_source"]
    return out or None


def _map_upstream_error(status_code: int, detail: str) -> ChatError:
    clean = (detail or "").strip()[:300]
    if status_code == 401:
        return ChatError(
            "OpenCode Go rejected the API key. Update your key in Connect OpenCode Go.", 401
        )
    if status_code == 402:
        return ChatError(
            "OpenCode Go reports insufficient balance for this request. Check your Console billing / Go allowance.",
            402,
        )
    if status_code == 403:
        message = (
            "OpenCode Go refused this request (403). Your key may not be covered by an active Go subscription, "
            "the key may lack model permissions, or the selected model is restricted by your workspace's "
            "region/privacy settings."
        )
        if clean:
            message += f" OpenCode said: {clean}"
        return ChatError(message, 403)
    if status_code == 429:
        message = (
            "OpenCode Go usage or rate limit reached. Check your Go allowance (5-hour, weekly, monthly) and try "
            "again once it resets, or switch models."
        )
        if clean:
            message += f" OpenCode said: {clean}"
        return ChatError(message, 429)
    if status_code == 404:
        return ChatError(f"The selected model isn't available on OpenCode Go. {clean}".strip(), 404)
    if 400 <= status_code < 500:
        return ChatError(f"OpenCode Go rejected the request: {clean or f'HTTP {status_code}'}", 400)
    return ChatError(
        f"OpenCode Go is temporarily unavailable (HTTP {status_code}). {clean}".strip(), 502
    )


# ---------------------------------------------------------------------------
# Non-streaming + streaming completions
# ---------------------------------------------------------------------------


def complete_chat(messages: Any, days: int = 14, session_id: str | None = None) -> dict[str, Any]:
    prepared = prepare_chat(messages, days, session_id, stream=False)
    url = f"{prepared['base_url']}/openai/v1/chat/completions"
    try:
        with _client(httpx.Timeout(120.0, connect=10.0)) as client:
            response = client.post(
                url,
                json=prepared["payload"],
                headers=_headers(prepared["api_key"], prepared["session_id"]),
            )
    except httpx.TimeoutException as exc:
        raise ChatError("OpenCode Go took too long to respond. Try again.", 504) from exc
    except httpx.HTTPError as exc:
        raise ChatError(f"Could not reach OpenCode Go: {exc}", 502) from exc

    if response.status_code >= 400:
        raise _map_upstream_error(response.status_code, _error_text_from_response(response))
    try:
        data = response.json()
    except ValueError as exc:
        raise ChatError("OpenCode Go returned a non-JSON response.", 502) from exc
    choices = data.get("choices") if isinstance(data, dict) else None
    message = choices[0].get("message") if isinstance(choices, list) and choices and isinstance(choices[0], dict) else {}
    content = message.get("content") if isinstance(message, dict) else ""
    if not isinstance(content, str) or not content.strip():
        raise ChatError("OpenCode Go returned an empty reply. Try again.", 502)
    return {
        "reply": content.strip(),
        "model": data.get("model") or prepared["model"],
        "provider": PROVIDER,
        "session_id": prepared["session_id"],
        "usage": _normalize_completion_usage(data.get("usage")),
        "window": prepared.get("window"),
    }


def complete_text(system_prompt: str, user_prompt: str, *, timeout: float = 120.0) -> tuple[str, str]:
    """One-shot non-streaming completion used by the AI Recovery Brief evaluator.

    Returns ``(text, model)``. Raises ChatError when the Go key isn't configured
    or the upstream request fails.
    """
    cfg = effective_config()
    if not cfg["api_key"]:
        raise ChatError(
            "Connect OpenCode Go to use AI features. Add your OpenCode Go API key in the app.",
            400,
        )
    session = _normalize_session_id(None)
    payload = {
        "model": cfg["model"],
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ],
        "stream": False,
    }
    url = f"{cfg['base_url']}/openai/v1/chat/completions"
    try:
        with _client(httpx.Timeout(timeout, connect=10.0)) as client:
            response = client.post(url, json=payload, headers=_headers(cfg["api_key"], session))
    except httpx.TimeoutException as exc:
        raise ChatError("OpenCode Go took too long to respond. Try again.", 504) from exc
    except httpx.HTTPError as exc:
        raise ChatError(f"Could not reach OpenCode Go: {exc}", 502) from exc

    if response.status_code >= 400:
        raise _map_upstream_error(response.status_code, _error_text_from_response(response))
    try:
        data = response.json()
    except ValueError as exc:
        raise ChatError("OpenCode Go returned a non-JSON response.", 502) from exc
    choices = data.get("choices") if isinstance(data, dict) else None
    message = (
        choices[0].get("message")
        if isinstance(choices, list) and choices and isinstance(choices[0], dict)
        else {}
    )
    content = message.get("content") if isinstance(message, dict) else ""
    if not isinstance(content, str) or not content.strip():
        raise ChatError("OpenCode Go returned an empty reply. Try again.", 502)
    return content.strip(), str((data.get("model") if isinstance(data, dict) else None) or cfg["model"])


def _sse(payload: dict[str, Any]) -> str:
    return f"data: {json.dumps(payload, ensure_ascii=False, separators=(',', ':'))}\n\n"


def stream_prepared(prepared: dict[str, Any]) -> Iterator[str]:
    """Yield simplified SSE events from an upstream OpenCode Go stream.

    Event shapes:
      {"type":"delta","text":"..."}
      {"type":"done","reply":"...","model":"...","provider":"opencode-go","session_id":"...","usage":{...}}
      {"type":"error","message":"...","status":401}
    """
    url = f"{prepared['base_url']}/openai/v1/chat/completions"
    headers = _headers(prepared["api_key"], prepared["session_id"], accept="text/event-stream")
    parts: list[str] = []
    usage: dict[str, Any] | None = None

    client = _client(httpx.Timeout(180.0, connect=10.0))
    try:
        with client.stream(
            "POST",
            url,
            json=prepared["payload"],
            headers=headers,
        ) as response:
            if response.status_code >= 400:
                response.read()
                error = _map_upstream_error(response.status_code, _error_text_from_response(response))
                yield _sse({"type": "error", "message": str(error), "status": error.status_code})
                return

            for raw_line in response.iter_lines():
                if not raw_line:
                    continue
                line = raw_line.strip()
                if not line.startswith("data:"):
                    continue
                data_str = line[5:].strip()
                if not data_str:
                    continue
                if data_str == "[DONE]":
                    break
                try:
                    chunk = json.loads(data_str)
                except ValueError:
                    continue
                if not isinstance(chunk, dict):
                    continue
                if chunk.get("error") is not None:
                    err_obj = chunk.get("error")
                    detail = err_obj.get("message") if isinstance(err_obj, dict) else str(err_obj)
                    error = _map_upstream_error(502, str(detail or "OpenCode Go stream error"))
                    yield _sse({"type": "error", "message": str(error), "status": error.status_code})
                    return
                if chunk.get("usage") is not None:
                    usage = _normalize_completion_usage(chunk.get("usage")) or usage
                choices = chunk.get("choices")
                if isinstance(choices, list) and choices and isinstance(choices[0], dict):
                    delta = choices[0].get("delta")
                    if isinstance(delta, dict):
                        content = delta.get("content")
                        if isinstance(content, str) and content:
                            parts.append(content)
                            yield _sse({"type": "delta", "text": content})
    except GeneratorExit:
        # Client disconnected: closing the httpx stream above cancels upstream work.
        raise
    except httpx.TimeoutException:
        yield _sse({"type": "error", "message": "OpenCode Go took too long to respond. Try again.", "status": 504})
        return
    except httpx.HTTPError as exc:
        yield _sse({"type": "error", "message": f"Could not reach OpenCode Go: {exc}", "status": 502})
        return
    finally:
        client.close()

    reply = "".join(parts).strip()
    if not reply:
        yield _sse({"type": "error", "message": "OpenCode Go returned an empty reply. Try again.", "status": 502})
        return
    yield _sse(
        {
            "type": "done",
            "reply": reply,
            "model": prepared["model"],
            "provider": PROVIDER,
            "session_id": prepared["session_id"],
            "usage": usage,
            "window": prepared.get("window"),
        }
    )
