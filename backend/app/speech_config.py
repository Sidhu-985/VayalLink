"""Tells whether a speech provider is actually usable on this server.

`stt.py` / `tts.py` always pick *some* provider name, even when nothing is
installed, and then fail per request. The API uses this module to refuse early
with a clear 503 ("speech not configured") instead of returning an empty
transcript that the app would read as "I didn't understand you".
"""
import os
import shutil
from typing import Literal, Optional

Kind = Literal["stt", "tts"]


def _usable(provider: str) -> bool:
    if provider == "zai":
        return shutil.which("z-ai") is not None
    if provider == "google":
        # On Google Cloud Run the service's own identity is used (no key file).
        if os.getenv("GOOGLE_SPEECH_ADC") == "1":
            return True
        path = os.getenv("GOOGLE_APPLICATION_CREDENTIALS")
        return bool(path) and os.path.isfile(path)
    return False


def configured_provider(kind: Kind) -> Optional[str]:
    """Name of the provider that will work for `kind`, or None if none will."""
    explicit = os.getenv(f"{kind.upper()}_PROVIDER")
    if explicit:
        p = explicit.lower()
        return p if _usable(p) else None
    for p in ("zai", "google"):
        if _usable(p):
            return p
    return None


def unavailable_detail(kind: Kind) -> dict:
    """Body for the 503 response when `kind` has no usable provider."""
    what = "Speech-to-text" if kind == "stt" else "Text-to-speech"
    return {
        "code": f"{kind}_unavailable",
        "message": (f"{what} is not configured on the server. Set "
                    "GOOGLE_APPLICATION_CREDENTIALS to a Google Cloud service-account "
                    "JSON key (see docs/HOW_IT_WORKS.md)."),
    }
