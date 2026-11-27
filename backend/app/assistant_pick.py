"""Work out which of several options the farmer meant.

Used when the assistant has shown a short list (several bookings to cancel
or move, or several providers to book) and the farmer answers in their own
words: "the harvester one", "Monday's", "രണ്ടാമത്തേത്", "Ramesh", "VL3B".

Gemini picks when available; otherwise a deterministic matcher looks for a
booking reference, an ordinal ("second", "അവസാനത്തെ"), or the words of an
option's label. Returning None is a valid answer: the app then asks again or
treats the sentence as a new request. Nothing is acted on here; the app still
asks the farmer to confirm.
"""
import logging
import re
from typing import Optional

from . import intent_gemini
from .intent import _contains, _norm

log = logging.getLogger("vayallink.assistant.pick")

_ORDINALS = [
    (0, ["first", "1st", "number 1", "onnamathe", "onnaamathe", "ഒന്നാമത്", "ആദ്യ", "aadyathe"]),
    (1, ["second", "2nd", "number 2", "randamathe", "രണ്ടാമ", "randaamathe"]),
    (2, ["third", "3rd", "number 3", "moonnamathe", "മൂന്നാമ"]),
    (3, ["fourth", "4th", "number 4", "naalamathe", "നാലാമ"]),
    (4, ["fifth", "5th", "number 5", "anjamathe", "അഞ്ചാമ"]),
    (-1, ["last", "avasaanathe", "അവസാന"]),
]

_SYSTEM = """A farmer in Kerala is choosing one item from a numbered list that a voice app just showed them. They may answer in Malayalam, Manglish or English, possibly with speech-recognition errors.

Return the number of the item they mean, or null if their words don't clearly identify exactly one item (or they are saying something unrelated, like a new request). They may refer to an item by its position ("the second one", "രണ്ടാമത്തേത്", "last"), its reference code (VL...), the machine, the day or date, the time of day, the provider's name or place, or the price/distance ("the nearest", "the cheapest"). Never guess between two equally likely items."""

_SCHEMA = {
    "type": "OBJECT",
    "properties": {"choice": {"type": "INTEGER", "nullable": True,
                              "description": "1-based number of the chosen item, or null"}},
    "required": ["choice"],
}


def _rule_pick(text: str, options: list) -> Optional[int]:
    t = _norm(text)
    if not t:
        return None
    # 1. booking reference (at least 4 characters of it, e.g. "VL3B")
    for i, o in enumerate(options):
        oid = _norm(o["id"])
        if len(oid) >= 4 and any(oid.startswith(tok) and len(tok) >= 4 for tok in re.split(r"\s+", t)):
            return i
    # 2. ordinals
    for idx, words in _ORDINALS:
        if any(_contains(t, w) for w in words):
            if -len(options) <= idx < len(options):
                return idx % len(options)
    # 3. "nearest" / "cheapest" rely on list order (providers come nearest first)
    if any(_contains(t, w) for w in ["nearest", "closest", "അടുത്തുള്ള", "ഏറ്റവും അടുത്ത"]):
        return 0
    # 4. word overlap with each label; a unique best match wins
    scores = []
    for o in options:
        words = {w for w in re.split(r"[\s·,/()]+", _norm(o["label"])) if len(w) >= 3}
        scores.append(sum(1 for w in words if _contains(t, w)))
    best = max(scores) if scores else 0
    if best > 0 and scores.count(best) == 1:
        return scores.index(best)
    return None


def pick(text: str, options: list, kind: str = "item") -> dict:
    """options: [{"id": str, "label": str}]. Returns {"choice": id | None, "engine"}."""
    if not options:
        return {"choice": None, "engine": "rule"}
    if len(options) == 1 and text.strip():
        # One option: only a clear reference counts, so "new request" text still falls through.
        idx = _rule_pick(text, options)
        return {"choice": options[idx]["id"] if idx is not None else None, "engine": "rule"}

    if intent_gemini.api_key():
        listing = "\n".join(f"{i + 1}. {o['label']}" for i, o in enumerate(options))
        prompt = f"The list ({kind}s):\n{listing}\n\nFarmer said: {text}"
        try:
            raw = intent_gemini.generate_json(_SYSTEM, prompt, _SCHEMA)
            n = raw.get("choice")
            if isinstance(n, int) and 1 <= n <= len(options):
                return {"choice": options[n - 1]["id"], "engine": "gemini"}
            return {"choice": None, "engine": "gemini"}
        except intent_gemini.GeminiUnavailable as e:
            log.warning("pick fallback: %s", e)
    idx = _rule_pick(text, options)
    return {"choice": options[idx]["id"] if idx is not None else None, "engine": "rule"}
