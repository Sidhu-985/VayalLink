# How VayalLink works (current state)

This describes the system as of Phase 3 (2026-11-20), including its known limits.
For what changes next, see [REALTIME_INTEGRATION_PLAN.md](REALTIME_INTEGRATION_PLAN.md).

---

## 1. The pieces

```
 Phone (Flutter app)                         PC / server (FastAPI, backend/)
 ┌──────────────────────────┐   HTTP/JSON    ┌───────────────────────────────┐
 │ Home · Find · Bookings   │ ─────────────▶ │ /api/providers  /api/bookings │──▶ SQLite (vayallink.db)
 │ Voice Assistant          │                │ /api/intent  (rule engine)    │
 │ Provider dashboard       │ ── WAV audio ─▶│ /api/stt  ──▶ speech provider │──▶ z-ai CLI  or  Google Cloud
 │                          │ ◀── WAV audio ─│ /api/tts  ──▶ speech provider │
 └──────────────────────────┘                └───────────────────────────────┘
```

* **Frontend** — `flutter_app/`. All UI. Holds no business rules beyond
  "never book without the farmer pressing Confirm".
* **Backend** — `backend/app/`. Owns data, pricing, availability checks,
  speech and intent extraction.
* **Database** — SQLite file `backend/vayallink.db` (Postgres-ready via
  `DATABASE_URL`). Seeded with 10 **fictional** Kerala providers on first start.

## 2. A voice booking, step by step

| # | What happens | Where |
|---|---|---|
| 1 | Farmer taps the mic. App records 16 kHz mono WAV. | `services/audio_service.dart` |
| 2 | Farmer taps again. Audio is uploaded to `POST /api/stt` with the locale (`ml-IN` / `en-IN`). | `services/stt_service.dart` |
| 3 | Backend picks a speech provider and returns `{text, confidence, error?}`. | `backend/app/stt.py` |
| 4 | App sends the text to `POST /api/intent`. | `voice_assistant_screen.dart` |
| 5 | Rule engine returns `{action, equipment, date, time, field_size, location, missing_fields, confidence}`. | `backend/app/intent.py` |
| 6 | If something is missing, the app asks **one** question and merges the answer into the draft request. | app |
| 7 | App reads the request back. Farmer taps **Confirm** (or says "yes / ശരി"). | app |
| 8 | `POST /api/providers/search` (equipment + district + date). If empty, it widens to all districts. | `main.py` |
| 9 | Farmer picks a provider → confirmation screen → `POST /api/bookings`. The backend re-checks that the provider offers the machine and lists that date (409 if not), then computes the price. | `main.py` |
| 10 | Replies are spoken through `POST /api/tts` when spoken replies are on. | `backend/app/tts.py` |

Typing instead of speaking skips steps 1–3; everything else is identical.

## 3. Voice failures and what Phase 1 changed

**Root cause (found 2026-11-19):** no speech provider is configured on this PC.
`stt.py` looks for the `z-ai` CLI (which only existed in the original dev
sandbox) and then for `GOOGLE_APPLICATION_CREDENTIALS`; neither is present.
The backend never received any words, and the app showed
"Sorry, I couldn't understand" for every recording.

**Fixed in Phase 1:**

* `GET /api/capabilities` reports whether speech-to-text, text-to-speech and
  the intent engine are usable.
* `/api/stt` and `/api/tts` return **HTTP 503**
  `{"code": "stt_unavailable" | "tts_unavailable", ...}` when no provider is
  usable, instead of an empty transcript.
* The app checks capabilities before recording. If voice isn't set up it says
  *"Voice input isn't set up on the server yet. Please type your request"* and
  opens the keyboard.
* Rule-engine fixes in `backend/app/intent.py`:
  * "day after tomorrow / മറുനാളെ / മറ്റന്നാൾ" is now read correctly;
  * Malayalam cancellation (`റദ്ദാക്കണം`, `റദ്ദാക്കുക`) is recognised;
  * the generic word യന്ത്രം ("machine") no longer means "pump";
  * tasks imply machines (plough → tractor, harvest → harvester,
    മരുന്നടി → sprayer, നനയ്ക്കാൻ → pump);
  * unsupported machines (JCB, drone, transplanter, weeder, lorry) are reported
    in a new `unsupported_equipment` field, and the app explains they aren't
    offered yet;
  * inflected Malayalam forms match (തിങ്കളാഴ്ച, തൃശ്ശൂരിൽ, ട്രാക്ടറിന്), and
    both chillu encodings (ർ / ര്) are accepted;
  * Latin keywords match at word starts, so "ninnu" no longer means "today";
  * field sizes in cents (100 cents = 1 acre) and fractional acres (rounded up);
  * more district spellings (Calicut, Alleppey, Kochi, Palghat, …).
* The temporary audio file now uses the OS temp folder (previously a
  hard-coded `/tmp`).

**Still needed for real voice:** a speech provider key. See
[REALTIME_INTEGRATION_PLAN.md](REALTIME_INTEGRATION_PLAN.md) §1.

**Known gaps:** calendar dates ("25th December"), ranges ("next week"),
negation ("don't cancel") and fractions in words ("അര ഏക്കർ") are listed as
expected failures in the test set; Phases 2 and 3 cover them.

### Google speech (set up 2026-11-20)

Speech-to-text and text-to-speech now run on **Google Cloud**. Settings are in
`backend/.env` (git-ignored; `backend/.env.example` lists every option), which
the backend loads at startup. The service-account key lives **outside** the
project (for example `~/.vayallink/vayallink-speech.json`), or in `keys/` for Docker (git-ignored).

What was measured and chosen (synthesized test sentences, real API):

| Choice | Why |
|---|---|
| Malayalam: model `default` + **phrase hints** for machines, districts and booking words (boost 15) | Without hints Google heard "ട്രാക്ടർ" as "പ്രാർത്ഥന" (prayer) and "സ്പ്രേയർ" as "പ്രയർ". With hints the machine was right in 5/5 sentences. `latest_short` ignores hints (0/5). |
| English: model `latest_short` | Clean transcripts; `default` garbled "harvester tomorrow" into "how mister tomaro". |
| Voices: `ml-IN-Wavenet-A`, `en-IN-Wavenet-A` | Natural voices with a larger free monthly allowance than premium Chirp voices. Change with `GOOGLE_TTS_VOICE_ML` / `_EN`. |

End-to-end (speak → transcribe → understand) through the running API: 4/4
correct, recognition about 0.6–1.3 s per request. Spelling variants that Google
produces (എൻറെ, ബുക്കിംഗ്, തൃശൂർ, ഇന്നു, digits for numbers) are in the intent
test set.

Synthesized speech is cleaner than a farmer in a field, so test with real
voices on the phone next. Run the live check any time (it uses a few seconds
of free-tier audio):

```bash
cd backend
VAYALLINK_LIVE_SPEECH=1 .venv/Scripts/python.exe -X utf8 -m pytest tests/test_google_speech_live.py -q
```

### AI understanding with Gemini (added 2026-11-20)

When `GOOGLE_GEMINI_API_KEY` is set in `backend/.env`, `/api/intent` uses
Gemini (`app/intent_gemini.py`) instead of the keyword rules:

* **Structured output only.** Gemini must return JSON matching a fixed schema
  (action, machine, unsupported machine, date, slot, acres, district, price).
  Every value is checked against the same lists as the rule engine.
  Anything else is dropped.
* **Real dates.** The prompt includes today's date (IST), so "25th December",
  "next Monday" and "മറ്റന്നാൾ" become real dates. The response has both
  `date` (a word for the coming week, otherwise ISO) and `date_iso`.
* **Conversation context.** The app sends the request collected so far and
  the question it just asked, so a short answer like "randu" (two) after
  "how many acres?" fills the right field.
* **Gemini only proposes.** Search, booking and cancellation still need the
  farmer's explicit confirmation in the app, and prices always come from the
  database.
* **Never breaks the voice flow.** On any failure (no key, timeout, rate
  limit, billing problem, bad output) the rule engine answers instead, and
  `fallback_reason` says why. After a billing/auth error Gemini is skipped
  for 10 minutes (60 s after a timeout or rate limit), so each voice turn
  doesn't wait on a failing call. `GET /api/capabilities` shows the current
  state under `gemini`.
* **Unit tests never call Gemini.** `tests/test_gemini_intent.py` uses mocked
  responses. Measure real accuracy and latency with:

```bash
cd backend
.venv/Scripts/python.exe -X utf8 tests/eval_gemini.py gemini-flash-latest
```

**Measured 2026-11-20** on the 107 test sentences (`tests/eval_gemini.py`):

| Engine | Correct | Typical (median) | 90% of requests under |
|---|---|---|---|
| Keyword rules | 95% | instant | instant |
| **gemini-3.5-flash-lite, minimal thinking (default)** | **98%** | **1.3 s** | 1.5 s |
| gemini-flash-latest, low thinking | 99% | 2.8 s | 4.1 s |

The lite model is the default because a voice turn already spends about
1 s on speech-to-text; it handles calendar dates ("25th December",
"ക്രിസ്മസിന്"), negation and short follow-up answers, which the keyword
rules can't. Set `GEMINI_MODEL=gemini-flash-latest` and
`GEMINI_THINKING_LEVEL=low` for the last bit of accuracy at about twice the
latency. Older 2.5 models have been retired by Google (HTTP 404).

### Tests

```bash
cd backend
.venv/Scripts/python.exe -m pip install -r requirements-dev.txt
.venv/Scripts/python.exe -X utf8 -m pytest -q
```

`tests/intent_cases.yaml` holds 107 utterances (English, Manglish, Malayalam,
mixed, and real Google transcripts). All pass except 4 documented known gaps.
`tests/test_speech_api.py` covers the 503 responses and `/api/capabilities`.
`tests/test_calendar_bookings.py` covers the calendar, capacity, holds,
reschedule, waitlist, lifecycle, migration and the legacy app contract.

## 4. Availability, capacity and bookings (Phase 3)

### Data model

| Table | Purpose |
|---|---|
| `providers` | district, lat/lng, rating, operator/transport flags, **`working_days`** (Mon..Sun, e.g. `1111110`), `availability_updated_at` |
| `equipment` | machine *type* per provider with price/hour and price/acre |
| `equipment_units` | each physical machine. **Capacity of a slot = active units** |
| `availability_overrides` | per-date exceptions: `blocked` (repairs, festivals) or `open` (a normally closed day) |
| `bookings` | real `service_date`, `start_at`/`end_at` (IST), assigned `unit_id`, status, hold and response deadlines |
| `waitlist` | farmers waiting for a full slot |

The old `provider_availability` table (word slots) is no longer read. It is
left in place, not deleted.

### Rules
* **Slots:** morning 06–10, afternoon 10–14, evening 14–18; `any` = the whole
  working day (occupies all three).
* **A day is bookable** when it's not in the past, within 60 days, and either
  opened by an override or a working weekday without a `blocked` override.
  On the same day, a slot can still be booked until 2 h after it starts
  (`LATE_BOOKING_MINUTES`), and `any` means the rest of today.
* **A slot is full** when every active unit has an overlapping booking that is
  `held` (unexpired), `pending`, `confirmed` or `in_progress`.
* **No double booking:** the check and the insert happen under one lock and
  are committed before it's released. A test fires 50 simultaneous requests
  at a slot with 3 pumps: exactly 3 succeed. Without the lock, nearly all 50
  "succeed".
* **Statuses:** `held → confirmed` (or `pending → confirmed / rejected` when
  `AUTO_CONFIRM_BOOKINGS=0`) `→ in_progress → completed`; also `cancelled`,
  `expired`.
* **Background worker** (every 60 s): expires holds, auto-rejects pending
  requests after `PROVIDER_RESPONSE_HOURS`, moves confirmed bookings to
  `in_progress` at start time, and marks them `completed` 24 h after the end.
* **Distance:** straight-line (haversine) from the farmer's GPS position, or
  from their district headquarters when only the district is known. Otherwise
  the stored fallback value is used.

### When something can't be booked
HTTP **409** with a reason code and bilingual message:

`slot_full` · `closed` · `blocked` · `past` · `beyond_horizon` ·
`slot_passed` · `no_units` · `not_offered`

Plus `alternatives`: the next free dates with the same provider, other
providers free on the same date (nearest first), and `waitlist_available`.

### Endpoints

| Method | Path | Notes |
|---|---|---|
| GET | `/api/providers`, POST `/api/providers/search` | unchanged shape; `date` (ISO or word) now means "has a free machine that day"; new fields `next_available_dates`, `working_days`, `availability_verified`, and `units` per machine |
| GET | `/api/search?equipment&date&time&near (or lat,lng)&field_size` | providers free in that exact slot, nearest first, with `free_units` and `estimated_price` |
| GET | `/api/providers/{id}/calendar?equipment&from&to` | per-day `available / partial / full / blocked / closed / past / no_units` with free units per slot |
| GET | `/api/equipment/{id}/calendar` | the same, addressed by equipment id |
| POST | `/api/bookings` | `date` accepts ISO or words; 409 + alternatives when not bookable |
| POST | `/api/bookings/hold`, then `/api/bookings/{id}/confirm` | 10-minute hold while the farmer reviews the price |
| PATCH | `/api/bookings/{id}/reschedule` | atomic: the booking is unchanged if the new slot is taken |
| PATCH | `/api/bookings/{id}/respond` | provider accepts or rejects a `pending` request |
| PATCH | `/api/bookings/{id}/cancel`, `/status` | freeing a machine offers it to the waitlist |
| PUT | `/api/providers/{id}/availability` | weekly days plus open/blocked/cleared dates; returns bookings already on newly blocked dates |
| POST | `/api/providers/{id}/availability` | legacy voice update: opens a date (and sets the price) |
| PATCH | `/api/providers/{id}` | operator/transport flags, prices, number of machines |
| POST / GET / DELETE | `/api/waitlist` | join, list or leave; 409 `slot_available` if a machine is actually free |

### Compatibility with the current app
Existing fields keep their meaning. `date` in a booking is a word for the
coming week (`tomorrow`, `monday`) and an ISO date beyond that; `service_date`
always holds the ISO date. `available_slots` lists open days in the coming
week as words, computed from the real calendar. Bookings stay auto-confirmed
by default, matching what the app shows today.

### Upgrading an existing database
On startup the server adds the new columns, creates one machine per equipment
row, and converts old word dates ("tomorrow", counted from the day the
booking was made) into real dates. Nothing is deleted. To get the richer demo
calendars (several machines, blocked days), re-seed. **This wipes all data:**

```bash
cd backend
.venv/Scripts/python.exe -m app.seed
```

## 4b. Demo features added 2026-11-20

### Provider approval (`AUTO_CONFIRM_BOOKINGS=0` in `backend/.env`)
* A farmer's booking starts as **pending** ("Request sent", hourglass icon).
  The app never says "confirmed" until the provider accepts.
* The provider taps Accept/Decline on the dashboard (`PATCH /api/bookings/{id}/respond`).
  Unanswered requests are declined automatically after `PROVIDER_RESPONSE_HOURS`.
* While My Bookings is open, the app checks every 20 s and shows and speaks
  "Provider accepted!" or "couldn't take this request". There are no push
  notifications yet.
* Demo: farmer books on one phone (or tab), switches to Profile → Provider
  mode, accepts, then goes back to My Bookings.

### Weather-aware booking (Open-Meteo, free, no key)
* `GET /api/weather/forecast?district=&equipment=` gives a 16-day forecast
  with a risk per day (low / moderate / high).
* `GET /api/weather/advice?date=&equipment=&district=&provider_id=&time=`
  gives the risk, a bilingual reason specific to the machine (wet grain for
  harvesters, spray washing off, ploughing wet soil), and the nearest dry day
  within ±3 days **that the provider can actually take**. For pumps, rain is
  shown as information ("you may not need to irrigate"), not a warning.
* Shown on the booking screen (weather card with a "Switch to …" button) and
  in the voice assistant (the warning is part of the spoken read-back, plus a
  card with the switch button).
* Weather never blocks a booking: if the forecast can't be fetched, nothing
  is shown.

### Managing bookings by voice (asks instead of guessing)
* "Cancel / move / status of my booking" first narrows the farmer's bookings
  by what they said (machine, day, time). Exactly one match: it confirms
  that one. Several: it lists them and asks **which one**, never picking on
  its own.
* The answer can be spoken ("the harvester", "തിങ്കളാഴ്ചത്തേത്",
  "randamathe", "Joy's", "VL3B") or tapped. `POST /api/assistant/pick` uses
  Gemini to match it against the listed options. When it isn't clear (two
  tractors and "the tractor"), it answers null and the app asks again. If
  Gemini is unavailable, a rule matcher (reference, ordinals, label words)
  is used.
* **Reschedule** is a voice action: "move my Monday tractor booking to
  Wednesday". Gemini separates `booking_date` (which booking) from `date`
  (the new day). It asks for the day if it's missing, confirms, then calls
  the atomic reschedule; a full slot gets the provider's next free days.
* **Providers by voice:** after the list, "Ramesh", "the first one", "the
  nearest" or "yes" (= the nearest) opens booking for that provider.

### Talking like a person (grounded AI replies)
* **Anything that isn't a booking action** ("I need a discount", "this is too
  expensive", "thanks", "what can you do?", or anything unclear) gets a
  natural 1–3 sentence reply in the farmer's language from
  `POST /api/assistant/reply`, instead of "I didn't understand".
* **Grounded, never invented:** the server passes Gemini only real facts:
  providers of the machine being discussed (cheapest first) with rates and
  units, distance from the farmer's district, free days, and the estimate for
  their field size, plus the app's policies. Rules forbid inventing
  discounts, prices or availability, or claiming anything was booked. If
  it recommends a provider, the id is checked against the facts and the app
  shows that provider's card.
* **Discounts:** it says honestly that the app can't change an owner's
  price, then helps the farmer pay less (cheaper or nearer provider, per-acre
  rate, asking the owner, sharing a visit).
* **Provider names:** "Ramesh", "രമേഷിന്റെ ട്രാക്ടർ എപ്പോൾ ഫ്രീ ആണ്?"
  shows that provider's machines, rates, operator/transport and free days,
  and asks which day. "Monday" or "yes" then books with them. "Book Joy's
  tractor for Monday morning" checks Joy's calendar and goes straight to
  booking; if Joy isn't free it says so (with Joy's free days) and shows
  other providers.
* Without Gemini, short template replies are used (discount → cheapest
  provider, thanks, help).

### When a day has nothing: offering other days
* If the requested day has no free machine, the assistant says why when it
  can ("Sun 27 Dec is a Sunday, and most owners don't work that day") and
  offers that week's free days as chips: "Mon 21 · 4 providers", with the
  nearest provider. If that whole week is empty, it looks at the next two
  weeks instead of stopping.
* `GET /api/availability/dates?equipment&from&to&time&near&field_size`
  returns, per day, how many providers are free and the nearest one.
* "Look for other dates that same week", "what about next week", "വേറെ
  ദിവസം നോക്കാമോ" (action `find_dates`) search that range. The server gives
  Gemini the exact Monday–Sunday dates of this week, next week and the
  request's week, so ranges are copied, not calculated.
* Picking an offered day ("Tuesday", "ചൊവ്വാഴ്ച", "the 23rd", "Christmas
  day", "the first one", or a tap) searches that day straight away, with no
  second "is this correct?". "Tuesday" means the offered week's Tuesday,
  not next Tuesday.

### No duplicate bookings
The same farmer can't hold two active bookings of the **same machine type**
for **overlapping times**, with any provider. Double taps, retries and
repeated voice requests return 409 `already_booked` with the existing
booking's reference. A different time, a different machine, another farmer,
or a cancelled earlier booking are all allowed. (Guest users share the name
"അതിഥി", so set a name in Profile.)

### Calendar date picker
* "Pick a date" on the booking screen opens a month view for the next 60
  days, coloured from `GET /api/providers/{id}/calendar`: free, some slots,
  fully booked, closed/blocked. Rainy days get a drop marker from the forecast.
* Time chips also reflect real bookings: a full slot shows "full" and can't
  be picked; a slot that has already passed today shows "over".

## 5. Configuration

| Variable | Purpose | Default |
|---|---|---|
| `DATABASE_URL` | SQLAlchemy URL | `sqlite+aiosqlite:///./vayallink.db` |
| `STT_PROVIDER` / `TTS_PROVIDER` | `google` or `zai` | auto-detect |
| `GOOGLE_APPLICATION_CREDENTIALS` | path to a Google service-account JSON (absolute, or relative to backend/) | set in `.env` |
| `GOOGLE_TTS_VOICE_ML` / `GOOGLE_TTS_VOICE_EN` | voices for spoken replies | `ml-IN-Wavenet-A` / `en-IN-Wavenet-A` |
| `INTENT_ENGINE` | `gemini`, `rule`, or `llm` (z-ai, unavailable here) | `gemini` when a Gemini key is set, else `rule` |
| `GOOGLE_GEMINI_API_KEY` | Google AI Studio key for the Gemini engine | set in `.env` |
| `GEMINI_MODEL` / `GEMINI_THINKING_LEVEL` / `GEMINI_TIMEOUT_SECONDS` | model, thinking level, per-request timeout | `gemini-3.5-flash-lite` / `minimal` / `6` |
| `VAYALLINK_NO_SEED` | `1` skips demo seeding | `0` |
| `VAYALLINK_NO_WORKER` | `1` disables the lifecycle worker | `0` |
| `AUTO_CONFIRM_BOOKINGS` | `0` = new bookings wait for the provider (`pending`) | `1` |
| `HOLD_MINUTES` / `WAITLIST_HOLD_MINUTES` | hold length for normal holds and waitlist offers | `10` / `30` |
| `PROVIDER_RESPONSE_HOURS` | how long a provider has to answer a pending request | `12` |
| `LATE_BOOKING_MINUTES` | how long after a slot starts it can still be booked today | `120` |
| `LIFECYCLE_INTERVAL_SECONDS` | worker sweep interval | `60` |

## 6. Running against a real phone

```bash
cd backend
.venv/Scripts/uvicorn.exe app.main:app --host 127.0.0.1 --port 8000
```

USB: forward the port, then set **Profile → Server connection** to `http://127.0.0.1:8000`.

```bash
"$LOCALAPPDATA/Android/Sdk/platform-tools/adb.exe" reverse tcp:8000 tcp:8000
```

Re-run `adb reverse` after every unplug. Over Wi-Fi: start uvicorn with
`--host 0.0.0.0`, allow port 8000 in Windows Firewall, and use the PC's LAN IP.

## 7. Quick troubleshooting

| Symptom | Likely cause |
|---|---|
| "Couldn't reach the server" | backend not running, wrong URL, or `adb reverse` lost |
| "Voice input isn't set up on the server" | no speech provider configured (§3); check `GET /api/capabilities` |
| No spoken replies | same: TTS returns 503 until a provider is configured |
| Booking fails with "not available on this date" | 409: check `detail.code` (full, closed, blocked, …) and `detail.alternatives` |
