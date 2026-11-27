"""Shared constants: equipment types, Kerala locations, Malayalam/English labels.

Centralising labels here keeps the API responses bilingual (Malayalam + English)
and lets the Flutter app render either script from a single field.
"""
from typing import Dict, List


# Canonical equipment type keys. Used in DB columns, intent output, and filters.
EQUIP_TRACTOR = "tractor"
EQUIP_POWER_TILLER = "power_tiller"
EQUIP_HARVESTER = "harvester"
EQUIP_IRRIGATION_PUMP = "irrigation_pump"
EQUIP_SPRAYER = "sprayer"

EQUIPMENT_LABELS: Dict[str, str] = {
    EQUIP_TRACTOR: "ട്രാക്ടർ · Tractor",
    EQUIP_POWER_TILLER: "പവർ ടില്ലർ · Power Tiller",
    EQUIP_HARVESTER: "ഹാർവെസ്റ്റർ · Harvester",
    EQUIP_IRRIGATION_PUMP: "ജല പമ്പ് · Pump",
    EQUIP_SPRAYER: "സ്പ്രേയർ · Sprayer",
}

DATE_LABELS: Dict[str, str] = {
    "today": "ഇന്ന് · Today",
    "tomorrow": "നാളെ · Tomorrow",
    "day_after_tomorrow": "മറുനാളെ · Day after",
    "monday": "തിങ്കൾ",
    "tuesday": "ചൊവ്വ",
    "wednesday": "ബുധൻ",
    "thursday": "വ്യാഴം",
    "friday": "വെള്ളി",
    "saturday": "ശനി",
    "sunday": "ഞായർ",
}

TIME_LABELS: Dict[str, str] = {
    "morning": "രാവിലെ · Morning",
    "afternoon": "ഉച്ചയ്ക്ക് · Afternoon",
    "evening": "വൈകുന്നേരം · Evening",
    "any": "ഏത് സമയവും · Any time",
}

BOOKING_STATUS_LABELS: Dict[str, str] = {
    "pending": "തീരുമാനിക്കാനുണ്ട് · Pending",
    "confirmed": "ഉറപ്പാക്കി · Confirmed",
    "completed": "പൂർത്തിയായി · Completed",
    "cancelled": "റദ്ദാക്കി · Cancelled",
    "rejected": "നിരസിച്ചു · Rejected",
    "held": "താൽക്കാലികമായി മാറ്റിവച്ചു · On hold",
    "in_progress": "നടക്കുന്നു · In Progress",
    "expired": "സമയം കഴിഞ്ഞു · Expired",
}

# Kerala towns/districts used in demo data and location matching.
LOCATIONS: List[str] = [
    "Palakkad", "Malappuram", "Thrissur", "Kozhikode", "Wayanad", "Kannur",
    "Ernakulam", "Kottayam", "Alappuzha", "Pathanamthitta", "Idukki", "Kollam",
]

# Malayalam-script equivalents for location matching in the intent extractor.
LOCATION_ML_MAP: Dict[str, str] = {
    "പാലക്കാട്": "Palakkad",
    "മലപ്പുറം": "Malappuram",
    "തൃശ്ശൂർ": "Thrissur",
    "തൃശൂർ": "Thrissur",
    "കോഴിക്കോട്": "Kozhikode",
    "വയനാട്": "Wayanad",
    "കണ്ണൂർ": "Kannur",
    "എറണാകുളം": "Ernakulam",
    "കോട്ടയം": "Kottayam",
    "ആലപ്പുഴ": "Alappuzha",
    "പത്തനംതിട്ട": "Pathanamthitta",
    "ഇടുക്കി": "Idukki",
    "കൊല്ലം": "Kollam",
}
