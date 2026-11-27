# VayalLink 🌾

**Book farm machinery by talking, in Malayalam, Manglish or English.**

A small farmer in Kerala says one sentence, for example
"നാളെ രാവിലെ ഒരു ട്രാക്ടർ വേണം, രണ്ട് ഏക്കർ" ("a tractor tomorrow morning,
two acres"). VayalLink finds nearby owners who are really free that day,
gives the price before booking, warns about rain, offers other free days
when the day is full, and sends the request to the owner to accept.

```
vayallink/
├── backend/              FastAPI + async SQLAlchemy (SQLite)
├── flutter_app/          Flutter app (Android, and web for the Docker build)
├── docker-compose.yml    one-command start
└── docs/                 how it works, integration plan
```

---

## Run it with one command

You need [Docker](https://docs.docker.com/get-docker/) only. No keys.

```bash
git clone <this repo>
cd vayallink
docker compose up --build
```

Then open **http://localhost:8080** in Chrome or Edge.

**Live demo (no install):** https://vayallink-452034711810.asia-south1.run.app The first build takes several minutes
(it downloads the Flutter SDK image and compiles the web app); later starts
take seconds. The backend API is also at http://localhost:8000
(`/health`, `/docs`).

Demo data (10 Kerala machinery owners) is seeded automatically on first start
and kept in a Docker volume. To start fresh: `docker compose down -v`.

### What works without any keys

| Feature | Without keys | With keys |
|---|---|---|
| Typing a request ("I need a tractor tomorrow morning in Palakkad, 2 acres") | ✅ built-in rule engine (Malayalam, Manglish, English) | Gemini understands freer phrasing |
| Search, real availability, calendar, other free days | ✅ | ✅ |
| Booking, owner accept/decline, cancel, reschedule, no double booking | ✅ | ✅ |
| Rain warning (Open-Meteo, free, no key) | ✅ | ✅ |
| Speaking to the app (Malayalam / English) | ✅ in **Chrome or Edge**: the browser's built-in speech recognition (allow the microphone) | ✅ Google Cloud Speech `ml-IN` / `en-IN` on the server (better Malayalam) |
| Spoken replies | ✅ browser voice where the computer has one for the language (English almost always; Malayalam only if installed) | ✅ Google Wavenet voices |

### How voice works without keys

The local backend borrows Google speech and Gemini from a hosted copy of
VayalLink (`CLOUD_AI_URL` in `docker-compose.yml`, see
[docs/DEPLOY_CLOUD_RUN.md](docs/DEPLOY_CLOUD_RUN.md)). Bookings stay on your
machine. If the hosted copy can't be reached, voice falls back to the
browser's built-in recognition (Chrome/Edge) and understanding falls back to
the rule engine, so the app always works.

### Optional keys

- **AI understanding (Gemini):** copy `.env.example` to `.env` next to
  `docker-compose.yml`, set `GOOGLE_GEMINI_API_KEY` (from
  https://aistudio.google.com), and run `docker compose up --build` again.
- **Voice (Google Cloud Speech-to-Text and Text-to-Speech):** save a
  service-account key at `keys/google-speech.json` (git-ignored), then run
  `docker compose -f docker-compose.yml -f docker-compose.speech.yml up --build`.
  Browsers allow the microphone on `http://localhost`.

Without the Google key, voice still works in Chrome or Edge through the
browser's own recogniser (no key needed). Firefox has none, so it shows a
message and you can type instead.

`GET /api/capabilities` shows which of these are active.

## What is real vs. demonstration

| Part | Status |
|---|---|
| Speech | Real Google Cloud STT/TTS when a key is set |
| Understanding requests | Real: Gemini (structured JSON) with a rule-engine fallback that also runs alone without a key |
| Availability and bookings | Real database logic: capacity per machine, no overbooking (tested with 50 parallel requests), holds, waitlist, owner approval |
| Weather | Real forecast from Open-Meteo |
| Machinery owners | Demonstration data, labelled in the app |

## Run without Docker (development)

### 1. Backend (5 minutes)

```bash
cd vayallink/backend
pip install -r requirements.txt
python -m app.seed          # seeds 10 Kerala demo providers
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

The API is now live at `http://localhost:8000`. Interactive docs at
`http://localhost:8000/docs` (Swagger UI).

Smoke test:
```bash
curl -X POST http://localhost:8000/api/intent \
  -H "Content-Type: application/json" \
  -d '{"text":"എനിക്ക് നാളെ രാവിലെ ഒരു പവർ ടില്ലർ വേണം. ഒരു ഏക്കർ വയൽ. Palakkad.","lang":"ml"}'
```

See `backend/README.md` for the full API reference and PostgreSQL switch.

### 2. Flutter app (requires Flutter SDK ≥ 3.3)

```bash
cd vayallink/flutter_app

# Scaffold the platform folders (android/, ios/, etc.) without overwriting lib/ or pubspec.yaml:
flutter create --org com.vayallink .

flutter pub get
flutter run                    # pick a device/emulator
```

**Backend URL**: the app defaults to `http://10.0.2.2:8000` (Android emulator
→ host loopback). For a physical device or iOS simulator, open the in-app
**Profile → Server connection** and set the backend URL to your machine's LAN
IP, e.g. `http://192.168.1.50:8000`.

See `flutter_app/README.md` for build details and permissions.

---

## Speech setup on your own machine (Google Cloud)

The backend uses **Google Cloud Speech-to-Text + Text-to-Speech** once you provide a
service account key. The Google libraries are already in `requirements.txt`,
and the implementation is complete (not stubs).

### One-time Google Cloud setup

1. Go to the [Google Cloud Console](https://console.cloud.google.com/) → create
   or pick a project.
2. **Enable** the **Speech-to-Text API** and the **Text-to-Speech API**
   (APIs & Services → Library → search each → Enable).
3. **Create a service account**: IAM & Admin → Service Accounts → Create.
   Grant it the *Speech → Speech User* role (or just Owner for a prototype).
4. **Add a key**: open the service account → Keys → Add Key → Create new key →
   **JSON**. A `.json` file downloads — keep it safe.
5. Point the backend at it:

```bash
# Linux/macOS
export GOOGLE_APPLICATION_CREDENTIALS="/absolute/path/to/your-key.json"

# Windows PowerShell
$env:GOOGLE_APPLICATION_CREDENTIALS = "C:\path\to\your-key.json"
```

That's it. `pip install -r requirements.txt` already installed
`google-cloud-speech` and `google-cloud-texttospeech`; the backend detects the
credentials and uses Google automatically. No `STT_PROVIDER` env var needed.

### Explicit provider override (optional)

| Env var | Effect |
|---|---|
| (unset) | auto-detect: z-ai if installed, else Google if creds set |
| `STT_PROVIDER=google` `TTS_PROVIDER=google` | force Google |
| `STT_PROVIDER=zai` `TTS_PROVIDER=zai` | force z-ai (sandbox only) |

Google Cloud Speech pricing: ~$4 / 15s of audio transcribed after the free
tier. A voice booking is a few seconds, so a prototype costs cents. See
[Speech-to-Text pricing](https://cloud.google.com/speech-to-text/pricing).

---

## Switching to PostgreSQL

The ORM models are database-agnostic. To move off SQLite:

```bash
pip install asyncpg
export DATABASE_URL="postgresql+asyncpg://user:password@localhost:5432/vayallink"
python -m app.seed          # re-seed into Postgres
uvicorn app.main:app --reload
```

No other code changes needed. SQLite is used by default only so the prototype
runs with zero external services.

---

## API reference

> The routes below are the original set and still work. Calendar,
> capacity, holds, reschedule and waitlist endpoints were added in Phase 3;
> see [docs/HOW_IT_WORKS.md](docs/HOW_IT_WORKS.md) §4 for the full, current list.

| Method | Path | Purpose |
|---|---|---|
| GET | `/health` | Health check |
| POST | `/api/intent` | Extract structured intent from text → `{action, equipment, date, time, field_size, location, price_per_hour, confidence, missing_fields}` |
| POST | `/api/stt` | Transcribe uploaded audio (multipart `file`) → `{text, confidence}` |
| POST | `/api/tts` | Synthesise speech (JSON `{text, lang}`) → WAV audio file |
| GET | `/api/providers` | Search providers (`?equipment=&location=&date=&limit=`) |
| POST | `/api/providers/search` | Body-based search (function-calling variant), `limit` default 3 |
| GET | `/api/providers/{id}` | Get one provider |
| POST | `/api/providers/{id}/availability` | Provider announces availability |
| GET | `/api/providers/{id}/bookings` | Provider's booking requests |
| POST | `/api/bookings` | Create booking (computes price from equipment rate + field size) |
| GET | `/api/bookings` | List bookings (`?farmer_name=`) |
| GET | `/api/bookings/{id}` | Get one booking |
| PATCH | `/api/bookings/{id}/cancel` | Cancel a booking |
| PATCH | `/api/bookings/{id}/status` | Update status (provider accept/reject) |

Full OpenAPI spec at `/openapi.json` once the server is running.

---

## The 6-step farmer voice flow

1. **Welcome + language** — Malayalam greeting, large mic button, language pill (Malayalam / Manglish / English).
2. **Capture** — speech → `/api/stt` → transcript → `/api/intent` → structured JSON. Missing fields prompt **one question at a time**.
3. **Confirm** — AI reads back the request in Malayalam; user gets **Confirm / Edit / Speak Again**. Never proceeds without confirmation.
4. **Search** — `/api/providers/search` returns up to 3 matching providers by equipment + location + date. Falls back to a wider search if none in the farmer's town.
5. **Booking confirm** — selected provider's details + estimated price read aloud; explicit confirmation before `/api/bookings`.
6. **Manage** — "എന്റെ ബുക്കിങ് സ്റ്റാറ്റസ്?" → lists bookings; "cancel ചെയ്യണം" → confirmation dialog → `/api/bookings/{id}/cancel`.

Error handling: low-confidence prompts ("ശബ്ദം വ്യക്തമല്ല..."), unrecognized
speech fallback, network-interruption blocking (offline mode blocks booking
creation), text-input fallback everywhere.

---

## Provider mode

Separate dashboard (👷 tab): a provider picks their identity, then says e.g.
"നാളെ രാവിലെ എന്റെ ട്രാക്ടർ available ആണ്. Hourinu 700 rupees." The intent
extractor pulls equipment/date/price, reads it back, and only after
confirmation does it `POST /api/providers/{id}/availability`. Incoming booking
requests can be accepted/rejected.

---

## Tech stack

- **Backend**: Python 3.10+, FastAPI, SQLAlchemy 2 (async), Pydantic 2, z-ai SDK
- **Mobile**: Flutter 3.3+, Dart 3 — `http`, `record`, `audioplayers`, `path_provider`, `permission_handler`, `shared_preferences`
- **DB**: SQLite (default) / PostgreSQL (production)
- **AI**: rule-based intent extractor (default) + z-ai LLM (optional, `INTENT_ENGINE=llm`)

---

## License

Prototype for demonstration. No warranty. Provider data is fictional.
