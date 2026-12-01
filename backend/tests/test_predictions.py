from datetime import timedelta

import numpy as np
import pytest

from app.models import ClimateReading, Farm, ProductivityRecord, User, utcnow
from app.security import hash_password
from app.services import ml
from conftest import register_and_login


def make_admin(client, db):
    db.add(User(full_name="Admin", username="admin", password=hash_password("admin-pass-1"), role="Admin"))
    db.commit()
    r = client.post("/login", json={"username": "admin", "password": "admin-pass-1"})
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


def add_readings(db, farm_id, n=5, days_ago=2, temp=27.0, rain=8.0, hum=80.0):
    for i in range(n):
        db.add(ClimateReading(farm_id=farm_id, temperature=temp, rainfall=rain, humidity=hum,
                              created_at=utcnow() - timedelta(days=days_ago, hours=i)))
    db.commit()


def add_historical_harvests(db, farm_id, n=14):
    rng = np.random.default_rng(1)
    for i in range(n):
        harvest = utcnow().date() - timedelta(days=400 + i * 365)
        planting = harvest - timedelta(days=120)
        temp = 25 + i * 0.4
        for hour in range(4):
            db.add(ClimateReading(
                farm_id=farm_id, temperature=temp, rainfall=2, humidity=80,
                created_at=utcnow() - timedelta(days=400 + i * 365 + 10, hours=hour),
            ))
        per_ha = 90 - 2 * (temp - 27) ** 2 + rng.normal(0, 1)
        db.add(ProductivityRecord(
            farm_id=farm_id, crop_name="Rice", harvested_sacks=int(per_ha * 2),
            sold_sacks=10, price_per_sack=1000, production_cost=1000,
            planting_date=planting, harvest_date=harvest,
        ))
    db.commit()


def test_synthetic_model_is_learnable_and_flagged():
    X, y = ml.synthetic_dataset(400)
    bundle = ml.train(X, y, ml.SOURCE_SYNTHETIC, min_samples=1)
    assert bundle["metrics"]["cv_r2"] > 0.6
    assert "warning" in ml.public_info(bundle)
    # Optimal conditions beat hot/dry-stress conditions.
    good = ml.predict(bundle, [27, 9, 80])["sacks_per_hectare"]
    bad = ml.predict(bundle, [34, 30, 60])["sacks_per_hectare"]
    assert good > bad


def test_train_refuses_tiny_datasets():
    with pytest.raises(ml.ModelError):
        ml.train(np.ones((3, 3)), np.ones(3), ml.SOURCE_REAL, min_samples=10)


def test_synthetic_model_is_rejected_for_decision_predictions(client, auth, farm, db):
    add_readings(db, farm["farm_id"])
    r = client.get("/predictions/yield", params={"farm_id": farm["farm_id"]}, headers=auth)
    assert r.status_code == 404  # no saved prediction yet

    admin = make_admin(client, db)
    t = client.post("/predictions/train", json={"source": "synthetic"}, headers=admin)
    assert t.status_code == 200 and t.json()["model"]["source"] == "synthetic_demo"

    r = client.post("/predictions/yield", json={"farm_id": farm["farm_id"]}, headers=auth)
    assert r.status_code == 409 and "synthetic" in r.json()["detail"].lower()


def test_predict_requires_saved_climate_and_rejects_manual_overrides(client, auth, farm, db):
    add_historical_harvests(db, farm["farm_id"])
    admin = make_admin(client, db)
    trained = client.post("/predictions/train", json={"source": "real"}, headers=admin)
    assert trained.status_code == 200 and trained.json()["yield_model"]["status"] == "trained"

    no_data = client.post("/predictions/yield", json={"farm_id": farm["farm_id"]}, headers=auth)
    assert no_data.status_code == 409 and "30-day maximum" in no_data.json()["detail"]

    add_readings(db, farm["farm_id"])
    manual = client.post("/predictions/yield?temperature=27&rainfall=9&humidity=80",
                         json={"farm_id": farm["farm_id"]}, headers=auth)
    assert manual.status_code == 400 and "saved climate readings" in manual.json()["detail"]


def test_predict_needs_farm_area(client, auth, db):
    f = client.post("/farms", json={"farm_name": "NoArea", "location": "X"}, headers=auth).json()["farm"]
    assert client.post("/predictions/yield", json={"farm_id": f["farm_id"]}, headers=auth).status_code == 400


def test_train_endpoint_is_admin_only(client, auth):
    assert client.post("/predictions/train", json={"source": "synthetic"}, headers=auth).status_code == 403


def test_real_training_from_database_records(client, auth, farm, db):
    fid = farm["farm_id"]  # 2 ha
    add_historical_harvests(db, fid)
    non_rice_harvest = utcnow().date() - timedelta(days=60)
    db.add_all([
        ClimateReading(farm_id=fid, temperature=24, rainfall=1, humidity=75,
                       created_at=utcnow() - timedelta(days=65)),
        ProductivityRecord(farm_id=fid, crop_name="Corn", harvested_sacks=10000,
                           sold_sacks=10, price_per_sack=1000,
                           production_cost=1000, harvest_date=non_rice_harvest),
    ])
    db.commit()

    X, y = ml.build_training_data(db)
    assert len(y) == 14 and X.shape == (14, 3)

    admin = make_admin(client, db)
    r = client.post("/predictions/train", json={"source": "real"}, headers=admin)
    assert r.status_code == 200, r.text
    info = r.json()["model"]
    assert info["source"] == "real" and "warning" not in info and info["n_samples"] == 14
    assert info["target"] == "rice_sacks_per_hectare"
    assert r.json()["harvest_duration_model"]["training_status"] == "trained"
    assert r.json()["harvest_duration_model"]["metrics"]["cv_mae_days"] == 0
    add_readings(db, fid)
    prediction = client.post("/predictions/yield?price_per_sack=1200&production_cost=40000",
                             json={"farm_id": fid}, headers=auth)
    assert prediction.status_code == 200, prediction.text
    result = prediction.json()
    assert result["readings_used"] == 5 and result["recorded_days_used"] == 1
    assert result["climate_inputs"] == {
        "avg_temperature": 27.0,
        "avg_rainfall_mm": 40.0,
        "avg_humidity": 80.0,
    }
    low, high = result["range_total_sacks"]
    assert low <= result["predicted_total_sacks"] <= high
    assert result["predicted_total_sacks"] == pytest.approx(result["predicted_sacks_per_hectare"] * 2.0, abs=0.1)
    saved = client.get("/predictions/yield", params={"farm_id": fid}, headers=auth)
    assert saved.status_code == 200
    assert saved.json()["range_total_sacks"] == result["range_total_sacks"]


def test_prediction_rejects_non_rice_farms(client, auth, db):
    farm_response = client.post("/farms", json={
        "farm_name": "Corn Farm", "location": "X", "crop_type": "Corn",
        "area_hectares": 2,
    }, headers=auth)
    assert farm_response.status_code == 201, farm_response.text
    response = client.post("/predictions/yield",
                          json={"farm_id": farm_response.json()["farm"]["farm_id"]}, headers=auth)
    assert response.status_code == 409 and "Rice only" in response.json()["detail"]
