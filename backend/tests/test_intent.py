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
