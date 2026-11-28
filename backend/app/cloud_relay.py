"""Borrow voice and AI from a hosted VayalLink server.

A copy of VayalLink started without keys (for example by hackathon judges with
`docker compose up`) can still talk with Google voices: when CLOUD_AI_URL
points at a hosted VayalLink that has the keys, speech-to-text,
text-to-speech, request understanding and the assistant's conversational
answers (small talk, "which one did you mean") are forwarded there, so the
replies match the hosted site. Bookings and availability always stay local.

Every call fails soft: if the hosted server is slow, asleep or out of quota,
these functions return None and the caller falls back (the browser's own
voice in the web app, the rule engine for understanding).
"""
import os
import time
from typing import Optional

import httpx

_caps_cache: tuple[float, Optional[dict]] = (0.0, None)
_CAPS_OK_TTL = 120     # seconds to trust a good answer
_CAPS_FAIL_TTL = 15    # retry soon after a failure (cold start)


def base_url() -> Optional[str]:
    url = (os.getenv("CLOUD_AI_URL") or "").strip().rstrip("/")
    return url or None


def enabled() -> bool:
    return base_url() is not None


async def capabilities() -> Optional[dict]:
    """The hosted server's /api/capabilities, cached; None if unreachable."""
    global _caps_cache
    url = base_url()
    if url is None:
        return None
    at, caps = _caps_cache
    ttl = _CAPS_OK_TTL if caps is not None else _CAPS_FAIL_TTL
    if time.monotonic() - at < ttl:
        return caps
    try:
        # Generous timeout: a sleeping Cloud Run service takes a few seconds to wake.
        async with httpx.AsyncClient(timeout=10) as c:
            r = await c.get(f"{url}/api/capabilities")
        caps = r.json() if r.status_code == 200 else None
    except Exception:
        caps = None
    _caps_cache = (time.monotonic(), caps)
    return caps


def _mark_down() -> None:
    global _caps_cache
    _caps_cache = (time.monotonic(), None)


async def available(kind: str) -> bool:
    """kind: 'stt' | 'tts' | 'intent'."""
    caps = await capabilities()
    if not caps:
        return False
    if kind == "intent":
        return caps.get("intent_engine") == "gemini"
    return bool((caps.get(kind) or {}).get("available"))


async def transcribe(audio: bytes, filename: str, lang: str) -> Optional[dict]:
    url = base_url()
    if url is None:
        return None
    try:
        async with httpx.AsyncClient(timeout=30) as c:
            r = await c.post(f"{url}/api/stt", data={"lang": lang},
                             files={"file": (filename, audio, "audio/wav")})
        if r.status_code == 200:
            return r.json()
    except Exception:
        pass
    _mark_down()
    return None


async def synthesize(text: str, lang: str) -> Optional[bytes]:
    url = base_url()
    if url is None:
        return None
    try:
        async with httpx.AsyncClient(timeout=30) as c:
            r = await c.post(f"{url}/api/tts", json={"text": text, "lang": lang})
        if r.status_code == 200 and r.content:
            return r.content
    except Exception:
        pass
    _mark_down()
    return None


async def extract_intent(payload: dict) -> Optional[dict]:
    """Ask the hosted Gemini to understand a request. Short timeout: the
    local rule engine is a fine answer if the cloud is slow."""
    url = base_url()
    if url is None:
        return None
    try:
        async with httpx.AsyncClient(timeout=8) as c:
            r = await c.post(f"{url}/api/intent", json=payload)
        if r.status_code == 200:
            data = r.json()
            data["engine"] = f"cloud-{data.get('engine') or 'gemini'}"
            return data
    except Exception:
        pass
    _mark_down()
    return None


async def _post_json(path: str, payload: dict, timeout: float) -> Optional[dict]:
    url = base_url()
    if url is None:
        return None
    try:
        async with httpx.AsyncClient(timeout=timeout) as c:
            r = await c.post(f"{url}{path}", json=payload)
        if r.status_code == 200:
            data = r.json()
            if data.get("engine") == "gemini":
                data["engine"] = "cloud-gemini"
                return data
            return None  # the hosted server fell back too; answer locally
    except Exception:
        pass
    _mark_down()
    return None


async def reply(payload: dict) -> Optional[dict]:
    """The hosted assistant's answer to a conversational turn (same request
    body as /api/assistant/reply), so a keyless copy talks like the live site."""
    return await _post_json("/api/assistant/reply", payload, timeout=10)


async def pick(payload: dict) -> Optional[dict]:
    """The hosted assistant's reading of "the second one", "Joy's tractor"."""
    return await _post_json("/api/assistant/pick", payload, timeout=8)
