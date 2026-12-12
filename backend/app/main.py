"""VayalLink FastAPI application.

Run (from the backend/ directory):
    uvicorn app.main:app --reload --host 0.0.0.0 --port 8000

All routes are under /api. Speech and intent routes live here; providers,
calendars, bookings and the waitlist are in api_marketplace.py.
"""
import asyncio
import os
import tempfile
from pathlib import Path

from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse, Response
from fastapi.staticfiles import StaticFiles
from sqlalchemy import func, select
from starlette.background import BackgroundTask

from . import cloud_relay
from . import intent as intent_module
from . import limits
from . import intent_gemini
from . import lifecycle
from . import speech_config
from . import stt as stt_module
from . import tts as tts_module
from .api_marketplace import router as marketplace_router
from .api_weather import router as weather_router
from .database import async_session
from .migrate import migrate
from .models import Provider
from .schemas import IntentRequest, IntentResponse, Message, TTSRequest


app = FastAPI(
    title="VayalLink API",
    description="Voice-first agricultural service coordination platform for Kerala.",
    version="1.0.0",
)

# CORS — allow the Flutter app (and browser dev tools) from anywhere in dev.
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


app.add_middleware(limits.RateLimit)

app.include_router(marketplace_router)
app.include_router(weather_router)

_worker_task = None


@app.on_event("startup")
async def startup() -> None:
    """Upgrade the schema, seed demo data on first run, start the lifecycle worker."""
    global _worker_task
    await migrate()
    if os.getenv("VAYALLINK_NO_SEED", "0") != "1":
        async with async_session() as session:
            count = await session.scalar(select(func.count(Provider.id)))
        if count == 0:
            from .seed import seed  # lazy import to avoid a cycle at module load
            await seed(reset=False)
    if os.getenv("VAYALLINK_NO_WORKER", "0") != "1":
        _worker_task = asyncio.create_task(lifecycle.worker())


@app.on_event("shutdown")
async def shutdown() -> None:
    if _worker_task:
        _worker_task.cancel()


# ---------------------------------------------------------------------------
# Health
# ---------------------------------------------------------------------------
@app.get("/health", response_model=Message)
async def health():
    return {"message": "ok", "detail": "VayalLink API is running"}


@app.get("/api/capabilities")
async def capabilities():
    """What this server can do right now. The app uses it to tell the farmer
    "voice isn't set up, please type" instead of "I didn't understand"."""
    stt = speech_config.configured_provider("stt")
    tts = speech_config.configured_provider("tts")
    engine = intent_module.active_engine()
    cloud = None
    if cloud_relay.enabled() and (stt is None or tts is None or engine == "rule"):
        # No key here: borrow from the hosted server if it answers.
        caps = await cloud_relay.capabilities()
        cloud = {"url": cloud_relay.base_url(), "reachable": caps is not None}
        if stt is None and await cloud_relay.available("stt"):
            stt = "cloud"
        if tts is None and await cloud_relay.available("tts"):
            tts = "cloud"
        if engine == "rule" and await cloud_relay.available("intent"):
            engine = "cloud-gemini"
    return {
        "stt": {"available": stt is not None, "provider": stt},
        "tts": {"available": tts is not None, "provider": tts},
        "intent_engine": engine,
        "gemini": intent_gemini.status(),
        "cloud": cloud,
    }


# ---------------------------------------------------------------------------
# AI: intent extraction
# ---------------------------------------------------------------------------
@app.post("/api/intent", response_model=IntentResponse)
async def extract_intent(req: IntentRequest):
    """Extract structured booking intent from transcribed/typed text."""
    context = req.context.model_dump() if req.context else None
    if (intent_module.active_engine() == "rule" and not limits.ai_budget_exceeded()
            and await cloud_relay.available("intent")):
        remote = await cloud_relay.extract_intent(req.model_dump(mode="json"))
        if remote is not None:
            return remote
    providers = await _provider_directory()
    # The Gemini call is blocking I/O; keep it off the event loop.
    return await asyncio.to_thread(intent_module.extract_intent, req.text, req.lang, context, providers)


async def _provider_directory() -> list:
    """Names, places and machines of all providers, so the assistant can
    recognise "Ramesh" or "രമേഷിന്റെ ട്രാക്ടർ"."""
    from .availability import load_providers
    async with async_session() as db:
        return [{"id": p.id, "name": p.name, "name_en": p.name_en, "location": p.location,
                 "equipment": [e.type for e in p.equipment]} for p in await load_providers(db)]


# ---------------------------------------------------------------------------
# AI: speech-to-text
# ---------------------------------------------------------------------------
@app.post("/api/stt")
async def speech_to_text(file: UploadFile = File(...), lang: str = Form("ml-IN")):
    """Transcribe an uploaded audio file (wav/mp3/m4a) to text.

    `lang` selects the recognition locale (ml-IN / en-IN) so the Google Cloud
    provider transcribes Malayalam correctly. Defaults to ml-IN.
    """
    if speech_config.configured_provider("stt") is None:
        if cloud_relay.enabled():
            audio = await file.read(limits.MAX_AUDIO_BYTES + 1)
            if len(audio) > limits.MAX_AUDIO_BYTES:
                raise HTTPException(status_code=413, detail="recording too long")
            result = await cloud_relay.transcribe(audio, file.filename or "audio.wav", lang)
            if result is not None:
                return JSONResponse(result)
        raise HTTPException(status_code=503, detail=speech_config.unavailable_detail("stt"))
    suffix = Path(file.filename or "audio.wav").suffix or ".wav"
    fd, tmp_path = tempfile.mkstemp(prefix="vl_stt_", suffix=suffix)
    os.close(fd)
    try:
        size = 0
        with open(tmp_path, "wb") as f:
            while True:
                chunk = await file.read(1024 * 64)
                if not chunk:
                    break
                size += len(chunk)
                if size > limits.MAX_AUDIO_BYTES:
                    raise HTTPException(status_code=413, detail="recording too long")
                f.write(chunk)
        result = stt_module.transcribe(tmp_path, lang)
        return JSONResponse(result)
    finally:
        try:
            os.unlink(tmp_path)
        except Exception:
            pass


# ---------------------------------------------------------------------------
# AI: text-to-speech
# ---------------------------------------------------------------------------
@app.post("/api/tts")
async def text_to_speech(req: TTSRequest):
    """Synthesize speech for the given text; returns a .wav audio file."""
    if len(req.text) > limits.MAX_TTS_CHARS:
        raise HTTPException(status_code=413, detail="text too long")
    if speech_config.configured_provider("tts") is None:
        if cloud_relay.enabled():
            audio = await cloud_relay.synthesize(req.text, req.lang or "ml")
            if audio is not None:
                return Response(content=audio, media_type="audio/wav")
        raise HTTPException(status_code=503, detail=speech_config.unavailable_detail("tts"))
    try:
        audio_path = tts_module.synthesize(req.text, req.lang or "ml")
    except Exception as e:
        raise HTTPException(status_code=500, detail=f"tts error: {e}")
    # Delete the temporary WAV once the response has been sent.
    return FileResponse(
        audio_path, media_type="audio/wav", filename="vayallink_tts.wav",
        background=BackgroundTask(_remove_quietly, audio_path),
    )


def _remove_quietly(path: str) -> None:
    try:
        os.unlink(path)
    except OSError:
        pass


# ---------------------------------------------------------------------------
# Web app (Cloud Run image): serve the Flutter web build from the same origin.
# Mounted last so every /api route above wins.
# ---------------------------------------------------------------------------
_web_dir = os.getenv("WEB_DIR")
if _web_dir and os.path.isdir(_web_dir):
    app.mount("/", StaticFiles(directory=_web_dir, html=True), name="web")
