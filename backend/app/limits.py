"""Protects a publicly hosted server's paid APIs (Google speech, Gemini).

Off unless RATE_LIMIT_PER_MIN / RATE_LIMIT_PER_DAY are set, so local use and
tests are unaffected. Counts per client IP, in memory; fine for a single
Cloud Run instance (deploy with --max-instances 1).
"""
import contextvars
import os
import time
from collections import defaultdict, deque

from starlette.middleware.base import BaseHTTPMiddleware
from starlette.responses import JSONResponse

# Endpoints that cost money per call.
PAID_PREFIXES = ("/api/stt", "/api/tts", "/api/intent", "/api/assistant/")

# Over the limit, these don't refuse: they answer with the free built-in rule
# engine instead of Gemini, so a crowded venue Wi-Fi (many people, one public
# IP) never sees "server unreachable". Speech (stt/tts) still gets a 429, and
# the app falls back to the browser's own speech.
SOFT_PREFIXES = ("/api/intent", "/api/assistant/")

# True while serving a request that is over its AI budget: Gemini calls are
# skipped and the rule engine answers (see intent_gemini.generate_json).
AI_BUDGET_EXCEEDED: contextvars.ContextVar[bool] = contextvars.ContextVar("ai_budget_exceeded", default=False)


def ai_budget_exceeded() -> bool:
    return AI_BUDGET_EXCEEDED.get()

MAX_AUDIO_BYTES = 2 * 1024 * 1024   # ~60 s of 16 kHz mono WAV
MAX_TTS_CHARS = 1000


def _limit(name: str) -> int:
    try:
        return int(os.getenv(name, "0"))
    except ValueError:
        return 0


class RateLimit(BaseHTTPMiddleware):
    def __init__(self, app):
        super().__init__(app)
        self.hits: dict[str, deque] = defaultdict(deque)

    @staticmethod
    def _client(request) -> str:
        fwd = request.headers.get("x-forwarded-for")
        if fwd:
            return fwd.split(",")[0].strip()
        return request.client.host if request.client else "unknown"

    async def dispatch(self, request, call_next):
        per_min, per_day = _limit("RATE_LIMIT_PER_MIN"), _limit("RATE_LIMIT_PER_DAY")
        if (per_min or per_day) and request.method == "POST" and request.url.path.startswith(PAID_PREFIXES):
            now = time.time()
            q = self.hits[self._client(request)]
            while q and now - q[0] > 86400:
                q.popleft()
            last_min = sum(1 for t in q if now - t < 60)
            if (per_min and last_min >= per_min) or (per_day and len(q) >= per_day):
                if request.url.path.startswith(SOFT_PREFIXES):
                    token = AI_BUDGET_EXCEEDED.set(True)
                    try:
                        return await call_next(request)
                    finally:
                        AI_BUDGET_EXCEEDED.reset(token)
                return JSONResponse(status_code=429, content={"detail": {
                    "code": "rate_limited",
                    "message": "Too many voice/AI requests from this address. Please wait a minute.",
                }})
            q.append(now)
            if len(self.hits) > 5000:   # don't grow without bound
                self.hits.clear()
        return await call_next(request)
