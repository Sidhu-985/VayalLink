"""Choosing among listed options (rule fallback; Gemini mocked)."""
import pytest

from app import assistant_pick as ap
from app import intent_gemini

BOOKINGS = [
    {"id": "VL3B0502", "label": "VL3B0502 · Tractor ട്രാക്ടർ · Monday തിങ്കൾ 23 Nov · morning രാവിലെ · Ramesh"},
    {"id": "VL9C11AA", "label": "VL9C11AA · Harvester ഹാർവെസ്റ്റർ · Tuesday ചൊവ്വ 24 Nov · evening · Velayudhan"},
    {"id": "VL77D2E0", "label": "VL77D2E0 · Irrigation pump പമ്പ് · Friday വെള്ളി 27 Nov · any time · Abdu"},
]


@pytest.fixture(autouse=True)
def no_gemini(monkeypatch):
    monkeypatch.delenv("GOOGLE_GEMINI_API_KEY", raising=False)
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)


@pytest.mark.parametrize("text,expected", [
    ("the harvester one", "VL9C11AA"),
    ("ഹാർവെസ്റ്റർ", "VL9C11AA"),
    ("പമ്പ് ബുക്കിങ്", "VL77D2E0"),
    ("monday", "VL3B0502"),
    ("തിങ്കളാഴ്ചത്തെ", "VL3B0502"),
    ("second", "VL9C11AA"),
    ("രണ്ടാമത്തേത്", "VL9C11AA"),
    ("the last one", "VL77D2E0"),
    ("VL77", "VL77D2E0"),
    ("Ramesh's", "VL3B0502"),
])
def test_rule_picker(text, expected):
    assert ap.pick(text, BOOKINGS, "booking") == {"choice": expected, "engine": "rule"}


@pytest.mark.parametrize("text", ["I need a sprayer tomorrow", "hmm", ""])
def test_unclear_or_unrelated_is_none(text):
    assert ap.pick(text, BOOKINGS, "booking")["choice"] is None


def test_gemini_choice_and_fallback(monkeypatch):
    monkeypatch.setenv("GOOGLE_GEMINI_API_KEY", "test-key")
    monkeypatch.setattr(intent_gemini, "generate_json", lambda system, prompt, schema: {"choice": 3})
    assert ap.pick("the one on friday", BOOKINGS) == {"choice": "VL77D2E0", "engine": "gemini"}
    monkeypatch.setattr(intent_gemini, "generate_json", lambda *a: {"choice": 9})      # out of range
    assert ap.pick("x", BOOKINGS)["choice"] is None

    def down(*a):
        raise intent_gemini.GeminiUnavailable("HTTP 429")
    monkeypatch.setattr(intent_gemini, "generate_json", down)
    assert ap.pick("harvester", BOOKINGS) == {"choice": "VL9C11AA", "engine": "rule"}


def test_reschedule_intent_rule_engine():
    from app.intent import extract_intent_rule
    assert extract_intent_rule("എന്റെ ബുക്കിങ് മാറ്റണം")["action"] == "reschedule"
    assert extract_intent_rule("reschedule my tractor to Wednesday")["action"] == "reschedule"
    assert extract_intent_rule("cancel my booking")["action"] == "cancel"
