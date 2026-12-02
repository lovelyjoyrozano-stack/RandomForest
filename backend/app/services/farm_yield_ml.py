
"""Shared farm-based Random Forest Regression for CropWise.

Inputs:
- Registered farm crop type
- Farm area in hectares
- Required planting date

Target:
- Actual harvested sacks per hectare from all users' Productivity History.

Only real harvest records are used. No synthetic training data.
The model can be rebuilt from PostgreSQL whenever its local file is
missing or no longer matches the current harvest records.
"""

from __future__ import annotations

import hashlib
import json
import math
import os
import tempfile
import threading
from datetime import date
from pathlib import Path
from typing import Any

import joblib
import numpy as np
from sklearn.ensemble import RandomForestRegressor
from sklearn.feature_extraction import DictVectorizer
from sklearn.pipeline import Pipeline
from sqlalchemy.orm import Session

from ..models import Farm, ProductivityRecord


MODEL_VERSION = "farm_yield_random_forest_v1"
MIN_TRAINING_RECORDS = 5
MODEL_NAME = "Random Forest Regression"
TARGET_NAME = "harvested_sacks_per_hectare"

# Prevent simultaneous training in the same application process.
_TRAINING_LOCK = threading.RLock()


def _feature_row(
    crop_type: str,
    area_hectares: float,
    planting_date: date,
) -> dict[str, Any]:
    """Convert registered farm details into model features."""

    crop = str(crop_type or "").strip().lower()

    if not crop:
        raise ValueError("Crop type is required.")

    try:
        area = float(area_hectares)
    except (TypeError, ValueError):
        raise ValueError("Farm area must be a valid number.")

    if not math.isfinite(area) or area <= 0:
        raise ValueError("Farm area must be greater than zero.")

    if not isinstance(planting_date, date):
        raise ValueError("A valid planting date is required.")

    day_of_year = planting_date.timetuple().tm_yday
    angle = 2 * math.pi * day_of_year / 365.25

    return {
        "crop_type": crop,
        "area_hectares": area,
        "planting_day_sin": math.sin(angle),
        "planting_day_cos": math.cos(angle),
    }


def build_farm_training_data(
    db: Session,
) -> tuple[list[dict[str, Any]], np.ndarray, int]:
    """Build training data from actual saved harvest records."""

    records = (
        db.query(ProductivityRecord, Farm)
        .join(Farm, ProductivityRecord.farm_id == Farm.farm_id)
        .order_by(
            ProductivityRecord.harvest_date.asc(),
            ProductivityRecord.farm_id.asc(),
        )
        .all()
    )

    features: list[dict[str, Any]] = []
    targets: list[float] = []

    for record, farm in records:
        try:
            area = float(farm.area_hectares)
            harvested_sacks = float(record.harvested_sacks)
        except (TypeError, ValueError):
            continue

        if not math.isfinite(area) or area <= 0:
            continue

        if not math.isfinite(harvested_sacks) or harvested_sacks <= 0:
            continue

        crop = (
            str(record.crop_name or "").strip()
            or str(farm.crop_type or "").strip()
        )

        planting_date = record.planting_date
        harvest_date = record.harvest_date

        if not crop or planting_date is None or harvest_date is None:
            continue

        if harvest_date <= planting_date:
            continue

        yield_per_hectare = harvested_sacks / area

        if not math.isfinite(yield_per_hectare) or yield_per_hectare <= 0:
            continue

        try:
            row = _feature_row(
                crop_type=crop,
                area_hectares=area,
                planting_date=planting_date,
            )
        except (TypeError, ValueError):
            continue

        features.append(row)
        targets.append(yield_per_hectare)

    return features, np.asarray(targets, dtype=float), len(targets)


def _training_data_signature(
    features: list[dict[str, Any]],
    targets: np.ndarray,
) -> str:
    """Create a stable fingerprint of the current actual training data."""

    rows = [
        {
            "features": feature,
            "target": float(target),
        }
        for feature, target in zip(features, targets)
    ]

    # Sorting makes the signature independent of database row ordering.
    rows.sort(
        key=lambda item: json.dumps(
            item,
            sort_keys=True,
            separators=(",", ":"),
        )
    )

    serialized = json.dumps(
        rows,
        sort_keys=True,
        separators=(",", ":"),
        allow_nan=False,
    ).encode("utf-8")

    return hashlib.sha256(serialized).hexdigest()


def _train_from_data(
    features: list[dict[str, Any]],
    targets: np.ndarray,
    min_samples: int,
    signature: str,
) -> dict[str, Any]:
    """Train a model from already-validated actual harvest data."""

    used_records = len(targets)

    if used_records < min_samples:
        raise ValueError(
            "Not enough actual harvest records to train the model. "
            f"At least {min_samples} valid records are required, "
            f"but only {used_records} were found."
        )

    pipeline = Pipeline(
        steps=[
            ("vectorizer", DictVectorizer(sparse=False)),
            (
                "random_forest",
                RandomForestRegressor(
                    n_estimators=300,
                    random_state=42,
                    min_samples_leaf=1,
                    n_jobs=-1,
                ),
            ),
        ]
    )

    pipeline.fit(features, targets)

    crop_types = sorted(
        {str(row["crop_type"]) for row in features}
    )

    return {
        "model": pipeline,
        "metadata": {
            "model_name": MODEL_NAME,
            "model_version": MODEL_VERSION,
            "target": TARGET_NAME,
            "source": "real_productivity_history",
            "training_records": used_records,
            "minimum_training_records": min_samples,
            "crop_types": crop_types,
            "target_min": float(np.min(targets)),
            "target_max": float(np.max(targets)),
            "training_data_signature": signature,
        },
    }


def train_farm_yield_model(
    db: Session,
    min_samples: int = MIN_TRAINING_RECORDS,
) -> dict[str, Any]:
    """Train using actual saved harvest records only."""

    required_records = max(MIN_TRAINING_RECORDS, int(min_samples))

    features, targets, used_records = build_farm_training_data(db)

    if used_records < required_records:
        raise ValueError(
            "Not enough actual harvest records to train the model. "
            f"At least {required_records} valid records are required, "
            f"but only {used_records} were found."
        )

    signature = _training_data_signature(features, targets)

    return _train_from_data(
        features=features,
        targets=targets,
        min_samples=required_records,
        signature=signature,
    )


def save_farm_yield_model(
    bundle: dict[str, Any],
    model_path: str | Path,
) -> None:
    """Save the trained model safely using an atomic file replacement."""

    destination = Path(model_path)
    destination.parent.mkdir(parents=True, exist_ok=True)

    temp_path = None

    try:
        with tempfile.NamedTemporaryFile(
            mode="wb",
            suffix=".joblib",
            prefix="farm_yield_",
            dir=str(destination.parent),
            delete=False,
        ) as temp_file:
            temp_path = temp_file.name

        joblib.dump(bundle, temp_path)
        os.replace(temp_path, destination)

    finally:
        if temp_path and os.path.exists(temp_path):
            os.remove(temp_path)


def load_farm_yield_model(
    model_path: str | Path,
) -> dict[str, Any]:
    """Load and validate the saved shared model."""

    path = Path(model_path)

    if not path.exists():
        raise FileNotFoundError("The trained farm yield model is not available.")

    bundle = joblib.load(path)

    if not isinstance(bundle, dict):
        raise ValueError("The saved farm yield model is invalid.")

    metadata = bundle.get("metadata")

    if not isinstance(metadata, dict):
        raise ValueError("The saved farm yield model has invalid metadata.")

    if metadata.get("model_version") != MODEL_VERSION:
        raise ValueError("The saved farm yield model version is outdated.")

    if "model" not in bundle:
        raise ValueError("The saved farm yield model is incomplete.")

    return bundle


def get_or_train_farm_yield_model(
    db: Session,
    model_path: str | Path,
    min_samples: int = MIN_TRAINING_RECORDS,
) -> dict[str, Any]:
    """Return the current shared model or rebuild it from PostgreSQL.

    This checks the current actual harvest records before serving a model.
    A missing, invalid, or outdated model file is rebuilt automatically.
    """

    required_records = max(MIN_TRAINING_RECORDS, int(min_samples))
    path = Path(model_path)

    with _TRAINING_LOCK:
        features, targets, used_records = build_farm_training_data(db)

        if used_records < required_records:
            # Never keep serving an old model after valid records fall
            # below the required minimum.
            try:
                path.unlink(missing_ok=True)
            except OSError:
                pass

            raise ValueError(
                "Crop yield prediction is not available yet. "
                f"At least {required_records} valid actual harvest records "
                f"are required across all users. "
                f"Current valid records: {used_records}."
            )

        current_signature = _training_data_signature(features, targets)

        # Reuse the saved model only when it matches the current DB data.
        try:
            bundle = load_farm_yield_model(path)
            metadata = bundle["metadata"]

            if (
                metadata.get("training_data_signature")
                == current_signature
                and int(metadata.get("training_records", 0))
                == used_records
            ):
                return bundle

        except (FileNotFoundError, ValueError, OSError, EOFError):
            # Missing or invalid file: rebuild from PostgreSQL below.
            pass

        bundle = _train_from_data(
            features=features,
            targets=targets,
            min_samples=required_records,
            signature=current_signature,
        )

        save_farm_yield_model(bundle, path)

        return bundle


def predict_farm_yield(
    bundle: dict[str, Any],
    crop_type: str,
    area_hectares: float,
    planting_date: date,
) -> dict[str, Any]:
    """Predict sacks per hectare and estimated total sacks."""

    metadata = bundle["metadata"]
    supported_crops = metadata.get("crop_types", [])

    crop = str(crop_type or "").strip().lower()

    if crop not in supported_crops:
        raise ValueError(
            f"The model has no actual training records for "
            f"the crop '{crop_type}'. Supported crops: "
            f"{', '.join(supported_crops)}."
        )

    row = _feature_row(
        crop_type=crop_type,
        area_hectares=area_hectares,
        planting_date=planting_date,
    )

    model = bundle["model"]

    predicted_per_hectare = float(model.predict([row])[0])

    if not math.isfinite(predicted_per_hectare):
        raise ValueError("The model returned an invalid yield prediction.")

    predicted_per_hectare = max(0.0, predicted_per_hectare)
    area = float(area_hectares)
    predicted_total = predicted_per_hectare * area

    vectorizer = model.named_steps["vectorizer"]
    forest = model.named_steps["random_forest"]
    transformed = vectorizer.transform([row])

    tree_predictions = np.asarray(
        [
            tree.predict(transformed)[0]
            for tree in forest.estimators_
        ],
        dtype=float,
    )

    low_per_hectare = max(
        0.0,
        float(np.percentile(tree_predictions, 10)),
    )
    high_per_hectare = max(
        low_per_hectare,
        float(np.percentile(tree_predictions, 90)),
    )

    return {
        "predicted_sacks_per_hectare": predicted_per_hectare,
        "predicted_total_sacks": predicted_total,
        "range_low_total_sacks": low_per_hectare * area,
        "range_high_total_sacks": high_per_hectare * area,
        "model_version": metadata["model_version"],
        "training_records": metadata["training_records"],
        "model_source": metadata["source"],
    }


def public_farm_yield_info(
    bundle: dict[str, Any],
) -> dict[str, Any]:
    """Return model information safe for the API response."""

    metadata = bundle["metadata"]

    return {
        "model_name": metadata["model_name"],
        "model_version": metadata["model_version"],
        "target": metadata["target"],
        "source": metadata["source"],
        "training_records": metadata["training_records"],
        "minimum_training_records": metadata["minimum_training_records"],
        "crop_types": metadata["crop_types"],
        "target_min": metadata["target_min"],
        "target_max": metadata["target_max"],
    }
