"""Test configuration. Runs before any `app` import, so the app uses a
throw-away SQLite file and never touches backend/vayallink.db."""
import os
import tempfile

_TMP = tempfile.mkdtemp(prefix="vayallink_test_")
os.environ["DATABASE_URL"] = f"sqlite+aiosqlite:///{os.path.join(_TMP, 'test.db')}"
os.environ["VAYALLINK_NO_WORKER"] = "1"
os.environ["VAYALLINK_NO_SEED"] = "1"
# Unit tests never call Gemini (network, quota, flakiness). The opt-in live
# test in test_gemini_intent_live.py switches the engine on explicitly.
os.environ.setdefault("INTENT_ENGINE", "rule")
# Tests assume instant confirmation unless a test switches approval on itself
# (backend/.env may set AUTO_CONFIRM_BOOKINGS=0 for the demo).
os.environ["AUTO_CONFIRM_BOOKINGS"] = "1"
# Never call Gemini from unit tests, even though backend/.env has a key
# (set before app/__init__ loads .env, which doesn't override existing vars).
os.environ["GOOGLE_GEMINI_API_KEY"] = ""
# Never borrow from a hosted server in tests (tests/test_cloud_relay.py fakes it).
os.environ["CLOUD_AI_URL"] = ""
for _v in ("RATE_LIMIT_PER_MIN", "RATE_LIMIT_PER_DAY"):
    os.environ.pop(_v, None)
