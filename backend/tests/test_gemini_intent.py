"""Gemini intent engine without the network: validation, dates, context,
fallback and back-off. Live accuracy is measured by tests/eval_gemini.py."""
import json
from datetime import date

import pytest

from app import intent as intent_module
from app import intent_gemini as g

TODAY = date(2026, 11, 20)  # a Friday


def raw(**kw):
    base = {"action": "none", "equipment": "none", "unsupported_equipment": "none", "date": None,
            "time": "none", "field_size_acres": None, "district": "none", "price_per_hour": None}
    return {**base, **kw}


def test_normalize_maps_fields_and_dates():
    out = g.normalize(raw(action="book", equipment="tractor", date="2026-11-21", time="morning",
                          field_size_acres=2.5, district="Palakkad"), "x", today=TODAY)
    assert out["equipment"] == "tractor" and out["time"] == "morning"
    assert out["field_size"] == 2.5                     # exact area: priced on 2.5, not 3
    assert out["date_iso"] == "2026-11-21"
    assert out["location"] == "Palakkad" and out["missing_fields"] == []
    assert out["engine"] == "gemini"


def test_normalize_rejects_bad_values():
    out = g.normalize(raw(action="book", equipment="spaceship", date="2026-02-30",
                          district="Mars", field_size_acres=-1, time="midnight"), "x", today=TODAY)
    assert out["equipment"] is None and out["date"] is None and out["location"] is None
    assert out["field_size"] is None and out["time"] is None
    assert out["missing_fields"] == ["equipment", "date", "location"]
    past = g.normalize(raw(action="book", date="2026-11-01"), "x", today=TODAY)
    assert past["date"] is None


def test_unsupported_kept_next_to_the_suggested_machine():
    out = g.normalize(raw(action="book", equipment="sprayer", unsupported_equipment="drone"), "x", today=TODAY)
    assert out["unsupported_equipment"] == "drone" and out["equipment"] == "sprayer"
    out = g.normalize(raw(action="book", unsupported_equipment="jcb"), "x", today=TODAY)
    assert out["unsupported_equipment"] == "jcb" and out["equipment"] is None


def test_half_acre_stays_half():
    assert g.normalize(raw(field_size_acres=0.5), "അര ഏക്കർ", today=TODAY)["field_size"] == 0.5
    assert g.normalize(raw(field_size_acres=2.0), "x", today=TODAY)["field_size"] == 2


def test_prompt_carries_today_and_context():
    p = g._user_prompt("randu", {"draft": {"equipment": "tractor", "date": None},
                                 "last_question": "field_size"}, TODAY)
    assert "Friday 2026-11-20" in p
    assert "Friday 2026-11-27" in p and "Saturday 2026-11-21" in p   # next-7-days list
    assert '"equipment": "tractor"' in p and '"date"' not in p   # empty fields dropped
    assert "just asked for: field_size" in p and p.endswith("Farmer said: randu")


def test_extract_intent_uses_gemini_then_falls_back(monkeypatch):
    monkeypatch.setenv("INTENT_ENGINE", "gemini")
    monkeypatch.setenv("GOOGLE_GEMINI_API_KEY", "test-key")
    monkeypatch.setattr(g, "_call", lambda prompt, providers=None: raw(action="book", equipment="harvester"))
    out = intent_module.extract_intent("koythinu yanthram venam")
    assert out["engine"] == "gemini" and out["equipment"] == "harvester"

    def boom(prompt, providers=None):
        raise g.GeminiUnavailable("HTTP 402: credits depleted")
    monkeypatch.setattr(g, "_call", boom)
    out = intent_module.extract_intent("nale tractor venam")
    assert out["engine"] == "rule" and out["equipment"] == "tractor"
    assert "402" in out["fallback_reason"] and out["date_iso"]


def test_no_key_means_rule_engine(monkeypatch):
    monkeypatch.delenv("INTENT_ENGINE", raising=False)
    monkeypatch.delenv("GOOGLE_GEMINI_API_KEY", raising=False)
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    assert intent_module.active_engine() == "rule"


def test_billing_error_pauses_gemini(monkeypatch):
    import io
    import urllib.error
    calls = {"n": 0}

    def fake_urlopen(req, timeout):
        calls["n"] += 1
        body = io.BytesIO(json.dumps({"error": {"message": "credits depleted"}}).encode())
        raise urllib.error.HTTPError(req.full_url, 402, "Payment Required", {}, body)

    monkeypatch.setenv("GOOGLE_GEMINI_API_KEY", "test-key")
    monkeypatch.setattr(g.urllib.request, "urlopen", fake_urlopen)
    monkeypatch.setattr(g, "_paused_until", 0.0)
    with pytest.raises(g.GeminiUnavailable, match="402"):
        g._call("x")
    with pytest.raises(g.GeminiUnavailable, match="paused"):
        g._call("x")                       # skipped without a network call
    assert calls["n"] == 1
    assert g.status()["paused_seconds"] > 0
    monkeypatch.setattr(g, "_paused_until", 0.0)


PROVIDERS = [{"id": "P001", "name": "രമേഷ് മുതലാലി", "name_en": "Ramesh", "location": "Palakkad", "equipment": ["tractor"]},
             {"id": "P005", "name": "ജോയ്", "name_en": "Joy", "location": "Wayanad", "equipment": ["tractor", "power_tiller"]}]


def test_provider_names_rule_engine():
    from app.intent import extract_intent_rule
    assert extract_intent_rule("Ramesh", PROVIDERS)["action"] == "provider_info"
    assert extract_intent_rule("Ramesh", PROVIDERS)["provider_id"] == "P001"
    assert extract_intent_rule("രമേഷിന്റെ യന്ത്രങ്ങൾ", PROVIDERS)["provider_id"] == "P001"
    booked = extract_intent_rule("book Joy's tractor for Monday", PROVIDERS)
    assert booked["action"] == "book" and booked["provider_id"] == "P005" and booked["equipment"] == "tractor"
    assert extract_intent_rule("enjoy the day", PROVIDERS)["provider_id"] is None     # not "Joy"
    assert extract_intent_rule("cancel Ramesh booking", PROVIDERS)["action"] == "cancel"


def test_gemini_provider_id_is_validated():
    out = g.normalize({**raw(action="provider_info"), "provider_id": "P001"}, "x", today=TODAY, providers=PROVIDERS)
    assert out["provider_id"] == "P001" and out["action"] == "provider_info"
    bad = g.normalize({**raw(action="book"), "provider_id": "P999"}, "x", today=TODAY, providers=PROVIDERS)
    assert bad["provider_id"] is None
    assert g._schema_for(PROVIDERS)["properties"]["provider_id"]["enum"] == ["P001", "P005", "none"]
    assert "P001: Ramesh / രമേഷ് മുതലാലി" in g._providers_block(PROVIDERS)
