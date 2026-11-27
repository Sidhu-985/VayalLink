# VayalLink Backend

FastAPI + SQLAlchemy (async). SQLite by default, PostgreSQL-ready.

## Run

```bash
pip install -r requirements.txt
python -m app.seed          # seeds 10 Kerala demo providers (idempotent)
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

- Swagger UI: `http://localhost:8000/docs`
- ReDoc: `http://localhost:8000/redoc`
- OpenAPI JSON: `http://localhost:8000/openapi.json`

## Project layout

```
app/
  main.py        FastAPI app + all 14 routes
  database.py    async engine + session (SQLite default; DATABASE_URL overrides)
  models.py      ORM: Provider, Equipment, ProviderAvailability, Booking
  schemas.py     Pydantic request/response models
  constants.py   Bilingual labels (Malayalam · English) + Kerala locations
  seed.py        Demo data (10 providers across Palakkad, Malappuram, ...)
  intent.py      AI intent extraction — rule engine + optional z-ai LLM
  stt.py         Speech-to-text (z-ai asr; swappable to Google/Azure)
  tts.py         Text-to-speech (z-ai tts; swappable to Google/Azure)
```

## Environment variables

| Var | Default | Purpose |
|---|---|---|
| `DATABASE_URL` | `sqlite+aiosqlite:///./vayallink.db` | DB connection. Set to `postgresql+asyncpg://...` for Postgres. |
| `INTENT_ENGINE` | `rule` | `rule` (fast, deterministic, offline) or `llm` (z-ai chat, higher recall on heavy Manglish). |
| `STT_PROVIDER` | auto | Override the speech provider: `zai` or `google`. If unset, auto-detects (z-ai if on PATH, else Google if `GOOGLE_APPLICATION_CREDENTIALS` set). |
| `TTS_PROVIDER` | auto | Same as above, for synthesis. |
| `GOOGLE_APPLICATION_CREDENTIALS` | (unset) | Path to a Google service account JSON key. Set this on your own machine to enable Google Cloud STT/TTS (Malayalam `ml-IN`). |
| `VAYALLINK_NO_SEED` | `0` | Set `1` to start with an empty DB. |
| `VAYALLINK_ECHO` | `0` | Set `1` to log all SQL. |

## Intent extraction

`POST /api/intent` returns:

```json
{
  "action": "book",
  "equipment": "power_tiller",
  "date": "tomorrow",
  "time": "morning",
  "field_size": 1,
  "location": "Palakkad",
  "price_per_hour": null,
  "confidence": 0.97,
  "missing_fields": [],
  "raw_text": "എനിക്ക് നാളെ രാവിലെ ഒരു പവർ ടില്ലർ വേണം. ഒരു ഏക്കർ വയൽ. Palakkad.",
  "engine": "rule"
}
```

The rule engine handles Malayalam script, Manglish (transliterated), and
English in a single sentence. The `missing_fields` array drives the
one-question-at-a-time follow-up flow.

To enable the LLM engine (uses `z-ai chat` with a function-calling-style
prompt; falls back to the rule engine on any failure):

```bash
export INTENT_ENGINE=llm
```

## Speech providers (auto-detect)

The backend picks the provider automatically — see the resolution logic in
`app/stt.py::_resolve_provider`:

1. `STT_PROVIDER` / `TTS_PROVIDER` env var if set.
2. **z-ai** if the `z-ai` command is on PATH (the dev sandbox — no credentials).
3. **Google Cloud** if `GOOGLE_APPLICATION_CREDENTIALS` is set.
4. Falls back to z-ai, which returns a clear "not installed" error.

### On your own machine: Google Cloud

The `google-cloud-speech` and `google-cloud-texttospeech` packages are already
in `requirements.txt`, and `_run_google_asr` / `_run_google_tts` are fully
implemented (not stubs). You only need credentials:

1. In the [Google Cloud Console](https://console.cloud.google.com/), enable the
   **Speech-to-Text API** and **Text-to-Speech API**.
2. Create a service account with a **JSON** key (IAM → Service Accounts →
   Keys → Add Key → JSON).
3. Point the env var at it:

```bash
# Linux/macOS
export GOOGLE_APPLICATION_CREDENTIALS=/path/to/service-account.json

# Windows PowerShell
$env:GOOGLE_APPLICATION_CREDENTIALS = "C:\path\to\service-account.json"
```

4. Restart `uvicorn`. The backend auto-detects the credentials and switches to
   Google — Malayalam `ml-IN` recognition + a native Malayalam TTS voice. No
   `STT_PROVIDER` env var needed.

### Audio format

The Flutter app records **16 kHz mono WAV (LINEAR16)**, which both z-ai and
Google accept directly (Google auto-detects the encoding from the WAV
container). No transcoding step is needed.

## Notes

- The `/api/tts` endpoint writes a temp WAV file and streams it back. For
  high traffic, switch to a streaming response and clean up temp files with a
  background task (the current prototype leaves them in `/tmp`).
- Availability is modelled as a separate `provider_availability` table
  (indexed on `date_slot`) so date-filtered searches are fast.
- Bookings compute price from `equipment.price_per_acre * field_size` when
  acreage is known, else `price_per_hour`.
