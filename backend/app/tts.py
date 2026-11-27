"""Text-to-speech with automatic provider selection.

Same resolution logic as stt.py:
  1. Explicit TTS_PROVIDER env var ("zai" | "google").
  2. z-ai CLI if found on PATH (dev sandbox).
  3. Google Cloud TTS if GOOGLE_APPLICATION_CREDENTIALS is set.
  4. Falls back to z-ai, which then returns a clear "not installed" error.

The endpoint returns a .wav file; the Flutter app plays it with audioplayers.
"""
import os
import shutil
import subprocess
import tempfile
from pathlib import Path


# z-ai named voices (sandbox). "tongtong" is the multilingual default.
_ZAI_VOICE = {"ml": "tongtong", "manglish": "tongtong", "en": "tongtong"}

# Google Cloud TTS locale + voice selection. Google ships a native Malayalam
# voice (ml-IN) which is far more natural than z-ai's multilingual voice.
_GOOGLE_LOCALE = {"ml": "ml-IN", "manglish": "en-IN", "en": "en-IN"}

# WaveNet voices: natural, and covered by a larger free monthly allowance than
# the premium Chirp voices. Override with GOOGLE_TTS_VOICE_ML / _EN.
_DEFAULT_VOICE = {"ml-IN": "ml-IN-Wavenet-A", "en-IN": "en-IN-Wavenet-A"}

_client = None


def google_voice(locale: str) -> str:
    env = os.getenv("GOOGLE_TTS_VOICE_ML" if locale == "ml-IN" else "GOOGLE_TTS_VOICE_EN")
    return env or _DEFAULT_VOICE.get(locale, "ml-IN-Wavenet-A")


def _tts_client():
    global _client
    if _client is None:
        from google.cloud import texttospeech
        _client = texttospeech.TextToSpeechClient()
    return _client


def _resolve_provider() -> str:
    """Pick the TTS provider: explicit env var > z-ai-if-installed > google-if-creds > zai."""
    explicit = os.getenv("TTS_PROVIDER")
    if explicit:
        return explicit.lower()
    if shutil.which("z-ai"):
        return "zai"
    if os.getenv("GOOGLE_APPLICATION_CREDENTIALS"):
        return "google"
    return "zai"


# ---------------------------------------------------------------------------
# z-ai provider (sandbox default)
# ---------------------------------------------------------------------------
def _run_zai_tts(text: str, out_path: str, lang: str = "ml") -> str:
    """Call `z-ai tts` to write audio to out_path. Returns out_path."""
    if not shutil.which("z-ai"):
        raise RuntimeError(
            "z-ai CLI not found on PATH. On your own machine, either install the "
            "z-ai SDK, or set TTS_PROVIDER=google and "
            "GOOGLE_APPLICATION_CREDENTIALS=/path/to/key.json for Google Cloud TTS "
            "(native Malayalam ml-IN voice). See backend/README.md."
        )
    voice = _ZAI_VOICE.get(lang, "tongtong")
    result = subprocess.run(
        ["z-ai", "tts", "--input", text, "--output", out_path,
         "--voice", voice, "--format", "wav"],
        capture_output=True, text=True, timeout=60,
    )
    if result.returncode != 0:
        raise RuntimeError(f"z-ai tts failed: {result.stderr.strip()[:200]}")
    if not Path(out_path).exists() or Path(out_path).stat().st_size == 0:
        raise RuntimeError("z-ai tts produced no audio")
    return out_path


# ---------------------------------------------------------------------------
# Google Cloud Text-to-Speech (production path; native Malayalam voice)
# ---------------------------------------------------------------------------
def _run_google_tts(text: str, out_path: str, lang: str = "ml") -> str:
    """Synthesize via Google Cloud Text-to-Speech. Returns out_path.

    Requires `pip install google-cloud-texttospeech` and
    GOOGLE_APPLICATION_CREDENTIALS pointing to a service account JSON with the
    Text-to-Speech API enabled. Returns LINEAR16 WAV.
    """
    try:
        from google.cloud import texttospeech
    except ImportError:
        raise RuntimeError(
            "google-cloud-texttospeech not installed. Run: pip install google-cloud-texttospeech")
    locale = _GOOGLE_LOCALE.get(lang, "ml-IN")
    try:
        client = _tts_client()
        synthesis_input = texttospeech.SynthesisInput(text=text)
        voice = texttospeech.VoiceSelectionParams(language_code=locale, name=google_voice(locale))
        audio_config = texttospeech.AudioConfig(
            audio_encoding=texttospeech.AudioEncoding.LINEAR16,
            sample_rate_hertz=16000,
        )
        response = client.synthesize_speech(
            input=synthesis_input, voice=voice, audio_config=audio_config)
        with open(out_path, "wb") as f:
            f.write(response.audio_content)
        if not Path(out_path).exists() or Path(out_path).stat().st_size == 0:
            raise RuntimeError("google tts produced no audio")
        return out_path
    except Exception as e:
        msg = str(e)
        if "Could not automatically determine credentials" in msg:
            msg = ("Google credentials not found. Set GOOGLE_APPLICATION_CREDENTIALS "
                   "to a service account JSON key (see backend/README.md).")
        raise RuntimeError(f"google tts: {msg[:240]}")


# ---------------------------------------------------------------------------
# Public entry point
# ---------------------------------------------------------------------------
def synthesize(text: str, lang: str = "ml") -> str:
    """Synthesize speech for the text. Returns path to a .wav file.

    The caller (FastAPI route) streams the file back and deletes it afterwards.
    """
    if not text.strip():
        raise ValueError("empty text")
    tmp = tempfile.NamedTemporaryFile(suffix=".wav", delete=False)
    tmp.close()
    out_path = tmp.name
    provider = _resolve_provider()
    if provider == "google":
        return _run_google_tts(text, out_path, lang)
    return _run_zai_tts(text, out_path, lang)
