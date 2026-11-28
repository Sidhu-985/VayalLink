"""Providers, calendars, bookings and the waitlist.

Legacy routes (used by the current app) keep their request/response shapes;
they now run on real dates and capacity. New routes are marked (new).

Error bodies for anything "not bookable" are HTTP 409 with
    {"detail": {"code", "message_ml", "message_en", "alternatives"?}}
"""
from datetime import date, datetime, timedelta
from typing import List, Optional

import asyncio

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from . import availability as av
from . import cloud_relay
from . import geo
from .constants import BOOKING_STATUS_LABELS, EQUIPMENT_LABELS, TIME_LABELS
from .database import get_db
from .models import (
    ACTIVE_STATUSES, AvailabilityOverride, Booking, Equipment, EquipmentUnit, Provider,
    WaitlistEntry,
)
from .schemas import (
    AvailabilityRequest, AvailabilityUpdate, BookingCreate, BookingOut, BookingStatusUpdate,
    Message, ProviderOut, ProviderPatch, ProviderSearchRequest, RescheduleRequest,
    RespondRequest, SearchResultOut, WaitlistCreate, WaitlistOut,
)
from .timeutil import (
    utc_now,
    BOOKING_HORIZON_DAYS, WEEKDAYS, date_label, legacy_date_value, normalize_slot, now_ist,
    relative_word, resolve_date, today_ist,
)

router = APIRouter()

VERIFIED_WITHIN_DAYS = 14


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
def _date_or_400(value: Optional[str], required: bool = True) -> Optional[date]:
    try:
        d = resolve_date(value)
    except ValueError:
        raise HTTPException(400, detail={"code": "bad_date",
                                         "message_en": f"Unrecognised date: {value}"})
    if d is None and required:
        raise HTTPException(400, detail={"code": "date_required",
                                         "message_en": "A date is required."})
    return d


def _slot_or_400(value: Optional[str]) -> str:
    try:
        return normalize_slot(value)
    except ValueError:
        raise HTTPException(400, detail={"code": "bad_time",
                                         "message_en": f"Unknown time slot: {value}"})


def _conflict(e: av.SlotUnavailable) -> HTTPException:
    return HTTPException(409, detail=av.conflict_body(e.code, e.alternatives or None))


async def _provider_or_404(db: AsyncSession, provider_id: str) -> Provider:
    p = await av.load_provider(db, provider_id)
    if not p:
        raise HTTPException(404, detail="provider not found")
    return p


async def _booking_or_404(db: AsyncSession, booking_id: str) -> Booking:
    b = (await db.execute(select(Booking).where(Booking.id == booking_id))).scalar_one_or_none()
    if not b:
        raise HTTPException(404, detail="booking not found")
    return b


def _iso(dt: Optional[datetime]) -> Optional[str]:
    return dt.isoformat() if dt else None


async def booking_out(db: AsyncSession, b: Booking) -> dict:
    unit_label = None
    if b.unit_id:
        unit = await db.get(EquipmentUnit, b.unit_id)
        unit_label = unit.label if unit else None
    provider = await db.get(Provider, b.provider_id) if b.provider_id else None
    return {
        "id": b.id,
        "farmer_name": b.farmer_name,
        "equipment_type": b.equipment_type,
        "equipment_label": EQUIPMENT_LABELS.get(b.equipment_type, b.equipment_type),
        "provider_id": b.provider_id,
        "provider_name": b.provider_name,
        "provider_name_en": provider.name_en if provider else None,
        "date": legacy_date_value(b.service_date) if b.service_date else b.date,
        "date_label": date_label(b.service_date) if b.service_date else (b.date or ""),
        "time": b.time,
        "time_label": TIME_LABELS.get(b.time or "any", b.time or "any"),
        "field_size": b.field_size,
        "location": b.location,
        "price": b.price,
        "status": b.status,
        "status_label": BOOKING_STATUS_LABELS.get(b.status, b.status),
        "created_at": _iso(b.created_at),
        "service_date": b.service_date.isoformat() if b.service_date else None,
        "start_at": _iso(b.start_at),
        "end_at": _iso(b.end_at),
        "unit_label": unit_label,
        "hold_expires_at": _iso(b.hold_expires_at) if b.status == "held" else None,
        "provider_response_due": _iso(b.provider_response_due) if b.status == "pending" else None,
    }


async def provider_out(db: AsyncSession, p: Provider, origin=None) -> dict:
    upcoming = await av.open_dates(db, p, days=14)
    updated = p.availability_updated_at
    return {
        "id": p.id, "name": p.name, "name_en": p.name_en, "location": p.location,
        "lat": p.lat, "lng": p.lng,
        "operator_available": p.operator_available,
        "transport_available": p.transport_available,
        "distance_km": geo.distance_from(origin, p.lat, p.lng, p.distance_km),
        "rating": p.rating,
        "equipment": [
            {"id": e.id, "type": e.type, "label_ml": e.label_ml, "label_en": e.label_en,
             "price_per_hour": e.price_per_hour, "price_per_acre": e.price_per_acre,
             "units": len(e.active_units)}
            for e in p.equipment
        ],
        "available_slots": [w for w in (relative_word(d) for d in upcoming) if w],
        "next_available_dates": [d.isoformat() for d in upcoming],
        "working_days": p.working_days,
        "availability_verified": bool(updated and updated >= now_ist() - timedelta(days=VERIFIED_WITHIN_DAYS)),
    }


async def _bookable_on(db: AsyncSession, p: Provider, equipment: Optional[str], d: date,
                       slot: Optional[str] = None) -> int:
    """Free units for `equipment` (or any machine) on d — in `slot`, or in any slot."""
    types = [equipment] if equipment else [e.type for e in p.equipment]
    slots = [slot] if slot else ["morning", "afternoon", "evening"]
    best = 0
    for t in types:
        for s in slots:
            free, _ = await av.slot_free_units(db, p, t, d, s)
            best = max(best, len(free))
    return best


async def _list(db, equipment, location, date_value, limit, origin=None) -> list:
    d = _date_or_400(date_value, required=False)
    providers = await av.load_providers(db, equipment=equipment, location=location)
    out = []
    for p in providers:
        if d is not None and not await _bookable_on(db, p, equipment, d):
            continue
        out.append(await provider_out(db, p, origin))
    out.sort(key=lambda x: x["distance_km"])
    return out[:limit]


# ---------------------------------------------------------------------------
# Providers (legacy shapes, real availability)
# ---------------------------------------------------------------------------
@router.get("/api/providers", response_model=List[ProviderOut])
async def list_providers(
    equipment: Optional[str] = Query(None),
    location: Optional[str] = Query(None, description="district filter"),
    date: Optional[str] = Query(None, description="ISO date or word; only providers with a free machine that day"),
    limit: int = Query(10, ge=1, le=50),
    lat: Optional[float] = Query(None), lng: Optional[float] = Query(None),
    near: Optional[str] = Query(None, description="farmer's district, for distances when GPS is off"),
    db: AsyncSession = Depends(get_db),
):
    origin = geo.origin_for(lat, lng, near)
    return await _list(db, equipment, location, date, limit, origin)


@router.post("/api/providers/search", response_model=List[ProviderOut])
async def search_providers(req: ProviderSearchRequest, db: AsyncSession = Depends(get_db)):
    """Body-based variant of GET /api/providers (default limit 3)."""
    return await _list(db, req.equipment, req.location, req.date, req.limit)


@router.get("/api/search", response_model=List[SearchResultOut])
async def search_slot(
    equipment: str = Query(...),
    date: str = Query(..., description="ISO date or word"),
    time: str = Query("any", description="morning | afternoon | evening | any"),
    field_size: float = Query(0, ge=0),
    lat: Optional[float] = Query(None), lng: Optional[float] = Query(None),
    near: Optional[str] = Query(None, description="farmer's district"),
    limit: int = Query(10, ge=1, le=50),
    db: AsyncSession = Depends(get_db),
):
    """(new) Providers with a free machine in exactly that slot, nearest first."""
    d = _date_or_400(date)
    slot = _slot_or_400(time)
    origin = geo.origin_for(lat, lng, near)
    out = []
    for p in await av.load_providers(db, equipment=equipment):
        free, _ = await av.slot_free_units(db, p, equipment, d, slot)
        if not free:
            continue
        row = await provider_out(db, p, origin)
        row["free_units"] = len(free)
        row["estimated_price"] = av.price_for(av.find_equipment(p, equipment), field_size)
        out.append(row)
    out.sort(key=lambda x: x["distance_km"])
    return out[:limit]


@router.get("/api/providers/{provider_id}", response_model=ProviderOut)
async def get_provider(provider_id: str, db: AsyncSession = Depends(get_db)):
    return await provider_out(db, await _provider_or_404(db, provider_id))


@router.patch("/api/providers/{provider_id}", response_model=ProviderOut)
async def patch_provider(provider_id: str, req: ProviderPatch, db: AsyncSession = Depends(get_db)):
    """(new) Operator/transport flags, prices and number of machines."""
    p = await _provider_or_404(db, provider_id)
    if req.operator_available is not None:
        p.operator_available = req.operator_available
    if req.transport_available is not None:
        p.transport_available = req.transport_available
    for ep in req.equipment:
        eq = av.find_equipment(p, ep.equipment)
        if eq is None:
            label = EQUIPMENT_LABELS.get(ep.equipment)
            if not label:
                raise HTTPException(400, detail=f"unknown equipment type: {ep.equipment}")
            ml, en = (label.split(" · ") + [label])[:2]
            eq = Equipment(type=ep.equipment, label_ml=ml, label_en=en,
                           price_per_hour=ep.price_per_hour or 0,
                           price_per_acre=ep.price_per_acre or 0, units=[])
            p.equipment.append(eq)
        if ep.price_per_hour is not None:
            eq.price_per_hour = ep.price_per_hour
        if ep.price_per_acre is not None:
            eq.price_per_acre = ep.price_per_acre
        if ep.units is not None:
            active = eq.active_units
            for i in range(len(active), ep.units):          # add machines
                eq.units.append(EquipmentUnit(label=f"{eq.label_en} #{len(eq.units) + 1}"))
            for u in active[ep.units:]:                      # retire machines
                u.active = False
    await db.commit()
    return await provider_out(db, await _provider_or_404(db, provider_id))


@router.get("/api/providers/{provider_id}/calendar")
async def provider_calendar(
    provider_id: str,
    equipment: Optional[str] = Query(None, description="defaults to the provider's first machine"),
    from_: Optional[str] = Query(None, alias="from", description="ISO date, default today"),
    to: Optional[str] = Query(None, description="ISO date, default from + 29 days"),
    db: AsyncSession = Depends(get_db),
):
    """(new) Per-day status for a machine: available | partial | full |
    blocked | closed | past | beyond_horizon | no_units, with free units per slot."""
    p = await _provider_or_404(db, provider_id)
    eq_type = equipment or (p.equipment[0].type if p.equipment else None)
    if eq_type is None or av.find_equipment(p, eq_type) is None:
        raise HTTPException(404, detail="equipment not offered by this provider")
    d_from = _date_or_400(from_, required=False) or today_ist()
    d_to = _date_or_400(to, required=False) or d_from + timedelta(days=29)
    if d_to < d_from or (d_to - d_from).days > BOOKING_HORIZON_DAYS + 1:
        raise HTTPException(400, detail=f"range must be 1–{BOOKING_HORIZON_DAYS + 1} days")
    return await av.calendar(db, p, eq_type, d_from, d_to)


@router.get("/api/equipment/{equipment_id}/calendar")
async def equipment_calendar(
    equipment_id: int,
    from_: Optional[str] = Query(None, alias="from"),
    to: Optional[str] = Query(None),
    db: AsyncSession = Depends(get_db),
):
    """(new) Same as the provider calendar, addressed by equipment id."""
    eq = await db.get(Equipment, equipment_id)
    if not eq:
        raise HTTPException(404, detail="equipment not found")
    return await provider_calendar(eq.provider_id, eq.type, from_, to, db)


# ---------------------------------------------------------------------------
# Availability management
# ---------------------------------------------------------------------------
def _set_override(p: Provider, d: date, status: Optional[str], note: Optional[str] = None) -> None:
    existing = next((o for o in p.overrides if o.date == d), None)
    if status is None:
        if existing:
            p.overrides.remove(existing)
        return
    if existing:
        existing.status, existing.note = status, note
    else:
        p.overrides.append(AvailabilityOverride(date=d, status=status, note=note))


@router.post("/api/providers/{provider_id}/availability", response_model=Message)
async def update_availability(provider_id: str, req: AvailabilityRequest,
                              db: AsyncSession = Depends(get_db)):
    """Legacy (voice "my tractor is free tomorrow, 700 rupees"): opens that date
    and optionally sets the hourly price (per-acre = 3× hourly, as before)."""
    p = await _provider_or_404(db, provider_id)
    d = _date_or_400(req.date)
    eq = av.find_equipment(p, req.equipment)
    if eq is None:
        label = EQUIPMENT_LABELS.get(req.equipment, req.equipment)
        ml, en = (label.split(" · ") + [label])[:2]
        eq = Equipment(type=req.equipment, label_ml=ml, label_en=en,
                       price_per_hour=req.price_per_hour or 0,
                       price_per_acre=(req.price_per_hour or 0) * 3, units=[])
        eq.units.append(EquipmentUnit(label=f"{en} #1"))
        p.equipment.append(eq)
    elif req.price_per_hour:
        eq.price_per_hour = req.price_per_hour
        eq.price_per_acre = req.price_per_hour * 3
    _set_override(p, d, "open")
    p.availability_updated_at = now_ist()
    await db.commit()
    return {"message": "availability updated", "detail": f"{req.equipment} on {d.isoformat()}"}


@router.put("/api/providers/{provider_id}/availability")
async def set_availability(provider_id: str, req: AvailabilityUpdate,
                           db: AsyncSession = Depends(get_db)):
    """(new) Weekly working days plus date overrides. Blocking a date does not
    cancel bookings already on it — the response lists them so the provider
    can contact those farmers."""
    p = await _provider_or_404(db, provider_id)
    if req.working_days is not None:
        bad = [w for w in req.working_days if w.lower() not in WEEKDAYS]
        if bad:
            raise HTTPException(400, detail=f"unknown weekdays: {bad}")
        days = {w.lower() for w in req.working_days}
        p.working_days = "".join("1" if w in days else "0" for w in WEEKDAYS)
    for v in req.clear_dates:
        _set_override(p, _date_or_400(v), None)
    for v in req.open_dates:
        _set_override(p, _date_or_400(v), "open", req.note)
    blocked = [_date_or_400(v) for v in req.blocked_dates]
    for d in blocked:
        _set_override(p, d, "blocked", req.note)
    p.availability_updated_at = now_ist()
    await db.commit()

    affected = []
    if blocked:
        rows = (await db.execute(select(Booking).where(
            Booking.provider_id == p.id, Booking.service_date.in_(blocked),
            Booking.status.in_(ACTIVE_STATUSES)))).scalars().all()
        affected = [await booking_out(db, b) for b in rows]
    p = await _provider_or_404(db, provider_id)
    return {"provider": await provider_out(db, p), "bookings_on_blocked_dates": affected}


# ---------------------------------------------------------------------------
# Bookings
# ---------------------------------------------------------------------------
def _reserve_request(req: BookingCreate, d: date, slot: str, hold_minutes=None) -> av.ReserveRequest:
    return av.ReserveRequest(
        provider_id=req.provider_id, equipment_type=req.equipment, service_date=d, slot=slot,
        farmer_name=req.farmer_name or "അതിഥി", field_size=req.field_size or 0,
        location=req.location, hold_minutes=hold_minutes)


@router.post("/api/bookings", response_model=BookingOut, status_code=201)
async def create_booking(req: BookingCreate, db: AsyncSession = Depends(get_db)):
    """Create a booking for a real date and slot. 409 with alternatives when the
    day is closed/blocked or every machine is taken."""
    d = _date_or_400(req.date)
    slot = _slot_or_400(req.time)
    try:
        b = await av.reserve(db, _reserve_request(req, d, slot))
    except LookupError:
        raise HTTPException(404, detail="provider not found")
    except av.SlotUnavailable as e:
        raise _conflict(e)
    return await booking_out(db, b)


@router.post("/api/bookings/hold", response_model=BookingOut, status_code=201)
async def hold_booking(req: BookingCreate, db: AsyncSession = Depends(get_db)):
    """(new) Reserve a machine for HOLD_MINUTES (default 10) while the farmer
    reviews the price. Confirm with POST /api/bookings/{id}/confirm."""
    d = _date_or_400(req.date)
    slot = _slot_or_400(req.time)
    try:
        b = await av.reserve(db, _reserve_request(req, d, slot, hold_minutes=av.HOLD_MINUTES))
    except LookupError:
        raise HTTPException(404, detail="provider not found")
    except av.SlotUnavailable as e:
        raise _conflict(e)
    return await booking_out(db, b)


@router.post("/api/bookings/{booking_id}/confirm", response_model=BookingOut)
async def confirm_hold(booking_id: str, db: AsyncSession = Depends(get_db)):
    """(new) Turn a hold (including a waitlist offer) into a booking."""
    b = await _booking_or_404(db, booking_id)
    try:
        b = await av.finalize_hold(db, b)
    except av.SlotUnavailable as e:
        raise HTTPException(409, detail={
            "code": e.code,
            "message_en": "This hold has expired. Please book again." if e.code == "hold_expired"
            else "This booking is not on hold."})
    entry = (await db.execute(select(WaitlistEntry).where(
        WaitlistEntry.offered_booking_id == b.id))).scalar_one_or_none()
    if entry:
        entry.status = "booked"
        await db.commit()
    return await booking_out(db, b)


@router.get("/api/bookings", response_model=List[BookingOut])
async def list_bookings(farmer_name: Optional[str] = Query(None),
                        include_holds: bool = Query(False),
                        db: AsyncSession = Depends(get_db)):
    """List bookings, newest first. Holds and expired holds are hidden unless
    include_holds=true."""
    stmt = select(Booking).order_by(Booking.created_at.desc())
    if farmer_name and farmer_name != "അതിഥി കർഷകൻ":
        stmt = stmt.where(Booking.farmer_name == farmer_name)
    if not include_holds:
        stmt = stmt.where(Booking.status.notin_(("held", "expired")))
    rows = (await db.execute(stmt)).scalars().all()
    return [await booking_out(db, b) for b in rows]


@router.get("/api/bookings/{booking_id}", response_model=BookingOut)
async def get_booking(booking_id: str, db: AsyncSession = Depends(get_db)):
    return await booking_out(db, await _booking_or_404(db, booking_id))


async def _release(db: AsyncSession, b: Booking, new_status: str) -> None:
    """Set a status that frees the unit, then offer the slot to the waitlist."""
    b.status = new_status
    b.updated_at = now_ist()
    await db.commit()
    await av.offer_waitlist(db, b.provider_id, b.equipment_type, b.service_date)


@router.patch("/api/bookings/{booking_id}/cancel", response_model=BookingOut)
async def cancel_booking(booking_id: str, db: AsyncSession = Depends(get_db)):
    """Farmer cancels. The freed machine is offered to the waitlist."""
    b = await _booking_or_404(db, booking_id)
    if b.status in ("completed", "cancelled", "rejected", "expired"):
        raise HTTPException(409, detail=f"cannot cancel a {b.status} booking")
    await _release(db, b, "cancelled")
    return await booking_out(db, b)


@router.patch("/api/bookings/{booking_id}/status", response_model=BookingOut)
async def update_booking_status(booking_id: str, req: BookingStatusUpdate,
                                db: AsyncSession = Depends(get_db)):
    """Provider / admin status change."""
    b = await _booking_or_404(db, booking_id)
    allowed = {"pending", "confirmed", "in_progress", "completed", "cancelled", "rejected"}
    if req.status not in allowed:
        raise HTTPException(400, detail=f"status must be one of {sorted(allowed)}")
    if req.status in ("cancelled", "rejected") and b.status in ACTIVE_STATUSES:
        await _release(db, b, req.status)
    else:
        b.status = req.status
        b.updated_at = now_ist()
        await db.commit()
    return await booking_out(db, b)


@router.patch("/api/bookings/{booking_id}/respond", response_model=BookingOut)
async def respond_booking(booking_id: str, req: RespondRequest, db: AsyncSession = Depends(get_db)):
    """(new) Provider accepts or rejects a pending request."""
    b = await _booking_or_404(db, booking_id)
    if b.status != "pending":
        raise HTTPException(409, detail=f"booking is {b.status}, not pending")
    if req.accept:
        b.status = "confirmed"
        b.provider_response_due = None
        b.updated_at = now_ist()
        await db.commit()
    else:
        await _release(db, b, "rejected")
    return await booking_out(db, b)


@router.patch("/api/bookings/{booking_id}/reschedule", response_model=BookingOut)
async def reschedule_booking(booking_id: str, req: RescheduleRequest,
                             db: AsyncSession = Depends(get_db)):
    """(new) Atomically move a booking. The old slot is only released if the
    new one is secured; on 409 the booking is unchanged."""
    b = await _booking_or_404(db, booking_id)
    if b.status not in ("held", "pending", "confirmed"):
        raise HTTPException(409, detail=f"cannot reschedule a {b.status} booking")
    old_date = b.service_date
    d = _date_or_400(req.date)
    slot = _slot_or_400(req.time or b.time)
    try:
        b = await av.reserve(db, av.ReserveRequest(
            provider_id=b.provider_id, equipment_type=b.equipment_type, service_date=d, slot=slot,
            farmer_name=b.farmer_name,
            field_size=req.field_size if req.field_size is not None else b.field_size,
            location=b.location, move_booking_id=b.id))
    except av.SlotUnavailable as e:
        raise _conflict(e)
    if old_date and old_date != d:
        await av.offer_waitlist(db, b.provider_id, b.equipment_type, old_date)
    return await booking_out(db, b)


@router.get("/api/providers/{provider_id}/bookings", response_model=List[BookingOut])
async def provider_bookings(provider_id: str, db: AsyncSession = Depends(get_db)):
    """All bookings for a provider (dashboard), newest first, without holds."""
    rows = (await db.execute(select(Booking).where(
        Booking.provider_id == provider_id,
        Booking.status.notin_(("held", "expired")),
    ).order_by(Booking.created_at.desc()))).scalars().all()
    return [await booking_out(db, b) for b in rows]


# ---------------------------------------------------------------------------
# Waitlist (new)
# ---------------------------------------------------------------------------
async def waitlist_out(db: AsyncSession, e: WaitlistEntry) -> dict:
    expires = None
    if e.offered_booking_id:
        offer = await db.get(Booking, e.offered_booking_id)
        if offer and offer.status == "held":
            expires = _iso(offer.hold_expires_at)
    return {
        "id": e.id, "farmer_name": e.farmer_name, "equipment": e.equipment_type,
        "provider_id": e.provider_id, "date": e.service_date.isoformat(), "time": e.slot,
        "status": e.status, "offered_booking_id": e.offered_booking_id,
        "offer_expires_at": expires, "created_at": _iso(e.created_at),
    }


@router.post("/api/waitlist", response_model=WaitlistOut, status_code=201)
async def join_waitlist(req: WaitlistCreate, db: AsyncSession = Depends(get_db)):
    """(new) Wait for a full slot. If a machine is actually free right now the
    request is refused with 409 code "slot_available" — book it instead."""
    d = _date_or_400(req.date)
    slot = _slot_or_400(req.time)
    if d < today_ist():
        raise HTTPException(409, detail=av.conflict_body("past"))
    providers = ([await _provider_or_404(db, req.provider_id)] if req.provider_id
                 else await av.load_providers(db, equipment=req.equipment))
    for p in providers:
        free, _ = await av.slot_free_units(db, p, req.equipment, d, slot)
        if free:
            raise HTTPException(409, detail={
                "code": "slot_available", "provider_id": p.id,
                "message_en": "A machine is free for that slot — book it directly.",
                "message_ml": "ആ സമയത്ത് യന്ത്രം ലഭ്യമാണ് — നേരിട്ട് ബുക്ക് ചെയ്യാം."})
    e = WaitlistEntry(farmer_name=req.farmer_name or "അതിഥി", equipment_type=req.equipment,
                      provider_id=req.provider_id, service_date=d, slot=slot,
                      field_size=req.field_size or 0, location=req.location,
                      created_at=utc_now())
    db.add(e)
    await db.commit()
    return await waitlist_out(db, e)


@router.get("/api/waitlist", response_model=List[WaitlistOut])
async def list_waitlist(farmer_name: Optional[str] = Query(None), db: AsyncSession = Depends(get_db)):
    stmt = select(WaitlistEntry).order_by(WaitlistEntry.created_at.desc())
    if farmer_name:
        stmt = stmt.where(WaitlistEntry.farmer_name == farmer_name)
    return [await waitlist_out(db, e) for e in (await db.execute(stmt)).scalars().all()]


@router.delete("/api/waitlist/{entry_id}", response_model=WaitlistOut)
async def leave_waitlist(entry_id: int, db: AsyncSession = Depends(get_db)):
    e = await db.get(WaitlistEntry, entry_id)
    if not e:
        raise HTTPException(404, detail="waitlist entry not found")
    e.status = "cancelled"
    if e.offered_booking_id:
        offer = await db.get(Booking, e.offered_booking_id)
        if offer and offer.status == "held":
            await _release(db, offer, "cancelled")
    await db.commit()
    return await waitlist_out(db, e)


# ---------------------------------------------------------------------------
# Assistant helpers (new)
# ---------------------------------------------------------------------------
class PickOption(BaseModel):
    id: str
    label: str = Field(..., description="what the farmer sees/hears, e.g. 'Tractor · Monday 23 Nov · morning · Ramesh'")


class PickRequest(BaseModel):
    text: str
    options: List[PickOption] = Field(..., min_length=1, max_length=20)
    kind: str = Field("item", description="booking | provider (helps the AI)")


@router.post("/api/assistant/pick")
async def assistant_pick(req: PickRequest):
    """Which of the listed options did the farmer mean? Returns
    {"choice": <option id> | null, "engine": "gemini" | "rule"}. null means
    "not clear": the app asks again or treats the words as a new request."""
    from . import assistant_pick as ap
    if await _use_cloud_assistant():
        remote = await cloud_relay.pick(req.model_dump(mode="json"))
        if remote is not None:
            return remote
    return await asyncio.to_thread(ap.pick, req.text, [o.model_dump() for o in req.options], req.kind)


async def _use_cloud_assistant() -> bool:
    """No Gemini key here, but a hosted VayalLink with one is reachable."""
    from . import intent_gemini
    return not intent_gemini.api_key() and await cloud_relay.available("intent")


class ReplyRequest(BaseModel):
    text: str
    lang: Optional[str] = "ml"
    district: Optional[str] = Field(None, description="farmer's district, for distances")
    draft: Optional[dict] = Field(None, description="request being discussed: equipment, date, time, field_size, location")
    history: List[dict] = Field(default_factory=list, description="recent turns: [{role: farmer|assistant, text}]")


@router.post("/api/assistant/reply")
async def assistant_reply(req: ReplyRequest, db: AsyncSession = Depends(get_db)):
    """A natural, grounded answer to a conversational turn ("I need a
    discount", "too expensive", "thanks"). Facts come from the database:
    providers for the machine being discussed, cheapest first, with real
    rates, distance, free days and an estimate for the field size.
    Returns {reply, show_provider_id, engine}."""
    from . import assistant_reply as ar
    from .intent import extract_intent_rule

    if await _use_cloud_assistant():
        remote = await cloud_relay.reply(req.model_dump(mode="json"))
        if remote is not None:
            return remote

    draft = req.draft or {}
    equipment = draft.get("equipment") or extract_intent_rule(req.text).get("equipment")
    try:
        day = resolve_date(draft.get("date")) if draft.get("date") else None
    except ValueError:
        day = None
    acres = draft.get("field_size") or 0
    origin = geo.origin_for(None, None, draft.get("location") or req.district)

    rows = []
    for p in await av.load_providers(db, equipment=equipment):
        eqs = [av.find_equipment(p, equipment)] if equipment else p.equipment
        for eq in eqs:
            if eq is None:
                continue
            upcoming = await av.open_dates(db, p, days=7, equipment_type=eq.type)
            row = {
                "id": p.id, "name_en": p.name_en, "name": p.name, "location": p.location,
                "distance_km": geo.distance_from(origin, p.lat, p.lng, p.distance_km),
                "machine": eq.type, "price_per_hour": eq.price_per_hour, "price_per_acre": eq.price_per_acre,
                "operator_included": p.operator_available, "transport_available": p.transport_available,
                "next_free_dates": [d.isoformat() for d in upcoming[:4]],
            }
            if acres:
                row["estimated_total_for_field"] = av.price_for(eq, acres)
            if day:
                row["free_on_requested_day"] = day in upcoming
            rows.append(row)
    rows.sort(key=lambda r: (r["price_per_hour"], r["distance_km"]))
    facts = {
        "today": today_ist().isoformat(),
        "request_being_discussed": {k: v for k, v in draft.items() if v not in (None, "", [])} or None,
        "providers_cheapest_first": None,
        "providers": rows[:6],
    }
    facts.pop("providers_cheapest_first")
    return await asyncio.to_thread(ar.reply, req.text, req.lang or "ml", facts, req.history)



@router.get("/api/availability/dates")
async def available_dates(
    equipment: str = Query(...),
    from_: Optional[str] = Query(None, alias="from", description="ISO date or word; default today"),
    to: Optional[str] = Query(None, description="ISO date; default from + 13 days (max 31 days)"),
    time: Optional[str] = Query(None, description="morning | afternoon | evening | any; omit = any free slot"),
    near: Optional[str] = Query(None, description="farmer's district, for the nearest provider"),
    field_size: float = Query(0, ge=0),
    db: AsyncSession = Depends(get_db),
):
    """(new) Which days in a range have a free machine, how many providers are
    free each day, and the nearest one. Used to offer alternatives when the
    requested day has nothing ("look for other dates that week")."""
    start = _date_or_400(from_, required=False) or today_ist()
    start = max(start, today_ist())
    end = _date_or_400(to, required=False) or start + timedelta(days=13)
    if end < start:
        raise HTTPException(400, detail="`to` is before `from`")
    end = min(end, start + timedelta(days=30), today_ist() + timedelta(days=BOOKING_HORIZON_DAYS))
    slot = _slot_or_400(time) if time else None
    origin = geo.origin_for(None, None, near)
    providers = await av.load_providers(db, equipment=equipment)

    days = []
    d = start
    while d <= end:
        free_here = []
        for p in providers:
            n = (len((await av.slot_free_units(db, p, equipment, d, slot))[0]) if slot
                 else await _bookable_on(db, p, equipment, d))
            if n:
                free_here.append(p)
        best = None
        if free_here:
            near_p = min(free_here, key=lambda p: geo.distance_from(origin, p.lat, p.lng, p.distance_km))
            eq = av.find_equipment(near_p, equipment)
            best = {"id": near_p.id, "name": near_p.name, "name_en": near_p.name_en, "location": near_p.location,
                    "distance_km": geo.distance_from(origin, near_p.lat, near_p.lng, near_p.distance_km),
                    "price_per_hour": eq.price_per_hour, "estimated_price": av.price_for(eq, field_size)}
        days.append({"date": d.isoformat(), "weekday": d.strftime("%A").lower(),
                     "free_providers": len(free_here), "nearest": best})
        d += timedelta(days=1)
    return {"equipment": equipment, "time": slot, "from": start.isoformat(), "to": end.isoformat(), "days": days}
