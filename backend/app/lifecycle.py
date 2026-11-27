"""Background worker that moves bookings through time.

Every LIFECYCLE_INTERVAL_SECONDS (default 60):
  * held      -> expired      when the hold runs out (slot offered to waitlist)
  * pending   -> rejected     when the provider hasn't answered in time
                              (only happens with AUTO_CONFIRM_BOOKINGS=0)
  * confirmed -> in_progress  at the slot's start time
  * in_progress -> completed  24 h after the slot ends (providers can mark it
                              completed earlier via PATCH /status)
  * waitlist entries for past dates -> expired; offers whose hold lapsed ->
    expired (the next person waiting is offered the machine).

Disable with VAYALLINK_NO_WORKER=1 (tests call run_once directly).
"""
import asyncio
import logging
import os
from datetime import timedelta

from sqlalchemy import select

from . import availability as av
from .database import async_session
from .models import Booking, WaitlistEntry
from .timeutil import now_ist, today_ist

log = logging.getLogger("vayallink.lifecycle")
INTERVAL = int(os.getenv("LIFECYCLE_INTERVAL_SECONDS", "60"))
COMPLETE_AFTER = timedelta(hours=24)


async def run_once() -> dict:
    """One sweep. Returns counts per transition (handy for tests and logs)."""
    now = now_ist()
    counts = {"expired_holds": 0, "auto_rejected": 0, "started": 0, "completed": 0,
              "waitlist_expired": 0, "waitlist_offers": 0}
    freed = []
    async with async_session() as db:
        rows = (await db.execute(select(Booking).where(
            Booking.status.in_(("held", "pending", "confirmed", "in_progress"))))).scalars().all()
        for b in rows:
            if b.status == "held" and b.hold_expires_at and b.hold_expires_at <= now:
                b.status = "expired"
                counts["expired_holds"] += 1
                freed.append(b)
            elif b.status == "pending" and b.provider_response_due and b.provider_response_due <= now:
                b.status = "rejected"
                counts["auto_rejected"] += 1
                freed.append(b)
            elif b.status == "confirmed" and b.start_at and b.start_at <= now:
                b.status = "in_progress"
                counts["started"] += 1
            elif b.status == "in_progress" and b.end_at and b.end_at + COMPLETE_AFTER <= now:
                b.status = "completed"
                counts["completed"] += 1
            else:
                continue
            b.updated_at = now

        for e in (await db.execute(select(WaitlistEntry).where(
                WaitlistEntry.status.in_(("waiting", "offered"))))).scalars().all():
            if e.service_date < today_ist():
                e.status = "expired"
                counts["waitlist_expired"] += 1
            elif e.status == "offered" and any(f.id == e.offered_booking_id for f in freed):
                e.status = "expired"   # they didn't confirm in time
                counts["waitlist_expired"] += 1
        await db.commit()

        for b in freed:
            counts["waitlist_offers"] += await av.offer_waitlist(
                db, b.provider_id, b.equipment_type, b.service_date)
    return counts


async def worker() -> None:
    while True:
        try:
            counts = await run_once()
            if any(counts.values()):
                log.info("lifecycle: %s", counts)
        except Exception:  # never let the worker die
            log.exception("lifecycle sweep failed")
        await asyncio.sleep(INTERVAL)
