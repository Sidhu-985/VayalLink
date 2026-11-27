"""Availability, capacity and reservations — the rules behind every booking.

Definitions
-----------
* A provider's **day** is open when it is inside the booking horizon, not in
  the past, and either an `open` override exists or the weekly pattern says
  they work that weekday (a `blocked` override always wins).
* A **slot** (morning / afternoon / evening, or "any" = the whole day) has
  capacity = number of active units of that machine type.
* A unit is **busy** for a slot when a booking on it overlaps the slot's time
  range and is held (and not expired), pending, confirmed or in progress.
* A slot is **full** when no unit is free.

Race safety
-----------
`reserve()` checks and inserts under one process-wide asyncio lock and commits
before releasing it, so two farmers can never get the same unit. That covers
the single-process deployment used today. With several server processes on
Postgres, add an exclusion constraint on (unit_id, tsrange(start_at, end_at))
for active statuses — see docs/REALTIME_INTEGRATION_PLAN.md §4.1.
"""
import asyncio
import os
import secrets
import weakref
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from typing import Iterable, Optional

from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from . import geo
from .models import ACTIVE_STATUSES, Booking, Equipment, Provider, WaitlistEntry
from .timeutil import (
    utc_now,
    BOOKING_HORIZON_DAYS, FULL_DAY, SLOT_ORDER, normalize_slot, now_ist, slot_range, today_ist,
)

HOLD_MINUTES = int(os.getenv("HOLD_MINUTES", "10"))
WAITLIST_HOLD_MINUTES = int(os.getenv("WAITLIST_HOLD_MINUTES", "30"))
PROVIDER_RESPONSE_HOURS = int(os.getenv("PROVIDER_RESPONSE_HOURS", "12"))
# A slot that has already started can still be booked for this long after
# its start (slots are 4 h; farmers often ask for "this morning" at 9).
LATE_BOOKING_MINUTES = int(os.getenv("LATE_BOOKING_MINUTES", "120"))


def slot_open_now(d: date, slot: str, now: Optional[datetime] = None) -> bool:
    """Whether a single slot (morning/afternoon/evening) on d is still bookable."""
    now = now or now_ist()
    if d != now.date():
        return True
    start, _ = slot_range(d, slot)
    return now < start + timedelta(minutes=LATE_BOOKING_MINUTES)


def booking_range(d: date, slot: str, now: Optional[datetime] = None):
    """(start, end) a booking would occupy, or None if it's too late today.
    "any" (whole day) on today means the rest of today: from the first slot
    that is still bookable until the end of the working day."""
    slot = normalize_slot(slot)
    if slot != FULL_DAY:
        return slot_range(d, slot) if slot_open_now(d, slot, now) else None
    remaining = [s for s in SLOT_ORDER if slot_open_now(d, s, now)]
    if not remaining:
        return None
    return slot_range(d, remaining[0])[0], slot_range(d, FULL_DAY)[1]


def auto_confirm() -> bool:
    """When on (default), new bookings are confirmed immediately, matching the
    current app. Turn off (AUTO_CONFIRM_BOOKINGS=0) once the app can show
    "waiting for provider" — bookings then start as `pending`."""
    return os.getenv("AUTO_CONFIRM_BOOKINGS", "1") != "0"


_locks: "weakref.WeakKeyDictionary" = weakref.WeakKeyDictionary()


def booking_lock() -> asyncio.Lock:
    """The reservation lock for the running event loop (one per loop, so it
    is never shared across loops)."""
    loop = asyncio.get_running_loop()
    lock = _locks.get(loop)
    if lock is None:
        lock = _locks[loop] = asyncio.Lock()
    return lock


class SlotUnavailable(Exception):
    """Raised by reserve(); `code` is one of past | beyond_horizon | closed |
    blocked | slot_passed | no_units | slot_full | not_offered."""

    def __init__(self, code: str, alternatives: Optional[dict] = None):
        super().__init__(code)
        self.code = code
        self.alternatives = alternatives or {}


MESSAGES = {
    "past": ("ആ തീയതി കഴിഞ്ഞുപോയി.", "That date has already passed."),
    "beyond_horizon": (f"{BOOKING_HORIZON_DAYS} ദിവസത്തിനുള്ളിലെ തീയതി മാത്രം ബുക്ക് ചെയ്യാം.",
                       f"Bookings can be made up to {BOOKING_HORIZON_DAYS} days ahead."),
    "closed": ("ആ ദിവസം ദാതാവ് പ്രവർത്തിക്കുന്നില്ല.", "The provider doesn't work on that day."),
    "blocked": ("ആ ദിവസം ദാതാവ് ലഭ്യമല്ല.", "The provider is not available on that date."),
    "slot_passed": ("ഇന്നത്തെ ആ സമയം കഴിഞ്ഞു. മറ്റൊരു സമയമോ ദിവസമോ തിരഞ്ഞെടുക്കുക.",
                    "That time has already passed today. Please pick a later slot or another day."),
    "no_units": ("ഈ യന്ത്രം ഇപ്പോൾ ലഭ്യമല്ല.", "This machine is currently out of service."),
    "slot_full": ("ആ സമയം മുഴുവൻ ബുക്ക് ചെയ്തു കഴിഞ്ഞു.", "That slot is fully booked."),
    "not_offered": ("ഈ ദാതാവ് ഈ യന്ത്രം നൽകുന്നില്ല.", "This provider doesn't offer that machine."),
    "already_booked": ("ഈ സമയത്തേക്ക് നിങ്ങൾ ഇതേ യന്ത്രം ഇതിനകം ബുക്ക് ചെയ്തിട്ടുണ്ട്.",
                       "You already have this machine booked for that time."),
}


def conflict_body(code: str, alternatives: Optional[dict] = None) -> dict:
    ml, en = MESSAGES.get(code, ("ലഭ്യമല്ല.", "Not available."))
    body = {"code": code, "message_ml": ml, "message_en": en}
    if alternatives is not None:
        body["alternatives"] = alternatives
    return body


def new_booking_id() -> str:
    return "VL" + secrets.token_hex(3).upper()


def price_for(eq: Equipment, field_size: Optional[float]) -> int:
    """Estimated total in whole rupees: per-acre rate × exact acres (2.5 acres
    is charged as 2.5, not rounded up), else one hour's rate."""
    if field_size and field_size > 0:
        return int(round(eq.price_per_acre * float(field_size)))
    return eq.price_per_hour


def provider_query():
    return select(Provider).options(
        selectinload(Provider.equipment).selectinload(Equipment.units),
        selectinload(Provider.overrides),
    )


async def load_provider(db: AsyncSession, provider_id: str) -> Optional[Provider]:
    return (await db.execute(provider_query().where(Provider.id == provider_id))).scalar_one_or_none()


async def load_providers(db: AsyncSession, equipment: Optional[str] = None,
                         location: Optional[str] = None) -> list:
    stmt = provider_query()
    if equipment:
        stmt = stmt.where(Provider.equipment.any(Equipment.type == equipment))
    if location:
        stmt = stmt.where(Provider.location == location)
    return list((await db.execute(stmt)).scalars().unique().all())


# ---------------------------------------------------------------------------
# Day and slot status
# ---------------------------------------------------------------------------
def day_status(provider: Provider, d: date, today: Optional[date] = None) -> str:
    """past | beyond_horizon | blocked | closed | open"""
    today = today or today_ist()
    if d < today:
        return "past"
    if d > today + timedelta(days=BOOKING_HORIZON_DAYS):
        return "beyond_horizon"
    for ov in provider.overrides:
        if ov.date == d:
            return "blocked" if ov.status == "blocked" else "open"
    return "open" if provider.works_on_weekday(d.weekday()) else "closed"


def _occupies(b: Booking, now: datetime) -> bool:
    if b.status not in ACTIVE_STATUSES:
        return False
    if b.status == "held" and (b.hold_expires_at is None or b.hold_expires_at <= now):
        return False
    return True


async def active_bookings(db: AsyncSession, unit_ids: Iterable[int], d_from: date, d_to: date,
                          exclude_id: Optional[str] = None) -> list:
    unit_ids = list(unit_ids)
    if not unit_ids:
        return []
    stmt = select(Booking).where(
        Booking.unit_id.in_(unit_ids),
        Booking.service_date >= d_from,
        Booking.service_date <= d_to,
        Booking.status.in_(ACTIVE_STATUSES),
    )
    if exclude_id:
        stmt = stmt.where(Booking.id != exclude_id)
    now = now_ist()
    return [b for b in (await db.execute(stmt)).scalars().all() if _occupies(b, now)]


def free_units(eq: Equipment, bookings: list, start: datetime, end: datetime) -> list:
    busy = {b.unit_id for b in bookings
            if b.start_at is not None and b.end_at is not None and b.start_at < end and start < b.end_at}
    return [u for u in eq.active_units if u.id not in busy]


def slot_problem(provider: Provider, eq: Optional[Equipment], d: date, slot: str) -> Optional[str]:
    """Reason a slot can't be booked, ignoring existing bookings (None = fine)."""
    if eq is None:
        return "not_offered"
    status = day_status(provider, d)
    if status != "open":
        return status
    if not eq.active_units:
        return "no_units"
    if booking_range(d, slot) is None:
        return "slot_passed"
    return None


def find_equipment(provider: Provider, equipment_type: str) -> Optional[Equipment]:
    return next((e for e in provider.equipment if e.type == equipment_type), None)


async def slot_free_units(db: AsyncSession, provider: Provider, equipment_type: str, d: date,
                          slot: str, exclude_id: Optional[str] = None):
    """(free units, problem code or None)."""
    eq = find_equipment(provider, equipment_type)
    problem = slot_problem(provider, eq, d, slot)
    if problem:
        return [], problem
    bookings = await active_bookings(db, [u.id for u in eq.active_units], d, d, exclude_id)
    start, end = booking_range(d, slot)
    free = free_units(eq, bookings, start, end)
    return free, (None if free else "slot_full")


# ---------------------------------------------------------------------------
# Calendar
# ---------------------------------------------------------------------------
async def calendar(db: AsyncSession, provider: Provider, equipment_type: str,
                   d_from: date, d_to: date) -> dict:
    eq = find_equipment(provider, equipment_type)
    units = eq.active_units if eq else []
    bookings = await active_bookings(db, [u.id for u in units], d_from, d_to)
    now, today = now_ist(), today_ist()
    days = []
    d = d_from
    while d <= d_to:
        status = day_status(provider, d, today)
        slots = {}
        if status == "open" and units:
            for s in SLOT_ORDER:
                start, end = slot_range(d, s)
                passed = not slot_open_now(d, s, now)
                free = 0 if passed else len(free_units(eq, bookings, start, end))
                slots[s] = {"free": free, "total": len(units), "passed": passed}
            bookable = [v for v in slots.values() if not v["passed"]]
            if not bookable:
                status = "past"
            elif all(v["free"] == 0 for v in bookable):
                status = "full"
            elif all(v["free"] == v["total"] for v in bookable):
                status = "available"
            else:
                status = "partial"
        elif status == "open":
            status = "no_units"
        days.append({"date": d.isoformat(), "weekday": d.strftime("%A").lower(),
                     "status": status, "slots": slots})
        d += timedelta(days=1)
    return {
        "provider_id": provider.id,
        "equipment": equipment_type,
        "units": len(units),
        "from": d_from.isoformat(),
        "to": d_to.isoformat(),
        "working_days": provider.working_days,
        "days": days,
    }


async def open_dates(db: AsyncSession, provider: Provider, days: int = 7,
                     equipment_type: Optional[str] = None) -> list:
    """Dates in the next `days` days where at least one slot of any (or the
    given) machine has a free unit."""
    today = today_ist()
    out = []
    types = [equipment_type] if equipment_type else [e.type for e in provider.equipment]
    for t in types:
        cal = await calendar(db, provider, t, today, today + timedelta(days=days - 1))
        out += [date.fromisoformat(x["date"]) for x in cal["days"]
                if x["status"] in ("available", "partial")]
    return sorted(set(out))


# ---------------------------------------------------------------------------
# Alternatives when a slot can't be booked
# ---------------------------------------------------------------------------
async def alternatives(db: AsyncSession, provider: Provider, equipment_type: str, d: date,
                       slot: str, origin=None, limit: int = 3) -> dict:
    same_provider = []
    probe = max(d, today_ist())
    for _ in range(BOOKING_HORIZON_DAYS):
        probe += timedelta(days=1)
        free, _p = await slot_free_units(db, provider, equipment_type, probe, slot)
        if free:
            same_provider.append(probe.isoformat())
            if len(same_provider) >= limit:
                break

    others = []
    for p in await load_providers(db, equipment=equipment_type):
        if p.id == provider.id:
            continue
        free, _p = await slot_free_units(db, p, equipment_type, d, slot)
        if free:
            eq = find_equipment(p, equipment_type)
            others.append({
                "provider_id": p.id, "name": p.name, "name_en": p.name_en, "location": p.location,
                "distance_km": geo.distance_from(origin, p.lat, p.lng, p.distance_km),
                "price_per_hour": eq.price_per_hour, "free_units": len(free),
            })
    others.sort(key=lambda x: x["distance_km"])
    return {"same_provider_dates": same_provider, "same_date_providers": others[:limit]}


# ---------------------------------------------------------------------------
# Reservation (the only place bookings occupy units)
# ---------------------------------------------------------------------------
@dataclass
class ReserveRequest:
    provider_id: str
    equipment_type: str
    service_date: date
    slot: str = FULL_DAY
    farmer_name: str = "അതിഥി"
    field_size: float = 0
    location: Optional[str] = None
    hold_minutes: Optional[int] = None      # set → create a `held` booking
    move_booking_id: Optional[str] = None   # set → reschedule that booking instead
    extra: dict = field(default_factory=dict)


async def find_duplicate(db: AsyncSession, farmer_name: str, equipment_type: str, d: date,
                         slot: str, exclude_id: Optional[str] = None) -> Optional[Booking]:
    """The farmer's own active booking of the same machine type whose time
    overlaps this slot (any provider): booking it again is a duplicate."""
    rng = booking_range(d, slot)
    if rng is None or not farmer_name:
        return None
    start, end = rng
    stmt = select(Booking).where(
        Booking.farmer_name == farmer_name,
        Booking.equipment_type == equipment_type,
        Booking.service_date == d,
        Booking.status.in_(ACTIVE_STATUSES),
    )
    if exclude_id:
        stmt = stmt.where(Booking.id != exclude_id)
    now = now_ist()
    for b in (await db.execute(stmt)).scalars().all():
        if _occupies(b, now) and b.start_at and b.end_at and b.start_at < end and start < b.end_at:
            return b
    return None


async def reserve(db: AsyncSession, req: ReserveRequest) -> Booking:
    """Atomically check capacity and create (or move) a booking.
    Raises SlotUnavailable with alternatives when it can't."""
    slot = normalize_slot(req.slot)
    async with booking_lock():
        provider = await load_provider(db, req.provider_id)
        if provider is None:
            raise LookupError("provider not found")
        # Same farmer, same machine type, overlapping time: a duplicate (a
        # double tap, a retry, or a repeated voice request), not a new need.
        dup = await find_duplicate(db, req.farmer_name, req.equipment_type, req.service_date, slot,
                                   exclude_id=req.move_booking_id)
        if dup is not None:
            raise SlotUnavailable("already_booked", {
                "existing_booking_id": dup.id,
                "existing_provider": dup.provider_name,
                "existing_date": dup.service_date.isoformat() if dup.service_date else None,
                "existing_time": dup.time,
            })
        free, problem = await slot_free_units(db, provider, req.equipment_type, req.service_date,
                                              slot, exclude_id=req.move_booking_id)
        if problem:
            alts = None
            if problem not in ("not_offered",):
                origin = geo.origin_for(None, None, req.location)
                alts = await alternatives(db, provider, req.equipment_type, req.service_date, slot, origin)
                alts["waitlist_available"] = problem == "slot_full"
            raise SlotUnavailable(problem, alts)

        eq = find_equipment(provider, req.equipment_type)
        start, end = booking_range(req.service_date, slot)
        now = now_ist()
        if req.move_booking_id:
            b = (await db.execute(select(Booking).where(Booking.id == req.move_booking_id))).scalar_one()
        else:
            b = Booking(id=new_booking_id(), farmer_name=req.farmer_name or "അതിഥി",
                        provider_id=provider.id, provider_name=provider.name,
                        equipment_type=req.equipment_type, created_at=utc_now())
            db.add(b)
            if req.hold_minutes:
                b.status = "held"
                b.hold_expires_at = now + timedelta(minutes=req.hold_minutes)
            elif auto_confirm():
                b.status = "confirmed"
            else:
                b.status = "pending"
                b.provider_response_due = now + timedelta(hours=PROVIDER_RESPONSE_HOURS)
        b.service_date = req.service_date
        b.date = req.service_date.isoformat()
        b.time = slot
        b.start_at, b.end_at = start, end
        b.unit_id = free[0].id
        b.field_size = req.field_size or 0
        b.location = req.location if req.location is not None else b.location
        b.price = price_for(eq, b.field_size)
        b.updated_at = now
        await db.commit()  # commit inside the lock: the next request must see this row
        return b


async def finalize_hold(db: AsyncSession, booking: Booking) -> Booking:
    """Turn a live hold into a real booking (confirmed or pending)."""
    async with booking_lock():
        now = now_ist()
        if booking.status != "held":
            raise SlotUnavailable("not_held")
        if booking.hold_expires_at is None or booking.hold_expires_at <= now:
            booking.status = "expired"
            await db.commit()
            raise SlotUnavailable("hold_expired")
        booking.hold_expires_at = None
        if auto_confirm():
            booking.status = "confirmed"
        else:
            booking.status = "pending"
            booking.provider_response_due = now + timedelta(hours=PROVIDER_RESPONSE_HOURS)
        booking.updated_at = now
        await db.commit()
        return booking


# ---------------------------------------------------------------------------
# Waitlist
# ---------------------------------------------------------------------------
async def offer_waitlist(db: AsyncSession, provider_id: str, equipment_type: str, d: Optional[date]) -> int:
    """A unit was freed on `d`: give the longest-waiting matching farmers a
    hold. Returns how many offers were made. (Notifying them by push/SMS
    arrives with Phase 5; until then the offer shows in GET /api/waitlist.)"""
    if d is None:
        return 0
    entries = (await db.execute(
        select(WaitlistEntry).where(
            WaitlistEntry.status == "waiting",
            WaitlistEntry.equipment_type == equipment_type,
            WaitlistEntry.service_date == d,
            or_(WaitlistEntry.provider_id.is_(None), WaitlistEntry.provider_id == provider_id),
        ).order_by(WaitlistEntry.created_at)
    )).scalars().all()
    offered = 0
    for e in entries:
        try:
            hold = await reserve(db, ReserveRequest(
                provider_id=provider_id, equipment_type=equipment_type, service_date=d,
                slot=e.slot, farmer_name=e.farmer_name, field_size=e.field_size,
                location=e.location, hold_minutes=WAITLIST_HOLD_MINUTES))
        except SlotUnavailable:
            break  # no more free units
        e.status = "offered"
        e.offered_booking_id = hold.id
        await db.commit()
        offered += 1
    return offered

