"""Conversational replies: grounded facts, safety of the output, fallbacks."""
import asyncio
import json
from datetime import timedelta

import httpx

from app import assistant_reply as ar
from app import intent_gemini
from app.main import app
from app.seed import seed
from app.timeutil import today_ist


def run(coro_fn):
    async def main():
        await seed(reset=True)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://t") as c:
            await coro_fn(c)
    asyncio.run(main())


def test_discount_fallback_is_honest_and_suggests_cheapest():
    facts = {"providers": [{"id": "P008", "name_en": "Thomas", "price_per_hour": 550},
                           {"id": "P001", "name_en": "Ramesh", "price_per_hour": 600}]}
    r = ar.reply("I need a discount", "en", facts)
    assert r["engine"] == "rule" and r["show_provider_id"] == "P008"
    assert "can't change the owner's price" in r["reply"] and "₹550" in r["reply"]
    assert "നന്ദി" not in ar.reply("thanks", "en", {})["reply"]
    assert ar.reply("നന്ദി", "ml", {})["reply"].startswith("സന്തോഷം")


def test_endpoint_grounds_reply_in_real_providers(monkeypatch):
    seen = {}

    def fake(system, prompt, schema):
        seen["prompt"], seen["schema"] = prompt, schema
        return {"reply": "Thomas has the lowest rate.", "show_provider_id": "P008"}
    monkeypatch.setenv("GOOGLE_GEMINI_API_KEY", "test-key")
    monkeypatch.setattr(intent_gemini, "generate_json", fake)

    async def t(c):
        monday = today_ist() + timedelta(days=(7 - today_ist().weekday()) or 7)
        r = (await c.post("/api/assistant/reply", json={
            "text": "I need a discount", "lang": "en", "district": "Palakkad",
            "draft": {"equipment": "tractor", "date": monday.isoformat(), "field_size": 2.5, "location": "Palakkad"},
            "history": [{"role": "farmer", "text": "tractor monday"}]})).json()
        assert r == {"reply": "Thomas has the lowest rate.", "show_provider_id": "P008", "engine": "gemini"}
        facts = json.loads(seen["prompt"].split("FACTS:\n", 1)[1].split("\n\nPOLICY:", 1)[0])
        rows = facts["providers"]
        assert [x["price_per_hour"] for x in rows] == sorted(x["price_per_hour"] for x in rows)  # cheapest first
        assert all(x["machine"] == "tractor" for x in rows)
        ramesh = next(x for x in rows if x["id"] == "P001")
        assert ramesh["estimated_total_for_field"] == 4500 and ramesh["distance_km"] < 1
        assert "free_on_requested_day" in ramesh
        assert seen["schema"]["properties"]["show_provider_id"]["enum"][-1] == "none"
        assert "tractor monday" in seen["prompt"]                                        # conversation history
    run(t)


def test_invented_provider_ids_are_dropped(monkeypatch):
    monkeypatch.setenv("GOOGLE_GEMINI_API_KEY", "test-key")
    monkeypatch.setattr(intent_gemini, "generate_json", lambda *a: {"reply": "Hi!", "show_provider_id": "P999"})
    assert ar.reply("hello", "en", {"providers": [{"id": "P001"}]})["show_provider_id"] is None

    def down(*a):
        raise intent_gemini.GeminiUnavailable("HTTP 429")
    monkeypatch.setattr(intent_gemini, "generate_json", down)
    assert ar.reply("what can you do", "en", {})["engine"] == "rule"
