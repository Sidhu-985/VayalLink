"""Regression tests for the rule-based intent engine (see intent_cases.yaml)."""
from pathlib import Path

import pytest
import yaml

from app.intent import extract_intent_rule

CASES = yaml.safe_load((Path(__file__).parent / "intent_cases.yaml").read_text(encoding="utf-8"))
MIN_ACCURACY = 0.85  # Phase 1 target; raise it as the engine improves


def _mismatches(case: dict) -> dict:
    got = extract_intent_rule(case["text"])
    return {k: (want, got.get(k)) for k, want in case["expect"].items() if got.get(k) != want}


@pytest.mark.parametrize(
    "case",
    [pytest.param(c, marks=pytest.mark.xfail(reason=c["known_gap"], strict=False))
     if c.get("known_gap") else c for c in CASES],
    ids=[c["text"][:48] or "<empty>" for c in CASES],
)
def test_case(case):
    bad = _mismatches(case)
    assert not bad, f"{case['text']!r}: field -> (expected, got): {bad}"


def test_overall_accuracy():
    passed = sum(1 for c in CASES if not _mismatches(c))
    accuracy = passed / len(CASES)
    print(f"\nintent accuracy: {passed}/{len(CASES)} = {accuracy:.0%}")
    assert accuracy >= MIN_ACCURACY


def test_bare_price_question_is_a_question_not_a_booking():
    from app.intent import extract_intent
    for text in ["ട്രാക്ടറിന് എത്ര രൂപയാണ്?", "how much does a tractor cost per hour?", "tractor nu ethra rupa aanu?"]:
        assert extract_intent(text, "ml")["action"] == "chat", text
    # With a day it is still a booking.
    assert extract_intent("നാളെ ട്രാക്ടർ വേണം, എത്ര രൂപ ആകും? പാലക്കാട്", "ml")["action"] == "book"


def test_correction_while_a_request_is_open_edits_the_request():
    from app.intent import _correction_of_open_request
    ctx = {"draft": {"equipment": "harvester", "date": "2026-12-19", "location": "Thrissur"}}
    gemini_said = {"action": "reschedule", "date": "2026-12-13", "date_iso": "2026-12-13",
                   "time": "morning", "booking_date": "2026-12-19", "equipment": None}
    out = _correction_of_open_request(gemini_said, "no wait, make it sunday morning instead", ctx)
    assert out["action"] == "book" and out["date_iso"] == "2026-12-13" and out["time"] == "morning"
    assert out["equipment"] == "harvester" and out["booking_date"] is None
    # Naming a booking still means moving that booking.
    assert _correction_of_open_request(gemini_said, "move my booking to sunday", ctx)["action"] == "reschedule"
    # No open request: a reschedule stays a reschedule.
    assert _correction_of_open_request(gemini_said, "change it to sunday", None)["action"] == "reschedule"
