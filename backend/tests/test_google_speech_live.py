"""Live round trip against Google Cloud (costs a few seconds of free-tier audio).

Skipped unless you opt in, so normal test runs never call Google:

    VAYALLINK_LIVE_SPEECH=1 .venv/Scripts/python.exe -X utf8 -m pytest tests/test_google_speech_live.py -q
"""
import os
import tempfile

import pytest

from app import speech_config, stt, tts
from app.intent import extract_intent_rule

pytestmark = pytest.mark.skipif(
    os.getenv("VAYALLINK_LIVE_SPEECH") != "1" or speech_config.configured_provider("stt") != "google",
    reason="set VAYALLINK_LIVE_SPEECH=1 and configure Google credentials to run",
)

CASES = [
    ("ml", "ml-IN", "എനിക്ക് നാളെ രാവിലെ ഒരു ട്രാക്ടർ വേണം. പാലക്കാട്.",
     {"equipment": "tractor", "date": "tomorrow", "location": "Palakkad"}),
    ("ml", "ml-IN", "ഇന്ന് വൈകുന്നേരം സ്പ്രേയർ വേണം.", {"equipment": "sprayer", "date": "today"}),
    ("ml", "ml-IN", "എന്റെ ബുക്കിങ് റദ്ദാക്കണം.", {"action": "cancel"}),
    ("en", "en-IN", "I need a harvester tomorrow morning in Thrissur.",
     {"equipment": "harvester", "date": "tomorrow", "location": "Thrissur"}),
]


@pytest.mark.parametrize("lang,locale,text,expect", CASES, ids=[c[2][:30] for c in CASES])
def test_tts_stt_intent_round_trip(lang, locale, text, expect):
    os.environ["TTS_PROVIDER"] = os.environ["STT_PROVIDER"] = "google"
    wav = tts.synthesize(text, lang)
    try:
        result = stt.transcribe(wav, locale)
    finally:
        os.unlink(wav)
    assert not result.get("error"), result
    got = extract_intent_rule(result["text"])
    assert {k: got[k] for k in expect} == expect, result["text"]
