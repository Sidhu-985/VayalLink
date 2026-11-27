"""Weather advice with a fixed forecast (no network)."""
import asyncio
from datetime import date, timedelta

import httpx
import pytest

from app import weather
from app.main import app
from app.seed import seed
from app.timeutil import today_ist


def day(d, code=2, mm=0.0, prob=0, wind=10.0):
    return {"date": d.isoformat(), "weather_code": code, "icon": "cloudy", "label_ml": "", "label_en": "",
            "rain_mm": mm, "rain_probability": prob, "temp_max_c": 31.0, "wind_kmh": wind}


@pytest.fixture
def fake_forecast(monkeypatch):
    """Today+0..15: dry, except +5 heavy rain, +6 storm, +4 light rain."""
    t = today_ist()
    days = {}
    for i in range(16):
        d = t + timedelta(days=i)
        days[d.isoformat()] = day(d)
    days[(t + timedelta(days=4)).isoformat()] = day(t + timedelta(days=4), code=51, mm=2.5, prob=45)
    days[(t + timedelta(days=5)).isoformat()] = day(t + timedelta(days=5), code=63, mm=12, prob=90)
    days[(t + timedelta(days=6)).isoformat()] = day(t + timedelta(days=6), code=95, mm=4, prob=60)
    monkeypatch.setattr(weather, "_fetch", lambda lat, lng: days)
    return t


def test_risk_levels():
    t = today_ist()
    assert weather.day_risk(day(t)) == "low"
    assert weather.day_risk(day(t, mm=2.5, prob=45)) == "moderate"
    assert weather.day_risk(day(t, mm=12, prob=90)) == "high"
    assert weather.day_risk(day(t, code=95)) == "high"                 # thunderstorm
    assert weather.day_risk(day(t, prob=75, mm=5)) == "high"
    assert weather.day_risk(day(t, wind=25), "sprayer") == "moderate"  # spray drift
    assert weather.day_risk(day(t, wind=25), "tractor") == "low"


def test_rainy_day_suggests_nearest_dry_bookable_day(fake_forecast):
    t = fake_forecast
    rainy = t + timedelta(days=5)
    a = weather.advice((10.78, 76.65), rainy, "harvester")
    assert a["risk"] == "high" and a["suggested_date"] == (t + timedelta(days=7)).isoformat()
    assert "Heavy rain likely" in a["message_en"] and a["message_ml"]
    # If the provider can't take +7, the next dry option within 3 days is +3.
    a = weather.advice((10.78, 76.65), rainy, "harvester",
                       is_bookable=lambda d: d != t + timedelta(days=7))
    assert a["suggested_date"] == (t + timedelta(days=3)).isoformat()


def test_dry_day_and_pump_and_unknown(fake_forecast, monkeypatch):
    t = fake_forecast
    assert weather.advice((10.78, 76.65), t + timedelta(days=1), "tractor")["risk"] == "low"
    pump = weather.advice((10.78, 76.65), t + timedelta(days=5), "irrigation_pump")
    assert pump["suggested_date"] is None and "may not need to irrigate" in pump["message_en"]
    far = weather.advice((10.78, 76.65), t + timedelta(days=30), "tractor")
    assert far["risk"] == "unknown" and "16 days" in far["message_en"]

    def down(lat, lng):
        raise OSError("network down")
    monkeypatch.setattr(weather, "_fetch", down)
    assert weather.advice((10.78, 76.65), t, "tractor")["risk"] == "unknown"


def test_weather_endpoints(fake_forecast):
    t = fake_forecast

    async def main():
        await seed(reset=True)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://t") as c:
            f = (await c.get("/api/weather/forecast", params={"district": "Palakkad", "equipment": "harvester"})).json()
            assert f["available"] and len(f["days"]) == 16
            assert f["days"][5]["risk"] == "high"
            res = await c.get("/api/weather/advice", params={
                "date": (t + timedelta(days=5)).isoformat(), "equipment": "tractor",
                "district": "Palakkad", "provider_id": "P001"})
            body = res.json()
            assert body["risk"] == "high" and body["suggested_date"]
            sug = date.fromisoformat(body["suggested_date"])
            assert sug.weekday() != 6                      # P001 doesn't work Sundays
            assert (await c.get("/api/weather/advice", params={"date": "tomorrow"})).status_code == 400
    asyncio.run(main())
