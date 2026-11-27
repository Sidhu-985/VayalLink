"""VayalLink package.

On import, settings are loaded from backend/.env (if present). Variables
already set in the environment win, so tests and deployment platforms can
override anything. A relative GOOGLE_APPLICATION_CREDENTIALS path is resolved
against backend/, so `keys/google.json` works whatever the working directory.
"""
import os
from pathlib import Path

BACKEND_DIR = Path(__file__).resolve().parent.parent

try:
    from dotenv import load_dotenv
except ImportError:  # python-dotenv is in requirements.txt; stay importable without it
    load_dotenv = None

if load_dotenv is not None:
    load_dotenv(BACKEND_DIR / ".env", override=False)

_creds = os.environ.get("GOOGLE_APPLICATION_CREDENTIALS")
if _creds and not Path(_creds).is_absolute():
    os.environ["GOOGLE_APPLICATION_CREDENTIALS"] = str((BACKEND_DIR / _creds).resolve())
