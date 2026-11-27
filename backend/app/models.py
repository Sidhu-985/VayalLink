"""ORM models for VayalLink.

  - Provider: a machinery owner in Kerala, with a weekly working pattern.
  - Equipment: a machine *type* a provider rents out, with its prices.
  - EquipmentUnit: each physical machine of that type. Capacity for a slot =
    number of active units, so "2 tractors" can serve 2 farmers at once.
  - AvailabilityOverride: exceptions to the weekly pattern on specific dates
    (blocked for repairs/festivals, or opened on a normally-closed day).
  - Booking: a reservation of one unit for a real date and time range.
  - WaitlistEntry: a farmer waiting for a full slot to free up.

Dates are real calendar dates and times are naive IST (see timeutil.py).
"""
from datetime import date, datetime
from typing import Optional

from sqlalchemy import (
    Boolean, Date, DateTime, Float, ForeignKey, Index, Integer, String, UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .database import Base
from .timeutil import utc_now

# Statuses that occupy a unit. "held" only counts until hold_expires_at.
ACTIVE_STATUSES = ("held", "pending", "confirmed", "in_progress")


class Provider(Base):
    __tablename__ = "providers"

    id: Mapped[str] = mapped_column(String(16), primary_key=True)
    name: Mapped[str] = mapped_column(String(120), nullable=False)         # Malayalam display name
    name_en: Mapped[str] = mapped_column(String(120), nullable=False)      # English/transliterated name
    location: Mapped[str] = mapped_column(String(80), nullable=False)      # Kerala district
    lat: Mapped[Optional[float]] = mapped_column(Float, nullable=True)
    lng: Mapped[Optional[float]] = mapped_column(Float, nullable=True)
    operator_available: Mapped[bool] = mapped_column(Boolean, default=True)
    transport_available: Mapped[bool] = mapped_column(Boolean, default=True)
    distance_km: Mapped[float] = mapped_column(Float, default=0.0)         # fallback when no origin is known
    rating: Mapped[float] = mapped_column(Float, default=4.0)
    # Weekly pattern, Monday..Sunday, "1" = works that day. Default: Mon–Sat.
    working_days: Mapped[str] = mapped_column(String(7), default="1111110")
    # When the provider last confirmed their calendar (freshness signal).
    availability_updated_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)

    equipment: Mapped[list["Equipment"]] = relationship(
        back_populates="provider", cascade="all, delete-orphan")
    overrides: Mapped[list["AvailabilityOverride"]] = relationship(
        back_populates="provider", cascade="all, delete-orphan")

    def works_on_weekday(self, weekday: int) -> bool:
        pattern = (self.working_days or "1111110").ljust(7, "0")
        return pattern[weekday] == "1"


class Equipment(Base):
    __tablename__ = "equipment"
    __table_args__ = (UniqueConstraint("provider_id", "type", name="uq_provider_equipment"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    provider_id: Mapped[str] = mapped_column(ForeignKey("providers.id"), nullable=False, index=True)
    type: Mapped[str] = mapped_column(String(40), nullable=False)            # tractor, power_tiller, ...
    label_ml: Mapped[str] = mapped_column(String(80), nullable=False)
    label_en: Mapped[str] = mapped_column(String(80), nullable=False)
    price_per_hour: Mapped[int] = mapped_column(Integer, default=0)
    price_per_acre: Mapped[int] = mapped_column(Integer, default=0)

    provider: Mapped["Provider"] = relationship(back_populates="equipment")
    units: Mapped[list["EquipmentUnit"]] = relationship(
        back_populates="equipment", cascade="all, delete-orphan")

    @property
    def active_units(self) -> list["EquipmentUnit"]:
        return [u for u in self.units if u.active]


class EquipmentUnit(Base):
    __tablename__ = "equipment_units"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    equipment_id: Mapped[int] = mapped_column(ForeignKey("equipment.id"), nullable=False, index=True)
    label: Mapped[str] = mapped_column(String(60), nullable=False)          # "Tractor #1"
    reg_no: Mapped[Optional[str]] = mapped_column(String(30), nullable=True)
    active: Mapped[bool] = mapped_column(Boolean, default=True)

    equipment: Mapped["Equipment"] = relationship(back_populates="units")


class AvailabilityOverride(Base):
    __tablename__ = "availability_overrides"
    __table_args__ = (UniqueConstraint("provider_id", "date", name="uq_provider_override_date"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    provider_id: Mapped[str] = mapped_column(ForeignKey("providers.id"), nullable=False, index=True)
    date: Mapped[date] = mapped_column(Date, nullable=False)
    status: Mapped[str] = mapped_column(String(10), nullable=False)          # open | blocked
    note: Mapped[Optional[str]] = mapped_column(String(120), nullable=True)

    provider: Mapped["Provider"] = relationship(back_populates="overrides")


class Booking(Base):
    __tablename__ = "bookings"
    __table_args__ = (Index("ix_bookings_unit_date", "unit_id", "service_date"),)

    id: Mapped[str] = mapped_column(String(16), primary_key=True)            # VLXXXXXX
    farmer_name: Mapped[str] = mapped_column(String(120), default="അതിഥി")
    equipment_type: Mapped[str] = mapped_column(String(40), nullable=False)
    provider_id: Mapped[str] = mapped_column(ForeignKey("providers.id"), nullable=False, index=True)
    provider_name: Mapped[Optional[str]] = mapped_column(String(120), nullable=True)
    # Legacy text column (old rows hold words like "tomorrow"); new rows store
    # the ISO date. service_date is the source of truth.
    date: Mapped[Optional[str]] = mapped_column(String(24), nullable=True)
    time: Mapped[Optional[str]] = mapped_column(String(24), nullable=True)   # morning/afternoon/evening/any
    field_size: Mapped[float] = mapped_column(Float, default=0)              # acres (decimal: 2.5)
    location: Mapped[Optional[str]] = mapped_column(String(80), nullable=True)
    price: Mapped[int] = mapped_column(Integer, default=0)                   # estimated total (INR)
    # held|pending|confirmed|in_progress|completed|cancelled|rejected|expired
    status: Mapped[str] = mapped_column(String(16), default="confirmed")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utc_now)

    service_date: Mapped[Optional[date]] = mapped_column(Date, nullable=True, index=True)
    start_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    end_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    unit_id: Mapped[Optional[int]] = mapped_column(ForeignKey("equipment_units.id"), nullable=True)
    hold_expires_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    provider_response_due: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    updated_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)


class WaitlistEntry(Base):
    __tablename__ = "waitlist"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    farmer_name: Mapped[str] = mapped_column(String(120), nullable=False)
    equipment_type: Mapped[str] = mapped_column(String(40), nullable=False)
    provider_id: Mapped[Optional[str]] = mapped_column(ForeignKey("providers.id"), nullable=True)  # None = any provider
    service_date: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    slot: Mapped[str] = mapped_column(String(16), default="any")
    field_size: Mapped[float] = mapped_column(Float, default=0)
    location: Mapped[Optional[str]] = mapped_column(String(80), nullable=True)
    # waiting | offered | booked | expired | cancelled
    status: Mapped[str] = mapped_column(String(12), default="waiting")
    offered_booking_id: Mapped[Optional[str]] = mapped_column(String(16), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utc_now)
