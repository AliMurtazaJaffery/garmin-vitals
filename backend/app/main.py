"""FastAPI JSON API + mobile PWA + remote MCP endpoint for Garmin Vitals.

Run from ``backend/``::

    uvicorn app.main:app --reload

Bind address comes from ``HOST`` / ``PORT`` in the repo-root ``.env``
(default ``127.0.0.1:8000``). This is the single canonical server for the
online macOS menu bar app and the installable mobile PWA at ``/app/`` (root
``/`` redirects there). On the always-on VM it is published on loopback only
and reached privately through Tailscale Serve. ``/mcp`` exposes the same
archive and actions over MCP Streamable HTTP for OpenCode.

``APP_ACCESS_TOKEN`` is a dormant legacy gate for non-loopback ``/api/*``
calls; the Tailscale-only deployment leaves it unset and relies on tailnet
membership, with no token UI or token setup.
"""

from __future__ import annotations

import hmac
import logging
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Literal

from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, RedirectResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles
from mcp.server.streamable_http_manager import StreamableHTTPASGIApp
from mcp.server.transport_security import TransportSecuritySettings
from pydantic import BaseModel, Field, field_validator
from starlette.routing import Route

from . import (
    activity_analysis,
    activity_details,
    baselines,
    chat,
    db,
    environment,
    evaluator,
    garmin_auth,
    garmin_sync,
    insight_analysis,
    mcp_server,
)
from .config import get_settings

logger = logging.getLogger("garmin_vitals")
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")


# ---------------------------------------------------------------------------
# Lifespan: schema creation
# ---------------------------------------------------------------------------


# ---------------------------------------------------------------------------
# MCP Streamable HTTP endpoint (served at /mcp by the same container)
# ---------------------------------------------------------------------------

# Initialize MCPServer's Streamable HTTP session manager. DNS-rebinding host
# checks are disabled because the backend sits behind Tailscale Serve (which
# terminates HTTPS with the VM's .ts.net hostname) and publishes only on
# 127.0.0.1. Access is bounded by tailnet membership.
_mcp_http_app = mcp_server.mcp.streamable_http_app(
    streamable_http_path="/mcp",
    transport_security=TransportSecuritySettings(enable_dns_rebinding_protection=False),
)
_mcp_session_manager = mcp_server.mcp.session_manager


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings = get_settings()
    db.init_db()
    logger.info(
        "Garmin Vitals API ready — database: %s · LLM provider: %s",
        settings.db_path,
        settings.llm_provider,
    )
    async with _mcp_session_manager.run():
        logger.info("MCP Streamable HTTP ready at /mcp")
        yield


app = FastAPI(title="Garmin Vitals", version="1.0.0", lifespan=lifespan)

_settings = get_settings()


@app.middleware("http")
async def access_token_guard(request: Request, call_next):
    """Optional bearer-token gate for non-loopback API access.

    When ``APP_ACCESS_TOKEN`` is set in ``.env``, API calls arriving from another
    machine (e.g. through ``tailscale serve``) must send
    ``Authorization: Bearer <token>``, ``X-App-Token: <token>`` or ``?token=``.
    Loopback calls (local macOS app, scripts inside the server container) stay
    open. The static PWA shell loads without a token and prompts for one when
    the API returns 401.
    """
    token = get_settings().app_access_token
    if not token or not request.url.path.startswith("/api/"):
        return await call_next(request)
    client_host = request.client.host if request.client else ""
    if client_host in ("127.0.0.1", "::1", "localhost", "testclient"):
        return await call_next(request)
    supplied = ""
    auth = request.headers.get("authorization", "")
    if auth.lower().startswith("bearer "):
        supplied = auth[7:].strip()
    if not supplied:
        supplied = (request.headers.get("x-app-token") or request.query_params.get("token") or "").strip()
    if not supplied or not hmac.compare_digest(supplied, token):
        detail = "Access token required." if not supplied else "Invalid access token."
        return JSONResponse({"detail": detail}, status_code=401)
    return await call_next(request)


_origins = list(_settings.cors_origins)
_allow_all = "*" in _origins
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"] if _allow_all else _origins,
    allow_credentials=not _allow_all,
    allow_methods=["*"],
    allow_headers=["*"],
)


# ---------------------------------------------------------------------------
# Request models
# ---------------------------------------------------------------------------


class EvaluateRequest(BaseModel):
    days: int = Field(default=7, ge=0, le=3650)


class GarminLoginRequest(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    password: str = Field(min_length=1, max_length=512)


class GarminMfaRequest(BaseModel):
    login_id: str = Field(min_length=8, max_length=128)
    code: str = Field(min_length=1, max_length=16)


class ChatConfigRequest(BaseModel):
    api_key: str | None = Field(default=None, max_length=512)
    model: str | None = Field(default=None, max_length=128)


class ChatMessageIn(BaseModel):
    role: Literal["user", "assistant"]
    content: str = Field(min_length=1, max_length=8000)


class ChatRequest(BaseModel):
    messages: list[ChatMessageIn] = Field(min_length=1, max_length=40)
    days: int = Field(default=14, ge=0, le=3650)
    session_id: str | None = Field(default=None, max_length=128)


class ActivityAnalysisRequest(BaseModel):
    category_key: str = Field(default="all", max_length=64)


class InsightAnalysisRequest(BaseModel):
    scope: str = Field(default="trend", max_length=32)
    focus: str = Field(default="all", max_length=48)
    days: int = Field(default=0, ge=0, le=3650)
    activity_id: str | None = Field(default=None, max_length=64)
    date: str | None = Field(default=None, max_length=10)


class NoteCreate(BaseModel):
    text: str = Field(min_length=1, max_length=4000)
    mood: int | None = Field(default=None, ge=1, le=5)
    energy: int | None = Field(default=None, ge=1, le=5)
    source: str = Field(default="iphone", max_length=32)

    @field_validator("text")
    @classmethod
    def _clean_text(cls, value: str) -> str:
        cleaned = value.strip()
        if not cleaned:
            raise ValueError("text must not be blank")
        return cleaned

    @field_validator("source")
    @classmethod
    def _clean_source(cls, value: str) -> str:
        cleaned = (value or "iphone").strip().lower()
        return cleaned or "iphone"


# ---------------------------------------------------------------------------
# API
# ---------------------------------------------------------------------------


@app.get("/api/health")
def health() -> dict:
    settings = get_settings()
    return {
        "status": "ok",
        "last_sync": db.get_last_sync(),
        "llm_provider": settings.llm_provider,
        "has_garmin_tokens": garmin_sync.has_garmin_tokens(),
    }


@app.get("/api/today")
def today() -> dict:
    """Latest day's daily_vitals row + today's notes + latest evaluation."""
    day = db.today_str()
    return {
        "date": day,
        "vitals": db.get_latest_vitals(),
        "notes": db.get_notes_for_date(day),
        "evaluation": db.get_latest_evaluation(),
    }


@app.get("/api/history")
def history(days: int = Query(default=14, ge=0, le=3650)) -> list[dict]:
    """Array of daily_vitals ordered ascending by date.

    ``days=0`` returns the entire archive (all history); otherwise the
    most recent ``days`` rows.
    """
    return db.get_daily_vitals(days)


@app.get("/api/naps")
def naps(days: int = Query(default=14, ge=0, le=3650)) -> list[dict]:
    """Recorded naps ascending by day/start (``days=0`` returns all stored naps)."""
    return db.get_naps(days)


@app.get("/api/activities")
def activities(limit: int = Query(default=50, ge=1, le=2000)) -> list[dict]:
    """Recent activities ordered descending by start_time."""
    return db.get_recent_activities(limit)


@app.get("/api/activities/best-efforts")
def activity_best_efforts() -> dict:
    """Fastest 1 km / 5 km / 10 km / half marathon / marathon from recorded laps."""
    return activity_details.compute_best_efforts()


@app.post("/api/activities/details/sync")
def sync_activity_details(force: bool = Query(default=False)) -> dict:
    """Fetch per-activity splits, HR zones and GPS tracks for activities missing them."""
    try:
        return activity_details.sync_activity_details(force=force)
    except garmin_sync.GarminAuthError as exc:
        raise HTTPException(status_code=401, detail=str(exc)) from exc
    except activity_details.ActivityDetailsError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.get("/api/activities/{activity_id}")
def activity_detail(activity_id: str) -> dict:
    """One activity with its GPS track, splits/laps, HR zones and weather context."""
    try:
        return activity_details.get_activity_detail(activity_id)
    except activity_details.ActivityDetailsError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.post("/api/activities/analyze")
def analyze_activities(req: ActivityAnalysisRequest) -> dict:
    """AI analysis of the stored activities for one category (or all)."""
    try:
        return activity_analysis.analyze_activities(req.category_key)
    except activity_analysis.ActivityAnalysisError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.post("/api/analyze")
def analyze_insight(req: InsightAnalysisRequest) -> dict:
    """Contextual AI analysis for a chart, trend, averages card, current section, history or single activity."""
    try:
        return insight_analysis.analyze(
            req.scope,
            req.focus,
            req.days,
            activity_id=req.activity_id,
            date=req.date,
        )
    except insight_analysis.InsightAnalysisError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.get("/api/insights")
def insights() -> dict:
    """Archive totals, body composition, personal records and race predictions."""
    return db.get_insights()


@app.get("/api/baselines")
def baselines_overview(date: str | None = Query(default=None, max_length=10)) -> dict:
    """Personal 90-day baselines and outlier flags for the latest readings."""
    try:
        return baselines.compute_baselines(as_of=date)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.get("/api/averages")
def averages() -> dict:
    """Average sleep/health metrics per interval (3D, 7D, 14D, 30D, 60D, 90D, 6M, 1Y, All)."""
    return db.get_interval_averages()


class EnvironmentLocationRequest(BaseModel):
    city: str | None = Field(default=None, max_length=120)
    latitude: float | None = Field(default=None, ge=-90, le=90)
    longitude: float | None = Field(default=None, ge=-180, le=180)
    name: str | None = Field(default=None, max_length=120)


@app.get("/api/environment")
def environment_overview(days: int = Query(default=400, ge=1, le=3650)) -> dict:
    """Daily weather, air quality (PM2.5 / AQI) and pollen context joined with vitals.

    Also returns correlations (e.g. pollen vs stress, PM2.5 vs stress) and
    per-activity conditions with a heat-adjusted pace for runs/walks.
    """
    return environment.get_environment(days=days)


@app.get("/api/environment/location/search")
def environment_location_search(q: str = Query(min_length=1, max_length=120)) -> dict:
    """Search cities for the weather/air location picker (Open-Meteo geocoding)."""
    try:
        return {"query": q, "results": environment.search_locations(q, limit=6)}
    except environment.EnvironmentSyncError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.put("/api/environment/location")
def environment_location_set(req: EnvironmentLocationRequest) -> dict:
    """Set the weather/air location explicitly (city name or lat/lon).

    Choosing a location overrides the automatic IP-based detection. Existing
    daily environment rows are cleared; run POST /api/environment/sync afterwards
    (the app does this automatically) to refill them for the new place.
    """
    try:
        if req.city and req.city.strip():
            location = environment.set_user_location_city(req.city.strip())
        elif req.latitude is not None and req.longitude is not None:
            location = environment.set_user_location(req.latitude, req.longitude, req.name)
        else:
            raise HTTPException(status_code=400, detail="Provide either 'city' or both 'latitude' and 'longitude'.")
        return {"location": location}
    except environment.EnvironmentSyncError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.delete("/api/environment/location")
def environment_location_reset() -> dict:
    """Forget the chosen/auto location and auto-detect again (IP, then activity GPS)."""
    try:
        return {"location": environment.reset_location()}
    except environment.EnvironmentSyncError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.post("/api/environment/sync")
def environment_sync(
    days: int | None = Query(default=None, ge=1, le=3650),
    start: str | None = Query(default=None, max_length=10),
    end: str | None = Query(default=None, max_length=10),
    refresh_location: bool = Query(default=False),
    force: bool = Query(default=False),
) -> dict:
    """Refresh Open-Meteo weather, air quality and pollen data (free, no API key).

    ``refresh_location=true`` re-detects the automatic IP location now;
    ``force=true`` also refreshes per-activity weather conditions.
    """
    try:
        return environment.sync_environment(
            start_date=start,
            end_date=end,
            days=days,
            force=force,
            refresh_location=refresh_location,
        )
    except environment.EnvironmentSyncError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.get("/api/garmin/status")
def garmin_status() -> dict:
    """Non-secret Garmin connection state for the app's account screen."""
    return garmin_auth.auth_status()


@app.post("/api/garmin/login")
def garmin_login(req: GarminLoginRequest) -> dict:
    """Sign in to Garmin Connect from the UI.

    Returns {"status": "ok"} when tokens were saved, or
    {"status": "mfa_required", "login_id": ...} when Garmin asks for a code.
    """
    try:
        return garmin_auth.start_login(req.email, req.password)
    except garmin_auth.GarminLoginError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.post("/api/garmin/login/mfa")
def garmin_login_mfa(req: GarminMfaRequest) -> dict:
    """Complete a Garmin sign-in with the verification code."""
    try:
        return garmin_auth.complete_mfa(req.login_id, req.code)
    except garmin_auth.GarminLoginError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.post("/api/sync")
def sync(
    days: int = Query(default=14, ge=1, le=3650),
    full: bool = Query(default=False),
) -> dict:
    """Sync Garmin Connect data using cached tokens.

    Normal sync refreshes the last `days` days using Garmin's range endpoints.
    `full=true` discovers the earliest available Garmin data and backfills the
    complete history archive. Existing rows are merged, never deleted.
    Returns 401 when Garmin tokens are missing/expired so the app can prompt
    the user to reconnect in the UI.
    """
    try:
        return garmin_sync.sync_garmin_data(days=days, full=full)
    except garmin_sync.GarminAuthError as exc:
        raise HTTPException(status_code=401, detail=str(exc)) from exc


@app.post("/api/evaluate")
def evaluate(req: EvaluateRequest) -> dict:
    """Run the configured LLM evaluator, persist it and return the evaluation."""
    try:
        return evaluator.evaluate_vitals(req.days)
    except evaluator.EvaluatorError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.get("/api/evaluations/latest")
def latest_evaluation() -> dict | None:
    """Most recent evaluation row, or null if none has been generated yet."""
    return db.get_latest_evaluation()


@app.post("/api/notes")
def create_note(note: NoteCreate) -> dict:
    """Insert a note for today (built for the iPhone Action Button Shortcut)."""
    return db.add_note(
        text=note.text,
        mood=note.mood,
        energy=note.energy,
        source=note.source,
    )


@app.get("/api/notes")
def notes(days: int = Query(default=7, ge=1, le=365)) -> list[dict]:
    """Recent notes, newest first."""
    return db.get_notes(days=days)


# ---------------------------------------------------------------------------
# OpenCode Go chat (streaming, grounded in the local DB snapshot)
# ---------------------------------------------------------------------------


@app.get("/api/chat/status")
def chat_status() -> dict:
    """OpenCode Go connection state: configured, model, masked key hint, Go usage meters."""
    return chat.chat_status()


@app.get("/api/chat/models")
def chat_models() -> dict:
    """Available OpenCode Go chat models for the model picker."""
    return chat.fetch_models()


@app.post("/api/chat/config")
def chat_config(req: ChatConfigRequest) -> dict:
    """Validate and save an OpenCode Go API key and/or model on the server (0600)."""
    try:
        return chat.save_chat_config(req.api_key, req.model)
    except chat.ChatError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.delete("/api/chat/config")
def chat_disconnect() -> dict:
    """Forget the server-saved OpenCode Go API key/model."""
    try:
        return chat.disconnect_chat_config()
    except chat.ChatError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.post("/api/chat")
def chat_complete(req: ChatRequest) -> dict:
    """Non-streaming chat completion grounded in the last `days` of health data."""
    messages = [m.model_dump() for m in req.messages]
    try:
        return chat.complete_chat(messages, req.days, req.session_id)
    except chat.ChatError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.post("/api/chat/stream")
def chat_stream(req: ChatRequest):
    """Streaming chat via Server-Sent Events (delta / done / error events)."""
    messages = [m.model_dump() for m in req.messages]
    try:
        prepared = chat.prepare_chat(messages, req.days, req.session_id, stream=True)
    except chat.ChatError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc
    return StreamingResponse(
        chat.stream_prepared(prepared),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "X-Accel-Buffering": "no",
        },
    )


# ---------------------------------------------------------------------------
# Remote MCP (Streamable HTTP at /mcp)
# ---------------------------------------------------------------------------

app.router.routes.append(
    Route("/mcp", endpoint=StreamableHTTPASGIApp(_mcp_session_manager))
)


# ---------------------------------------------------------------------------
# Mobile PWA (static shell served from /app/)
# ---------------------------------------------------------------------------

PWA_DIR = Path(__file__).resolve().parent / "pwa"
if PWA_DIR.is_dir():
    app.mount("/app", StaticFiles(directory=str(PWA_DIR), html=True), name="pwa")


@app.get("/", include_in_schema=False)
def pwa_root():
    """Redirect the bare server root to the installable mobile web app."""
    return RedirectResponse(url="/app/")


if __name__ == "__main__":  # pragma: no cover - convenience runner
    import uvicorn

    runner_settings = get_settings()
    uvicorn.run("app.main:app", host=runner_settings.host, port=runner_settings.port, reload=False)
