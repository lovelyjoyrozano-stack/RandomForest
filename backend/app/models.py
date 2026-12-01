"""ORM models. Table/column names match the original project's database."""
from datetime import date, datetime, timezone

from sqlalchemy import (
    Date, DateTime, Float, ForeignKey, Index, Integer, Numeric, String, Text, Boolean,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .database import Base


def utcnow() -> datetime:
    return datetime.now(timezone.utc).replace(tzinfo=None)


def utc_isoformat(value: datetime | None) -> str | None:
    if value is None:
        return None
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    else:
        value = value.astimezone(timezone.utc)
    return value.isoformat().replace("+00:00", "Z")


class User(Base):
    __tablename__ = "users"

    user_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    full_name: Mapped[str] = mapped_column(String(150))
    username: Mapped[str] = mapped_column(String(50), unique=True, index=True)
    email: Mapped[str | None] = mapped_column(String(254), unique=True, index=True, nullable=True)
    password: Mapped[str] = mapped_column(String(255))  # bcrypt hash
    role: Mapped[str] = mapped_column(String(20), default="Farmer")
    created_at: Mapped[datetime | None] = mapped_column(DateTime, default=utcnow)

    farms: Mapped[list["Farm"]] = relationship(back_populates="farmer")


class Farm(Base):
    __tablename__ = "farms"

    farm_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    farmer_id: Mapped[int] = mapped_column(ForeignKey("users.user_id"), index=True)
    farm_code: Mapped[str] = mapped_column(String(50), unique=True)
    farm_name: Mapped[str] = mapped_column(String(150))
    crop_type: Mapped[str] = mapped_column(String(100), nullable=False, default="Rice")
    location: Mapped[str] = mapped_column(String(255))
    barangay: Mapped[str | None] = mapped_column(String(100), nullable=True)
    status: Mapped[str] = mapped_column(String(20), default="Active")
    area_hectares: Mapped[float | None] = mapped_column(Float, nullable=True)
    city: Mapped[str | None] = mapped_column(String(100), nullable=True)
    latitude: Mapped[float | None] = mapped_column(Float, nullable=True)
    longitude: Mapped[float | None] = mapped_column(Float, nullable=True)
    planting_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    created_at: Mapped[datetime | None] = mapped_column(DateTime, default=utcnow)

    farmer: Mapped[User] = relationship(back_populates="farms")


class ClimateReading(Base):
    __tablename__ = "climate_readings"

    reading_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    farm_id: Mapped[int] = mapped_column(ForeignKey("farms.farm_id"), index=True)
    temperature: Mapped[float] = mapped_column(Float)
    rainfall: Mapped[float] = mapped_column(Float, default=0)
    humidity: Mapped[float] = mapped_column(Float)
    wind_speed_ms: Mapped[float | None] = mapped_column(Float, nullable=True)
    weather_condition: Mapped[str | None] = mapped_column(String(100), default="Unknown")
    rain_probability: Mapped[float] = mapped_column(Float, default=0)
    created_at: Mapped[datetime | None] = mapped_column(DateTime, default=utcnow)


class PlantingAssessment(Base):
    __tablename__ = "planting_assessments"

    assessment_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    farm_id: Mapped[int] = mapped_column(ForeignKey("farms.farm_id"), index=True)
    reading_id: Mapped[int] = mapped_column(ForeignKey("climate_readings.reading_id"))
    planting_status: Mapped[str] = mapped_column(String(50))
    reason: Mapped[str] = mapped_column(Text)
    created_at: Mapped[datetime | None] = mapped_column(DateTime, default=utcnow)


class ProductivityRecord(Base):
    __tablename__ = "productivity_records"
    __table_args__ = (Index("ix_productivity_farm_date", "farm_id", "harvest_date"),)

    productivity_id: Mapped[int] = mapped_column("record_id", Integer, primary_key=True)
    farm_id: Mapped[int] = mapped_column(ForeignKey("farms.farm_id"))
    crop_name: Mapped[str] = mapped_column(String(100))
    harvested_sacks: Mapped[int] = mapped_column(Integer)
    sold_sacks: Mapped[int] = mapped_column(Integer)
    price_per_sack: Mapped[float] = mapped_column(Numeric(12, 2, asdecimal=False))
    production_cost: Mapped[float] = mapped_column(Numeric(14, 2, asdecimal=False))
    planting_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    harvest_date: Mapped[date] = mapped_column(Date)
    created_at: Mapped[datetime | None] = mapped_column(DateTime, default=utcnow)


class PasswordResetToken(Base):
    __tablename__ = "password_reset_tokens"
    reset_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(ForeignKey("users.user_id", ondelete="CASCADE"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime, nullable=False)
    used: Mapped[bool] = mapped_column(Boolean, default=False, nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=utcnow, nullable=False)
    attempts: Mapped[int] = mapped_column(
    Integer,
    default=0,
    nullable=False,
)
class YieldPredictionHistory(Base):
    __tablename__ = "yield_prediction_history"

    prediction_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(
        ForeignKey("users.user_id", ondelete="CASCADE"), index=True
    )
    farm_id: Mapped[int] = mapped_column(
        ForeignKey("farms.farm_id", ondelete="CASCADE"), index=True
    )
    crop_type: Mapped[str] = mapped_column(String(100))
    area_hectares: Mapped[float] = mapped_column(Float)
    temperature: Mapped[float] = mapped_column(Float)
    rainfall: Mapped[float] = mapped_column(Float)
    humidity: Mapped[float] = mapped_column(Float)
    readings_used: Mapped[int | None] = mapped_column(Integer, nullable=True)
    climate_days_used: Mapped[int | None] = mapped_column(Integer, nullable=True)
    rainfall_days_used: Mapped[int | None] = mapped_column(Integer, nullable=True)
    climate_observation_start: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    climate_observation_end: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    predicted_sacks_per_hectare: Mapped[float] = mapped_column(Float)
    predicted_total_sacks: Mapped[float] = mapped_column(Float)
    range_low_total_sacks: Mapped[float | None] = mapped_column(Float, nullable=True)
    range_high_total_sacks: Mapped[float | None] = mapped_column(Float, nullable=True)
    yield_model_version: Mapped[str | None] = mapped_column(String(64), nullable=True)
    yield_model_training_records: Mapped[int | None] = mapped_column(Integer, nullable=True)
    yield_model_source: Mapped[str | None] = mapped_column(String(32), nullable=True)
    price_per_sack: Mapped[float | None] = mapped_column(Float, nullable=True)
    production_cost: Mapped[float | None] = mapped_column(Float, nullable=True)
    projected_profit: Mapped[float | None] = mapped_column(Float, nullable=True)
    planting_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    predicted_duration_days: Mapped[int | None] = mapped_column(Integer, nullable=True)
    estimated_harvest_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    harvest_duration_status: Mapped[str | None] = mapped_column(String(32), nullable=True)
    harvest_duration_model_version: Mapped[str | None] = mapped_column(String(64), nullable=True)
    harvest_duration_training_records: Mapped[int | None] = mapped_column(Integer, nullable=True)
    next_predicted_sacks_per_hectare: Mapped[float | None] = mapped_column(Float, nullable=True)
    next_predicted_total_sacks: Mapped[float | None] = mapped_column(Float, nullable=True)
    next_predicted_duration_days: Mapped[int | None] = mapped_column(Integer, nullable=True)
    next_planting_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    next_harvest_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    next_season_climate_basis: Mapped[str | None] = mapped_column(String(64), nullable=True)
    next_climate_source_harvest_date: Mapped[date | None] = mapped_column(Date, nullable=True)
    next_planting_basis: Mapped[str | None] = mapped_column(String(64), nullable=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime, default=utcnow, nullable=False
    )
