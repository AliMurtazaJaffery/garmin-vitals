"""FastAPI JSON API for the Garmin Vitals macOS desktop app.

Run from ``backend/``::

    uvicorn app.main:app --reload

Bind address comes from ``HOST`` / ``PORT`` in the repo-root ``.env``
(default ``127.0.0.1:8000``). The macOS menu bar app and dashboard talk to this
local API; there is no browser front end.
"""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager
from typing import Literal

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field, field_validator

from . import activity_analysis, chat, db, evaluator, garmin_auth, garmin_sync, insight_analysis
from .config import get_settings

logger = logging.getLogger("garmin_vitals")
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")


# ---------------------------------------------------------------------------
# Lifespan: schema creation
# ---------------------------------------------------------------------------


@asynccontextmanager
async def lifespan(app: FastAPI):
    settings = get_settings()
    db.init_db()
    logger.info(
        "Garmin Vitals API ready — database: %s · LLM provider: %s",
        settings.db_path,
        settings.llm_provider,
    )
    yield


app = FastAPI(title="Garmin Vitals", version="1.0.0", lifespan=lifespan)

_settings = get_settings()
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

    ``days=0`` returns the entire local archive (all history); otherwise the
    most recent ``days`` rows.
    """
    return db.get_daily_vitals(days)


@app.get("/api/activities")
def activities(limit: int = Query(default=50, ge=1, le=2000)) -> list[dict]:
    """Recent activities ordered descending by start_time."""
    return db.get_recent_activities(limit)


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
        )
    except insight_analysis.InsightAnalysisError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.get("/api/insights")
def insights() -> dict:
    """Archive totals, body composition, personal records and race predictions."""
    return db.get_insights()


@app.get("/api/averages")
def averages() -> dict:
    """Average sleep/health metrics per interval (7D, 14D, 30D, 60D, 90D, 6M, 1Y, All)."""
    return db.get_interval_averages()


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
    """Validate and save an OpenCode Go API key and/or model (stored locally, 0600)."""
    try:
        return chat.save_chat_config(req.api_key, req.model)
    except chat.ChatError as exc:
        raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc


@app.delete("/api/chat/config")
def chat_disconnect() -> dict:
    """Forget the locally saved OpenCode Go API key/model."""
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


if __name__ == "__main__":  # pragma: no cover - convenience runner
    import uvicorn

    runner_settings = get_settings()
    uvicorn.run("app.main:app", host=runner_settings.host, port=runner_settings.port, reload=False)
