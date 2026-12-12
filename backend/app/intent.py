"""AI intent extraction — converts farmer speech (text) to structured JSON.

Two engines, selected by the INTENT_ENGINE env var (default "rule"):

  - "rule": deterministic keyword/regex matcher. Fast, offline, no API cost.
            Handles Malayalam script, Manglish (transliterated) and English.
  - "llm":  calls the z-ai chat LLM with a function-calling-style prompt for
            robust handling of code-switched / noisy speech. Falls back to the
            rule engine if the LLM call fails or returns un-parseable JSON.

The rule engine is the default because it is deterministic and instant, which
matters for a confirm-before-act voice flow. Its behaviour is pinned by the
regression set in backend/tests/intent_cases.yaml.
"""
import json
import math
import os
import re
import subprocess
import tempfile
from typing import Optional

from .constants import LOCATION_ML_MAP, LOCATIONS


# ---------------------------------------------------------------------------
# Text normalisation
#
# Malayalam has two encodings for word-final consonants ("chillu"): the atomic
# chillu letters (ർ, ൽ, ൻ …) and consonant + virama (ര്, ല്, ന് …), sometimes
# with a zero-width joiner. Keyboards and speech engines emit either form, so
# both the input and every vocabulary entry are folded to the virama form.
# ---------------------------------------------------------------------------
_CHILLU = {
    "ൺ": "ണ്",  # ൺ -> ണ്
    "ൻ": "ന്",  # ൻ -> ന്
    "ർ": "ര്",  # ർ -> ര്
    "ൽ": "ല്",  # ൽ -> ല്
    "ൾ": "ള്",  # ൾ -> ള്
    "ൿ": "ക്",  # ൿ -> ക്
}


def _norm(text: str) -> str:
    t = (text or "").lower().replace("‍", "").replace("‌", "")
    for k, v in _CHILLU.items():
        t = t.replace(k, v)
    return re.sub(r"\s+", " ", t).strip()


# ---------------------------------------------------------------------------
# Vocabularies — Malayalam script, Manglish transliteration, and English.
# Substring matching (not \b) is used because \b word boundaries do not work
# on Malayalam Unicode characters. Order matters where one word contains
# another (e.g. "marunale" contains "nale").
# ---------------------------------------------------------------------------
EQUIPMENT_VOCAB = {
    "power_tiller": ["power tiller", "powertiller", "പവർ ടില്ലർ", "ടില്ലർ",
                     "tiller", "tillar", "rotavator", "റോട്ടാവേറ്റർ"],
    "harvester": ["harvester", "harvestor", "ഹാർവെസ്റ്റർ", "ഹാർവസ്റ്റർ",
                  "കൊയ്ത്ത് യന്ത്രം", "കൊയ്ത്ത യന്ത്രം", "combine", "കമ്പൈൻ", "കമ്ബൈൻ"],
    "tractor": ["tractor", "tracter", "traktor", "trakttar", "trakkar",
                "ട്രാക്ടർ", "ട്രാക്റ്റർ"],
    "irrigation_pump": ["pump", "പമ്പ്", "പമ്പി", "motor", "മോട്ടോർ", "irrigation"],
    "sprayer": ["sprayer", "സ്പ്രേയർ", "spray", "സ്പ്രേ"],
}

# Farm tasks that imply a machine when none is named.
TASK_VOCAB = {
    "tractor": ["plough", "plow", "ഉഴു", "ഉഴവ", "uzh",
                "nilam orukk", "നിലം ഒരുക്ക"],
    "harvester": ["harvest", "കൊയ്ത്ത", "കൊയ്യ", "koyth", "koyy", "reaping"],
    "sprayer": ["മരുന്നടി", "മരുന്ന് അടി", "marunnadi", "marunnu adi",
                "pesticide", "കീടനാശിനി"],
    "irrigation_pump": ["irrigate", "watering", "നനയ്ക്ക", "നനക്ക", "nanakk",
                        "nanaykk", "vellam adikk", "വെള്ളം അടിക്ക", "വെള്ളം കയറ്റ"],
}

# Machines farmers ask for that VayalLink does not offer yet.
UNSUPPORTED_VOCAB = {
    "jcb": ["jcb", "ജെസിബി", "excavator", "earth mover", "മണ്ണുമാന്തി"],
    "drone": ["drone", "ഡ്രോൺ"],
    "transplanter": ["transplanter", "ഞാറുനടീൽ", "ഞാറ് നടീൽ", "njaru nadeel"],
    "weeder": ["weeder", "കളയെടുക്ക"],
    "truck": ["lorry", "truck", "ലോറി", "tipper"],
}

ACTION_CANCEL = ["cancel", "കാൻസൽ", "റദ്ദ", "raddu", "radd"]
ACTION_RESCHEDULE = ["reschedule", "postpone", "prepone", "change the date", "change date", "move my",
                     "shift my", "maattanam", "matanam", "maatti", "മാറ്റണം", "മാറ്റാമോ", "മാറ്റിവ", "തീയതി മാറ്റ"]
# "Look for other dates": alternatives, next free day, a range of days.
FIND_DATES = ["other date", "other day", "another date", "another day", "different day", "different date",
              "next available", "next free", "any day", "any other", "same week", "that week", "next week",
              "this week", "which days", "when is it free", "when free", "vere divasam", "vere date",
              "മറ്റൊരു ദിവസം", "വേറെ ദിവസം", "ഒഴിവുള്ള ദിവസ", "അടുത്ത ആഴ്ച", "ആ ആഴ്ച", "ഈ ആഴ്ച",
              "ഏത് ദിവസം ഒഴിവ്", "എപ്പോൾ ഒഴിവ്"]

# Talk that isn't a booking action: price negotiation, thanks, greetings,
# "what can you do". These get a natural reply instead of "didn't understand".
CHAT_NEGOTIATE = ["discount", "offer", "concession", "bargain", "too expensive", "expensive", "costly",
                  "cheaper", "kurakkamo", "kurachu tharamo", "vila kurakk", "വില കുറയ്ക്ക", "കുറച്ച് തര",
                  "കുറയ്ക്കാമോ", "ഡിസ്കൗണ്ട്", "കൂടുതലാണ്", "കൂടിയ വില", "koodiya vila", "free aayi"]
CHAT_SMALLTALK = ["thank", "thanks", "nanni", "നന്ദി", "hello", "namaskaram", "നമസ്കാരം", "good morning",
                  "what can you do", "how does this work", "help me", "sahayikkamo", "സഹായിക്കാമോ",
                  "who are you", "നിങ്ങൾ ആരാണ്"]

ACTION_STATUS_STRONG = ["status", "സ്റ്റാറ്റസ്", "സ്ഥിതി", "track my", "booking details"]
BOOKING_WORDS = ["booking", "ബുക്കിങ്", "ബുക്കിംഗ്"]
QUESTION_WORDS = ["എന്താണ്", "എന്തായി", "enthayi", "enthaanu", "enth aanu", "what",
                  "where", "check", "എവിടെ", "evide", "my booking", "ente booking"]
OWNER_WORDS = ["my ", "ente", "എന്റെ", "എൻ്റെ", "എൻറെ"]
AVAILABLE_WORDS = ["available", "ലഭ്യമാണ്", "ലഭ്യം", "labhyam", "free aan",
                   "ഫ്രീ", "ഒഴിവ്", "ozhivu"]
BOOK_WORDS = ["book", "ബുക്ക്", "venam", "വേണം", "want", "need", "require", "hire",
              "rent", "vaadaka", "വാടക", "kittumo", "കിട്ടുമോ"]

# Date words. day_after_tomorrow MUST be checked before tomorrow.
DATE_VOCAB = [
    ("day_after_tomorrow", ["day after tomorrow", "day after", "marunale", "marunaale",
                            "മറുനാളെ", "മറ്റന്നാൾ", "mattannal", "mattanaal"]),
    ("tomorrow", ["tomorrow", "nale", "naale", "നാളെ", "tmrw"]),
    ("today", ["today", "innu", "ഇന്ന്", "ഇന്നു", "ippol thanne", "ഇപ്പോൾ തന്നെ"]),
    ("monday", ["monday", "തിങ്കൾ", "thinkal"]),
    ("tuesday", ["tuesday", "ചൊവ്വ", "chovva"]),
    ("wednesday", ["wednesday", "ബുധൻ", "budhan"]),
    ("thursday", ["thursday", "വ്യാഴം", "വ്യാഴാ", "vyazham", "vyaazham"]),
    ("friday", ["friday", "വെള്ളിയാഴ്ച", "velliyazhcha"]),
    ("saturday", ["saturday", "ശനി", "shani"]),
    ("sunday", ["sunday", "ഞായർ", "njayar"]),
]

TIME_VOCAB = [
    ("morning", ["morning", "ravile", "raavile", "രാവിലെ"]),
    ("afternoon", ["afternoon", "noon", "uchakk", "uchaykk", "ഉച്ചയ്ക്ക്", "ഉച്ചക്ക്"]),
    ("evening", ["evening", "vaikunner", "vaikkunner", "vaikitt", "വൈകുന്നേരം", "വൈകിട്ട്"]),
    ("any", ["any time", "anytime", "eppo venelum", "എപ്പോൾ വേണമെങ്കിലും", "ഏത് സമയവും"]),
]

# Alternative spellings of districts (English / Manglish / old names).
LOCATION_ALIASES = {
    "Palakkad": ["palakkad", "palakad", "palghat"],
    "Thrissur": ["thrissur", "trichur", "trissur"],
    "Kozhikode": ["kozhikode", "kozhikkode", "calicut"],
    "Ernakulam": ["ernakulam", "kochi", "cochin"],
    "Alappuzha": ["alappuzha", "alapuzha", "alleppey"],
    "Kollam": ["kollam", "quilon"],
    "Kannur": ["kannur", "cannanore"],
    "Malappuram": ["malappuram", "malapuram"],
    "Wayanad": ["wayanad", "wynad"],
    "Kottayam": ["kottayam"],
    "Pathanamthitta": ["pathanamthitta"],
    "Idukki": ["idukki"],
}

# Malayalam-script, Manglish-transliterated, and English number words -> value.
NUMBER_WORDS = {
    "ഒരു": 1, "ഒന്ന്": 1, "രണ്ട്": 2, "മൂന്ന്": 3, "നാല്": 4, "അഞ്ച്": 5,
    "ആറ്": 6, "ഏഴ്": 7, "എട്ട്": 8, "ഒമ്പത്": 9, "പത്ത്": 10,
    "oru": 1, "onnu": 1, "randu": 2, "rand": 2, "moonnu": 3, "moonu": 3,
    "naalu": 4, "nalu": 4, "anju": 5, "aaru": 6, "eezhu": 7, "ettu": 8,
    "ombathu": 9, "onbadu": 9, "pathu": 10,
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
    "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
}
_ACRE = r"(?:acres?|ഏക്കര്|ekkar|ekar|eker)"
_CENT = r"(?:cents?|സെന്റ്?)"


_VIRAMA = "്"
_CHILLU_BASES = "രലളണന"  # ര ല ള ണ ന


def _ml_variants(w: str) -> list:
    """Inflected forms of a Malayalam keyword. A word-final chillu takes a
    vowel when a suffix is added, and ർ often becomes റ:
        തിങ്കൾ -> തിങ്കളാഴ്ച,  തൃശ്ശൂർ -> തൃശ്ശൂരിൽ,  ട്രാക്ടർ -> ട്രാക്ടറിന്
    Only single (non-conjunct) chillu consonants are stemmed, so ഇന്ന് (today)
    never turns into a stem that matches ഇന്നലെ (yesterday)."""
    out = [w]
    if len(w) >= 3 and w.endswith(_VIRAMA) and w[-2] in _CHILLU_BASES and w[-3] != _VIRAMA:
        stem = w[:-1]
        out.append(stem)
        if stem.endswith("ര"):                    # ര -> റ
            out.append(stem[:-1] + "റ")
    return out


def _contains(t: str, word: str) -> bool:
    """Latin-script keywords must start at a word boundary, so "innu" (today)
    doesn't match inside "ninnu" (from). Malayalam words use substring
    matching because suffixes attach directly (റദ്ദ -> റദ്ദാക്കണം)."""
    w = _norm(word)
    if w.isascii():
        return re.search(r"(?<![a-z])" + re.escape(w), t) is not None
    return any(v in t for v in _ml_variants(w))


def _has_any(text: str, words) -> bool:
    """Test normalised text for any word in the list."""
    t = _norm(text)
    return any(_contains(t, w) for w in words)


def _first_match(text: str, mapping) -> Optional[str]:
    """Return the first key (dict or list of pairs) whose alias appears in text."""
    items = mapping.items() if isinstance(mapping, dict) else mapping
    for key, words in items:
        if _has_any(text, words):
            return key
    return None


def _acres(value: float):
    """Exact acres, at most 2 decimals; whole numbers stay ints (2, not 2.0)."""
    v = round(value, 2)
    return int(v) if v == int(v) else v


def _field_size(t: str) -> Optional[float]:
    """Acres from '2 acre', '2.5 acres', 'randu ekkar', 'രണ്ട് ഏക്കർ', or
    '50 cent' (100 cents = 1 acre, so 50 cents = 0.5). Never rounded up:
    the price is calculated on the exact area."""
    m = re.search(r"(\d+(?:\.\d+)?)\s*" + _ACRE, t)
    if m and float(m.group(1)) > 0:
        return _acres(float(m.group(1)))
    m = re.search(r"(\d+)\s*" + _CENT, t)
    if m and int(m.group(1)) > 0:
        return _acres(int(m.group(1)) / 100)
    for word, val in NUMBER_WORDS.items():
        w = _norm(word)
        # ASCII words need a left boundary so "fourteen acre" isn't read as "ten".
        prefix = r"(?<![a-z])" if w.isascii() else ""
        if re.search(prefix + re.escape(w) + r"\s*" + _ACRE, t):
            return val
    return None


def _location(t: str) -> Optional[str]:
    for loc, aliases in LOCATION_ALIASES.items():
        if any(_contains(t, a) for a in aliases):
            return loc
    for ml, en in LOCATION_ML_MAP.items():
        if _contains(t, ml):
            return en
    for loc in LOCATIONS:
        if loc.lower() in t:
            return loc
    return None


def _price(t: str) -> Optional[int]:
    """Provider mode: "hourinu 700 rupees", "700 രൂപ", "₹700"."""
    for pat in (r"(\d+)\s*(?:rupees?|rs\b|രൂപ|₹|rupa)",
                r"(?:₹|rs\.?)\s*(\d+)",
                r"(?:hour|മണിക്കൂര്|hourinu)\D{0,8}(\d+)"):
        m = re.search(pat, t)
        if m:
            return int(m.group(1))
    return None


# Month names: English (full and short), Manglish uses the same, Malayalam script.
_MONTHS = [
    ("january", "jan", "ജനുവരി"), ("february", "feb", "ഫെബ്രുവരി"),
    ("march", "mar", "മാർച്ച്"), ("april", "apr", "ഏപ്രിൽ"), ("may", "may", "മേയ്"),
    ("june", "jun", "ജൂൺ"), ("july", "jul", "ജൂലൈ"), ("august", "aug", "ഓഗസ്റ്റ്"),
    ("september", "sep", "സെപ്റ്റംബർ"), ("october", "oct", "ഒക്ടോബർ"),
    ("november", "nov", "നവംബർ"), ("december", "dec", "ഡിസംബർ"),
]
_ORD = r"(?:st|nd|rd|th|ന്|-?ന്)?"


def _explicit_date(t: str, today=None) -> Optional[str]:
    """ISO date from "December 1st", "1st of Dec", "dec 1", "ഡിസംബർ 1",
    "1/12" (day/month). A date already past this year means next year."""
    from datetime import date as _date
    from .timeutil import today_ist
    today = today or today_ist()
    found = None
    for month, (full, short, ml) in enumerate(_MONTHS, start=1):
        names = "|".join(re.escape(n) for n in (full, short, _norm(ml), ml))
        mname = rf"(?<![a-z])(?:{names})(?:il|ile|inu)?(?![a-z])"
        m = (re.search(rf"(\d{{1,2}}){_ORD}\s*(?:of\s+)?{mname}", t)
             or re.search(rf"{mname}\.?\s*(\d{{1,2}}){_ORD}(?!\d)(?!\s*(?:acre|ekk|ഏക്ക|cent|സെന്))", t))
        if m:
            found = (month, int(m.group(1)))
            break
    if not found:
        m = re.search(r"(?<![\d.])(\d{1,2})[/-](\d{1,2})(?![\d/-])", t)
        if m:
            found = (int(m.group(2)), int(m.group(1)))
    if not found:
        return None
    month, day = found
    for year in (today.year, today.year + 1):
        try:
            d = _date(year, month, day)
        except ValueError:
            return None
        if d >= today:
            return d.isoformat()
    return None


# ---------------------------------------------------------------------------
# Rule-based extractor
# ---------------------------------------------------------------------------
def _match_provider(t: str, providers: Optional[list]) -> Optional[str]:
    """Provider id whose English or Malayalam name appears in the text."""
    for pr in providers or []:
        names = [pr.get("name_en") or "", pr.get("name") or ""]
        # Malayalam names: match the first word too ("രമേഷ് മുതലാലി" -> "രമേഷ്")
        if pr.get("name"):
            first = _norm(pr["name"].split()[0])
            names.append(first)
            # Inflected forms drop the final virama: രമേഷ് -> രമേഷിന്റെ ("Ramesh's")
            if first.endswith("്") and len(first) > 3:
                names.append(first[:-1])
        if any(n and len(_norm(n)) >= 3 and _contains(t, n) for n in names):
            return pr["id"]
    return None


def extract_intent_rule(text: str, providers: Optional[list] = None) -> dict:
    text = (text or "").strip()
    t = _norm(text)
    intent = {
        "action": None, "equipment": None, "date": None, "time": None,
        "field_size": None, "location": None, "price_per_hour": None,
        "unsupported_equipment": None, "booking_date": None, "provider_id": None,
        "range_start": None, "range_end": None,
        "confidence": 0.55, "missing_fields": [], "raw_text": text,
    }

    named = _first_match(t, EQUIPMENT_VOCAB)
    inferred = None if named else _first_match(t, TASK_VOCAB)
    unsupported = None if named else _first_match(t, UNSUPPORTED_VOCAB)
    equipment = named or inferred

    # ACTION — cancel > status > provider availability > book
    booking_question = (_has_any(t, BOOKING_WORDS) and _has_any(t, QUESTION_WORDS)
                        and not equipment)
    if _has_any(t, ACTION_RESCHEDULE):
        intent["action"] = "reschedule"
    elif _has_any(t, ACTION_CANCEL):
        intent["action"] = "cancel"
    elif _has_any(t, ACTION_STATUS_STRONG) or booking_question:
        intent["action"] = "status"
    elif _has_any(t, OWNER_WORDS) and _has_any(t, AVAILABLE_WORDS) and named:
        intent["action"] = "add_availability"
    elif equipment or unsupported or _has_any(t, BOOK_WORDS):
        intent["action"] = "book"

    # Conversation and provider names (after the booking actions above).
    intent["provider_id"] = _match_provider(t, providers)
    manage = intent["action"] in ("cancel", "reschedule", "status", "add_availability")
    asks_when_free = (_has_any(t, ["when", "eppol", "എപ്പോൾ", "ethu divasam", "ഏത് ദിവസം"])
                      and _has_any(t, ["free", "available", "ozhiv", "ഒഴിവ്", "labhyam", "ലഭ്യ"]))
    if not manage and (_has_any(t, FIND_DATES) or asks_when_free):
        intent["action"] = "find_dates"
    elif not manage and _has_any(t, CHAT_NEGOTIATE):
        intent["action"] = "chat"
    elif not manage and intent["provider_id"] and not equipment:
        intent["action"] = "provider_info"
    elif intent["action"] is None and not equipment and _has_any(t, CHAT_SMALLTALK):
        intent["action"] = "chat"

    intent["equipment"] = equipment
    intent["unsupported_equipment"] = unsupported
    intent["date"] = _explicit_date(t) or _first_match(t, DATE_VOCAB)
    intent["time"] = _first_match(t, TIME_VOCAB)
    intent["field_size"] = _field_size(t)
    intent["location"] = _location(t)
    intent["price_per_hour"] = _price(t)

    # CONFIDENCE — heuristic based on how many slots were filled
    filled = sum(1 for k in ("equipment", "date", "time", "field_size", "location") if intent[k])
    conf = min(0.55 + filled * 0.12, 0.97)
    if inferred:
        conf -= 0.05  # machine inferred from the task, not named
    if len(text) < 6 and filled == 0:
        conf = 0.30
    intent["confidence"] = round(conf, 2)

    # MISSING FIELDS (for the booking action only)
    if intent["action"] == "book":
        intent["missing_fields"] = [f for f in ("equipment", "date", "location") if not intent[f]]
    if intent["action"] == "find_dates" and intent["date"] == "today" and not _has_any(t, ["today", "innu", "ഇന്ന്"]):
        intent["date"] = None

    intent["engine"] = "rule"
    return intent


# ---------------------------------------------------------------------------
# LLM extractor (optional, via z-ai chat)
# ---------------------------------------------------------------------------
_LLM_SYSTEM = (
    "You are VayalLink's intent parser for a Kerala agricultural voice assistant. "
    "The farmer may speak Malayalam (script), Manglish (Malayalam transliterated into "
    "English), or English, often mixed in one sentence. Extract the booking intent and "
    "respond with ONLY a JSON object — no prose, no markdown. Schema:\n"
    '{"action":"book|cancel|status|add_availability","equipment":'
    '"tractor|power_tiller|harvester|irrigation_pump|sprayer|null","date":'
    '"today|tomorrow|day_after_tomorrow|monday..sunday|null","time":'
    '"morning|afternoon|evening|any|null","field_size":integer|null,"location":'
    '"Palakkad|Malappuram|Thrissur|Kozhikode|Wayanad|Kannur|Ernakulam|Kottayam|'
    'Alappuzha|Pathanamthitta|Idukki|Kollam|null","price_per_hour":integer|null}.'
    "\nUse null for any field you cannot determine. Never guess numbers."
)


def _call_zai_chat(prompt: str) -> Optional[str]:
    """Invoke z-ai chat and return the raw text response, or None on failure."""
    out_path = None
    try:
        with tempfile.NamedTemporaryFile(mode="w+", suffix=".json", delete=False) as tf:
            out_path = tf.name
        result = subprocess.run(
            ["z-ai", "chat", "--prompt", prompt, "--system", _LLM_SYSTEM, "--output", out_path],
            capture_output=True, text=True, timeout=25,
        )
        if result.returncode != 0:
            return None
        try:
            with open(out_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            # z-ai writes {"content": "..."} or similar; handle common shapes.
            if isinstance(data, dict):
                for key in ("content", "text", "response", "message"):
                    if key in data and isinstance(data[key], str):
                        return data[key]
                return json.dumps(data)
            return str(data)
        except Exception:
            # Fall back to stdout if no JSON file written
            return result.stdout.strip() or None
    except Exception:
        return None
    finally:
        if out_path:
            try:
                os.unlink(out_path)
            except Exception:
                pass


def _parse_llm_json(raw: str) -> Optional[dict]:
    """Extract the first {...} block from an LLM response and parse it."""
    if not raw:
        return None
    raw = raw.strip().replace("```json", "").replace("```", "").strip()
    start = raw.find("{")
    if start < 0:
        return None
    depth = 0
    for i in range(start, len(raw)):
        if raw[i] == "{":
            depth += 1
        elif raw[i] == "}":
            depth -= 1
            if depth == 0:
                try:
                    obj = json.loads(raw[start:i + 1])
                except Exception:
                    return None
                allowed = {"action", "equipment", "date", "time", "field_size",
                           "location", "price_per_hour"}
                return {k: (None if v == "null" else v)
                        for k, v in obj.items() if k in allowed}
    return None


def extract_intent_llm(text: str) -> dict:
    """LLM-based extraction with deterministic fallback."""
    parsed = _parse_llm_json(_call_zai_chat(text))
    if not parsed:
        return extract_intent_rule(text)  # never fail the request

    intent = {
        "action": parsed.get("action"),
        "equipment": parsed.get("equipment"),
        "date": parsed.get("date"),
        "time": parsed.get("time"),
        "field_size": parsed.get("field_size"),
        "location": parsed.get("location"),
        "price_per_hour": parsed.get("price_per_hour"),
        "unsupported_equipment": None,
        "confidence": 0.88,
        "missing_fields": [],
        "raw_text": text,
        "engine": "llm",
    }
    if intent["action"] == "book":
        intent["missing_fields"] = [f for f in ("equipment", "date", "location") if not intent[f]]
    return intent


# ---------------------------------------------------------------------------
# Public entry point — selects engine from env
# ---------------------------------------------------------------------------
def active_engine() -> str:
    """The engine that will run: INTENT_ENGINE if usable, else gemini when a
    Gemini key is configured, else the rule engine."""
    import shutil
    from . import intent_gemini
    engine = os.getenv("INTENT_ENGINE", "").lower()
    if not engine:
        engine = "gemini" if intent_gemini.api_key() else "rule"
    if engine == "llm" and not shutil.which("z-ai"):
        return "rule"
    if engine == "gemini" and not intent_gemini.api_key():
        return "rule"
    return engine


def _with_iso_date(intent: dict) -> dict:
    """Rule/llm engines return date words; add the resolved ISO date too."""
    if "date_iso" not in intent:
        from .timeutil import resolve_date
        try:
            d = resolve_date(intent.get("date"))
        except ValueError:
            d = None
        intent["date_iso"] = d.isoformat() if d else None
    return intent


# "How much is a tractor?" with no day is a price question, not a booking:
# answer it (assistant reply, real rates) instead of asking "which day?".
PRICE_QUESTION = ["എത്ര രൂപ", "എത്രയാ", "എത്രയാണ്", "എത്ര ആണ്", "എത്ര ആകും", "എത്രയാകും", "വില എത്ര",
                  "നിരക്ക് എത്ര", "ethra", "ethrya", "how much", "what is the rate", "what's the rate",
                  "price of", "cost of", "rate enthu", "rate entha"]


def _price_question_only(intent: dict, text: str) -> dict:
    if (intent.get("action") in ("book", None) and not intent.get("date") and not intent.get("field_size")
            and not intent.get("time") and any(w in text.lower() for w in PRICE_QUESTION)):
        intent = dict(intent, action="chat", missing_fields=[])
    return intent


def extract_intent(text: str, lang: Optional[str] = None, context: Optional[dict] = None,
                   providers: Optional[list] = None) -> dict:
    """Understand one farmer turn (see _extract), then treat a bare price
    question as a question rather than a half-filled booking."""
    out = _extract(text, lang, context, providers)
    out = _correction_of_open_request(out, text or "", context)
    # Mid-booking, "how much?" is still about that booking: the app's draft
    # keeps it, and the reply quotes the price for it.
    return _price_question_only(out, text or "")


# Words that point at an existing booking rather than the request being made.
EXISTING_BOOKING = ["booking", "booked", "ബുക്കിങ്", "ബുക്കിംഗ്", "ബുക്ക് ചെയ്ത", "ബുക്ക്‌ ചെയ്ത"]


def _correction_of_open_request(intent: dict, text: str, context: Optional[dict]) -> dict:
    """"No wait, make it Sunday" while a request is still open (not yet sent)
    corrects that request; it isn't "move one of my bookings". Unless the
    farmer names a booking, a reschedule here becomes an edit of the draft."""
    draft = (context or {}).get("draft") or {}
    if (intent.get("action") == "reschedule" and draft.get("equipment")
            and not any(w in text.lower() for w in EXISTING_BOOKING)):
        intent = dict(intent, action="book", booking_date=None,
                      equipment=intent.get("equipment") or draft.get("equipment"),
                      missing_fields=[])
    return intent


def _extract(text: str, lang: Optional[str] = None, context: Optional[dict] = None,
             providers: Optional[list] = None) -> dict:
    """Extract structured intent from text.

    gemini: AI extraction with conversation context; on any failure (timeout,
    rate limit, bad output) falls back to the rule engine and says why in
    `fallback_reason`, so the voice flow never stops working.
    """
    engine = active_engine()
    if engine == "gemini":
        from . import intent_gemini
        try:
            return intent_gemini.extract(text, context, providers)
        except intent_gemini.GeminiUnavailable as e:
            import logging
            logging.getLogger("vayallink.intent").warning("gemini fallback: %s", e)
            out = _with_iso_date(extract_intent_rule(text, providers))
            out["fallback_reason"] = str(e)[:120]
            return out
    if engine == "llm":
        return _with_iso_date(extract_intent_llm(text))
    return _with_iso_date(extract_intent_rule(text, providers))
