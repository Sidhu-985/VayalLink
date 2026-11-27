"""Weather-aware booking advice using the free Open-Meteo forecast API.

No API key is needed. Forecasts are cached per location for 30 minutes and
cover the next 16 days. If the API can't be reached, advice comes back with
risk "unknown" and booking carries on as normal: weather is a hint, never a
blocker.

Risk rules (per day, from daily rain total, rain probability, thunderstorm
codes and wind), tuned for field work in Kerala:
  high      thunderstorm, or >= 10 mm rain, or >= 70 % chance with >= 5 mm
  moderate  >= 40 % chance, or >= 2 mm rain, or (sprayer only) wind >= 20 km/h
  low       otherwise
The irrigation pump is the exception: rain means it may not be needed, so the
advice is informational rather than a warning.
"""
import json
import logging
import time
import urllib.request
from datetime import date, timedelta
from typing import Optional

from . import geo
from .timeutil import today_ist

log = logging.getLogger("vayallink.weather")

FORECAST_URL = (
    "https://api.open-meteo.com/v1/forecast?latitude={lat}&longitude={lng}"
    "&daily=weather_code,precipitation_sum,precipitation_probability_max,"
    "temperature_2m_max,wind_speed_10m_max&timezone=Asia%2FKolkata&forecast_days=16"
)
CACHE_SECONDS = 30 * 60
_cache: dict = {}

# WMO weather codes -> (icon key, Malayalam, English)
def _describe(code: Optional[int]):
    if code is None:
        return "unknown", "വിവരമില്ല", "No forecast"
    if code == 0:
        return "sunny", "തെളിഞ്ഞ ആകാശം", "Clear"
    if code in (1, 2, 3):
        return "cloudy", "മേഘാവൃതം", "Cloudy"
    if code in (45, 48):
        return "fog", "മൂടൽമഞ്ഞ്", "Fog"
    if 51 <= code <= 57:
        return "drizzle", "ചാറ്റൽമഴ", "Drizzle"
    if 61 <= code <= 67 or 80 <= code <= 82:
        return "rain", "മഴ", "Rain"
    if code >= 95:
        return "storm", "ഇടിമിന്നലോടെ മഴ", "Thunderstorm"
    return "cloudy", "മേഘാവൃതം", "Cloudy"


def _fetch(lat: float, lng: float) -> dict:
    """{ISO date: day forecast} for the next 16 days (cached)."""
    key = (round(lat, 2), round(lng, 2))
    hit = _cache.get(key)
    if hit and time.monotonic() - hit[0] < CACHE_SECONDS:
        return hit[1]
    req = urllib.request.Request(FORECAST_URL.format(lat=lat, lng=lng),
                                 headers={"User-Agent": "VayalLink/1.0"})
    with urllib.request.urlopen(req, timeout=8) as res:
        daily = json.load(res)["daily"]
    days = {}
    for i, d in enumerate(daily["time"]):
        icon, ml, en = _describe(daily["weather_code"][i])
        days[d] = {
            "date": d,
            "weather_code": daily["weather_code"][i],
            "icon": icon,
            "label_ml": ml,
            "label_en": en,
            "rain_mm": daily["precipitation_sum"][i],
            "rain_probability": daily["precipitation_probability_max"][i],
            "temp_max_c": daily["temperature_2m_max"][i],
            "wind_kmh": daily["wind_speed_10m_max"][i],
        }
    _cache[key] = (time.monotonic(), days)
    return days


def day_risk(day: dict, equipment: Optional[str] = None) -> str:
    """low | moderate | high for field work with this machine."""
    mm = day.get("rain_mm") or 0
    prob = day.get("rain_probability") or 0
    code = day.get("weather_code") or 0
    if code >= 95 or mm >= 10 or (prob >= 70 and mm >= 5):
        return "high"
    if prob >= 40 or mm >= 2:
        return "moderate"
    if equipment == "sprayer" and (day.get("wind_kmh") or 0) >= 20:
        return "moderate"
    return "low"


def forecast(lat: float, lng: float, equipment: Optional[str] = None) -> list:
    """Daily forecast with a risk rating, oldest first. Raises on network errors."""
    days = _fetch(lat, lng)
    return [{**d, "risk": day_risk(d, equipment)} for d in sorted(days.values(), key=lambda x: x["date"])]


_ADVICE = {
    # equipment -> (Malayalam, English) reason shown with a moderate/high risk
    "harvester": ("മഴയത്ത് കൊയ്ത്ത് ബുദ്ധിമുട്ടാണ്; നെല്ല് നനയും, യന്ത്രം ചെളിയിൽ താഴാം.",
                  "Harvesting in rain is hard: wet grain, and the machine can sink in mud."),
    "sprayer": ("മഴ പെയ്താൽ മരുന്ന് ഒലിച്ചുപോകും; കാറ്റുണ്ടെങ്കിൽ ലക്ഷ്യം തെറ്റും.",
                "Rain washes the spray off; wind carries it away."),
    "tractor": ("നനഞ്ഞ നിലത്ത് ഉഴുന്നത് മണ്ണിന് ദോഷമാണ്, ട്രാക്ടർ താഴാനും സാധ്യത.",
                "Ploughing wet ground damages the soil and the tractor can get stuck."),
    "power_tiller": ("കനത്ത മഴയിൽ ടില്ലർ ഉപയോഗിക്കാൻ ബുദ്ധിമുട്ടാണ്.",
                     "Heavy rain makes tilling difficult."),
}


def _fmt(d: date) -> str:
    return f"{d.strftime('%a')} {d.day} {d.strftime('%b')}"


def advice(origin, d: date, equipment: Optional[str] = None, is_bookable=None) -> dict:
    """Weather advice for one service day. `is_bookable(date) -> bool` limits
    the suggested alternative to days the provider can actually take."""
    try:
        days = {x["date"]: x for x in forecast(origin[0], origin[1], equipment)}
    except Exception as e:  # network, API change: never block booking on weather
        log.warning("weather unavailable: %s", e)
        return {"date": d.isoformat(), "risk": "unknown", "forecast": None,
                "message_ml": None, "message_en": None, "suggested_date": None}

    day = days.get(d.isoformat())
    if day is None:
        return {"date": d.isoformat(), "risk": "unknown", "forecast": None,
                "message_ml": "ഈ തീയതിയുടെ കാലാവസ്ഥാ പ്രവചനം ഇനിയും ലഭ്യമല്ല.",
                "message_en": "No forecast for this date yet (forecasts cover 16 days).",
                "suggested_date": None}

    risk = day["risk"]
    out = {"date": d.isoformat(), "risk": risk, "forecast": day,
           "message_ml": None, "message_en": None, "suggested_date": None, "suggested_forecast": None}
    rain = f"{day['rain_probability']}%, {day['rain_mm']} mm"

    if equipment == "irrigation_pump":
        if risk != "low":
            out["message_ml"] = f"{_fmt(d)} മഴ സാധ്യത ({rain}). നനയ്ക്കൽ ആവശ്യമില്ലാതെ വന്നേക്കാം."
            out["message_en"] = f"Rain likely on {_fmt(d)} ({rain}). You may not need to irrigate that day."
        return out

    if risk == "low":
        return out

    # Nearest low-risk day within 3 days either side that the provider can take.
    today = today_ist()
    for delta in (1, -1, 2, -2, 3, -3):
        alt = d + timedelta(days=delta)
        alt_day = days.get(alt.isoformat())
        if alt < today or alt_day is None or alt_day["risk"] != "low":
            continue
        if is_bookable and not is_bookable(alt):
            continue
        out["suggested_date"] = alt.isoformat()
        out["suggested_forecast"] = alt_day
        break

    why_ml, why_en = _ADVICE.get(equipment, ("മഴ ജോലിയെ ബാധിച്ചേക്കാം.", "Rain may affect the work."))
    level_ml = "ശക്തമായ മഴ സാധ്യത" if risk == "high" else "മഴ സാധ്യത"
    level_en = "Heavy rain likely" if risk == "high" else "Rain possible"
    out["message_ml"] = f"{_fmt(d)} {level_ml} ({rain}). {why_ml}"
    out["message_en"] = f"{level_en} on {_fmt(d)} ({rain}). {why_en}"
    if out["suggested_date"]:
        alt = date.fromisoformat(out["suggested_date"])
        out["message_ml"] += f" {_fmt(alt)} തെളിഞ്ഞ കാലാവസ്ഥയാണ് — ആ ദിവസം ആക്കട്ടെ?"
        out["message_en"] += f" {_fmt(alt)} looks dry — book that day instead?"
    return out


def origin_or_none(lat: Optional[float], lng: Optional[float], district: Optional[str]):
    return geo.origin_for(lat, lng, district)
