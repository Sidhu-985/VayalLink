"""Weather endpoints: forecast for the calendar, advice for one booking day."""
import asyncio
from datetime import timedelta
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy.ext.asyncio import AsyncSession

from . import availability as av
from . import geo, weather
from .database import get_db
from .timeutil import normalize_slot, resolve_date

router = APIRouter()


def _origin(lat, lng, district):
    origin = geo.origin_for(lat, lng, district)
    if origin is None:
        raise HTTPException(400, detail="give lat & lng, or a Kerala district")
    return origin


@router.get("/api/weather/forecast")
async def weather_forecast(
    district: Optional[str] = Query(None), lat: Optional[float] = Query(None),
    lng: Optional[float] = Query(None),
    equipment: Optional[str] = Query(None, description="rate risk for this machine"),
):
    """16-day forecast with a per-day risk rating (low | moderate | high).
    `available: false` (not an error) when Open-Meteo can't be reached."""
    origin = _origin(lat, lng, district)
    try:
        days = await asyncio.to_thread(weather.forecast, origin[0], origin[1], equipment)
        return {"available": True, "district": district, "days": days}
    except Exception:
        return {"available": False, "district": district, "days": []}


@router.get("/api/weather/advice")
async def weather_advice(
    date: str = Query(..., description="ISO date or a word like tomorrow"),
    equipment: Optional[str] = Query(None),
    district: Optional[str] = Query(None), lat: Optional[float] = Query(None),
    lng: Optional[float] = Query(None),
    provider_id: Optional[str] = Query(None, description="only suggest days this provider can take"),
    time: str = Query("any"),
    db: AsyncSession = Depends(get_db),
):
    """Should the farmer book this day? Returns risk, a bilingual message and,
    for rainy days, the nearest dry day (that the provider has free, if given)."""
    try:
        d = resolve_date(date)
        slot = normalize_slot(time)
    except ValueError:
        raise HTTPException(400, detail="bad date or time")
    origin = _origin(lat, lng, district)

    bookable = None
    if provider_id and equipment:
        provider = await av.load_provider(db, provider_id)
        if provider:
            ok = set()
            for delta in range(-3, 4):
                cand = d + timedelta(days=delta)
                free, _ = await av.slot_free_units(db, provider, equipment, cand, slot)
                if free:
                    ok.add(cand)
            bookable = ok.__contains__
    return await asyncio.to_thread(weather.advice, origin, d, equipment, bookable)
