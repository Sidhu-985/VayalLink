"""Gemini-based intent extraction (INTENT_ENGINE=gemini).

Gemini only *proposes* a structured reading of what the farmer said. Nothing
is searched, booked or cancelled without the app's explicit confirmation step,
prices always come from the database, and every field is validated against
the same enums as the rule engine. On any failure (no key, timeout, rate
limit, billing, malformed output) the caller falls back to the rule engine,
so the voice flow never breaks.

Uses the REST API directly (no extra SDK). Settings:
    GOOGLE_GEMINI_API_KEY   API key from Google AI Studio (required)
    GEMINI_MODEL            model id (default chosen by measurement, see docs)
    GEMINI_THINKING_LEVEL   minimal | low | medium | high | off (default minimal)
    GEMINI_TIMEOUT_SECONDS  per-request timeout (default 6)
"""
import json
import logging
import math
import os
import time
import urllib.error
import urllib.request
from datetime import date, timedelta
from typing import Optional

from .constants import LOCATIONS
from .timeutil import BOOKING_HORIZON_DAYS, legacy_date_value, today_ist

log = logging.getLogger("vayallink.intent.gemini")

# Measured 2026-11-20 on tests/intent_cases.yaml: fastest model that matched
# the larger "flash" model's answers (median ~1.4 s vs ~2.5 s).
DEFAULT_MODEL = "gemini-3.5-flash-lite"
DEFAULT_THINKING = "minimal"
API_BASE = "https://generativelanguage.googleapis.com/v1beta/models"

ACTIONS = ["book", "cancel", "reschedule", "status", "add_availability", "provider_info", "find_dates", "chat", "none"]
EQUIPMENT = ["tractor", "power_tiller", "harvester", "irrigation_pump", "sprayer", "none"]
UNSUPPORTED = ["jcb", "drone", "transplanter", "weeder", "truck", "other", "none"]
TIMES = ["morning", "afternoon", "evening", "any", "none"]
DISTRICTS = LOCATIONS + ["Thiruvananthapuram", "Kasaragod"]

_SCHEMA = {
    "type": "OBJECT",
    "properties": {
        "action": {"type": "STRING", "enum": ACTIONS},
        "equipment": {"type": "STRING", "enum": EQUIPMENT},
        "unsupported_equipment": {"type": "STRING", "enum": UNSUPPORTED},
        "range_start": {"type": "STRING", "nullable": True,
                        "description": "find_dates: first day of the range to search, YYYY-MM-DD"},
        "range_end": {"type": "STRING", "nullable": True,
                      "description": "find_dates: last day of the range to search, YYYY-MM-DD"},
        "booking_date": {"type": "STRING", "nullable": True,
                         "description": "reschedule only: YYYY-MM-DD of the EXISTING booking being moved"},
        "date": {"type": "STRING", "nullable": True,
                 "description": "YYYY-MM-DD, or null if no single day was given"},
        "time": {"type": "STRING", "enum": TIMES},
        "field_size_acres": {"type": "NUMBER", "nullable": True},
        "district": {"type": "STRING", "enum": DISTRICTS + ["none"]},
        "price_per_hour": {"type": "INTEGER", "nullable": True},
    },
    "required": ["action", "equipment", "unsupported_equipment", "range_start", "range_end", "booking_date", "date", "time",
                 "field_size_acres", "district", "price_per_hour"],
    "propertyOrdering": ["action", "equipment", "unsupported_equipment", "range_start", "range_end", "booking_date", "date", "time",
                         "field_size_acres", "district", "price_per_hour"],
}

_SYSTEM = """You read what a farmer in Kerala said to VayalLink, a voice app for renting farm machinery, and return JSON only.

The text comes from speech recognition. It may be Malayalam script, Manglish (Malayalam in English letters), English, or a mix, with recognition errors and regional spellings (എൻറെ = എന്റെ, ഇന്നു = ഇന്ന്, തൃശൂർ = തൃശ്ശൂർ, digits for numbers).

Fields:
- action: book (wants a machine, asks if one is available or what it costs; a bare machine name like "tractor" or "power tiller" is book), cancel (wants to cancel a booking), reschedule (wants to move an existing booking to another day or time: reschedule, postpone, മാറ്റണം, maattanam), status (asks about their existing booking), add_availability (a machine OWNER says their own machine is free/available, often with a price), find_dates (they want other or alternative days, the next free day, any day, or a range of days: "look for other dates that same week", "next week?", "when is a tractor free?", "വേറെ ദിവസം നോക്കാമോ"), provider_info (they name a provider from the list, or ask about one, without asking to book: "Ramesh", "what does Joy have?", "രമേഷിന്റെ ട്രാക്ടർ എപ്പോൾ ഫ്രീ ആണ്?"), chat (anything conversational that isn't one of the actions above: asking for a discount or a lower price, saying it's too expensive, complaints, greetings, thanks, "what can you do", general questions), none (only a date, time, place or number with no machine - an answer to a question - or a greeting/thanks). Respect negation: "don't cancel, book a tractor" is book.
- equipment: tractor, power_tiller (also tiller, rotavator), harvester (also combine, കൊയ്ത്ത് യന്ത്രം), irrigation_pump (also pump, motor), sprayer. If no machine is named, infer from the task: ploughing/ഉഴുക/nilam orukkal -> tractor, harvesting/കൊയ്ത്ത് -> harvester, spraying/മരുന്നടി/pesticide -> sprayer, irrigation/watering/നനയ്ക്കൽ -> irrigation_pump. The generic word യന്ത്രം (machine) alone is NOT a pump. Otherwise none.
- unsupported_equipment: if they ask for a machine VayalLink doesn't offer: jcb (excavator), drone, transplanter, weeder, truck (lorry/tipper), other. Otherwise none. Only when they also state a task that a supported machine does ("drone for spraying") set both: unsupported_equipment=drone and equipment=sprayer. With no task stated ("drone for my farm"), equipment is none.
- date: the single service day as YYYY-MM-DD, resolved from TODAY given below. ഇന്ന്/innu/today = today; നാളെ/nale/tomorrow = +1; മറുനാളെ/മറ്റന്നാൾ/marunale/day after tomorrow = +2; a weekday name = that weekday from the "Next 7 days" list (never today, even if today has the same name); "25th December" = that date this year, or next year if already past. Ranges ("next week", "this week"), "yesterday" and anything vague -> null. Never guess.
- For cancel and status, equipment/date/time describe WHICH existing booking they mean ("cancel the harvester on Monday" -> equipment=harvester, date=Monday's date).
- For reschedule, booking_date is the day of the existing booking (if said) and date/time are the NEW day/time ("move my Monday tractor booking to Wednesday" -> booking_date=Monday, date=Wednesday, equipment=tractor). For every other action booking_date is null.
- For find_dates, range_start/range_end give the days to search when a range is said: "that same week" = the week of the request's date given below; "next week" and "this week" = the ranges given below; "after Christmas" = from 26 Dec. Use null for both when no range is said (the app picks one). For every other action they are null.
- time: morning (രാവിലെ/ravile), afternoon (ഉച്ചയ്ക്ക്/uchakku), evening (വൈകുന്നേരം/vaikunneram), any (any time / whole day), none if not said.
- field_size_acres: land size in acres. 100 cents = 1 acre. അര (half) = 0.5. null if not said. Never guess.
- district: one of the Kerala districts listed in the schema (map Malayalam names and old names: Palghat=Palakkad, Calicut=Kozhikode, Trichur=Thrissur, Alleppey=Alappuzha, Kochi/Cochin=Ernakulam, Quilon=Kollam, Cannanore=Kannur). none if not said.
- provider_id: the id of the provider they name, from the PROVIDERS list below (match English or Malayalam names, misspellings, possessives like "Rameshinte"); none if no provider is named. "Book Ramesh's tractor for Monday" is action=book with provider_id set.
- price_per_hour: only for add_availability, the hourly price in rupees if stated; otherwise null.

If the assistant just asked a question, a short reply answers that question (e.g. asked for field size, "two" -> field_size_acres 2; asked for date, "nale" -> tomorrow's date). Only report what this utterance says; don't copy values from the earlier request."""


class GeminiUnavailable(Exception):
    pass


# Back-off: after a failure that will keep happening (billing, bad key) or a
# timeout, skip Gemini for a while so every voice turn doesn't pay for it.
_paused_until = 0.0
_pause_reason = ""
PAUSE_SECONDS = {"billing_or_auth": 600, "rate_limit": 60, "timeout": 60}


def _pause(kind: str, reason: str) -> None:
    global _paused_until, _pause_reason
    _paused_until = time.monotonic() + PAUSE_SECONDS[kind]
    _pause_reason = reason


def api_key() -> Optional[str]:
    return os.getenv("GOOGLE_GEMINI_API_KEY") or os.getenv("GEMINI_API_KEY")


def model_name() -> str:
    return os.getenv("GEMINI_MODEL", DEFAULT_MODEL)


def thinking_level() -> str:
    """GEMINI_THINKING_LEVEL: minimal | low | medium | high | off (= model default)."""
    return os.getenv("GEMINI_THINKING_LEVEL", DEFAULT_THINKING).lower()


def status() -> dict:
    """For /api/capabilities: is Gemini usable right now, and if not, why."""
    remaining = _paused_until - time.monotonic()
    return {"configured": bool(api_key()), "model": model_name(),
            "thinking_level": thinking_level(),
            "paused_seconds": max(0, round(remaining)),
            "last_error": _pause_reason if remaining > 0 else None}


def _user_prompt(text: str, context: Optional[dict], today: date) -> str:
    lines = [f"TODAY: {today.strftime('%A')} {today.isoformat()} (India)"]
    week = [today + timedelta(days=i) for i in range(1, 8)]
    lines.append("Next 7 days (use these for weekday names): "
                 + ", ".join(f"{d.strftime('%A')} {d.isoformat()}" for d in week))
    # Week anchors so "this week", "next week" and "that same week" are copied,
    # not calculated (weeks run Monday to Sunday).
    def _week(d: date) -> str:
        mon = d - timedelta(days=d.weekday())
        return f"Monday {mon.isoformat()} to Sunday {(mon + timedelta(days=6)).isoformat()}"
    lines.append(f"This week: {_week(today)}. Next week: {_week(today + timedelta(days=7))}.")
    draft_date = None
    if context and (context.get("draft") or {}).get("date"):
        try:
            draft_date = date.fromisoformat(str(context["draft"]["date"]))
        except ValueError:
            draft_date = None
    if draft_date:
        lines.append(f"The week of the request's date ({draft_date.isoformat()}, a {draft_date.strftime('%A')}) "
                     f"is {_week(draft_date)}; \"that same week\" means exactly this range.")
    if context:
        draft = {k: v for k, v in (context.get("draft") or {}).items() if v not in (None, "", [])}
        if draft:
            lines.append(f"Request so far (earlier turns): {json.dumps(draft, ensure_ascii=False)}")
        if context.get("last_question"):
            lines.append(f"The assistant just asked for: {context['last_question']}")
    lines.append(f"Farmer said: {text}")
    return "\n".join(lines)


def _providers_block(providers: Optional[list]) -> str:
    if not providers:
        return "PROVIDERS: none listed"
    rows = [f"{p['id']}: {p.get('name_en', '')} / {p.get('name', '')} ({p.get('location', '')}; "
            f"{', '.join(p.get('equipment') or [])})" for p in providers]
    return "PROVIDERS:\n" + "\n".join(rows)


def _schema_for(providers: Optional[list]) -> dict:
    """The response schema, with provider_id limited to the real provider ids."""
    ids = [p["id"] for p in providers or []]
    schema = json.loads(json.dumps(_SCHEMA))
    schema["properties"]["provider_id"] = {"type": "STRING", "enum": ids + ["none"]}
    schema["required"] = schema["required"] + ["provider_id"]
    schema["propertyOrdering"] = schema["propertyOrdering"] + ["provider_id"]
    return schema


def _call(prompt: str, providers: Optional[list] = None) -> dict:
    return generate_json(_SYSTEM, prompt, _schema_for(providers))


def generate_json(system: str, prompt: str, schema: dict) -> dict:
    """One structured-output Gemini call; raises GeminiUnavailable on any
    failure (shared by intent extraction and the option picker)."""
    key = api_key()
    if not key:
        raise GeminiUnavailable("GOOGLE_GEMINI_API_KEY is not set")
    from .limits import ai_budget_exceeded
    if ai_budget_exceeded():
        raise GeminiUnavailable("rate limit for this address reached: using the built-in rule engine")
    body = {
        "systemInstruction": {"parts": [{"text": system}]},
        "contents": [{"role": "user", "parts": [{"text": prompt}]}],
        "generationConfig": {
            "temperature": 0,
            "responseMimeType": "application/json",
            "responseSchema": schema,
        },
    }
    level = thinking_level()
    if level and level != "off":
        # Extraction needs little reasoning; minimal thinking halves latency.
        body["generationConfig"]["thinkingConfig"] = {"thinkingLevel": level}
    req = urllib.request.Request(
        f"{API_BASE}/{model_name()}:generateContent",
        data=json.dumps(body).encode("utf-8"),
        headers={"Content-Type": "application/json", "x-goog-api-key": key},
    )
    if time.monotonic() < _paused_until:
        raise GeminiUnavailable(f"paused after: {_pause_reason}")
    timeout = float(os.getenv("GEMINI_TIMEOUT_SECONDS", "6"))
    try:
        with urllib.request.urlopen(req, timeout=timeout) as res:
            data = json.load(res)
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")
        try:
            detail = json.loads(detail)["error"]["message"]
        except Exception:
            pass
        reason = f"HTTP {e.code}: {str(detail)[:160]}"
        if e.code in (401, 402, 403):
            _pause("billing_or_auth", reason)
        elif e.code == 429:
            _pause("rate_limit", reason)
        raise GeminiUnavailable(reason)
    except Exception as e:  # timeout, DNS, connection reset
        _pause("timeout", f"{type(e).__name__}: {e}")
        raise GeminiUnavailable(f"{type(e).__name__}: {e}")
    try:
        text = data["candidates"][0]["content"]["parts"][0]["text"]
        return json.loads(text)
    except Exception:
        raise GeminiUnavailable(f"unexpected response: {str(data)[:200]}")


def _enum(value, allowed) -> Optional[str]:
    return value if value in allowed and value != "none" else None


def normalize(raw: dict, text: str, today: Optional[date] = None, providers: Optional[list] = None) -> dict:
    """Validate Gemini's JSON into the IntentResponse shape used by the app."""
    today = today or today_ist()
    d_iso = None
    if raw.get("date"):
        try:
            d = date.fromisoformat(str(raw["date"]))
            if today <= d <= today + timedelta(days=BOOKING_HORIZON_DAYS + 305):
                d_iso = d
        except ValueError:
            pass
    def _iso(v):
        try:
            return date.fromisoformat(str(v)).isoformat() if v else None
        except ValueError:
            return None

    booking_iso = None
    if raw.get("booking_date"):
        try:
            booking_iso = date.fromisoformat(str(raw["booking_date"]))
        except ValueError:
            booking_iso = None
    acres = raw.get("field_size_acres")
    try:
        acres = round(float(acres), 2) if acres not in (None, "") and float(acres) > 0 else None
        if acres is not None and acres == int(acres):
            acres = int(acres)
    except (TypeError, ValueError):
        acres = None
    price = raw.get("price_per_hour")
    price = int(price) if isinstance(price, (int, float)) and price > 0 else None

    intent = {
        "action": _enum(raw.get("action"), ACTIONS),
        "equipment": _enum(raw.get("equipment"), EQUIPMENT),
        # Kept even when a supported machine is suggested (drone -> sprayer),
        # so the app can say "drones aren't available, here's a sprayer".
        "unsupported_equipment": _enum(raw.get("unsupported_equipment"), UNSUPPORTED),
        "date": legacy_date_value(d_iso),
        "date_iso": d_iso.isoformat() if d_iso else None,
        "booking_date": booking_iso.isoformat() if booking_iso else None,
        "range_start": _iso(raw.get("range_start")),
        "range_end": _iso(raw.get("range_end")),
        "time": _enum(raw.get("time"), TIMES),
        "field_size": acres,
        "location": _enum(raw.get("district"), DISTRICTS),
        "price_per_hour": price,
        "provider_id": raw.get("provider_id") if raw.get("provider_id") in {p["id"] for p in providers or []} else None,
        "raw_text": text,
        "engine": "gemini",
        "missing_fields": [],
    }
    filled = sum(1 for k in ("equipment", "date", "time", "field_size", "location") if intent[k])
    intent["confidence"] = 0.9 if (filled or intent["action"]) else 0.5
    if intent["action"] == "book":
        intent["missing_fields"] = [f for f in ("equipment", "date", "location") if not intent[f]]
    return intent


def extract(text: str, context: Optional[dict] = None, providers: Optional[list] = None) -> dict:
    """Raises GeminiUnavailable on any problem; the caller falls back."""
    started = time.monotonic()
    prompt = _providers_block(providers) + "\n\n" + _user_prompt(text, context, today_ist())
    raw = _call(prompt, providers)
    out = normalize(raw, text, providers=providers)
    log.info("gemini intent in %.2fs: %s", time.monotonic() - started,
             {k: out[k] for k in ("action", "equipment", "date", "time", "field_size", "location")})
    return out
