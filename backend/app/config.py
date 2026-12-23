"""Application settings loaded from the repo-root ``.env`` file (and environment).

All relative paths in ``.env`` (``DB_PATH``, ``GARMIN_TOKEN_DIR``) are resolved
against the repository root so the backend behaves the same whether uvicorn is
started from the repo root or from ``backend/``.
"""

from __future__ import annotations

import os
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path

from dotenv import load_dotenv

# <repo>/backend/app/config.py -> <repo>
REPO_ROOT = Path(__file__).resolve().parents[2]

# Real environment variables always win; a repo-root .env is the canonical file,
# with a cwd .env used only as a fallback for variables not set above.
load_dotenv(REPO_ROOT / ".env", override=False)
load_dotenv(override=False)


def _env_int(name: str, default: int) -> int:
    raw = os.getenv(name)
    if raw is None or raw.strip() == "":
        return default
    try:
        return int(raw.strip())
    except ValueError:
        return default


def _env_str(name: str, default: str = "") -> str:
    raw = os.getenv(name)
    return raw.strip() if raw is not None else default


def _env_float_opt(name: str) -> float | None:
    raw = os.getenv(name)
    if raw is None or raw.strip() == "":
        return None
    try:
        return float(raw.strip())
    except ValueError:
        return None


def _resolve_path(value: str, default: str) -> Path:
    candidate = Path(value.strip() or default).expanduser()
    if not candidate.is_absolute():
        candidate = REPO_ROOT / candidate
    return candidate.resolve()


@dataclass(frozen=True)
class Settings:
    host: str
    port: int
    db_path: Path
    garmin_token_dir: Path
    garmin_email: str
    garmin_password: str
    llm_provider: str
    ollama_base_url: str
    ollama_model: str
    gemini_api_key: str
    gemini_model: str
    openai_api_key: str
    openai_model: str
    anthropic_api_key: str
    anthropic_model: str
    cors_origins: tuple[str, ...]
    opencode_api_key: str
    opencode_go_model: str
    opencode_go_base_url: str
    opencode_hidden_models: tuple[str, ...]
    chat_config_path: Path
    weather_lat: float | None
    weather_lon: float | None
    weather_city: str
    weather_location_name: str
    app_access_token: str


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    cors_raw = _env_str("CORS_ORIGINS", "*")
    origins = tuple(o.strip() for o in cors_raw.split(",") if o.strip()) or ("*",)

    return Settings(
        host=_env_str("HOST", "127.0.0.1") or "127.0.0.1",
        port=_env_int("PORT", 8000),
        db_path=_resolve_path(_env_str("DB_PATH", "./data/garmin_vitals.db"), "./data/garmin_vitals.db"),
        garmin_token_dir=_resolve_path(
            _env_str("GARMIN_TOKEN_DIR", "./.garmin_tokens"), "./.garmin_tokens"
        ),
        garmin_email=_env_str("GARMIN_EMAIL"),
        garmin_password=_env_str("GARMIN_PASSWORD"),
        llm_provider=(_env_str("LLM_PROVIDER", "opencode-go") or "opencode-go").lower(),
        ollama_base_url=(_env_str("OLLAMA_BASE_URL", "http://127.0.0.1:11434") or "http://127.0.0.1:11434").rstrip("/"),
        ollama_model=_env_str("OLLAMA_MODEL", "llama3.2") or "llama3.2",
        gemini_api_key=_env_str("GEMINI_API_KEY"),
        gemini_model=_env_str("GEMINI_MODEL", "gemini-2.5-flash") or "gemini-2.5-flash",
        openai_api_key=_env_str("OPENAI_API_KEY"),
        openai_model=_env_str("OPENAI_MODEL", "gpt-4o-mini") or "gpt-4o-mini",
        anthropic_api_key=_env_str("ANTHROPIC_API_KEY"),
        anthropic_model=_env_str("ANTHROPIC_MODEL", "claude-3-5-haiku-latest") or "claude-3-5-haiku-latest",
        cors_origins=origins,
        opencode_api_key=_env_str("OPENCODE_API_KEY") or _env_str("OPENCODE_GO_API_KEY"),
        opencode_go_model=_env_str("OPENCODE_GO_MODEL", "deepseek-v4.1-flash") or "deepseek-v4.1-flash",
        opencode_go_base_url=(
            _env_str("OPENCODE_GO_BASE_URL", "https://opencode.ai/inference/go")
            or "https://opencode.ai/inference/go"
        ).rstrip("/"),
        opencode_hidden_models=tuple(
            dict.fromkeys(
                part.strip().lower()
                for part in _env_str("OPENCODE_HIDDEN_MODELS").split(",")
                if part.strip()
            )
        ),
        chat_config_path=_resolve_path(
            _env_str("CHAT_CONFIG_PATH", "./data/chat_config.json"), "./data/chat_config.json"
        ),
        weather_lat=_env_float_opt("WEATHER_LAT"),
        weather_lon=_env_float_opt("WEATHER_LON"),
        weather_city=_env_str("WEATHER_CITY"),
        weather_location_name=_env_str("WEATHER_LOCATION_NAME"),
        app_access_token=_env_str("APP_ACCESS_TOKEN"),
    )


def reset_settings_cache() -> None:
    """Clear the cached settings (useful for tests that mutate the environment)."""
    get_settings.cache_clear()


def reload_settings() -> None:
    """Re-read the repo-root ``.env`` and clear cached settings.

    Long-lived helper processes (e.g. the MCP server) call this before reading
    settings so edits to ``LLM_PROVIDER``, API keys, token paths, etc. apply
    without a restart. Explicit environment variables already set by a parent
    process are intentionally overridden by the file in this helper.
    """
    load_dotenv(REPO_ROOT / ".env", override=True)
    get_settings.cache_clear()
