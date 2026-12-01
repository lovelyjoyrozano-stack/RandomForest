from datetime import timedelta
import pytest

from app.services import advisor
from app.models import ClimateReading, utcnow
from app.services import ml
from conftest import forecast_payload


def test_advisor_rules():
    assert advisor.assess_planting(28, 0, 10)[0] == "SUITABLE"
    assert advisor.assess_planting(28, 25, 10)[0] == "CAUTION"
    assert advisor.assess_planting(36, 0, 10)[0] == "CAUTION"
    assert advisor.assess_planting(39, 0, 10)[0] == "NOT SUITABLE"
    assert advisor.assess_planting(28, 60, 10)[0] == "NOT SUITABLE"
    assert advisor.assess_planting(28, 0, 85)[0] == "NOT SUITABLE"
    assert advisor.assess_planting(28, 0, 10, has_thunderstorm=True)[0] == "CAUTION"


def test_planting_advice_saves_once_then_dedupes(client, auth, farm, mock_weather):
    p = {"farm_id": farm["farm_id"]}
    first = client.get("/climate/planting-advice", params=p, headers=auth).json()
    assert first["planting_status"] == "SUITABLE" and first["saved"] is True
    assert len(first["forecasts"]) == 8

    second = client.get("/climate/planting-advice", params=p, headers=auth).json()
    assert second["saved"] is False and second["reading_id"] == first["reading_id"]

    hist = client.get("/climate/history", params=p, headers=auth).json()
    assert len(hist["readings"]) == 1 and hist["readings"][0]["planting_status"] == "SUITABLE"


def test_thunderstorm_and_heavy_rain(client, auth, farm, mock_weather):
    mock_weather["payload"] = forecast_payload(main="Thunderstorm", desc="thunderstorm")
    r = client.get("/climate/planting-advice", params={"farm_id": farm["farm_id"]}, headers=auth).json()
    assert r["planting_status"] == "CAUTION"


def test_weather_service_errors_surface_cleanly(client, auth, farm, monkeypatch):
    from app.services import weather

    def boom(city):
        raise weather.WeatherError("Could not connect to the weather service.")
    monkeypatch.setattr(weather, "fetch_forecast", boom)
    r = client.get("/climate/planting-advice", params={"farm_id": farm["farm_id"]}, headers=auth)
    assert r.status_code == 502 and "weather" in r.json()["detail"].lower()


def test_manual_assessment(client, auth, farm, db):
    r = client.post("/climate/assess", headers=auth, json={
        "farm_id": farm["farm_id"], "temperature": 29, "rainfall": 55, "humidity": 90})
    assert r.status_code == 200 and r.json()["planting_status"] == "NOT SUITABLE"
    saved_id = r.json()["reading_id"]
    assert db.get(ClimateReading, saved_id) is not None
    recent = client.get(
        "/climate/recent", params={"farm_id": farm["farm_id"]}, headers=auth
    )
    assert saved_id in {row["reading_id"] for row in recent.json()["readings"]}
    bad = client.post("/climate/assess", headers=auth, json={
        "farm_id": farm["farm_id"], "temperature": 29, "rainfall": 5, "humidity": 140})
    assert bad.status_code == 422


def test_recent_display_expires_without_deleting_historical_or_ml_readings(
    client, auth, farm, db
):
    now = utcnow()
    expired = ClimateReading(
        farm_id=farm["farm_id"], temperature=26, rainfall=2, humidity=75,
        created_at=now - timedelta(hours=25),
    )
    still_recent = ClimateReading(
        farm_id=farm["farm_id"], temperature=27, rainfall=3, humidity=80,
        created_at=now - timedelta(hours=23),
    )
    older_30_day = ClimateReading(
        farm_id=farm["farm_id"], temperature=25, rainfall=1, humidity=70,
        created_at=now - timedelta(days=2),
    )
    db.add_all([expired, still_recent, older_30_day])
    db.commit()
    expired_id = expired.reading_id
    recent_id = still_recent.reading_id

    recent = client.get(
        "/climate/recent", params={"farm_id": farm["farm_id"]}, headers=auth
    )
    assert recent.status_code == 200, recent.text
    recent_ids = {item["reading_id"] for item in recent.json()["readings"]}
    assert recent_id in recent_ids
    assert expired_id not in recent_ids

    history = client.get(
        "/climate/history",
        params={"farm_id": farm["farm_id"], "limit": 30},
        headers=auth,
    )
    assert history.status_code == 200, history.text
    assert expired_id in {item["reading_id"] for item in history.json()["readings"]}
    assert db.get(ClimateReading, expired_id) is not None

    features = ml.climate_features(
        db, farm["farm_id"], now - timedelta(days=30), now
    )
    assert features is not None
    assert features[1] == 3


def test_climate_features_use_available_days_and_daily_rainfall_totals(farm, db):
    now = utcnow()
    db.add_all([
        ClimateReading(farm_id=farm["farm_id"], temperature=26, rainfall=1,
                       humidity=70, created_at=now - timedelta(days=1, hours=2)),
        ClimateReading(farm_id=farm["farm_id"], temperature=28, rainfall=2,
                       humidity=101, created_at=now - timedelta(days=1, hours=1)),
        ClimateReading(farm_id=farm["farm_id"], temperature=61, rainfall=4,
                       humidity=74, created_at=now - timedelta(days=3)),
    ])
    db.commit()

    summary = ml.climate_feature_summary(
        db, farm["farm_id"], now - timedelta(days=30), now
    )
    assert summary is not None
    climate, readings, recorded_days, rainfall_days, first_observation, last_observation = summary
    assert climate == [27.0, 3.5, 72.0]
    assert readings == 3
    assert recorded_days == 2
    assert rainfall_days == 2
    assert first_observation <= last_observation


def test_yield_summary_uses_all_valid_records_in_observation_window(farm, db):
    now = utcnow()
    db.add_all([
        ClimateReading(
            farm_id=farm["farm_id"], temperature=20 + index,
            rainfall=index, humidity=50 + index,
            created_at=now - timedelta(days=12 - index),
        )
        for index in range(12)
    ])
    db.commit()

    summary = ml.climate_feature_summary(db, farm["farm_id"], now - timedelta(days=30), now)
    assert summary is not None
    climate, readings, recorded_days, rainfall_days, first, last = summary
    assert climate == [25.5, 5.5, 55.5]
    assert readings == recorded_days == rainfall_days == 12
    assert first < last


def test_yield_summary_accepts_available_valid_records(farm, db):
    now = utcnow()
    db.add_all([
        ClimateReading(farm_id=farm["farm_id"], temperature=25 + i,
                       rainfall=2, humidity=70 + i,
                       created_at=now - timedelta(days=i))
        for i in range(3)
    ])
    db.commit()

    summary = ml.climate_feature_summary(db, farm["farm_id"], now - timedelta(days=30), now)
    assert summary is not None
    assert summary[1:4] == (3, 3, 3)
    assert summary[0] == [26.0, 2.0, 71.0]


def test_yield_summary_aggregates_daily_rainfall_without_zero_filling(farm, db):
    now = utcnow()
    db.add_all([
        ClimateReading(farm_id=farm["farm_id"], temperature=26, rainfall=1,
                       humidity=70, created_at=now - timedelta(hours=2)),
        ClimateReading(farm_id=farm["farm_id"], temperature=27, rainfall=2,
                       humidity=72, created_at=now - timedelta(hours=1)),
        ClimateReading(farm_id=farm["farm_id"], temperature=28, rainfall=None,
                       humidity=74, created_at=now - timedelta(days=1)),
    ])
    db.commit()

    summary = ml.climate_feature_summary(db, farm["farm_id"], now - timedelta(days=30), now)
    assert summary is not None
    assert summary[0] == [27.0, 3.0, 72.0]
    assert summary[1:4] == (3, 2, 1)


@pytest.mark.parametrize("days", [3, 7, 15, 30])
def test_climate_lookback_uses_available_recorded_days(farm, db, days):
    now = utcnow()
    db.add_all([
        ClimateReading(farm_id=farm["farm_id"], temperature=25 + index / 10,
                       rainfall=1, humidity=70,
                       created_at=now - timedelta(days=index))
        for index in range(days)
    ])
    db.commit()

    summary = ml.climate_feature_summary(
        db, farm["farm_id"], now - timedelta(days=30), now
    )
    assert summary is not None
    assert summary[1] == days
    assert summary[2] == days
    assert summary[3] == days
    assert summary[0][1] == 1


def test_advice_uses_current_weather(client, auth, farm, mock_weather, monkeypatch):
    from app.services import weather

    monkeypatch.setattr(weather, "get_current_weather", lambda city: {
        "city": city, "weather_main": "Clear", "weather_condition": "clear sky",
        "temperature_celsius": 39.5, "humidity_percent": 60,
        "rainfall_mm": 0, "wind_speed_ms": 1.0, "observed_at": 0,
    })
    r = client.get("/climate/planting-advice", params={"farm_id": farm["farm_id"]}, headers=auth).json()
    assert r["current_temperature_c"] == 39.5
    assert r["planting_status"] == "NOT SUITABLE"
    assert r["based_on"] == "current weather"


def test_advice_falls_back_when_current_weather_fails(client, auth, farm, mock_weather, monkeypatch):
    from app.services import weather

    def boom(city):
        raise weather.WeatherError("down")
    monkeypatch.setattr(weather, "get_current_weather", boom)
    r = client.get("/climate/planting-advice", params={"farm_id": farm["farm_id"]}, headers=auth)
    assert r.status_code == 200 and r.json()["planting_status"] == "SUITABLE"
