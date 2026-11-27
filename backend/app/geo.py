"""Distances between farmers and providers (no Maps API needed).

Uses the haversine great-circle distance. When the farmer's GPS position
isn't known, the district headquarters is used as an approximation.
Road distance is typically 1.2–1.5× the straight-line figure.
"""
from math import asin, cos, radians, sin, sqrt
from typing import Optional, Tuple

# Approximate district headquarters (lat, lng).
DISTRICT_CENTROIDS = {
    "Thiruvananthapuram": (8.5241, 76.9366),
    "Kollam": (8.8932, 76.6141),
    "Pathanamthitta": (9.2648, 76.7870),
    "Alappuzha": (9.4981, 76.3388),
    "Kottayam": (9.5916, 76.5222),
    "Idukki": (9.8494, 76.9720),
    "Ernakulam": (9.9816, 76.2999),
    "Thrissur": (10.5276, 76.2144),
    "Palakkad": (10.7867, 76.6548),
    "Malappuram": (11.0510, 76.0711),
    "Kozhikode": (11.2588, 75.7804),
    "Wayanad": (11.6854, 76.1320),
    "Kannur": (11.8745, 75.3704),
    "Kasaragod": (12.4996, 74.9869),
}


def haversine_km(a: Tuple[float, float], b: Tuple[float, float]) -> float:
    lat1, lng1, lat2, lng2 = map(radians, (a[0], a[1], b[0], b[1]))
    h = sin((lat2 - lat1) / 2) ** 2 + cos(lat1) * cos(lat2) * sin((lng2 - lng1) / 2) ** 2
    return 2 * 6371.0 * asin(sqrt(h))


def origin_for(lat: Optional[float], lng: Optional[float],
               district: Optional[str]) -> Optional[Tuple[float, float]]:
    """The farmer's position: GPS if given, else their district HQ, else None."""
    if lat is not None and lng is not None:
        return (lat, lng)
    if district:
        for name, xy in DISTRICT_CENTROIDS.items():
            if name.lower() == district.strip().lower():
                return xy
    return None


def distance_from(origin: Optional[Tuple[float, float]], lat: Optional[float],
                  lng: Optional[float], fallback: float) -> float:
    """Distance to a provider, or the stored `fallback` when either end is unknown."""
    if origin is None or lat is None or lng is None:
        return fallback
    return round(haversine_km(origin, (lat, lng)), 1)
