"""The API must say clearly when speech isn't configured (503), not return an
empty transcript that the app reads as "I didn't understand you".

TestClient is used without a `with` block, so the startup hook (DB seeding)
does not run — these routes don't touch the database.
"""
import io
import wave

import pytest
from fastapi.testclient import TestClient

from app import speech_config
from app.main import app

client = TestClient(app)


def _wav() -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(b"\x00\x00" * 1600)
    return buf.getvalue()


@pytest.fixture
def no_speech(monkeypatch):
    for var in ("STT_PROVIDER", "TTS_PROVIDER", "GOOGLE_APPLICATION_CREDENTIALS"):
        monkeypatch.delenv(var, raising=False)
    monkeypatch.setattr(speech_config.shutil, "which", lambda _: None)


def test_capabilities_reports_missing_speech(no_speech):
    body = client.get("/api/capabilities").json()
    assert body["stt"] == {"available": False, "provider": None}
    assert body["tts"] == {"available": False, "provider": None}
    assert body["intent_engine"] == "rule"


def test_stt_returns_503_when_unconfigured(no_speech):
    res = client.post("/api/stt", files={"file": ("a.wav", _wav(), "audio/wav")}, data={"lang": "ml-IN"})
    assert res.status_code == 503
    assert res.json()["detail"]["code"] == "stt_unavailable"


def test_tts_returns_503_when_unconfigured(no_speech):
    res = client.post("/api/tts", json={"text": "hello", "lang": "en"})
    assert res.status_code == 503
    assert res.json()["detail"]["code"] == "tts_unavailable"


def test_google_counts_as_configured_only_with_a_real_key_file(no_speech, monkeypatch, tmp_path):
    monkeypatch.setenv("GOOGLE_APPLICATION_CREDENTIALS", str(tmp_path / "missing.json"))
    assert speech_config.configured_provider("stt") is None
    key = tmp_path / "key.json"
    key.write_text("{}")
    monkeypatch.setenv("GOOGLE_APPLICATION_CREDENTIALS", str(key))
    assert speech_config.configured_provider("stt") == "google"
    assert client.get("/api/capabilities").json()["stt"]["provider"] == "google"


def test_intent_exposes_unsupported_equipment():
    body = client.post("/api/intent", json={"text": "JCB venam", "lang": "manglish"}).json()
    assert body["unsupported_equipment"] == "jcb"
    assert body["equipment"] is None
