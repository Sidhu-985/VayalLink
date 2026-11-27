"""Speech-to-text with automatic provider selection.

Provider resolution (in priority order):
  1. Explicit STT_PROVIDER env var ("zai" | "google").
  2. z-ai CLI if the `z-ai` command is found on PATH (the dev sandbox).
  3. Google Cloud Speech if GOOGLE_APPLICATION_CREDENTIALS is set.
  4. Falls back to z-ai, which then returns a clear "not installed" error.

This means the same backend runs unconfigured in the sandbox (z-ai) AND on a
fresh machine once you set GOOGLE_APPLICATION_CREDENTIALS (Google, with
production-grade Malayalam ml-IN recognition).

Input audio: the Flutter app records 16 kHz mono WAV (LINEAR16), which both
z-ai and Google accept directly with no transcoding.
"""
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Optional


# Map the app's language codes to Google Cloud Speech locales.
_GOOGLE_LOCALE = {
    "ml": "ml-IN",
    "manglish": "en-IN",   # Manglish is code-switched; en-IN handles it better
    "en": "en-IN",
    "ml-IN": "ml-IN",
    "en-IN": "en-IN",
}


def _resolve_provider() -> str:
    """Pick the STT provider: explicit env var > z-ai-if-installed > google-if-creds > zai."""
    explicit = os.getenv("STT_PROVIDER")
    if explicit:
        return explicit.lower()
    if shutil.which("z-ai"):
        return "zai"
    if os.getenv("GOOGLE_APPLICATION_CREDENTIALS"):
        return "google"
    return "zai"  # will fail with a clear message


# ---------------------------------------------------------------------------
# z-ai provider (sandbox default; no credentials needed there)
# ---------------------------------------------------------------------------
def _run_zai_asr(audio_path: str) -> dict:
    """Call `z-ai asr` and return {"text", "confidence", "error"?}."""
    if not shutil.which("z-ai"):
        return {
            "text": "", "confidence": 0.0,
            "error": ("z-ai CLI not found on PATH. On your own machine, either install "
                      "the z-ai SDK, or set STT_PROVIDER=google and "
                      "GOOGLE_APPLICATION_CREDENTIALS=/path/to/key.json for Google "
                      "Cloud Speech (ml-IN Malayalam). See backend/README.md."),
        }
    with tempfile.NamedTemporaryFile(mode="w+", suffix=".json", delete=False) as tf:
        out_path = tf.name
    try:
        result = subprocess.run(
            ["z-ai", "asr", "--file", audio_path, "--output", out_path],
            capture_output=True, text=True, timeout=60,
        )
        if result.returncode != 0:
            return {"text": "", "confidence": 0.0,
                    "error": f"z-ai asr failed: {result.stderr.strip()[:200]}"}
        try:
            with open(out_path, "r", encoding="utf-8") as f:
                data = json.load(f)
        except Exception:
            data = {"text": result.stdout.strip()}

        text = ""
        if isinstance(data, dict):
            text = (data.get("text") or data.get("transcript")
                    or data.get("content") or "")
            if not text and "result" in data:
                inner = data["result"]
                if isinstance(inner, dict):
                    text = inner.get("text", "")
                elif isinstance(inner, list) and inner:
                    text = inner[0].get("text", "") if isinstance(inner[0], dict) else str(inner[0])
        elif isinstance(data, str):
            text = data

        conf = 0.80
        if isinstance(data, dict) and "confidence" in data:
            try:
                conf = float(data["confidence"])
            except Exception:
                pass
        elif not text:
            conf = 0.0
        return {"text": text, "confidence": round(conf, 2)}
    except subprocess.TimeoutExpired:
        return {"text": "", "confidence": 0.0, "error": "z-ai asr timeout"}
    except FileNotFoundError:
        return {"text": "", "confidence": 0.0,
                "error": "z-ai CLI not found on PATH (see backend/README.md for Google setup)."}
    except Exception as e:
        return {"text": "", "confidence": 0.0, "error": str(e)[:200]}
    finally:
        try:
            os.unlink(out_path)
        except Exception:
            pass


# ---------------------------------------------------------------------------
# Google Cloud Speech-to-Text (production path; Malayalam ml-IN supported)
# ---------------------------------------------------------------------------
# Farm vocabulary the general Malayalam model mishears without help
# (measured: "ട്രാക്ടർ" -> "പ്രാർത്ഥന" (prayer), "സ്പ്രേയർ" -> "പ്രയർ").
# Passed to Google as phrase hints.
DOMAIN_PHRASES = [
    "ട്രാക്ടർ", "പവർ ടില്ലർ", "ടില്ലർ", "ഹാർവെസ്റ്റർ", "കൊയ്ത്ത് യന്ത്രം", "പമ്പ്",
    "മോട്ടോർ", "സ്പ്രേയർ", "ഏക്കർ", "സെന്റ്", "ബുക്കിങ്", "റദ്ദാക്കണം", "ഓപ്പറേറ്റർ",
    "പാലക്കാട്", "തൃശ്ശൂർ", "മലപ്പുറം", "കോഴിക്കോട്", "വയനാട്", "കണ്ണൂർ", "എറണാകുളം",
    "കോട്ടയം", "ആലപ്പുഴ", "പത്തനംതിട്ട", "ഇടുക്കി", "കൊല്ലം",
    "tractor", "power tiller", "rotavator", "harvester", "pump", "sprayer", "booking",
    "acre", "Palakkad", "Thrissur", "Malappuram", "Kozhikode", "Wayanad", "Kannur",
    "Ernakulam", "Kottayam", "Alappuzha", "Pathanamthitta", "Idukki", "Kollam",
]
PHRASE_BOOST = 15.0

# Model per language, chosen by measurement (see docs/HOW_IT_WORKS.md §3):
# ml-IN: "default" is the only model that honours phrase hints and it got the
# machine name right in 5/5 test sentences; "latest_short" got 0/5.
# en-IN: "latest_short" transcribed cleanly where "default" garbled words.
_GOOGLE_MODEL = {"ml-IN": "default", "en-IN": "latest_short"}

_speech_client = None


def _google_client():
    global _speech_client
    if _speech_client is None:
        from google.cloud import speech
        _speech_client = speech.SpeechClient()
    return _speech_client


def google_recognition_config(locale: str):
    """RecognitionConfig used for a locale (separate for testing)."""
    from google.cloud import speech
    return speech.RecognitionConfig(
        # encoding and sample rate omitted: read from the WAV header
        language_code=locale,
        model=_GOOGLE_MODEL.get(locale, "default"),
        enable_automatic_punctuation=True,
        speech_contexts=[speech.SpeechContext(phrases=DOMAIN_PHRASES, boost=PHRASE_BOOST)],
    )


def _run_google_asr(audio_path: str, lang: str = "ml-IN") -> dict:
    """Transcribe via Google Cloud Speech-to-Text (synchronous, < 60 s audio).

    Requires GOOGLE_APPLICATION_CREDENTIALS pointing to a service-account JSON
    with the Speech-to-Text API enabled.
    """
    try:
        from google.cloud import speech
    except ImportError:
        return {"text": "", "confidence": 0.0,
                "error": "google-cloud-speech not installed. Run: pip install google-cloud-speech"}

    locale = _GOOGLE_LOCALE.get(lang, "ml-IN")
    try:
        client = _google_client()
        with open(audio_path, "rb") as f:
            content = f.read()
        audio = speech.RecognitionAudio(content=content)
        config = google_recognition_config(locale)
        response = client.recognize(config=config, audio=audio, timeout=30)
        parts, confs = [], []
        for r in response.results:
            if r.alternatives:
                parts.append(r.alternatives[0].transcript)
                if r.alternatives[0].confidence:
                    confs.append(float(r.alternatives[0].confidence))
        text = " ".join(parts).strip()
        confidence = (sum(confs) / len(confs)) if confs else (0.85 if text else 0.0)
        return {"text": text, "confidence": round(confidence, 2)}
    except Exception as e:
        msg = str(e)
        if "Could not automatically determine credentials" in msg:
            msg = ("Google credentials not found. Set GOOGLE_APPLICATION_CREDENTIALS "
                   "to a service account JSON key (see backend/README.md).")
        return {"text": "", "confidence": 0.0, "error": f"google asr: {msg[:240]}"}


# ---------------------------------------------------------------------------
# Public entry point
# ---------------------------------------------------------------------------
def transcribe(audio_path: str, lang: str = "ml-IN") -> dict:
    """Transcribe an audio file. Returns {"text", "confidence", "error"?}."""
    if not Path(audio_path).exists():
        return {"text": "", "confidence": 0.0, "error": "audio file not found"}
    provider = _resolve_provider()
    if provider == "google":
        return _run_google_asr(audio_path, lang)
    return _run_zai_asr(audio_path)
