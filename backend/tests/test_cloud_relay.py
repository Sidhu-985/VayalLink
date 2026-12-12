"""A keyless copy borrows voice/AI from a hosted server, and falls back
cleanly when that server is away. The hosted server is faked here."""
import pytest
from fastapi.testclient import TestClient

from app import cloud_relay, speech_config
from app.main import app

client = TestClient(app)
CAPS = {"stt": {"available": True}, "tts": {"available": True}, "intent_engine": "gemini"}


@pytest.fixture
def keyless(monkeypatch):
    for var in ("STT_PROVIDER", "TTS_PROVIDER", "GOOGLE_APPLICATION_CREDENTIALS", "GOOGLE_SPEECH_ADC"):
        monkeypatch.delenv(var, raising=False)
    monkeypatch.setattr(speech_config.shutil, "which", lambda _: None)
    monkeypatch.setenv("CLOUD_AI_URL", "https://cloud.example")


def _cloud(monkeypatch, up: bool):
    async def caps():
        return CAPS if up else None

    async def stt(audio, name, lang):
        return {"text": "നാളെ ട്രാക്ടർ വേണം", "confidence": 0.9} if up else None

    async def tts(text, lang):
        return b"RIFFfakewav" if up else None

    async def intent(payload):
        return ({"action": "book", "equipment": "tractor", "raw_text": payload["text"],
                 "confidence": 0.9, "missing_fields": [], "engine": "cloud-gemini"} if up else None)

    monkeypatch.setattr(cloud_relay, "capabilities", caps)
    monkeypatch.setattr(cloud_relay, "transcribe", stt)
    monkeypatch.setattr(cloud_relay, "synthesize", tts)
    monkeypatch.setattr(cloud_relay, "extract_intent", intent)


def test_keyless_copy_uses_the_hosted_voice(keyless, monkeypatch):
    _cloud(monkeypatch, up=True)
    caps = client.get("/api/capabilities").json()
    assert caps["stt"]["provider"] == "cloud" and caps["tts"]["provider"] == "cloud"
    assert caps["intent_engine"] == "cloud-gemini"
    r = client.post("/api/stt", data={"lang": "ml-IN"}, files={"file": ("a.wav", b"RIFF....", "audio/wav")})
    assert r.status_code == 200 and r.json()["text"]
    r = client.post("/api/tts", json={"text": "hello", "lang": "en"})
    assert r.status_code == 200 and r.content == b"RIFFfakewav"
    r = client.post("/api/intent", json={"text": "I need a tractor", "lang": "en"})
    assert r.json()["engine"] == "cloud-gemini"


def test_hosted_server_away_falls_back(keyless, monkeypatch):
    _cloud(monkeypatch, up=False)
    caps = client.get("/api/capabilities").json()
    assert caps["stt"]["available"] is False and caps["cloud"]["reachable"] is False
    assert client.post("/api/stt", data={"lang": "ml-IN"},
                       files={"file": ("a.wav", b"RIFF....", "audio/wav")}).status_code == 503
    assert client.post("/api/tts", json={"text": "hello", "lang": "en"}).status_code == 503
    # Understanding still works, locally.
    assert client.post("/api/intent", json={"text": "I need a tractor tomorrow in Palakkad",
                                            "lang": "en"}).json()["engine"] == "rule"


def test_size_caps_and_rate_limit(monkeypatch):
    assert client.post("/api/tts", json={"text": "x" * 1500, "lang": "en"}).status_code == 413
    monkeypatch.setenv("RATE_LIMIT_PER_MIN", "2")
    ip = {"x-forwarded-for": "203.0.113.9"}
    codes = [client.post("/api/intent", json={"text": "hello", "lang": "en"}, headers=ip).status_code
             for _ in range(3)]
    # Over the limit, understanding still works: the free rule engine answers.
    assert codes == [200, 200, 200]
    r = client.post("/api/intent", json={"text": "tractor tomorrow in Palakkad 2 acres", "lang": "en"},
                    headers=ip).json()
    assert r["engine"] == "rule" and r["equipment"] == "tractor"
    assert client.post("/api/assistant/reply", json={"text": "thank you", "lang": "en"},
                       headers=ip).status_code == 200
    # Paid speech still refuses (the app then uses the browser's own speech).
    assert client.post("/api/tts", json={"text": "hi", "lang": "en"}, headers=ip).status_code == 429


def test_over_limit_skips_gemini(monkeypatch):
    from app import intent_gemini
    monkeypatch.setenv("INTENT_ENGINE", "gemini")
    monkeypatch.setenv("GOOGLE_GEMINI_API_KEY", "test-key")
    monkeypatch.setenv("RATE_LIMIT_PER_MIN", "1")
    called = []

    def fake_urlopen(*a, **k):
        called.append(1)
        raise OSError("no network in tests")

    monkeypatch.setattr(intent_gemini.urllib.request, "urlopen", fake_urlopen)
    monkeypatch.setattr(intent_gemini, "_paused_until", 0.0)
    ip = {"x-forwarded-for": "203.0.113.77"}
    with TestClient(app) as c:   # runs startup, so the tables exist
        c.post("/api/intent", json={"text": "hello", "lang": "en"}, headers=ip)   # within budget
        monkeypatch.setattr(intent_gemini, "_paused_until", 0.0)  # forget the fake network error
        n = len(called)
        r = c.post("/api/intent", json={"text": "harvester on saturday in Thrissur", "lang": "en"},
                   headers=ip).json()
    assert len(called) == n                       # Gemini was not called
    assert r["engine"] == "rule" and r["equipment"] == "harvester"
    assert "rate limit" in (r.get("fallback_reason") or "")


def test_keyless_copy_borrows_the_hosted_conversation(keyless, monkeypatch):
    monkeypatch.delenv("GOOGLE_GEMINI_API_KEY", raising=False)
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    _cloud(monkeypatch, up=True)
    seen = {}

    async def reply(payload):
        seen["reply"] = payload
        return {"reply": "Yes, I can hear you clearly.", "show_provider_id": None, "engine": "cloud-gemini"}

    async def pick(payload):
        seen["pick"] = payload
        return {"choice": "b", "engine": "cloud-gemini"}

    monkeypatch.setattr(cloud_relay, "reply", reply)
    monkeypatch.setattr(cloud_relay, "pick", pick)
    r = client.post("/api/assistant/reply", json={"text": "can you hear me?", "lang": "en"}).json()
    assert r["reply"].startswith("Yes, I can hear you") and r["engine"] == "cloud-gemini"
    assert seen["reply"]["text"] == "can you hear me?"
    r = client.post("/api/assistant/pick", json={"text": "Joy's one", "kind": "provider",
                                                  "options": [{"id": "a", "label": "Suresh"},
                                                              {"id": "b", "label": "Joy"}]}).json()
    assert r == {"choice": "b", "engine": "cloud-gemini"}


def test_conversation_falls_back_when_cloud_away(keyless, monkeypatch):
    monkeypatch.delenv("GOOGLE_GEMINI_API_KEY", raising=False)
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    _cloud(monkeypatch, up=False)
    r = client.post("/api/assistant/reply", json={"text": "can you hear me?", "lang": "en"}).json()
    assert r["engine"] == "rule" and r["reply"]
