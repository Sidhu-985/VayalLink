"""Pydantic request/response schemas (the FastAPI contract).

These double as the documentation the Flutter app codes against: every field
here is what the Dart models mirror.
"""
from typing import Optional, List
from pydantic import BaseModel, Field


# ---- Intent extraction ----
class IntentContext(BaseModel):
    """Optional conversation state so short answers ("two", "nale") are read
    correctly. Used by the gemini engine; ignored by the rule engine."""
    draft: Optional[dict] = Field(None, description="request collected so far: equipment, date, time, field_size, location")
    last_question: Optional[str] = Field(None, description="field the assistant just asked for, e.g. date or field_size")


class IntentRequest(BaseModel):
    text: str = Field(..., description="Transcribed or typed farmer speech")
    lang: Optional[str] = Field("ml", description="ml | en | manglish")
    context: Optional[IntentContext] = None


class IntentResponse(BaseModel):
    action: Optional[str] = Field(None, description="book | cancel | reschedule | status | add_availability | provider_info | find_dates | chat")
    equipment: Optional[str] = Field(None, description="equipment type key, e.g. power_tiller")
    date: Optional[str] = None
    time: Optional[str] = None
    field_size: Optional[float] = Field(None, description="acres; decimals allowed (0.5 = half an acre)")
    location: Optional[str] = None
    price_per_hour: Optional[int] = None
    unsupported_equipment: Optional[str] = Field(
        None, description="Machine asked for that VayalLink doesn't offer yet: jcb | drone | transplanter | weeder | truck")
    confidence: float = 0.0
    missing_fields: List[str] = Field(default_factory=list)
    raw_text: str = ""
    engine: str = "rule"  # rule | gemini | llm
    date_iso: Optional[str] = Field(None, description="the date resolved to YYYY-MM-DD")
    booking_date: Optional[str] = Field(None, description="reschedule: YYYY-MM-DD of the existing booking being moved")
    provider_id: Optional[str] = Field(None, description="provider the farmer named, if any")
    range_start: Optional[str] = Field(None, description="find_dates: first day to search (YYYY-MM-DD)")
    range_end: Optional[str] = Field(None, description="find_dates: last day to search (YYYY-MM-DD)")
    fallback_reason: Optional[str] = Field(None, description="why the AI engine wasn't used for this request")


# ---- STT / TTS ----
class TTSRequest(BaseModel):
    text: str
    lang: Optional[str] = "ml"


# ---- Providers ----
# Fields marked "(new)" were added in Phase 3. Existing fields keep their
# meaning, so the current app keeps working unchanged.
class EquipmentOut(BaseModel):
    id: Optional[int] = None                   # (new) for /api/equipment/{id}/calendar
    type: str
    label_ml: str
    label_en: str
    price_per_hour: int
    price_per_acre: int
    units: int = 1                             # (new) machines of this type = slot capacity


class ProviderOut(BaseModel):
    id: str
    name: str
    name_en: str
    location: str
    lat: Optional[float] = None
    lng: Optional[float] = None
    operator_available: bool
    transport_available: bool
    distance_km: float
    rating: float
    equipment: List[EquipmentOut] = Field(default_factory=list)
    # Legacy: open days in the coming week as words (today, tomorrow, monday…),
    # now computed from the real calendar and bookings.
    available_slots: List[str] = Field(default_factory=list)
    next_available_dates: List[str] = Field(default_factory=list)   # (new) ISO dates, next 14 days
    working_days: str = "1111110"                                  # (new) Mon..Sun
    availability_verified: bool = False                             # (new) calendar confirmed in last 14 days


class SearchResultOut(ProviderOut):
    free_units: int = 0                        # free machines in the requested slot
    estimated_price: Optional[int] = None


class ProviderSearchRequest(BaseModel):
    equipment: Optional[str] = None
    location: Optional[str] = None
    date: Optional[str] = Field(None, description="ISO date or today | tomorrow | day_after_tomorrow | monday..sunday")
    limit: int = Field(3, ge=1, le=20)


# ---- Availability (provider mode) ----
class AvailabilityRequest(BaseModel):
    """Legacy: open one date for an equipment, optionally changing its price."""
    equipment: str
    date: str
    price_per_hour: Optional[int] = None


class AvailabilityUpdate(BaseModel):
    """PUT /api/providers/{id}/availability"""
    working_days: Optional[List[str]] = Field(
        None, description="Weekdays the provider works, e.g. [\"monday\", ..., \"saturday\"]")
    open_dates: List[str] = Field(default_factory=list, description="ISO dates to open (overrides the weekly pattern)")
    blocked_dates: List[str] = Field(default_factory=list, description="ISO dates to block")
    clear_dates: List[str] = Field(default_factory=list, description="ISO dates to return to the weekly pattern")
    note: Optional[str] = None


class EquipmentPatch(BaseModel):
    equipment: str
    price_per_hour: Optional[int] = Field(None, ge=0)
    price_per_acre: Optional[int] = Field(None, ge=0)
    units: Optional[int] = Field(None, ge=0, le=50, description="number of machines in service")


class ProviderPatch(BaseModel):
    operator_available: Optional[bool] = None
    transport_available: Optional[bool] = None
    equipment: List[EquipmentPatch] = Field(default_factory=list)


# ---- Bookings ----
class BookingCreate(BaseModel):
    farmer_name: Optional[str] = "അതിഥി"
    equipment: str
    provider_id: str
    date: Optional[str] = Field(None, description="ISO date or a word like tomorrow / monday")
    time: Optional[str] = Field("any", description="morning | afternoon | evening | any (whole day)")
    field_size: Optional[float] = Field(0, ge=0, le=1000, description="acres; decimals allowed")
    location: Optional[str] = None


class BookingOut(BaseModel):
    id: str
    farmer_name: str
    equipment_type: str
    equipment_label: str
    provider_id: str
    provider_name: Optional[str]
    provider_name_en: Optional[str] = None     # (new) English/transliterated name
    date: Optional[str]                        # word for the coming week, else ISO
    date_label: str
    time: Optional[str]
    time_label: str
    field_size: float
    location: Optional[str]
    price: int
    status: str
    status_label: str
    created_at: Optional[str] = None
    service_date: Optional[str] = None         # (new) ISO date
    start_at: Optional[str] = None             # (new) IST, ISO datetime
    end_at: Optional[str] = None               # (new)
    unit_label: Optional[str] = None           # (new) e.g. "Tractor #2"
    hold_expires_at: Optional[str] = None      # (new) only for status "held"
    provider_response_due: Optional[str] = None  # (new) only for status "pending"


class BookingStatusUpdate(BaseModel):
    status: str = Field(..., description="pending | confirmed | in_progress | completed | cancelled | rejected")


class RescheduleRequest(BaseModel):
    date: str = Field(..., description="ISO date or a word like tomorrow")
    time: Optional[str] = Field(None, description="new slot; defaults to the current one")
    field_size: Optional[float] = Field(None, ge=0, le=1000, description="new field size in acres; defaults to the current one")


class RespondRequest(BaseModel):
    accept: bool


# ---- Waitlist ----
class WaitlistCreate(BaseModel):
    farmer_name: Optional[str] = "അതിഥി"
    equipment: str
    date: str
    time: Optional[str] = "any"
    provider_id: Optional[str] = Field(None, description="omit to accept any provider")
    field_size: Optional[float] = Field(0, ge=0, le=1000, description="acres; decimals allowed")
    location: Optional[str] = None


class WaitlistOut(BaseModel):
    id: int
    farmer_name: str
    equipment: str
    provider_id: Optional[str]
    date: str
    time: str
    status: str                                # waiting | offered | booked | expired | cancelled
    offered_booking_id: Optional[str] = None
    offer_expires_at: Optional[str] = None
    created_at: Optional[str] = None


class Message(BaseModel):
    message: str
    detail: Optional[str] = None
