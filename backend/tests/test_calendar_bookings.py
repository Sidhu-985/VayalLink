"""Phase 3: real dates, capacity, "full" handling, holds, reschedule,
waitlist, lifecycle and the legacy contract the current app relies on.

Each test runs in its own event loop against a freshly seeded database.
Dates are chosen relative to today so the suite works on any day.
"""
import asyncio
import sqlite3
from datetime import date, datetime, timedelta

import httpx
import pytest
from sqlalchemy import select

from app import availability as av
from app import lifecycle
from app.database import DATABASE_URL, async_session
from app.main import app
from app.models import Booking, WaitlistEntry
from app.seed import seed
from app.timeutil import BOOKING_HORIZON_DAYS, now_ist, relative_word, today_ist


def run(test_coro):
    """Seed a fresh DB, then run `test_coro(client)` in a new event loop."""
    async def main():
        await seed(reset=True)
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
            await test_coro(client)
    asyncio.run(main())


def working_day(pattern="1111110", min_ahead=5, avoid=()):
    """First date >= today+min_ahead that matches the weekly pattern. The
    default skips the first 4 days, where the seed puts its blocked dates."""
    d = today_ist() + timedelta(days=min_ahead)
    while pattern[d.weekday()] != "1" or d in avoid:
        d += timedelta(days=1)
    return d


def booking(provider="P001", equipment="tractor", d=None, time="morning", **kw):
    return {"farmer_name": kw.get("farmer", "Test Farmer"), "equipment": equipment,
            "provider_id": provider, "date": (d or working_day()).isoformat(), "time": time,
            "field_size": kw.get("field_size", 2), "location": kw.get("location", "Palakkad")}


# ---------------------------------------------------------------- calendar
def test_calendar_shows_closed_blocked_and_available_days():
    async def t(c):
        today = today_ist()
        res = await c.get("/api/providers/P003/calendar",
                          params={"equipment": "harvester", "from": today.isoformat(),
                                  "to": (today + timedelta(days=13)).isoformat()})
        assert res.status_code == 200
        days = {x["date"]: x for x in res.json()["days"]}
        assert len(days) == 14
        assert days[(today + timedelta(days=2)).isoformat()]["status"] == "blocked"   # seeded override
        sunday = next(today + timedelta(days=i) for i in range(3, 10)
                      if (today + timedelta(days=i)).weekday() == 6)
        assert days[sunday.isoformat()]["status"] == "closed"                        # Mon–Sat provider
        wd = working_day(avoid={today + timedelta(days=2)})
        assert days[wd.isoformat()]["status"] == "available"
        assert days[wd.isoformat()]["slots"]["morning"] == {"free": 1, "total": 1, "passed": False}
    run(t)


def test_calendar_by_equipment_id_and_bad_range():
    async def t(c):
        p = (await c.get("/api/providers/P001")).json()
        eq_id = p["equipment"][0]["id"]
        assert p["equipment"][0]["units"] == 2
        assert (await c.get(f"/api/equipment/{eq_id}/calendar")).json()["units"] == 2
        bad = await c.get("/api/providers/P001/calendar", params={"from": "2026-13-01"})
        assert bad.status_code == 400
    run(t)


# ---------------------------------------------------------------- capacity
def test_two_units_then_full_with_alternatives():
    async def t(c):
        d = working_day()
        for i in range(2):  # P001 has two tractors (two different farmers)
            assert (await c.post("/api/bookings", json=booking(d=d, farmer=f"Farmer {i}"))).status_code == 201
        res = await c.post("/api/bookings", json=booking(d=d, farmer="Farmer 3"))
        assert res.status_code == 409
        body = res.json()["detail"]
        assert body["code"] == "slot_full"
        assert body["message_en"] and body["message_ml"]
        alts = body["alternatives"]
        assert alts["waitlist_available"] is True
        assert alts["same_provider_dates"], "should suggest another date"
        assert all(a["provider_id"] != "P001" for a in alts["same_date_providers"])
        assert {a["provider_id"] for a in alts["same_date_providers"]} & {"P005", "P007", "P008"}
        # afternoon is still free -> day is "partial"
        assert (await c.post("/api/bookings", json=booking(d=d, time="afternoon"))).status_code == 201
        cal = (await c.get("/api/providers/P001/calendar",
                           params={"from": d.isoformat(), "to": d.isoformat()})).json()
        assert cal["days"][0]["status"] == "partial"
        assert cal["days"][0]["slots"]["morning"]["free"] == 0
    run(t)


def test_full_day_booking_blocks_every_slot():
    async def t(c):
        d = working_day()
        assert (await c.post("/api/bookings", json=booking("P002", "power_tiller", d, "any"))).status_code == 201
        for slot in ("morning", "afternoon", "evening"):
            res = await c.post("/api/bookings", json=booking("P002", "power_tiller", d, slot, farmer="Someone Else"))
            assert res.status_code == 409 and res.json()["detail"]["code"] == "slot_full"
        cal = (await c.get("/api/providers/P002/calendar",
                           params={"from": d.isoformat(), "to": d.isoformat()})).json()
        assert cal["days"][0]["status"] == "full"
    run(t)


def test_closed_past_beyond_horizon_and_unknown_machine():
    async def t(c):
        sunday = working_day("0000001")
        codes = {}
        for name, payload in {
            "closed": booking(d=sunday),
            "past": booking(d=today_ist() - timedelta(days=1)),
            "beyond_horizon": booking(d=today_ist() + timedelta(days=BOOKING_HORIZON_DAYS + 5)),
            "not_offered": booking(equipment="harvester"),
        }.items():
            res = await c.post("/api/bookings", json=payload)
            assert res.status_code == 409, name
            codes[name] = res.json()["detail"]["code"]
        assert codes == {k: k for k in codes}
        assert (await c.post("/api/bookings", json={**booking(), "date": "someday"})).status_code == 400
        assert (await c.post("/api/bookings", json={**booking(), "date": None})).status_code == 400
    run(t)


def test_fifty_concurrent_requests_never_overbook():
    async def t(c):
        d = working_day()
        results = await asyncio.gather(*[
            c.post("/api/bookings", json=booking("P010", "irrigation_pump", d, "morning",
                                                  farmer=f"Farmer {i}"))
            for i in range(50)])
        codes = [r.status_code for r in results]
        assert codes.count(201) == 3, codes          # P010 has three pumps
        assert codes.count(409) == 47
        units = {r.json()["unit_label"] for r in results if r.status_code == 201}
        assert len(units) == 3                       # each on a different machine
    run(t)


# ---------------------------------------------------------------- holds
def test_hold_confirm_and_expiry():
    async def t(c):
        d = working_day()
        hold = (await c.post("/api/bookings/hold", json=booking("P002", "power_tiller", d))).json()
        assert hold["status"] == "held" and hold["hold_expires_at"]
        # the hold occupies the only power tiller
        assert (await c.post("/api/bookings", json=booking("P002", "power_tiller", d))).status_code == 409
        # holds are hidden from the normal list
        listed = (await c.get("/api/bookings", params={"farmer_name": "Test Farmer"})).json()
        assert all(b["id"] != hold["id"] for b in listed)
        ok = await c.post(f"/api/bookings/{hold['id']}/confirm")
        assert ok.status_code == 200 and ok.json()["status"] == "confirmed"

        second = (await c.post("/api/bookings/hold",
                               json=booking("P002", "power_tiller", d, "afternoon"))).json()
        async with async_session() as db:
            b = await db.get(Booking, second["id"])
            b.hold_expires_at = now_ist() - timedelta(minutes=1)
            await db.commit()
        # an expired hold no longer blocks the machine…
        assert (await c.post("/api/bookings",
                             json=booking("P002", "power_tiller", d, "afternoon"))).status_code == 201
        # …and can't be confirmed
        late = await c.post(f"/api/bookings/{second['id']}/confirm")
        assert late.status_code == 409 and late.json()["detail"]["code"] == "hold_expired"
    run(t)


# ---------------------------------------------------------------- reschedule
def test_reschedule_is_atomic():
    async def t(c):
        d1 = working_day()
        d2 = working_day(min_ahead=(d1 - today_ist()).days + 1)
        mine = (await c.post("/api/bookings", json=booking("P002", "power_tiller", d1))).json()
        other = (await c.post("/api/bookings", json=booking("P002", "power_tiller", d2, farmer="Other"))).json()
        assert other["status"] == "confirmed"
        blocked = await c.patch(f"/api/bookings/{mine['id']}/reschedule",
                                json={"date": d2.isoformat(), "time": "morning"})
        assert blocked.status_code == 409
        still = (await c.get(f"/api/bookings/{mine['id']}")).json()
        assert still["service_date"] == d1.isoformat() and still["status"] == "confirmed"

        moved = await c.patch(f"/api/bookings/{mine['id']}/reschedule",
                              json={"date": d2.isoformat(), "time": "evening"})
        assert moved.status_code == 200
        assert moved.json()["service_date"] == d2.isoformat() and moved.json()["time"] == "evening"
        # the old slot is free again
        assert (await c.post("/api/bookings", json=booking("P002", "power_tiller", d1))).status_code == 201
    run(t)


# ---------------------------------------------------------------- waitlist
def test_waitlist_offer_on_cancellation():
    async def t(c):
        d = working_day()
        taken = (await c.post("/api/bookings", json=booking("P002", "power_tiller", d))).json()
        free_slot = await c.post("/api/waitlist", json={**booking("P002", "power_tiller", d, "evening"),
                                                       "farmer_name": "Waiter"})
        assert free_slot.status_code == 409 and free_slot.json()["detail"]["code"] == "slot_available"

        entry = await c.post("/api/waitlist", json={**booking("P002", "power_tiller", d),
                                                   "farmer_name": "Waiter"})
        assert entry.status_code == 201 and entry.json()["status"] == "waiting"

        await c.patch(f"/api/bookings/{taken['id']}/cancel")
        offered = (await c.get("/api/waitlist", params={"farmer_name": "Waiter"})).json()[0]
        assert offered["status"] == "offered" and offered["offer_expires_at"]
        confirm = await c.post(f"/api/bookings/{offered['offered_booking_id']}/confirm")
        assert confirm.status_code == 200 and confirm.json()["farmer_name"] == "Waiter"
        assert (await c.get("/api/waitlist", params={"farmer_name": "Waiter"})).json()[0]["status"] == "booked"
    run(t)


# ---------------------------------------------------------------- lifecycle
def test_lifecycle_expires_holds_and_rejects_unanswered(monkeypatch):
    monkeypatch.setenv("AUTO_CONFIRM_BOOKINGS", "0")

    async def t(c):
        d = working_day()
        hold = (await c.post("/api/bookings/hold", json=booking(d=d))).json()
        pending = (await c.post("/api/bookings", json=booking(d=d, time="evening"))).json()
        assert pending["status"] == "pending" and pending["provider_response_due"]
        async with async_session() as db:
            (await db.get(Booking, hold["id"])).hold_expires_at = now_ist() - timedelta(seconds=1)
            (await db.get(Booking, pending["id"])).provider_response_due = now_ist() - timedelta(seconds=1)
            await db.commit()
        counts = await lifecycle.run_once()
        assert counts["expired_holds"] == 1 and counts["auto_rejected"] == 1
        assert (await c.get(f"/api/bookings/{hold['id']}")).json()["status"] == "expired"
        assert (await c.get(f"/api/bookings/{pending['id']}")).json()["status"] == "rejected"

        accepted = (await c.post("/api/bookings", json=booking(d=d, time="afternoon"))).json()
        res = await c.patch(f"/api/bookings/{accepted['id']}/respond", json={"accept": True})
        assert res.json()["status"] == "confirmed"
    run(t)


def test_lifecycle_starts_and_completes():
    async def t(c):
        b = (await c.post("/api/bookings", json=booking())).json()
        async with async_session() as db:
            row = await db.get(Booking, b["id"])
            row.start_at = now_ist() - timedelta(hours=1)
            row.end_at = now_ist() - timedelta(hours=25)
            await db.commit()
        await lifecycle.run_once()
        assert (await c.get(f"/api/bookings/{b['id']}")).json()["status"] == "in_progress"
        await lifecycle.run_once()
        assert (await c.get(f"/api/bookings/{b['id']}")).json()["status"] == "completed"
    run(t)


# ---------------------------------------------------------------- provider management
def test_blocking_a_date_reports_affected_bookings_and_closes_it():
    async def t(c):
        d = working_day()
        b = (await c.post("/api/bookings", json=booking(d=d))).json()
        res = await c.put("/api/providers/P001/availability",
                          json={"blocked_dates": [d.isoformat()], "note": "repair"})
        assert res.status_code == 200
        assert [x["id"] for x in res.json()["bookings_on_blocked_dates"]] == [b["id"]]
        res = await c.post("/api/bookings", json=booking(d=d, time="evening"))
        assert res.json()["detail"]["code"] == "blocked"

        sunday = working_day("0000001")
        await c.put("/api/providers/P001/availability", json={"open_dates": [sunday.isoformat()]})
        assert (await c.post("/api/bookings", json=booking(d=sunday))).status_code == 201

        res = await c.put("/api/providers/P001/availability", json={"working_days": ["monday"]})
        assert res.json()["provider"]["working_days"] == "1000000"
        assert (await c.put("/api/providers/P001/availability",
                            json={"working_days": ["funday"]})).status_code == 400
    run(t)


def test_patch_units_prices_and_flags():
    async def t(c):
        res = await c.patch("/api/providers/P002", json={
            "transport_available": True,
            "equipment": [{"equipment": "power_tiller", "units": 0, "price_per_hour": 320}]})
        p = res.json()
        assert p["transport_available"] is True
        assert p["equipment"][0]["units"] == 0 and p["equipment"][0]["price_per_hour"] == 320
        res = await c.post("/api/bookings", json=booking("P002", "power_tiller"))
        assert res.json()["detail"]["code"] == "no_units"
        p = (await c.patch("/api/providers/P002",
                           json={"equipment": [{"equipment": "power_tiller", "units": 2}]})).json()
        assert p["equipment"][0]["units"] == 2
    run(t)


# ---------------------------------------------------------------- search + distance
def test_search_by_slot_sorted_by_real_distance():
    async def t(c):
        d = working_day()
        res = await c.get("/api/search", params={"equipment": "tractor", "date": d.isoformat(),
                                                 "time": "morning", "near": "Palakkad", "field_size": 2})
        rows = res.json()
        assert rows[0]["id"] == "P001" and rows[0]["distance_km"] < 1
        assert rows == sorted(rows, key=lambda r: r["distance_km"])
        assert rows[0]["free_units"] == 2 and rows[0]["estimated_price"] == 3600
        for i in range(2):
            await c.post("/api/bookings", json=booking(d=d, farmer=f"Farmer {i}"))
        ids = [r["id"] for r in (await c.get("/api/search", params={
            "equipment": "tractor", "date": d.isoformat(), "time": "morning"})).json()]
        assert "P001" not in ids
    run(t)


# ---------------------------------------------------------------- legacy contract
def test_legacy_app_contract_still_holds():
    async def t(c):
        providers = (await c.get("/api/providers", params={"limit": 50})).json()
        p = providers[0]
        for key in ("id", "name", "name_en", "location", "operator_available", "transport_available",
                    "distance_km", "rating", "equipment", "available_slots"):
            assert key in p
        for key in ("type", "label_ml", "label_en", "price_per_hour", "price_per_acre"):
            assert key in p["equipment"][0]
        assert all(w in {"today", "tomorrow", "day_after_tomorrow", "monday", "tuesday", "wednesday",
                         "thursday", "friday", "saturday", "sunday"} for w in p["available_slots"])

        # the app books with words; the response keeps the word plus the real date
        word_date = working_day(min_ahead=1)
        word = relative_word(word_date)
        res = await c.post("/api/bookings", json={**booking(d=word_date), "date": word})
        assert res.status_code == 201
        b = res.json()
        assert b["date"] == word and b["service_date"] == word_date.isoformat()
        assert b["date_label"] and b["time_label"] and b["status_label"]

        # provider-mode voice "free tomorrow, 700 rupees" still works
        sunday = working_day("0000001", min_ahead=1)
        res = await c.post("/api/providers/P001/availability",
                           json={"equipment": "tractor", "date": sunday.isoformat(), "price_per_hour": 700})
        assert res.status_code == 200
        p1 = (await c.get("/api/providers/P001")).json()
        assert p1["equipment"][0]["price_per_hour"] == 700 and p1["equipment"][0]["price_per_acre"] == 2100
        assert sunday.isoformat() in p1["next_available_dates"]

        # date filter hides providers that are blocked that day
        blocked_day = today_ist() + timedelta(days=2)   # P003 is blocked
        ids = [x["id"] for x in (await c.post("/api/providers/search",
                                              json={"equipment": "harvester", "date": blocked_day.isoformat(),
                                                    "limit": 20})).json()]
        assert "P003" not in ids
    run(t)


# ---------------------------------------------------------------- migration
def test_migration_upgrades_an_old_database(tmp_path):
    """Build a pre-Phase-3 database by hand and check it upgrades in place."""
    path = tmp_path / "old.db"
    con = sqlite3.connect(path)
    con.executescript("""
        CREATE TABLE providers (id VARCHAR(16) PRIMARY KEY, name VARCHAR(120) NOT NULL,
          name_en VARCHAR(120) NOT NULL, location VARCHAR(80) NOT NULL, lat FLOAT, lng FLOAT,
          operator_available BOOLEAN, transport_available BOOLEAN, distance_km FLOAT, rating FLOAT);
        CREATE TABLE equipment (id INTEGER PRIMARY KEY AUTOINCREMENT, provider_id VARCHAR(16) NOT NULL,
          type VARCHAR(40) NOT NULL, label_ml VARCHAR(80) NOT NULL, label_en VARCHAR(80) NOT NULL,
          price_per_hour INTEGER, price_per_acre INTEGER);
        CREATE TABLE provider_availability (id INTEGER PRIMARY KEY, provider_id VARCHAR(16), date_slot VARCHAR(24));
        CREATE TABLE bookings (id VARCHAR(16) PRIMARY KEY, farmer_name VARCHAR(120),
          equipment_type VARCHAR(40) NOT NULL, provider_id VARCHAR(16) NOT NULL, provider_name VARCHAR(120),
          date VARCHAR(24), time VARCHAR(24), field_size INTEGER, location VARCHAR(80), price INTEGER,
          status VARCHAR(16), created_at DATETIME);
        INSERT INTO providers VALUES ('P1','x','X','Palakkad',10.7,76.6,1,1,2.0,4.5);
        INSERT INTO equipment (provider_id,type,label_ml,label_en,price_per_hour,price_per_acre)
          VALUES ('P1','tractor','t','Tractor',600,1800);
        INSERT INTO provider_availability VALUES (1,'P1','tomorrow');
        INSERT INTO bookings VALUES ('VLOLD1','F','tractor','P1','x','tomorrow','morning',1,'Palakkad',
          1800,'confirmed','2026-11-19 04:00:00');
    """)
    con.commit()
    con.close()

    import subprocess
    import sys
    code = (
        "import asyncio, app.migrate as m; asyncio.run(m.migrate())"
    )
    env = {**__import__("os").environ, "DATABASE_URL": f"sqlite+aiosqlite:///{path}"}
    out = subprocess.run([sys.executable, "-X", "utf8", "-c", code], env=env,
                         capture_output=True, text=True, cwd=str(__import__("pathlib").Path(__file__).parents[1]))
    assert out.returncode == 0, out.stderr

    con = sqlite3.connect(path)
    row = con.execute("SELECT service_date, start_at, unit_id FROM bookings WHERE id='VLOLD1'").fetchone()
    assert row[0] == "2026-11-20"            # "tomorrow" counted from 2026-11-19 (IST)
    assert row[1].startswith("2026-11-20 06:00")
    assert row[2] is not None
    assert con.execute("SELECT count(*) FROM equipment_units").fetchone()[0] == 1
    assert con.execute("SELECT working_days FROM providers").fetchone()[0] == "1111110"
    assert con.execute("SELECT count(*) FROM provider_availability").fetchone()[0] == 1  # untouched
    con.close()
    # running it again changes nothing
    again = subprocess.run([sys.executable, "-X", "utf8", "-c", code], env=env, capture_output=True,
                           text=True, cwd=str(__import__("pathlib").Path(__file__).parents[1]))
    assert again.returncode == 0 and "added columns" not in again.stdout


# ---------------------------------------------------------------- exact acres
def test_price_uses_exact_decimal_acres():
    """Reported by review: 2.5 acres was billed as 3. P001 tractor = 1800/acre."""
    async def t(c):
        d = working_day()
        b = (await c.post("/api/bookings", json={**booking(d=d), "field_size": 2.5})).json()
        assert b["field_size"] == 2.5 and b["price"] == 4500       # not 3 x 1800 = 5400
        half = (await c.post("/api/bookings", json={**booking(d=d, time="evening"), "field_size": 0.5})).json()
        assert half["price"] == 900
        res = await c.patch(f"/api/bookings/{b['id']}/reschedule",
                            json={"date": d.isoformat(), "time": "afternoon", "field_size": 1.5})
        assert res.status_code == 200 and res.json()["field_size"] == 1.5 and res.json()["price"] == 2700
    run(t)


# ---------------------------------------------------------------- same-day slots
def test_same_day_slots_at_1033_match_the_reported_bug():
    """Reported 2026-11-20: at 10:33 every app booking for 'today' got 409
    slot_passed — morning (over), afternoon (had just started) and 'any'
    (treated as starting 06:00)."""
    day = date(2026, 11, 20)
    now = datetime(2026, 11, 20, 10, 33)
    assert av.slot_open_now(day, "morning", now) is False      # 06:00 + 2 h < 10:33
    assert av.slot_open_now(day, "afternoon", now) is True     # started 33 min ago: still bookable
    assert av.slot_open_now(day, "evening", now) is True
    start, end = av.booking_range(day, "any", now)              # rest of today
    assert (start.hour, end.hour) == (10, 18)
    assert av.booking_range(day + timedelta(days=1), "any", now)[0].hour == 6
    late = datetime(2026, 11, 20, 16, 30)
    assert av.booking_range(day, "evening", late) is None       # 14:00 + 2 h passed
    assert av.booking_range(day, "any", late) is None


def test_full_day_booking_today_only_blocks_remaining_slots():
    async def t(c):
        today = today_ist()
        if not av.slot_open_now(today, "evening") or today.weekday() == 6:
            pytest.skip("needs an open evening slot on a working day")
        res = await c.post("/api/bookings", json=booking("P002", "power_tiller", today, "any"))
        assert res.status_code == 201, res.json()
        assert (await c.post("/api/bookings",
                             json=booking("P002", "power_tiller", today, "evening", farmer="Other Farmer"))).json()["detail"]["code"] == "slot_full"
    run(t)


# ---------------------------------------------------------------- duplicates
def test_same_farmer_cannot_book_the_same_machine_twice_for_the_same_time():
    """Reported: booking the same machine from the same owner twice created a duplicate."""
    async def t(c):
        d = working_day()
        first = (await c.post("/api/bookings", json=booking(d=d))).json()
        again = await c.post("/api/bookings", json=booking(d=d))                     # double tap / repeat
        assert again.status_code == 409
        body = again.json()["detail"]
        assert body["code"] == "already_booked" and body["alternatives"]["existing_booking_id"] == first["id"]
        other_provider = await c.post("/api/bookings", json=booking("P005", d=d))     # same machine type, same time
        assert other_provider.json()["detail"]["code"] == "already_booked"
        whole_day = await c.post("/api/bookings", json=booking(d=d, time="any"))     # overlaps the morning
        assert whole_day.json()["detail"]["code"] == "already_booked"
        # Different time, different machine, or another farmer: all fine.
        assert (await c.post("/api/bookings", json=booking(d=d, time="evening"))).status_code == 201
        assert (await c.post("/api/bookings", json=booking("P005", "power_tiller", d))).status_code == 201
        assert (await c.post("/api/bookings", json=booking(d=d, farmer="Neighbour"))).status_code == 201
        # Once cancelled, booking that slot again is allowed.
        await c.patch(f"/api/bookings/{first['id']}/cancel")
        assert (await c.post("/api/bookings", json=booking(d=d))).status_code == 201
    run(t)


def test_rescheduling_onto_your_own_booking_is_refused():
    async def t(c):
        d = working_day()
        morning = (await c.post("/api/bookings", json=booking(d=d))).json()
        evening = (await c.post("/api/bookings", json=booking(d=d, time="evening"))).json()
        res = await c.patch(f"/api/bookings/{evening['id']}/reschedule", json={"date": d.isoformat(), "time": "morning"})
        assert res.json()["detail"]["code"] == "already_booked"
        # Moving a booking within its own slot isn't a duplicate of itself.
        same = await c.patch(f"/api/bookings/{morning['id']}/reschedule", json={"date": d.isoformat(), "time": "morning"})
        assert same.status_code == 200
    run(t)


# ---------------------------------------------------------------- free days in a range
def test_available_dates_explains_a_closed_sunday_and_offers_the_week():
    """Reported: 'tractor on 27 Dec' (a Sunday) found nothing and 'other dates
    that week' just repeated the request."""
    async def t(c):
        sunday = working_day("0000001")
        monday = sunday - timedelta(days=6)
        res = (await c.get("/api/availability/dates", params={
            "equipment": "tractor", "from": monday.isoformat(), "to": sunday.isoformat(),
            "near": "Kozhikode", "field_size": 2})).json()
        days = {d["date"]: d for d in res["days"]}
        assert days[sunday.isoformat()]["free_providers"] == 0                # every tractor owner rests on Sunday
        weekday = days[(sunday - timedelta(days=1)).isoformat()]                # Saturday
        assert weekday["free_providers"] >= 3 and weekday["nearest"]["id"]
        assert weekday["nearest"]["estimated_price"] == weekday["nearest"]["price_per_hour"] * 0 + \
            {"P001": 3600, "P005": 4000, "P007": 3800, "P008": 3400}[weekday["nearest"]["id"]]
        # a fully booked slot drops out when a time is given
        sat = (sunday - timedelta(days=1)).isoformat()
        before = days[sat]["free_providers"]
        for i in range(2):
            await c.post("/api/bookings", json=booking(d=sunday - timedelta(days=1), farmer=f"F{i}"))
        after = (await c.get("/api/availability/dates", params={
            "equipment": "tractor", "from": sat, "to": sat, "time": "morning"})).json()["days"][0]
        assert after["free_providers"] == before - 1                           # Ramesh's 2 tractors now taken
        bad = await c.get("/api/availability/dates", params={"equipment": "tractor", "from": sat, "to": "2020-01-01"})
        assert bad.status_code == 400
    run(t)
