"""Natural, grounded replies for conversational turns.

When the farmer says something that isn't a booking action ("I need a
discount", "that's too expensive", "thank you", "what can you do?"), the
assistant answers like a helpful person at the Krishi Bhavan would, in the
farmer's language, in one to three short sentences, and suggests a next step.

Grounding: the reply may only use the facts passed in (real providers,
rates, distances and free days from the database, plus the app's policies).
It must never invent a discount, a price, availability, or claim that
something was booked or cancelled: actions still go through the app's
confirmed flows. If Gemini is unavailable, a template reply is used.
"""
import json
import logging
from typing import Optional

from . import intent_gemini
from .intent import CHAT_NEGOTIATE, CHAT_SMALLTALK, _has_any

log = logging.getLogger("vayallink.assistant.reply")

POLICY = """- VayalLink shows each machine owner's own rate (per hour, or per acre when the field size is known). The app cannot change or discount an owner's price.
- Ways a farmer can pay less: choose a cheaper or nearer provider; give the field size so the per-acre rate applies when it is cheaper; ask the owner directly when they call to confirm the booking; share one visit with neighbouring farmers (arrange with the owner).
- Bookings are requests until the owner accepts; the farmer is told in My Bookings.
- The app can: book tractors, power tillers, harvesters, irrigation pumps and sprayers; show providers, prices and free days; cancel or reschedule bookings; warn about rain; answer by voice in Malayalam, Manglish or English.
- Provider data is demonstration data in this prototype."""

_SYSTEM = """You are VayalLink's voice assistant, helping small farmers in Kerala rent farm machinery. Speak like a warm, respectful, practical person at the local Krishi Bhavan: short, kind, concrete. No marketing language.

Reply in the farmer's language: LANG=ml -> Malayalam script; LANG=en -> simple English; LANG=manglish -> Manglish written ONLY in English letters (no Malayalam script at all).

Rules:
- 1 to 3 short sentences that can be read aloud. No lists, no emojis, no markdown.
- Use ONLY the FACTS given. Never invent or promise a discount, a price, availability, a phone number, or that anything was booked, cancelled or changed.
- Acknowledge the farmer's feeling or request first (e.g. a price worry), then give the most useful concrete help from the facts (e.g. the cheapest or nearest option with its real price), then one clear next step or question.
- If they ask for a discount: be honest that the app can't change the owner's price, then help them pay less using the facts and policy.
- If you recommend one specific provider from the facts, return its id in show_provider_id so the app can show it; otherwise "none".
- Only call a provider near/nearby if its distance_km is under 15; otherwise mention the place.
- Always say the unit with a price ("₹600 an hour", "₹1,800 per acre"), and the total for their field if the facts give it.
- Don't use gendered or family forms of address (no chetta/chechi/sir/madam); be respectful and neutral.
- Thanks/greetings: reply briefly and warmly and offer help with the next thing."""

_SCHEMA_BASE = {
    "type": "OBJECT",
    "properties": {"reply": {"type": "STRING"}},
    "required": ["reply", "show_provider_id"],
    "propertyOrdering": ["reply", "show_provider_id"],
}


def _schema(provider_ids: list) -> dict:
    s = json.loads(json.dumps(_SCHEMA_BASE))
    s["properties"]["show_provider_id"] = {"type": "STRING", "enum": provider_ids + ["none"]}
    return s


def _fallback(text: str, lang: str, facts: dict) -> dict:
    """Template reply when Gemini isn't available."""
    ml = lang == "ml"
    cheapest = (facts.get("providers") or [None])[0]
    if _has_any(text, CHAT_NEGOTIATE):
        if cheapest and cheapest.get("price_per_hour"):
            name, price = cheapest["name_en"], cheapest["price_per_hour"]
            reply = (f"ഉടമയുടെ വില ആപ്പിന് കുറയ്ക്കാൻ കഴിയില്ല. പക്ഷേ ഏറ്റവും കുറഞ്ഞ നിരക്ക് {name}-ന്റേതാണ്, മണിക്കൂറിന് ₹{price}. അത് നോക്കട്ടെ?"
                     if ml else
                     f"I can't change the owner's price, but the lowest rate is {name}'s at ₹{price} an hour. Shall I show it?")
            return {"reply": reply, "show_provider_id": cheapest["id"], "engine": "rule"}
        reply = ("ഉടമയുടെ വില ആപ്പിന് കുറയ്ക്കാൻ കഴിയില്ല. വില കുറഞ്ഞ ദാതാവിനെ കാണിക്കട്ടെ?"
                 if ml else "I can't change the owner's price, but I can show you the cheapest provider. Shall I?")
        return {"reply": reply, "show_provider_id": None, "engine": "rule"}
    if _has_any(text, ["thank", "nanni", "നന്ദി"]):
        return {"reply": "സന്തോഷം! വേറെ എന്തെങ്കിലും വേണോ?" if ml else "You're welcome! Anything else I can help with?",
                "show_provider_id": None, "engine": "rule"}
    reply = ("ട്രാക്ടർ, ടില്ലർ, ഹാർവെസ്റ്റർ, പമ്പ്, സ്പ്രേയർ എന്നിവ ബുക്ക് ചെയ്യാനും ബുക്കിങ് മാറ്റാനും ഞാൻ സഹായിക്കാം. എന്താണ് വേണ്ടത്?"
             if ml else
             "I can help you book a tractor, tiller, harvester, pump or sprayer, or change a booking. What do you need?")
    return {"reply": reply, "show_provider_id": None, "engine": "rule"}


def reply(text: str, lang: str, facts: dict, history: Optional[list] = None) -> dict:
    """{"reply": str, "show_provider_id": str | None, "engine": "gemini" | "rule"}."""
    lang = lang if lang in ("ml", "en", "manglish") else "ml"
    ids = [p["id"] for p in facts.get("providers") or []]
    if intent_gemini.api_key():
        convo = "\n".join(f"{h.get('role', 'farmer')}: {h.get('text', '')}" for h in (history or [])[-6:])
        prompt = (f"LANG={lang}\n\nFACTS:\n{json.dumps(facts, ensure_ascii=False)}\n\nPOLICY:\n{POLICY}\n\n"
                  f"RECENT CONVERSATION:\n{convo or '(none)'}\n\nFarmer said: {text}")
        try:
            raw = intent_gemini.generate_json(_SYSTEM, prompt, _schema(ids))
            out = (raw.get("reply") or "").strip()
            if out:
                pid = raw.get("show_provider_id")
                return {"reply": out[:600], "show_provider_id": pid if pid in ids else None, "engine": "gemini"}
        except intent_gemini.GeminiUnavailable as e:
            log.warning("reply fallback: %s", e)
    return _fallback(text, lang, facts)


__all__ = ["reply", "POLICY", "CHAT_NEGOTIATE", "CHAT_SMALLTALK"]
