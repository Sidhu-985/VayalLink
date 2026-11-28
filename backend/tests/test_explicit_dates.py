"""Rule engine: calendar dates like "December 1st" or "ഡിസംബർ 5"."""
from datetime import date

import pytest

from app.intent import _explicit_date, _norm, extract_intent_rule

TODAY = date(2026, 11, 28)


@pytest.mark.parametrize("text,iso", [
    ("December 1st", "2026-12-01"),
    ("1st of december", "2026-12-01"),
    ("dec 4", "2026-12-04"),
    ("ഡിസംബർ 5", "2026-12-05"),
    ("5 ഡിസംബർ", "2026-12-05"),
    ("decemberil 3", "2026-12-03"),
    ("1/12", "2026-12-01"),
    ("2nd jan", "2027-01-02"),          # already past this year -> next year
])
def test_explicit_dates(text, iso):
    assert _explicit_date(_norm(text), TODAY) == iso


@pytest.mark.parametrize("text", ["tomorrow morning", "2 acre tractor", "maybe 3 acres",
                                  "i may 2 acre", "30 feb"])
def test_not_a_date(text):
    assert _explicit_date(_norm(text), TODAY) is None


def test_rule_engine_fills_iso_date():
    i = extract_intent_rule("I need a tractor on December 31st")
    assert i["date"].endswith("-12-31")
    assert i["field_size"] is None
