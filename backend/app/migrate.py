"""Idempotent, additive schema migration run at startup.

`create_all` creates new tables but never alters existing ones, so databases
created before the calendar model (Phase 3) are upgraded here:

  1. add the new columns to `providers` and `bookings`;
  2. give every equipment row one physical unit if it has none;
  3. turn old relative booking dates ("tomorrow") into real dates, counted
     from the day the booking was made, and fill in times and units.

The old `provider_availability` table (word slots) is left untouched and no
longer read. Nothing is deleted. Safe to run on every start.

For production Postgres, move to Alembic migrations (Phase 5).
"""
from datetime import timedelta

from sqlalchemy import inspect, select, text
from sqlalchemy.orm import selectinload

from .database import Base, async_session, engine
from .models import Booking, Equipment, EquipmentUnit
from .timeutil import normalize_slot, resolve_date, slot_range

_NEW_COLUMNS = {
    "providers": {
        "working_days": "VARCHAR(7) DEFAULT '1111110'",
        "availability_updated_at": "{dt}",
    },
    "bookings": {
        "service_date": "DATE",
        "start_at": "{dt}",
        "end_at": "{dt}",
        "unit_id": "INTEGER",
        "hold_expires_at": "{dt}",
        "provider_response_due": "{dt}",
        "updated_at": "{dt}",
    },
}


def _add_missing_columns(sync_conn) -> list:
    insp = inspect(sync_conn)
    dt = "DATETIME" if sync_conn.dialect.name == "sqlite" else "TIMESTAMP"
    added = []
    for table, cols in _NEW_COLUMNS.items():
        if not insp.has_table(table):
            continue
        existing = {c["name"] for c in insp.get_columns(table)}
        for name, ddl in cols.items():
            if name not in existing:
                sync_conn.execute(text(f"ALTER TABLE {table} ADD COLUMN {name} {ddl.format(dt=dt)}"))
                added.append(f"{table}.{name}")
    if sync_conn.dialect.name == "postgresql":
        for table in ("bookings", "waitlist"):
            if insp.has_table(table):
                col = next((c for c in insp.get_columns(table) if c["name"] == "field_size"), None)
                if col is not None and "INT" in str(col["type"]).upper():
                    sync_conn.execute(text(
                        f"ALTER TABLE {table} ALTER COLUMN field_size TYPE DOUBLE PRECISION"))
                    added.append(f"{table}.field_size->decimal")
    return added


async def migrate() -> None:
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
        added = await conn.run_sync(_add_missing_columns)
        if added:
            await conn.execute(text(
                "UPDATE providers SET working_days = '1111110' WHERE working_days IS NULL"))
    if added:
        print(f"[migrate] added columns: {', '.join(added)}")

    async with async_session() as session:
        # 2. one unit per equipment row that has none
        eq_rows = (await session.execute(
            select(Equipment).options(selectinload(Equipment.units)))).scalars().all()
        made = 0
        for eq in eq_rows:
            if not eq.units:
                eq.units.append(EquipmentUnit(label=f"{eq.label_en} #1"))
                made += 1
        await session.flush()

        # 3. backfill real dates on old bookings
        unit_by_key = {(e.provider_id, e.type): (e.units[0].id if e.units else None) for e in eq_rows}
        old = (await session.execute(
            select(Booking).where(Booking.service_date.is_(None)))).scalars().all()
        for b in old:
            made_on = (b.created_at + timedelta(hours=5, minutes=30)).date() if b.created_at else None
            try:
                d = resolve_date(b.date, today=made_on) if b.date else made_on
            except ValueError:
                d = made_on
            if d is None:
                continue
            try:
                slot = normalize_slot(b.time)
            except ValueError:
                slot = "any"
            b.service_date = d
            b.start_at, b.end_at = slot_range(d, slot)
            b.unit_id = b.unit_id or unit_by_key.get((b.provider_id, b.equipment_type))
        await session.commit()
    if made or old:
        print(f"[migrate] created {made} equipment units, backfilled {len(old)} bookings")
