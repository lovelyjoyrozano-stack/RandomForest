"""Random Forest yield model: build data, train, persist, predict.

Target:   harvested sacks per hectare.
Training target: rice harvested sacks per hectare.
Features: mean temperature, mean daily rainfall and mean humidity recorded for
          all valid saved readings in the 30 days before harvest.

Real training data comes from the app's own records (productivity_records joined
with the climate_readings the farmer has saved). A synthetic generator is
provided ONLY so the feature can be demonstrated before enough real records
exist; models trained from it are flagged `synthetic_demo` everywhere.
"""
from __future__ import annotations

import logging
import math
from collections import defaultdict
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from threading import Lock

import joblib
import numpy as np
from sklearn.ensemble import RandomForestRegressor
from sklearn.metrics import mean_absolute_error, r2_score
from sklearn.model_selection import TimeSeriesSplit
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..models import ClimateReading, Farm, ProductivityRecord

log = logging.getLogger(__name__)

FEATURES = ["avg_temperature", "avg_rainfall_mm", "avg_humidity"]
TARGET_CROP = "rice"
CLIMATE_LOOKBACK_DAYS = 30
MIN_READINGS_PER_RECORD = 3
SOURCE_REAL = "real"
SOURCE_SYNTHETIC = "synthetic_demo"
CLIMATE_FEATURE_VERSION = "daily_rain_totals_30d_v3"
YIELD_FEATURE_VERSION = "rice_30d_daily_rain_totals_v6"


class ModelError(Exception):
    def __init__(self, detail: str, status_code: int = 409):
        super().__init__(detail)
        self.detail = detail
        self.status_code = status_code


def _chronological_validation(factory, X: np.ndarray, y: np.ndarray) -> tuple[np.ndarray, np.ndarray, int]:
    """Evaluate on later harvest records using only earlier records for fitting."""
    folds = min(5, len(y) - 1)
    splitter = TimeSeriesSplit(n_splits=folds)
    actual, predicted = [], []
    for train_indices, test_indices in splitter.split(X):
        fold_model = factory()
        fold_model.fit(X[train_indices], y[train_indices])
        actual.extend(y[test_indices].tolist())
        predicted.extend(fold_model.predict(X[test_indices]).tolist())
    return np.asarray(actual, dtype=float), np.asarray(predicted, dtype=float), folds


# ------------------------------------------------------------------- data
def climate_feature_summary(
    db: Session, farm_id: int, start: datetime, end: datetime, *, min_readings: int = MIN_READINGS_PER_RECORD
) -> tuple[list[float], int, int, int, datetime, datetime] | None:
    """Return independent climate means, valid reading count, and recorded days.

    Rainfall is first summed per calendar day, then averaged over days that
    have valid rainfall observations. Days without readings are not zero-filled.
    """
    rows = db.execute(
        select(ClimateReading.reading_id, ClimateReading.temperature, ClimateReading.rainfall,
               ClimateReading.humidity, ClimateReading.created_at).where(
            ClimateReading.farm_id == farm_id,
            ClimateReading.created_at >= start,
            ClimateReading.created_at <= end,
        )
    ).all()
    # Legacy/manual rows may predate request validation. Exclude missing,
    # non-finite, or out-of-range values before computing model inputs.
    temperatures, humidities = [], []
    rain_by_day = defaultdict(float)
    valid_readings, recorded_days = set(), set()
    for reading_id, temperature, rainfall, humidity, created_at in rows:
        if created_at is None:
            continue
        row_valid = False
        if temperature is not None:
            value = float(temperature)
            if math.isfinite(value) and -20 <= value <= 60:
                temperatures.append(value)
                row_valid = True
        if rainfall is not None:
            value = float(rainfall)
            if math.isfinite(value) and 0 <= value <= 2000:
                rain_by_day[created_at.date()] += value
                row_valid = True
        if humidity is not None:
            value = float(humidity)
            if math.isfinite(value) and 0 <= value <= 100:
                humidities.append(value)
                row_valid = True
        if row_valid:
            valid_readings.add(reading_id)
            recorded_days.add(created_at.date())
    if (len(valid_readings) < min_readings or not temperatures
            or not rain_by_day or not humidities):
        return None
    observed_at = [created_at for reading_id, _t, _r, _h, created_at in rows
                   if reading_id in valid_readings and created_at is not None]
    return ([round(float(np.mean(temperatures)), 2),
             round(float(np.mean(list(rain_by_day.values()))), 2),
             round(float(np.mean(humidities)), 2)], len(valid_readings), len(recorded_days),
            len(rain_by_day), min(observed_at), max(observed_at))


def climate_features(
    db: Session, farm_id: int, start: datetime, end: datetime
) -> tuple[list[float], int] | None:
    """Backward-compatible climate means and contributing reading count."""
    summary = climate_feature_summary(db, farm_id, start, end)
    return (summary[0], summary[1]) if summary is not None else None


def build_training_data(db: Session) -> tuple[np.ndarray, np.ndarray]:
    rows = db.execute(
        select(ProductivityRecord, Farm.area_hectares)
        .join(Farm, Farm.farm_id == ProductivityRecord.farm_id)
        .where(Farm.area_hectares.is_not(None), Farm.area_hectares > 0,
               ProductivityRecord.harvested_sacks >= 0)
        .order_by(ProductivityRecord.harvest_date, ProductivityRecord.productivity_id)
    ).all()

    X, y = [], []
    for record, area in rows:
        if not record.crop_name or record.crop_name.strip().casefold() != TARGET_CROP:
            continue
        end = datetime.combine(record.harvest_date, datetime.max.time())
        start = end - timedelta(days=CLIMATE_LOOKBACK_DAYS)
        feats = climate_feature_summary(db, record.farm_id, start, end)
        if feats is None:
            continue
        X.append(feats[0])
        y.append(record.harvested_sacks / area)
    return np.array(X, dtype=float).reshape(-1, len(FEATURES)), np.array(y, dtype=float)


def build_duration_training_data(db: Session) -> tuple[np.ndarray, np.ndarray, list[str]]:
    """Use only records with farmer-entered planting and harvest dates."""
    rows = db.scalars(
        select(ProductivityRecord)
        .where(ProductivityRecord.planting_date.is_not(None),
               ProductivityRecord.harvested_sacks >= 0)
        .order_by(ProductivityRecord.harvest_date, ProductivityRecord.productivity_id)
    ).all()
    usable, y = [], []
    for record in rows:
        if not record.crop_name or not record.crop_name.strip():
            continue
        days = (record.harvest_date - record.planting_date).days
        if days <= 0:
            continue
        end = datetime.combine(record.harvest_date, datetime.max.time())
        start = end - timedelta(days=CLIMATE_LOOKBACK_DAYS)
        climate = climate_features(db, record.farm_id, start, end)
        if climate is None:
            continue
        usable.append((record, climate[0]))
        y.append(days)
    crops = sorted({r.crop_name.strip().casefold() for r, _ in usable})
    crop_index = {name: i for i, name in enumerate(crops)}
    X = []
    for record, climate in usable:
        crop_encoding = [0.0] * len(crops)
        crop_encoding[crop_index[record.crop_name.strip().casefold()]] = 1.0
        X.append([*crop_encoding, record.planting_date.timetuple().tm_yday, *climate])
    return np.asarray(X, dtype=float).reshape(-1, len(crops) + 4), np.asarray(y, dtype=float), crops


def train_duration(X: np.ndarray, y: np.ndarray, crops: list[str], min_samples: int = 10) -> dict:
    if len(y) < min_samples:
        raise ModelError(
            f"Not enough actual planting and harvest records to train harvest duration: "
            f"{len(y)} usable record(s), need at least {min_samples}. Each usable record "
            "needs a real planting date, a later actual harvest date, and at least "
            f"{MIN_READINGS_PER_RECORD} valid saved climate readings in the 30 days before harvest."
        )
    model = RandomForestRegressor(n_estimators=300, min_samples_leaf=2, max_features=1.0,
                                  oob_score=True, bootstrap=True, random_state=42, n_jobs=-1)
    actual, pred, folds = _chronological_validation(
        lambda: RandomForestRegressor(n_estimators=300, min_samples_leaf=2,
                                      max_features=1.0, oob_score=True,
                                      bootstrap=True, random_state=42, n_jobs=-1), X, y
    )
    model.fit(X, y)
    return {"model": model, "source": SOURCE_REAL, "n_samples": int(len(y)), "crops": crops,
            "feature_version": CLIMATE_FEATURE_VERSION,
            "model_name": "harvest_duration_random_forest",
            "target": "actual_days_from_planting_to_harvest",
            "features": ["crop_type_one_hot", "planting_day_of_year", *FEATURES],
            "trained_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "metrics": {"validation": "chronological_holdout", "cv_folds": folds,
                        "cv_mae_days": round(float(mean_absolute_error(actual, pred)), 2),
                        "cv_r2": round(float(r2_score(actual, pred)), 3),
                        "oob_r2": round(float(model.oob_score_), 3)}}


def predict_duration(bundle: dict, crop: str, planted: date, climate: list[float]) -> int:
    if bundle.get("feature_version") != CLIMATE_FEATURE_VERSION:
        raise ModelError(
            "The saved harvest-duration model uses an older rainfall aggregation. "
            "Retrain it from actual planting, harvest, and climate records first."
        )

    crops = bundle["crops"]
    key = crop.strip().casefold()

    if key not in crops:
        raise ModelError(
            "The harvest-duration model has no training records for this crop type."
        )

    crop_encoding = [0.0] * len(crops)
    crop_encoding[crops.index(key)] = 1.0

    x = np.array([
        [*crop_encoding, planted.timetuple().tm_yday, *climate]
    ], dtype=float)

    days = float(bundle["model"].predict(x)[0])

    if not np.isfinite(days) or days <= 0:
        raise ModelError(
            "The harvest-duration model returned an invalid duration."
        )

    return max(90, min(120, round(days)))

def synthetic_dataset(n: int = 500, seed: int = 42) -> tuple[np.ndarray, np.ndarray]:
    """Plausible-looking but INVENTED data for demos. Never use for decisions."""
    rng = np.random.default_rng(seed)
    temp = rng.normal(27.5, 2.0, n)
    rain = rng.gamma(2.0, 4.0, n)
    hum = np.clip(rng.normal(80, 6, n), 40, 100)
    per_ha = (
        85
        - 1.8 * (temp - 27) ** 2
        - 0.06 * (rain - 9) ** 2
        + 0.2 * (hum - 80)
        + rng.normal(0, 4, n)
    )
    return np.column_stack([temp, rain, hum]), np.clip(per_ha, 10, None)


# ---------------------------------------------------------------- training
def train(X: np.ndarray, y: np.ndarray, source: str, min_samples: int = 2) -> dict:
    n = len(y)
    if n < min_samples:
        raise ModelError(
            f"Not enough actual rice harvest records to train: {n} usable record(s), need at least {min_samples}. "
            "A record is usable when it is Rice, its farm has an area set, and it has at least "
            f"{MIN_READINGS_PER_RECORD} valid saved climate readings in the 30 days before harvest."
        )

    def make():
        return RandomForestRegressor(
            n_estimators=300, min_samples_leaf=2, max_features=1.0,
            oob_score=True, bootstrap=True, random_state=42, n_jobs=-1,
        )

    cv_actual, cv_pred, folds = _chronological_validation(make, X, y)
    model = make().fit(X, y)

    return {
        "model": model,
        "features": FEATURES,
        "feature_version": YIELD_FEATURE_VERSION,
        "model_name": "rice_crop_yield_random_forest" if source == SOURCE_REAL else "yield_random_forest_demo",
        "target": "rice_sacks_per_hectare" if source == SOURCE_REAL else "synthetic_demo_yield",
        "source": source,
        "n_samples": int(n),
        "trained_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "metrics": {
            "cv_folds": folds,
            "validation": "chronological_holdout",
            "cv_mae_sacks_per_ha": round(float(mean_absolute_error(cv_actual, cv_pred)), 3),
            "cv_r2": round(float(r2_score(cv_actual, cv_pred)), 3),
            "oob_r2": round(float(model.oob_score_), 3),
        },
        "feature_importance": {
            f: round(float(v), 4) for f, v in zip(FEATURES, model.feature_importances_)
        },
        "target_range": [round(float(y.min()), 2), round(float(y.max()), 2)],
    }


def save(bundle: dict, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    joblib.dump(bundle, tmp)
    tmp.replace(path)
    _cache.clear()


# ------------------------------------------------------------- loading/use
_cache: dict[str, tuple[float, dict]] = {}
_cache_lock = Lock()


def load(path: Path) -> dict:
    """Load the persisted bundle (reloaded automatically when the file changes).
    Only ever load files this application wrote itself: joblib uses pickle."""
    if not path.exists():
        raise ModelError(
            "No trained model is available yet. An administrator can train models "
            "from saved farm records using POST /predictions/train.",
            status_code=503,
        )
    mtime = path.stat().st_mtime
    with _cache_lock:
        hit = _cache.get(str(path))
        if hit and hit[0] == mtime:
            return hit[1]
        bundle = joblib.load(path)
        _cache[str(path)] = (mtime, bundle)
        return bundle


def public_info(bundle: dict) -> dict:
    if bundle.get("feature_version") == FARM_YIELD_FEATURE_VERSION:
        return {
            "source": bundle.get("source"),
            "n_samples": bundle.get("n_samples"),
            "trained_at": bundle.get("trained_at"),
            "metrics": bundle.get("metrics"),
            "features": bundle.get("features"),
            "target_range": bundle.get("target_range"),
            "model_type": "RandomForestRegressor",
            "model_name": bundle.get("model_name"),
            "model_version": bundle.get("feature_version"),
            "target": bundle.get("target"),
            "training_data_source": "actual_productivity_history",
            "training_status": "trained",
            "crop_types_supported": bundle.get("crop_types", []),
            "known_limitations": [
                "Predictions are limited to crop types represented in actual Productivity History.",
                "Prediction quality depends on the quantity and quality of saved harvest records.",
            ],
        }
    info = {k: bundle.get(k) for k in ("source", "n_samples", "trained_at", "metrics",
                                       "feature_importance", "features", "target_range")}
    info["model_type"] = "RandomForestRegressor"
    info["model_name"] = bundle.get("model_name", "rice_crop_yield_random_forest")
    info["model_version"] = bundle.get("feature_version", "legacy")
    info["target"] = bundle.get("target", "legacy_unknown_crop_sacks_per_hectare")
    info["training_data_source"] = (
        "synthetic_demo_data" if bundle.get("source") != SOURCE_REAL
        else "actual_productivity_records_and_saved_climate"
    )
    info["training_status"] = "trained"
    info["known_limitations"] = [
        "Inputs summarize actual saved climate observations in the selected historical window; they are not a weather forecast."
    ]
    info["feature_version"] = bundle.get("feature_version")
    if bundle.get("feature_version") != YIELD_FEATURE_VERSION:
        info["feature_compatibility_warning"] = (
            "This saved model predates the current rice-only, 30-day all-valid-readings feature definition. "
            "Retrain it from actual rice harvest and climate records for aligned inputs."
        )
    elif bundle.get("target") != "rice_sacks_per_hectare":
        info["feature_compatibility_warning"] = (
            "The saved model target is not verified as rice-only. Retrain it using actual rice harvest records."
        )
    if bundle["source"] != SOURCE_REAL:
        info["warning"] = (
            "This model was trained on SYNTHETIC demo data, not real rice harvests. "
            "Do not use its numbers for real decisions."
        )
    return info


def public_duration_info(bundle: dict) -> dict:
    info = {
        "status": "trained",
        "model_type": "RandomForestRegressor",
        "model_name": bundle.get("model_name", "harvest_duration_random_forest"),
        "model_version": bundle.get("feature_version", "legacy"),
        "source": bundle.get("source"),
        "training_data_source": "actual_productivity_records_and_saved_climate",
        "training_status": "trained",
        "n_samples": bundle.get("n_samples"),
        "trained_at": bundle.get("trained_at"),
        "features": bundle.get("features", ["crop_type_one_hot", "planting_day_of_year", *FEATURES]),
        "target": bundle.get("target", "actual_days_from_planting_to_harvest"),
        "metrics": bundle.get("metrics"),
        "crop_types_supported": bundle.get("crops", []),
        "known_limitations": [
            "Training uses actual planting and harvest records with valid saved climate readings; predictions are limited to crop types represented in training data."
        ],
    }
    if bundle.get("feature_version") != CLIMATE_FEATURE_VERSION:
        info["known_limitation"] = "This saved model predates current 30-day daily-rainfall features and must be retrained."
    return info


def predict(bundle: dict, climate: list[float]) -> dict:
    model: RandomForestRegressor = bundle["model"]
    x = np.array([climate], dtype=float)
    per_tree = np.array([t.predict(x)[0] for t in model.estimators_])
    return {
        "sacks_per_hectare": round(float(per_tree.mean()), 2),
        "range_low": round(float(np.percentile(per_tree, 10)), 2),
        "range_high": round(float(np.percentile(per_tree, 90)), 2),
    }


# ---------------------------------------------------------------- farm-input yield model (current CropWise workflow)
FARM_YIELD_FEATURE_VERSION = "farm_crop_area_planting_date_v1"
FARM_YIELD_MIN_SAMPLES = 5


def _farm_feature_row(crop: str, area_hectares: float, planting_date: date,
                      crop_types: list[str]) -> list[float]:
    key = crop.strip().casefold()
    if key not in crop_types:
        raise ModelError(
            f"The training records do not contain harvest examples for {crop}. "
            "Add actual Productivity History records for this crop, then train again."
        )
    crop_values = [1.0 if item == key else 0.0 for item in crop_types]
    day = planting_date.timetuple().tm_yday
    angle = 2.0 * math.pi * day / 366.0
    return [*crop_values, float(area_hectares), math.sin(angle), math.cos(angle)]


def build_farm_training_data(db: Session):
    """Build training rows from actual Productivity History and linked farm data."""
    rows = db.execute(
        select(ProductivityRecord, Farm.area_hectares, Farm.planting_date, Farm.crop_type)
        .join(Farm, Farm.farm_id == ProductivityRecord.farm_id)
        .where(
            Farm.area_hectares.is_not(None),
            Farm.area_hectares > 0,
            ProductivityRecord.harvested_sacks > 0,
        )
        .order_by(ProductivityRecord.harvest_date, ProductivityRecord.productivity_id)
    ).all()

    usable = []
    for record, area, farm_planting_date, farm_crop in rows:
        crop = (record.crop_name or farm_crop or "").strip().casefold()
        planted = record.planting_date or farm_planting_date
        if not crop or planted is None:
            continue
        if record.harvest_date <= planted:
            continue
        per_hectare = float(record.harvested_sacks) / float(area)
        if not math.isfinite(per_hectare) or per_hectare <= 0:
            continue
        usable.append((crop, float(area), planted, per_hectare))

    crop_types = sorted({row[0] for row in usable})
    X = [
        _farm_feature_row(crop, area, planted, crop_types)
        for crop, area, planted, _target in usable
    ]
    y = [target for _crop, _area, _planted, target in usable]
    return np.asarray(X, dtype=float), np.asarray(y, dtype=float), crop_types


def train_farm_yield_model(db: Session, min_samples: int = FARM_YIELD_MIN_SAMPLES) -> dict:
    X, y, crop_types = build_farm_training_data(db)
    if len(y) < min_samples:
        raise ModelError(
            f"Only {len(y)} usable actual harvest record(s) were found; "
            f"at least {min_samples} are needed to train the Random Forest model. "
            "Each record needs a crop type, positive farm area, planting date, "
            "and actual harvested sacks in Productivity History."
        )
    model = RandomForestRegressor(
        n_estimators=300,
        min_samples_leaf=1,
        max_features=1.0,
        bootstrap=True,
        oob_score=True,
        random_state=42,
        n_jobs=-1,
    )
    model.fit(X, y)
    return {
        "model": model,
        "source": SOURCE_REAL,
        "n_samples": int(len(y)),
        "crop_types": crop_types,
        "feature_version": FARM_YIELD_FEATURE_VERSION,
        "model_name": "cropwise_farm_input_yield_random_forest",
        "target": "harvested_sacks_per_hectare",
        "features": ["crop_type_one_hot", "farm_area_hectares",
                     "planting_day_of_year_sin", "planting_day_of_year_cos"],
        "trained_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "metrics": {
            "oob_r2": (
                round(float(model.oob_score_), 3)
                if len(y) > 1 and np.isfinite(model.oob_score_)
                else None
            ),
        },
        "target_range": [round(float(y.min()), 2), round(float(y.max()), 2)],
    }


def predict_farm_yield(bundle: dict, crop: str, area_hectares: float,
                       planting_date: date) -> dict:
    if (bundle.get("feature_version") != FARM_YIELD_FEATURE_VERSION
            or bundle.get("target") != "harvested_sacks_per_hectare"):
        raise ModelError(
            "The saved model is not compatible with the current farm-input yield prediction. "
            "Train it again using actual Productivity History records."
        )
    crop_types = bundle.get("crop_types") or []
    x = np.asarray([_farm_feature_row(
        crop, area_hectares, planting_date, crop_types
    )], dtype=float)
    model: RandomForestRegressor = bundle["model"]
    tree_values = np.asarray(
        [tree.predict(x)[0] for tree in model.estimators_], dtype=float
    )
    per_hectare = max(0.0, float(tree_values.mean()))
    return {
        "sacks_per_hectare": round(per_hectare, 2),
        "range_low": round(max(0.0, float(np.percentile(tree_values, 10))), 2),
        "range_high": round(max(0.0, float(np.percentile(tree_values, 90))), 2),
    }
