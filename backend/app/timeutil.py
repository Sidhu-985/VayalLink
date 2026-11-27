"""Dates, time slots and the legacy relative-date words.

All service times are India Standard Time. IST has no daylight saving, so a
fixed +05:30 offset is exact and avoids needing the tz database on Windows.
Datetimes are stored *naive* in IST in the database.

Legacy clients (the current Flutter app, the rule intent engine) speak in
words: today, tomorrow, day_after_tomorrow, monday..sunday. Everything new
speaks ISO dates (YYYY-MM-DD). This module converts between the two.
"""
from datetime import date, datetime, time, timedelta, timezone
from typing import Optional, Tuple

IST = timezone(timedelta(hours=5, minutes=30))

# How far ahead farmers can book.
BOOKING_HORIZON_DAYS = 60

WEEKDAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]

# Bookable slots. "any" in the legacy API means the whole working day.
SLOTS = {
    "morning": (time(6, 0), time(10, 0)),
    "afternoon": (time(10, 0), time(14, 0)),
    "evening": (time(14, 0), time(18, 0)),
}
FULL_DAY = "any"
SLOT_ORDER = ["morning", "afternoon", "evening"]

_MONTHS_EN = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
_WEEKDAY_ML = ["തിങ്കൾ", "ചൊവ്വ", "ബുധൻ", "വ്യാഴം", "വെള്ളി", "ശനി", "ഞായർ"]


def now_ist() -> datetime:
    """Current IST time as a naive datetime (the storage convention)."""
    return datetime.now(IST).replace(tzinfo=None)


def utc_now() -> datetime:
    """Naive UTC timestamp (used for created_at, which predates IST storage)."""
    return datetime.now(timezone.utc).replace(tzinfo=None)


def today_ist() -> date:
    return now_ist().date()


def resolve_date(value: Optional[str], today: Optional[date] = None) -> Optional[date]:
    """'2026-12-25' / 'tomorrow' / 'monday' -> date. Weekday names mean the
    next occurrence strictly after today ("Monday" said on a Monday is next week).
    Returns None for None/empty; raises ValueError for anything unrecognised."""
    if not value:
        return None
    today = today or today_ist()
    v = value.strip().lower()
    if v == "today":
        return today
    if v == "tomorrow":
        return today + timedelta(days=1)
    if v == "day_after_tomorrow":
        return today + timedelta(days=2)
    if v in WEEKDAYS:
        ahead = (WEEKDAYS.index(v) - today.weekday()) % 7 or 7
        return today + timedelta(days=ahead)
    return date.fromisoformat(v)


def relative_word(d: Optional[date], today: Optional[date] = None) -> Optional[str]:
    """Inverse of resolve_date for the next 7 days; None otherwise."""
    if d is None:
        return None
    today = today or today_ist()
    delta = (d - today).days
    if delta == 0:
        return "today"
    if delta == 1:
        return "tomorrow"
    if delta == 2:
        return "day_after_tomorrow"
    if 3 <= delta <= 7:
        return WEEKDAYS[d.weekday()]
    return None


def legacy_date_value(d: Optional[date]) -> Optional[str]:
    """What old clients get in a `date` field: a word for the coming week,
    otherwise the ISO date."""
    if d is None:
        return None
    return relative_word(d) or d.isoformat()


def date_label(d: Optional[date]) -> str:
    """Bilingual label, e.g. 'നാളെ · Tomorrow' or 'വെള്ളി · Fri 25 Dec'."""
    if d is None:
        return ""
    word = relative_word(d)
    if word in ("today", "tomorrow", "day_after_tomorrow"):
        from .constants import DATE_LABELS
        return DATE_LABELS[word]
    en = f"{d.strftime('%a')} {d.day} {_MONTHS_EN[d.month - 1]}"
    if d.year != today_ist().year:
        en += f" {d.year}"
    return f"{_WEEKDAY_ML[d.weekday()]} · {en}"


def normalize_slot(value: Optional[str]) -> str:
    v = (value or FULL_DAY).strip().lower()
    if v in SLOTS or v == FULL_DAY:
        return v
    if v in ("full_day", "full", "day"):
        return FULL_DAY
    raise ValueError(f"unknown time slot: {value}")


def slot_range(d: date, slot: str) -> Tuple[datetime, datetime]:
    """Start/end (naive IST) for a slot on a date. 'any' = the full working day."""
    slot = normalize_slot(slot)
    if slot == FULL_DAY:
        start, end = SLOTS["morning"][0], SLOTS["evening"][1]
    else:
        start, end = SLOTS[slot]
    return datetime.combine(d, start), datetime.combine(d, end)
