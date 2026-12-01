from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from ..config import get_settings
from ..database import get_db
from ..deps import get_owned_farm
from ..models import ClimateReading, Farm, PlantingAssessment, User, utcnow
from ..schemas import ClimateInput
from ..security import get_current_user
from ..services import advisor, weather

router = APIRouter(tags=["Climate"])

# The app refreshes every minute; don't store a near-duplicate row each time.
SAVE_INTERVAL = timedelta(minutes=30)


def _farm_weather_city(farm: Farm) -> str:
    city = (farm.city or "").strip()
    if city:
        return city

    location = (farm.location or "").strip()
    location_parts = [part.strip() for part in location.split(",") if part.strip()]
    if len(location_parts) > 1:
        return location_parts[-1]
    if location:
        return location
    return get_settings().default_city


def _farm_history_location(farm: Farm) -> str:
    location = (farm.location or "").strip()
    barangay = (farm.barangay or "").strip()
    city = (farm.city or "").strip()
    parts = [part.strip() for part in location.split(",") if part.strip()]

    if not barangay and parts:
        barangay = parts[0]
    if not city and len(parts) > 1:
        city = parts[-1]

    if barangay and city:
        if barangay.casefold() in location.casefold() and city.casefold() in location.casefold():
            return location
        if city.casefold() not in barangay.casefold():
            return f"{barangay}, {city}"
    return location or city or barangay or "Location unavailable"


def _save(
    db: Session,
    farm_id: int,
    *,
    temperature,
    rainfall,
    humidity,
    condition,
    pop,
    status,
    reason,
    wind_speed_ms=None,
) -> int:
    reading = ClimateReading(
        farm_id=farm_id,
        temperature=temperature,
        rainfall=rainfall,
        humidity=humidity,
        wind_speed_ms=wind_speed_ms,
        weather_condition=condition,
        rain_probability=pop,
    )
    db.add(reading)
    db.flush()
    db.add(PlantingAssessment(
        farm_id=farm_id, reading_id=reading.reading_id, planting_status=status, reason=reason,
    ))
    db.commit()
    return reading.reading_id


@router.get("/weather/forecast")
def weather_forecast(
    farm_id: int | None = Query(default=None, gt=0),
    city: str | None = Query(default=None, min_length=1, max_length=100),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    if farm_id is not None:
        farm = get_owned_farm(farm_id, db, user)
        selected_city = city or _farm_weather_city(farm)
        summary = weather.get_summary(
            selected_city,
            farm.latitude,
            farm.longitude,
        )
    else:
        selected_city = city or get_settings().default_city
        summary = weather.get_summary(selected_city)

    return {
        "city": summary.city,
        "forecast_type": "Next 24 hours, 3-hour intervals",
        "forecasts": summary.periods,
    }

@router.get("/climate/current-weather")
def current_weather(
    farm_id: int = Query(..., gt=0),
    city: str | None = Query(default=None, min_length=1, max_length=100),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    farm = get_owned_farm(farm_id, db, user)
    selected_city = city or _farm_weather_city(farm)

    result = dict(weather.get_current_weather(
        selected_city,
        farm.latitude,
        farm.longitude,
    ))
    result["farm_location"] = _farm_history_location(farm)
    return result

@router.get("/climate/planting-advice")
def planting_advice(
    farm_id: int = Query(..., gt=0),
    save_reading: bool = Query(default=True),
    city: str | None = Query(default=None, min_length=1, max_length=100),
    current_temperature: float | None = Query(default=None),
    current_humidity: float | None = Query(default=None),
    current_rainfall: float | None = Query(default=None),
    current_condition: str | None = Query(default=None),
    current_main: str | None = Query(default=None),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    farm = get_owned_farm(farm_id, db, user)
    selected_city = city or _farm_weather_city(farm)

    latitude = farm.latitude
    longitude = farm.longitude

    # Get 24-hour forecast
    s = weather.get_summary(selected_city, latitude, longitude)

    # Reuse the current reading already fetched by Climate Monitoring when
    # supplied. Other existing callers continue to fetch current weather here.
    if all(value is not None for value in (
        current_temperature,
        current_humidity,
        current_rainfall,
        current_condition,
        current_main,
    )):
        cur = {
            "temperature_celsius": current_temperature,
            "humidity_percent": current_humidity,
            "rainfall_mm": current_rainfall,
            "weather_condition": current_condition,
            "weather_main": current_main,
        }
    else:
        try:
            cur = weather.get_current_weather(
                selected_city,
                latitude,
                longitude,
            )
        except weather.WeatherError:
            cur = {}

    def _num(v, default):
        return float(v) if isinstance(v, (int, float)) else default

    # Current weather measurements
    current_temperature = _num(
        cur.get("temperature_celsius"),
        s.avg_temperature,
    )

    current_humidity = _num(
        cur.get("humidity_percent"),
        s.avg_humidity,
    )

    current_rainfall = _num(
        cur.get("rainfall_mm"),
        0.0,
    )

    condition = cur.get("weather_condition") or s.weather_condition
    current_main = str(cur.get("weather_main", "")).lower()

    # Forecast measurements
    forecast_temperature = _num(
        s.avg_temperature,
        current_temperature,
    )

    forecast_rainfall = _num(
        s.total_rainfall,
        0.0,
    )

    rain_probability = _num(
        s.max_rain_probability,
        0.0,
    )

    # Rainfall risk indicator
    rainfall_indicator = current_rainfall + forecast_rainfall

    # Heat warning
    highest_temperature = max(
        current_temperature,
        forecast_temperature,
    )

    if highest_temperature >= 38:
        heat_warning = "Extreme Heat Alert"
    elif highest_temperature >= 35:
        heat_warning = "High Temperature Alert"
    else:
        heat_warning = "No Heat Warning"

    # Rain warning
    if rainfall_indicator >= 50:
        rain_warning = "Heavy Rain Alert"
    elif rainfall_indicator >= 20 or rain_probability >= 50:
        rain_warning = "Rainfall Caution"
    else:
        rain_warning = "No Rain Warning"

    # Thunderstorm detection
    has_thunderstorm = (
        "thunderstorm" in current_main
        or any(
            "thunderstorm" in str(c).lower()
            for c in s.main_conditions
        )
    )

    # Planting assessment
    status, reason = advisor.assess_planting(
        current_temperature=current_temperature,
        forecast_temperature=forecast_temperature,
        current_rainfall=current_rainfall,
        forecast_rainfall=forecast_rainfall,
        rain_probability=rain_probability,
        has_thunderstorm=has_thunderstorm,
    )

    # Climate Monitoring can save the exact current conditions separately;
    # other callers retain the existing interval-based automatic save.
    latest = None
    if save_reading:
        latest = db.scalar(
            select(ClimateReading)
            .where(ClimateReading.farm_id == farm.farm_id)
            .order_by(ClimateReading.reading_id.desc())
            .limit(1)
        )

    saved = save_reading and (
        latest is None
        or latest.created_at is None
        or utcnow() - latest.created_at >= SAVE_INTERVAL
    )

    if saved:
        reading_id = _save(
            db,
            farm.farm_id,
            temperature=current_temperature,
            rainfall=current_rainfall,
            humidity=current_humidity,
            condition=condition,
            pop=rain_probability,
            status=status,
            reason=reason,
            wind_speed_ms=cur.get("wind_speed_ms"),
        )
    else:
        reading_id = latest.reading_id if latest is not None else None

    return {
        "message": "Planting advice generated."
        + (" Saved." if saved else " (Recently saved; not duplicated.)" if save_reading else ""),
        "saved": saved,
        "farm_id": farm.farm_id,
        "city": s.city,
        "crop_name": "General Crops",
        "assessment_type": "General Weather-Based Planting Suitability",
        "forecast_periods_analyzed": len(s.periods),

        "based_on": (
            "current weather and next 24-hour forecast"
            if cur
            else "forecast (current weather unavailable)"
        ),

        "current_temperature_c": round(current_temperature, 2),
        "forecast_average_temperature_c": round(
            forecast_temperature, 2
        ),
        "assessment_temperature_c": round(highest_temperature, 2),

        "current_humidity_percent": round(current_humidity, 2),
        "average_humidity_percent": round(s.avg_humidity, 2),

        "current_rainfall_mm": round(current_rainfall, 2),
        "forecast_rainfall_mm": round(forecast_rainfall, 2),
        "rainfall_risk_indicator_mm": round(
            rainfall_indicator, 2
        ),

        "maximum_rain_probability_percent": round(
            rain_probability, 2
        ),

        "heat_warning": heat_warning,
        "rain_warning": rain_warning,

        "weather_condition": condition,
        "conditions_24h": s.conditions_24h,
        "planting_status": status,
        "reason": reason,
        "reading_id": reading_id,
        "forecasts": s.periods,
    }

@router.post("/climate/assess")
def assess_climate(
    data: ClimateInput, db: Session = Depends(get_db), user: User = Depends(get_current_user)
):
    """Manual assessment from readings the farmer types in (e.g. own rain gauge)."""
    farm = get_owned_farm(data.farm_id, db, user)
    status, reason = advisor.assess_planting(
        current_temperature=data.temperature,
        forecast_temperature=data.temperature,
        current_rainfall=data.rainfall,
        forecast_rainfall=data.rainfall,
        rain_probability=data.rain_probability,
        has_thunderstorm="thunderstorm" in data.weather_condition.lower(),
    )
    reading_id = _save(
        db, farm.farm_id, temperature=data.temperature, rainfall=data.rainfall,
        humidity=data.humidity, condition=data.weather_condition,
        pop=data.rain_probability, status=status, reason=reason,
        wind_speed_ms=data.wind_speed_ms,
    )
    reading = db.get(ClimateReading, reading_id)
    return {
        "message": "Climate assessment saved successfully",
        "reading_id": reading_id, "farm_id": farm.farm_id,
        "created_at": reading.created_at.isoformat() if reading and reading.created_at else None,
        "farm_location": _farm_history_location(farm),
        "planting_status": status, "reason": reason,
    }


@router.get("/climate/history")
def climate_history(
    farm_id: int = Query(..., gt=0),
    limit: int = Query(30, ge=1, le=365),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    farm = get_owned_farm(farm_id, db, user)
    rows = db.execute(
        select(ClimateReading, PlantingAssessment.planting_status)
        .outerjoin(PlantingAssessment, PlantingAssessment.reading_id == ClimateReading.reading_id)
        .where(ClimateReading.farm_id == farm.farm_id)
        .order_by(ClimateReading.reading_id.desc()).limit(limit)
    ).all()
    return {
        "farm_id": farm.farm_id,
        "readings": [
            {
                "reading_id": r.reading_id,
                "farm_location": _farm_history_location(farm),
                "created_at": r.created_at.isoformat() if r.created_at else None,
                "temperature": r.temperature, "rainfall": r.rainfall, "humidity": r.humidity,
                "wind_speed_ms": r.wind_speed_ms,
                "weather_condition": r.weather_condition,
                "rain_probability": r.rain_probability, "planting_status": status,
            }
            for r, status in rows
        ],
    }


@router.get("/climate/recent")
def recent_climate_readings(
    farm_id: int = Query(..., gt=0),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    """Recent-screen feed only; expired rows remain in climate_readings."""
    farm = get_owned_farm(farm_id, db, user)
    now = utcnow()
    cutoff = now - timedelta(hours=24)
    rows = db.execute(
        select(ClimateReading, PlantingAssessment.planting_status)
        .outerjoin(PlantingAssessment, PlantingAssessment.reading_id == ClimateReading.reading_id)
        .where(
            ClimateReading.farm_id == farm.farm_id,
            ClimateReading.created_at >= cutoff,
            ClimateReading.created_at <= now,
        )
        .order_by(ClimateReading.created_at.desc(), ClimateReading.reading_id.desc())
    ).all()
    return {
        "farm_id": farm.farm_id,
        "readings": [
            {
                "reading_id": r.reading_id,
                "farm_location": _farm_history_location(farm),
                "created_at": r.created_at.isoformat() if r.created_at else None,
                "temperature": r.temperature,
                "rainfall": r.rainfall,
                "humidity": r.humidity,
                "wind_speed_ms": r.wind_speed_ms,
                "weather_condition": r.weather_condition,
                "rain_probability": r.rain_probability,
                "planting_status": status,
            }
            for r, status in rows
        ],
    }


@router.delete("/climate/history/{reading_id}")
def delete_climate_history(
    reading_id: int,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    reading = db.get(ClimateReading, reading_id)
    if reading is None:
        raise HTTPException(status_code=404, detail="Weather record not found.")

    farm = get_owned_farm(reading.farm_id, db, user)
    if farm.farmer_id != user.user_id:
        raise HTTPException(status_code=404, detail="Weather record not found.")

    db.execute(
        delete(PlantingAssessment).where(
            PlantingAssessment.reading_id == reading_id
        )
    )
    db.delete(reading)
    db.commit()
    return {"message": "Weather record deleted.", "reading_id": reading_id}


@router.delete("/climate/history/farm/{farm_id}")
def delete_all_climate_history(
    farm_id: int,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    farm = get_owned_farm(farm_id, db, user)
    if farm.farmer_id != user.user_id:
        raise HTTPException(status_code=404, detail="Farm not found.")

    db.execute(
        delete(PlantingAssessment).where(
            PlantingAssessment.farm_id == farm.farm_id
        )
    )
    result = db.execute(
        delete(ClimateReading).where(ClimateReading.farm_id == farm.farm_id)
    )
    db.commit()
    return {
        "message": "Weather history deleted.",
        "deleted_count": result.rowcount or 0,
    }
