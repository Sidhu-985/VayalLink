"""Seed the database with Kerala demonstration providers.

Run:  python -m app.seed            (from backend/) — WIPES and re-creates all data
      VAYALLINK_NO_SEED=1           start the server with an empty database

This is DEMONSTRATION data: names, prices and locations are illustrative and
do NOT represent real providers. Calendars are realistic in shape (weekly
working days, a few blocked dates, more than one machine for some providers)
so the "full" and "unavailable" flows can be exercised. No bookings are
seeded.
"""
import asyncio
from datetime import timedelta

from .constants import (
    EQUIP_HARVESTER, EQUIP_IRRIGATION_PUMP, EQUIP_POWER_TILLER, EQUIP_SPRAYER, EQUIP_TRACTOR,
)
from .database import async_session, drop_db
from .migrate import migrate
from .models import AvailabilityOverride, Equipment, EquipmentUnit, Provider
from .timeutil import now_ist, today_ist

# Malayalam label, English label pairs per equipment type.
_EQ = {
    EQUIP_TRACTOR: ("ട്രാക്ടർ", "Tractor"),
    EQUIP_POWER_TILLER: ("പവർ ടില്ലർ", "Power Tiller"),
    EQUIP_HARVESTER: ("ഹാർവെസ്റ്റർ", "Harvester"),
    EQUIP_IRRIGATION_PUMP: ("ജല പമ്പ്", "Irrigation Pump"),
    EQUIP_SPRAYER: ("സ്പ്രേയർ", "Sprayer"),
}

MON_SAT = "1111110"
ALL_WEEK = "1111111"
MON_FRI = "1111100"


def _eq(type_key, price_per_hour, price_per_acre, units=1):
    ml, en = _EQ[type_key]
    return {"type": type_key, "label_ml": ml, "label_en": en,
            "price_per_hour": price_per_hour, "price_per_acre": price_per_acre, "units": units}


# (id, name_ml, name_en, district, lat, lng, operator, transport, fallback_km, rating,
#  working_days, blocked_day_offsets, equipment)
PROVIDERS = [
    ("P001", "രമേഷ് മുതലാലി", "Ramesh", "Palakkad", 10.7867, 76.6548, True, True, 2.5, 4.6,
     MON_SAT, [], [_eq(EQUIP_TRACTOR, 600, 1800, units=2)]),
    ("P002", "സുരേഷ്", "Suresh", "Malappuram", 11.0510, 76.0710, True, False, 3.0, 4.4,
     MON_SAT, [4], [_eq(EQUIP_POWER_TILLER, 300, 800)]),
    ("P003", "വേലായുധൻ", "Velayudhan", "Thrissur", 10.5276, 76.2144, True, True, 5.2, 4.7,
     MON_SAT, [2], [_eq(EQUIP_HARVESTER, 2200, 4500)]),
    ("P004", "അബ്ദു", "Abdu", "Kozhikode", 11.2588, 75.7804, False, True, 6.8, 4.2,
     ALL_WEEK, [], [_eq(EQUIP_IRRIGATION_PUMP, 200, 600, units=2)]),
    ("P005", "ജോയ്", "Joy", "Wayanad", 11.6854, 76.1320, True, True, 1.8, 4.5,
     MON_SAT, [], [_eq(EQUIP_TRACTOR, 700, 2000, units=2), _eq(EQUIP_POWER_TILLER, 350, 900)]),
    ("P006", "പ്രസാദ്", "Prasad", "Kannur", 11.8745, 75.3704, True, True, 7.4, 4.3,
     MON_FRI, [1], [_eq(EQUIP_HARVESTER, 2000, 4200)]),
    ("P007", "മോഹനൻ", "Mohanan", "Ernakulam", 10.0140, 76.3179, True, True, 8.1, 4.6,
     MON_SAT, [], [_eq(EQUIP_TRACTOR, 650, 1900), _eq(EQUIP_IRRIGATION_PUMP, 220, 650)]),
    ("P008", "തോമസ്", "Thomas", "Kottayam", 9.5916, 76.5222, False, False, 4.6, 4.0,
     MON_SAT, [3, 4], [_eq(EQUIP_TRACTOR, 550, 1700)]),
    ("P009", "കൃഷ്ണൻ", "Krishnan", "Alappuzha", 9.5000, 76.3500, True, True, 3.5, 4.5,
     ALL_WEEK, [], [_eq(EQUIP_POWER_TILLER, 280, 750)]),
    ("P010", "ശ്രീധരൻ", "Sreedharan", "Pathanamthitta", 9.2649, 76.7870, True, True, 5.9, 4.4,
     MON_SAT, [], [_eq(EQUIP_IRRIGATION_PUMP, 180, 550, units=3), _eq(EQUIP_POWER_TILLER, 300, 850),
                   _eq(EQUIP_SPRAYER, 150, 400)]),
]


async def seed(reset: bool = True) -> None:
    """Insert the demo providers. reset=True drops every table first."""
    if reset:
        await drop_db()
    await migrate()
    today = today_ist()
    async with async_session() as session:
        for (pid, name, name_en, loc, lat, lng, op, tr, dist, rating,
             working, blocked, eq_list) in PROVIDERS:
            provider = Provider(
                id=pid, name=name, name_en=name_en, location=loc, lat=lat, lng=lng,
                operator_available=op, transport_available=tr, distance_km=dist, rating=rating,
                working_days=working, availability_updated_at=now_ist(),
            )
            for spec in eq_list:
                spec = dict(spec)
                units = spec.pop("units")
                eq = Equipment(**spec)
                for i in range(units):
                    eq.units.append(EquipmentUnit(label=f"{spec['label_en']} #{i + 1}"))
                provider.equipment.append(eq)
            for offset in blocked:
                provider.overrides.append(AvailabilityOverride(
                    date=today + timedelta(days=offset), status="blocked", note="Maintenance (demo)"))
            session.add(provider)
        await session.commit()
    print(f"Seeded {len(PROVIDERS)} demonstration providers across Kerala.")


if __name__ == "__main__":
    asyncio.run(seed(reset=True))
