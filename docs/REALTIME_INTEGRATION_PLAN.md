# VayalLink — plan for real data, a working voice assistant, and real-time use

**Status: Phases 1 and 3 done; Phase 2 done (Google speech + Gemini AI); Phases 4 and 5 not started.** Scope is the backend plus data. Frontend
work that the backend changes will eventually need is listed separately in §8
and is not part of this round.

Read [HOW_IT_WORKS.md](HOW_IT_WORKS.md) §3–4 first: it explains the current
failures this plan fixes.

---

## 0. Summary

| Goal | Today | After this plan |
|---|---|---|
| Voice understood | STT has no provider, so every recording comes back empty | Real Malayalam / English / mixed speech-to-text |
| Understanding requests | Keyword rules that miss dates, synonyms and cancellations | AI intent extraction with real calendar dates; rules kept as an offline fallback |
| Availability | Words like "tomorrow" that never change | Real calendar dates per machine, with booked / full / blocked states |
| "Booking full" | Impossible, so double booking is possible | Atomic conflict check; a 409 with the nearest free alternatives |
| Book any date | Only today, tomorrow and weekday names | Any date in a 60-day window via a calendar API |
| Real providers | 10 fictional rows | Onboarded, verified providers who keep their own calendars |

---

## 1. API keys and accounts I need from you

None are needed for Phases 1 and 3. Put every key in `backend/.env`
(git-ignored). **Never put keys in the Flutter app.**

| # | What | Needed for | Required? | How you get it |
|---|---|---|---|---|
| A | **Speech-to-text + text-to-speech** — pick one: | Phase 2 | **Yes** | |
| A1 | Google Cloud service-account JSON with *Speech-to-Text* and *Text-to-Speech* enabled | | (recommended; the code already exists) | Cloud Console → enable both APIs → IAM → Service account → Keys → JSON. Needs a billing account; there is a free tier. |
| A2 | Sarvam AI API key | | alternative | sarvam.ai dashboard. Indian vendor whose models are tuned for Indian languages, including Malayalam and code-mixed speech. |
| A3 | Bhashini (Govt. of India) user ID + API key | | free alternative | bhashini.gov.in registration. Slower approval; varying latency. |
| B | **Anthropic API key** (`ANTHROPIC_API_KEY`) | Phase 2 AI assistant | **Yes**, for AI understanding | console.anthropic.com → API keys. Plan: Claude Haiku 5.5 (`claude-haiku-5-5`) for fast intent extraction; Sonnet 5.5 is an option if accuracy needs it. |
| C | Firebase project (`google-services.json` + server key) | Phase 5: phone sign-in and push notifications | Later | console.firebase.google.com |
| D | SMS gateway (e.g. MSG91) | Phase 5: SMS for providers without smartphones | Optional | provider dashboard; India requires DLT template registration |
| E | Sentry DSN | Phase 5: error monitoring | Optional | sentry.io |

**My recommendation:** A1 (Google) plus B (Anthropic). Google's speech code is
already written and only needs the key, and Anthropic handles intent. If
Google's Malayalam accuracy disappoints in testing, swap to A2 behind the same
`/api/stt` contract.

---

## 2. Phase 1 — Fix what is broken (no keys needed)

> **Status: done (2026-11-20).** 95/99 intent cases pass (96%; target 85%);
> the 4 remaining are documented known gaps. `/api/capabilities` and the 503
> responses are live, and the app shows "voice isn't set up — please type".
> Details in HOW_IT_WORKS.md §3.

1. **Speech-provider errors become explicit.** `/api/stt` returns HTTP 503 with
   `{"code": "stt_unavailable"}` when no provider is configured, instead of an
   empty transcript. Add `GET /api/capabilities` → `{stt, tts, intent_engine}`
   so the app can say "Voice isn't set up — please type" instead of
   "didn't understand".
2. **Rule-engine bugs** in `intent.py`:
   * check "day after tomorrow / മറുനാളെ / marunale" **before** "tomorrow";
   * match cancellation by stem (`റദ്ദാക്ക`, `cancel`, `raddu`) so
     `റദ്ദാക്കണം` and `റദ്ദാക്കുക` count;
   * remove the generic `യന്ത്രം` ("machine") from the pump list;
   * map tasks to machines: plough / ഉഴുക → tractor or power tiller,
     harvest / കൊയ്ത്ത് → harvester, spray / മരുന്നടി → sprayer,
     water / നന → pump;
   * recognise unsupported machines (JCB, drone, transplanter) and reply
     "not available on VayalLink yet" instead of "didn't understand".
3. **Regression test set.** `backend/tests/intent_cases.yaml` with 100+
   utterances (about 40 Malayalam, 30 Manglish, 30 English) and their expected
   output, run by `pytest`. Every later change must keep or improve the score.
4. Use the OS temp folder instead of a hard-coded `/tmp` path in `/api/stt`
   (works on Windows only by accident today).

**Done when:** typed requests in all three languages pass at least 85% of the
test set, and the app shows a specific message when speech isn't configured.

---

## 3. Phase 2 — A real voice assistant (needs keys A and B)

> **Status: speech done (2026-11-20) with Google Cloud (key A1).** Malayalam
> uses the `default` model with farm-vocabulary phrase hints, English uses
> `latest_short`, and replies use WaveNet voices. Details and measurements are
> in HOW_IT_WORKS.md §3.
>
> **AI intent (§3.2): built with Google Gemini instead of Anthropic**, since
> Gemini has a free tier. It has a structured JSON schema, real ISO dates,
> conversation context sent from the app, an automatic rule-engine fallback
> with back-off, and offline tests. Server-side sessions
> (`/api/assistant/turn`) weren't needed: the app already keeps the draft and
> now sends it as context. Measured: 98% on the test set at about 1.3 s
> typical latency (gemini-3.5-flash-lite), against 95% for the keyword rules.

### 3.1 Speech
* Keep the `/api/stt` and `/api/tts` contracts. Add a `sarvam` provider next to
  `google` so either can be chosen with `STT_PROVIDER`.
* Use Google's `latest_long` / Chirp model for `ml-IN`, and set `en-IN` as an
  alternative language so mixed speech is recognised.
* Return word-level confidence; transcripts below 0.45 confidence trigger
  "please repeat" (the existing behaviour).
* Cache TTS audio for fixed phrases (greetings, questions) to cut latency and cost.

### 3.2 AI intent and dialogue
New `INTENT_ENGINE=claude` path in `intent.py`:

* **Tool use with a strict schema**: `extract_request(action, equipment,
  date_iso, time_window, field_size_acres, district, price_per_hour,
  unsupported_equipment, needs_clarification)`. The model must call the tool;
  free text is rejected.
* **Real dates.** The prompt includes today's date in Asia/Kolkata, so
  "25th December", "next Monday", "അടുത്ത ആഴ്ച" (next week) and "മറ്റന്നാൾ"
  (day after tomorrow) resolve to `YYYY-MM-DD`.
* **Conversation memory on the server.** `POST /api/assistant/turn`
  `{session_id, text, lang}` returns
  `{reply_text, intent, missing_fields, next_question}`. The server keeps the
  draft, so follow-ups like "Palakkad" or "two acres" merge correctly, and the
  app stops doing the merging itself.
* **Safety rules**, enforced in code rather than the prompt: the AI only
  proposes. Search, booking and cancellation still require an explicit
  confirmation from the app, prices come only from the database, and the AI
  never invents availability.
* **Fallbacks:** if the AI call fails or takes longer than 4 s, use the rule
  engine. If speech fails, the app offers typing.
* **Prompt caching** for the system prompt and schema, to keep cost and latency down.

**Done when:** ≥90% on the test set via voice recordings (record the 100
phrases once and replay them), and median time from end of speech to reply
under 3 s on 4G.

---

## 4. Phase 3 — Real availability, "full" handling and calendar booking (no keys)

> **Status: done (2026-11-20).** All endpoints below are live and covered by
> `backend/tests/test_calendar_bookings.py` (16 tests, including the
> 50-concurrent-request check). Differences from the original plan:
> * Availability is set **per provider** (weekly days plus date overrides)
>   rather than per machine; capacity is still per machine type (units).
> * No Alembic yet: an idempotent startup migration (`app/migrate.py`)
>   upgrades SQLite in place. Alembic arrives with Postgres in Phase 5.
> * Double-booking protection is an in-process lock (correct for one server
>   process). The Postgres exclusion constraint comes with Phase 5.
> * A hold is confirmed via `POST /api/bookings/{id}/confirm` (a separate
>   endpoint, not a field on `POST /api/bookings`).
> * Bookings stay auto-confirmed (`AUTO_CONFIRM_BOOKINGS=1`) until the app can
>   show "waiting for provider". The pending/respond flow is ready behind
>   that switch.
> * Waitlist offers create a 30-minute hold, visible in `GET /api/waitlist`.
>   Push/SMS notification of the offer is Phase 5.
> * Daily "confirm your calendar" reminders need a notification channel
>   (Phase 5). `availability_verified` is already exposed.

### 4.1 Schema changes (migration with Alembic)

```
equipment_units        id, equipment_id, label ("Tractor #1"), reg_no, active
availability_rules     equipment_id, weekday mask, start_time, end_time       -- weekly default hours
availability_overrides equipment_id, date, status: open | blocked, note       -- holidays, repairs, festivals
bookings               + date DATE, start_at, end_at (timestamptz), unit_id,
                         hold_expires_at, provider_response_at
                         status: held | pending | confirmed | in_progress | completed | cancelled | rejected | expired
```

* A day is split into **slots**: morning 06–10, midday 10–14, evening 14–18,
  plus a full day. Configurable per provider.
* **Capacity = number of active units.** A slot is *full* when every unit has a
  held, pending or confirmed booking overlapping it.
* **No double booking.** Postgres exclusion constraint on
  `(unit_id, tstzrange(start_at, end_at))` for active statuses. SQLite dev mode
  uses a transaction plus an overlap check.

### 4.2 Endpoints

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/equipment/{id}/calendar?from=&to=` | per-day `available / partial / full / blocked / closed`, with free slots and free unit counts. Used by the calendar picker |
| GET | `/api/search?equipment=&lat=&lng=&date=&slot=` | providers with a free unit in that slot, sorted by real distance |
| POST | `/api/bookings/hold` | reserve a slot for 10 minutes while the farmer confirms (avoids two farmers grabbing the same slot) |
| POST | `/api/bookings` | convert a hold into a booking (`pending` until the provider accepts) |
| PATCH | `/api/bookings/{id}/reschedule` | atomic move to a new slot; the old slot is freed only if the new one succeeds |
| PATCH | `/api/bookings/{id}/respond` | provider accepts or rejects; rejection suggests alternatives |
| PUT | `/api/providers/{id}/availability` | set weekly hours and block or open specific dates (replaces today's word-slot endpoint) |
| PATCH | `/api/providers/{id}` | operator/transport flags, prices |

### 4.3 When a slot is full or unavailable
`POST /api/bookings` (and search with no results) returns **409** with:

```json
{
  "code": "slot_full",
  "message_ml": "...", "message_en": "That slot is fully booked.",
  "alternatives": {
    "same_provider_dates": ["2026-12-26", "2026-12-28"],
    "same_date_providers": [{"provider_id": "P005", "distance_km": 4.1}],
    "waitlist_available": true
  }
}
```

Plus an optional **waitlist**: `POST /api/waitlist`. When a booking on that
slot is cancelled, the first person waiting gets a notification and a 30-minute
hold.

### 4.4 Lifecycle and timers (background worker)
* `held` → `expired` after 10 min.
* `pending` → auto-`rejected` if the provider doesn't answer in X hours
  (configurable); the farmer is notified with alternatives.
* `confirmed` → `in_progress` at slot start → `completed` after the provider
  confirms or 24 h pass.
* Daily job: remind providers to confirm the next 7 days. Availability not
  confirmed for 14 days is shown as "unverified" rather than "available".

### 4.5 Distance
Store farmer and provider coordinates. Compute haversine distance at query
time. District centroids are the fallback when GPS is off; no Maps key needed.

**Done when:** a load test with 50 concurrent booking attempts on one slot
gives exactly as many bookings as there are units, and every other attempt gets
a 409 with alternatives.

---

## 5. Phase 4 — Collecting real provider data

There is **no public API** that publishes live farm-machinery availability in
Kerala that I can confirm. Live availability has to come from providers using
VayalLink themselves. Sources and steps:

1. **Seed list of real providers** (names, phones, machines; not availability):
   * Custom Hiring Centres set up under the central farm-mechanisation scheme
     (SMAM). Lists are held by the State Agriculture Department and district
     offices, and the Ministry's FARMS / CHC app lists centres. Reuse needs a
     data-sharing agreement; scraping isn't suitable.
   * Krishi Bhavans, Agro Service Centres and Karshika Karma Sena groups in the
     pilot panchayat: a field survey with a short form.
   * Kudumbashree farm groups and local tractor owners, by word of mouth.
2. **Provider onboarding flow:** phone OTP sign-up → machines (type, count,
   photo, registration no.) → prices → working hours → service radius →
   verification call or visit → status `verified`.
3. **Keeping availability fresh:**
   * the provider app (already designed: calendar plus voice updates);
   * voice: "നാളെ ട്രാക്ടർ ഫ്രീ ആണ്" (tractor is free tomorrow) goes through the
     same AI path as farmer requests;
   * WhatsApp / SMS reply, e.g. "YES 25" to a daily message, for providers who
     won't use an app;
   * the "unverified" decay rule from §4.4.
4. **Data quality:** each provider listing shows "last updated N days ago"; a
   no-show reported by a farmer lowers the provider's ranking.
5. **Privacy:** store provider phone numbers encrypted; show them to a farmer
   only after a confirmed booking. Get consent before storing voice recordings.

**Pilot target:** one panchayat (for example in Palakkad), 15–20 verified
providers, 50 farmers, 4 weeks.

---

## 6. Phase 5 — Making it reliable for daily use

| Area | Action | Keys |
|---|---|---|
| Accounts | Phone-OTP login for farmers and providers; bookings tied to a user ID instead of the typed name | C |
| Notifications | Push on accept, reject, reminder and cancellation; SMS fallback | C, D |
| Hosting | Backend on Cloud Run or Render with HTTPS and managed Postgres; the app's default URL points there, so no more `adb reverse` | — |
| Security | Auth tokens on every endpoint; providers can only edit their own data; rate limits on `/api/stt` and the assistant | — |
| Observability | Structured logs per voice turn (latency, provider, confidence, outcome); Sentry for crashes | E |
| Poor networks | Retry with backoff, 10 s request timeouts, offline queue for typed requests, small audio uploads (16 kHz mono, or Opus) | — |
| Quality loop | A weekly sample of failed turns (with consent) is reviewed and added to the test set | — |
| Testing | Intent test set in CI; API tests for booking conflicts; a load test before the pilot | — |

---

## 7. Order and effort (rough)

| Phase | Depends on | Effort |
|---|---|---|
| 1. Fix broken things | — | 1–2 days |
| 2. Real voice + AI | keys A + B | 3–5 days |
| 3. Calendar, capacity, full handling | Phase 1 | 5–7 days |
| 4. Data collection | pilot partner, field time | ongoing (2–4 weeks for the pilot) |
| 5. Production readiness | keys C (D, E optional), hosting | 4–6 days |

Phases 1 and 3 need nothing from you and can start right away. Phase 2 starts
as soon as keys A and B arrive.

## 8. Frontend follow-ups (not in this round)
* Calendar date picker using `/calendar` colours: available / partial / full /
  blocked.
* Booking-hold countdown on the confirmation screen.
* 409 alternatives screen and waitlist button.
* Switch the voice screen to `/api/assistant/turn`.
* "Voice not set up" state from `/api/capabilities`.
* Phone-OTP sign-in and push-notification handling.
