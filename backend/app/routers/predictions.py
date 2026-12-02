
"""Shared farm-based Random Forest crop yield prediction endpoints."""

from datetime import date

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy import delete
from sqlalchemy.orm import Session

from ..config import get_settings
from ..database import get_db
from ..deps import get_owned_farm
from ..models import (
    Farm,
    User,
    YieldPredictionHistory,
    utc_isoformat,
)
from ..security import get_current_user
from ..services import farm_yield_ml


router = APIRouter(
    prefix="/predictions",
    tags=["Yield prediction (Random Forest)"],
)


class YieldPredictionIn(BaseModel):
    farm_id: int = Field(gt=0)


def _get_shared_model(db: Session):
    """Get the shared model or rebuild it from PostgreSQL."""

    settings = get_settings()

    try:
        return farm_yield_ml.get_or_train_farm_yield_model(
            db=db,
            model_path=settings.model_path,
            min_samples=5,
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=503,
            detail=str(exc),
        )
    except Exception:
        raise HTTPException(
            status_code=503,
            detail=(
                "The shared CropWise yield model could not be loaded "
                "or rebuilt. Please try again later."
            ),
        )


def _prediction_out(record: YieldPredictionHistory) -> dict:
    """Serialize a saved prediction."""

    return {
        "prediction_id": record.prediction_id,
        "farm_id": record.farm_id,
        "crop_type": record.crop_type,
        "planting_date": (
            record.planting_date.isoformat()
            if record.planting_date
            else None
        ),
        "area_hectares": record.area_hectares,
        "predicted_sacks_per_hectare": (
            record.predicted_sacks_per_hectare
        ),
        "predicted_total_sacks": record.predicted_total_sacks,
        "range_total_sacks": (
            [
                record.range_low_total_sacks,
                record.range_high_total_sacks,
            ]
            if (
                record.range_low_total_sacks is not None
                and record.range_high_total_sacks is not None
            )
            else None
        ),
        "yield_model": {
            "model_name": "Random Forest Regression",
            "model_version": record.yield_model_version,
            "training_data_source": record.yield_model_source,
            "training_records": record.yield_model_training_records,
        },
        "created_at": utc_isoformat(record.created_at),
    }


def _legacy_date(value):
    """Serialize an optional legacy date field safely."""

    return value.isoformat() if isinstance(value, date) else None


@router.get("/model")
def get_model_info(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Return information about the shared model."""

    bundle = _get_shared_model(db)

    return farm_yield_ml.public_farm_yield_info(bundle)


@router.post("/train")
def train_model(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Authenticated manual refresh; normal training is automatic."""

    bundle = _get_shared_model(db)

    return {
        "message": "The shared Random Forest yield model is up to date.",
        **farm_yield_ml.public_farm_yield_info(bundle),
    }


@router.get("/yield")
def get_saved_yield_prediction(
    farm_id: int = Query(..., gt=0),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    """Return the latest saved prediction for the user's farm."""

    farm = get_owned_farm(farm_id, db, user)

    # Check the shared model first so a missing or outdated model
    # can be rebuilt from the actual harvest records.
    bundle = _get_shared_model(db)
    current_metadata = bundle["metadata"]

    record = (
        db.query(YieldPredictionHistory)
        .filter(
            YieldPredictionHistory.user_id == user.user_id,
            YieldPredictionHistory.farm_id == farm.farm_id,
        )
        .order_by(
            YieldPredictionHistory.created_at.desc(),
            YieldPredictionHistory.prediction_id.desc(),
        )
        .first()
    )

    if (
        record is None
        or record.yield_model_version != farm_yield_ml.MODEL_VERSION
        or record.yield_model_training_records
        != current_metadata.get("training_records")
    ):
        raise HTTPException(
            status_code=404,
            detail=(
                "No current farm-input yield prediction exists for this farm. "
                "Please create a new prediction."
            ),
        )

    return _prediction_out(record)


@router.post("/yield")
def create_yield_prediction(
    payload: YieldPredictionIn,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Predict sacks per hectare using registered farm information."""

    farm = get_owned_farm(
        payload.farm_id,
        db,
        current_user,
    )

    if farm.area_hectares is None or float(farm.area_hectares) <= 0:
        raise HTTPException(
            status_code=400,
            detail="Please provide a valid farm area.",
        )

    if farm.planting_date is None:
        raise HTTPException(
            status_code=400,
            detail="Please provide the farm planting date.",
        )

    # All users use the same model trained from actual harvest records.
    bundle = _get_shared_model(db)

    try:
        result = farm_yield_ml.predict_farm_yield(
            bundle=bundle,
            crop_type=farm.crop_type,
            area_hectares=float(farm.area_hectares),
            planting_date=farm.planting_date,
        )
    except ValueError as exc:
        raise HTTPException(
            status_code=400,
            detail=str(exc),
        )

    prediction = YieldPredictionHistory(
        user_id=current_user.user_id,
        farm_id=farm.farm_id,
        crop_type=farm.crop_type,
        area_hectares=float(farm.area_hectares),

        # This model does not use climate inputs.
        temperature=None,
        rainfall=None,
        humidity=None,

        predicted_sacks_per_hectare=(
            result["predicted_sacks_per_hectare"]
        ),
        predicted_total_sacks=result["predicted_total_sacks"],
        range_low_total_sacks=result["range_low_total_sacks"],
        range_high_total_sacks=result["range_high_total_sacks"],

        yield_model_version=result["model_version"],
        yield_model_training_records=result["training_records"],
        yield_model_source=result["model_source"],

        planting_date=farm.planting_date,
    )

    db.add(prediction)

    try:
        db.commit()
        db.refresh(prediction)
    except Exception:
        db.rollback()
        raise

    return {
        "prediction_id": prediction.prediction_id,
        "farm_id": farm.farm_id,
        "crop_type": farm.crop_type,
        "planting_date": farm.planting_date.isoformat(),
        "area_hectares": float(farm.area_hectares),
        "predicted_sacks_per_hectare": (
            result["predicted_sacks_per_hectare"]
        ),
        "predicted_total_sacks": result["predicted_total_sacks"],
        "range_low_total_sacks": result["range_low_total_sacks"],
        "range_high_total_sacks": result["range_high_total_sacks"],
        "model_version": result["model_version"],
        "training_records": result["training_records"],
        "model_source": result["model_source"],
        "created_at": utc_isoformat(prediction.created_at),
    }


@router.get("/history")
def get_yield_history(
    farm_id: int | None = Query(None, gt=0),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    """Return existing yield prediction history."""

    query = db.query(
        YieldPredictionHistory
    ).filter(
        YieldPredictionHistory.user_id == user.user_id
    )

    if farm_id is not None:
        query = query.filter(
            YieldPredictionHistory.farm_id == farm_id
        )

    records = query.order_by(
        YieldPredictionHistory.created_at.desc()
    ).all()

    results = []

    for record in records:
        farm = db.get(Farm, record.farm_id)

        # Legacy fields are read only when they still exist in the ORM.
        # They are not inputs or outputs of the new yield model.
        results.append(
            {
                "prediction_id": record.prediction_id,
                "farm_id": record.farm_id,
                "farm_name": farm.farm_name if farm else None,
                "farm_location": farm.location if farm else None,
                "crop_type": record.crop_type,
                "area_hectares": record.area_hectares,

                "temperature": getattr(record, "temperature", None),
                "rainfall": getattr(record, "rainfall", None),
                "humidity": getattr(record, "humidity", None),
                "readings_used": getattr(record, "readings_used", None),
                "recorded_days_used": getattr(
                    record, "climate_days_used", None
                ),
                "rainfall_days_used": getattr(
                    record, "rainfall_days_used", None
                ),

                "climate_observation_period": (
                    {
                        "start": utc_isoformat(
                            record.climate_observation_start
                        ),
                        "end": utc_isoformat(
                            record.climate_observation_end
                        ),
                    }
                    if (
                        getattr(
                            record, "climate_observation_start", None
                        )
                        and getattr(
                            record, "climate_observation_end", None
                        )
                    )
                    else None
                ),

                "predicted_sacks_per_hectare": (
                    record.predicted_sacks_per_hectare
                ),
                "predicted_total_sacks": record.predicted_total_sacks,

                "range_total_sacks": (
                    [
                        record.range_low_total_sacks,
                        record.range_high_total_sacks,
                    ]
                    if (
                        record.range_low_total_sacks is not None
                        and record.range_high_total_sacks is not None
                    )
                    else None
                ),

                "range_limitation": (
                    None
                    if (
                        record.range_low_total_sacks is not None
                        and record.range_high_total_sacks is not None
                    )
                    else "Range was not saved with this older prediction."
                ),

                "yield_model_version": record.yield_model_version,
                "yield_model_training_records": (
                    record.yield_model_training_records
                ),
                "yield_model_source": record.yield_model_source,

                # Retain old history values when available.
                "harvest_duration_status": getattr(
                    record, "harvest_duration_status", None
                ),
                "harvest_duration_model_version": getattr(
                    record, "harvest_duration_model_version", None
                ),
                "harvest_duration_training_records": getattr(
                    record, "harvest_duration_training_records", None
                ),
                "next_season_climate_basis": getattr(
                    record, "next_season_climate_basis", None
                ),
                "next_climate_source_harvest_date": _legacy_date(
                    getattr(
                        record, "next_climate_source_harvest_date", None
                    )
                ),
                "next_planting_basis": getattr(
                    record, "next_planting_basis", None
                ),
                "predicted_duration_days": getattr(
                    record, "predicted_duration_days", None
                ),
                "estimated_harvest_date": _legacy_date(
                    getattr(record, "estimated_harvest_date", None)
                ),
                "next_predicted_sacks_per_hectare": getattr(
                    record, "next_predicted_sacks_per_hectare", None
                ),
                "next_predicted_total_sacks": getattr(
                    record, "next_predicted_total_sacks", None
                ),
                "next_predicted_duration_days": getattr(
                    record, "next_predicted_duration_days", None
                ),
                "next_planting_date": _legacy_date(
                    getattr(record, "next_planting_date", None)
                ),
                "next_harvest_date": _legacy_date(
                    getattr(record, "next_harvest_date", None)
                ),
                "price_per_sack": getattr(
                    record, "price_per_sack", None
                ),
                "production_cost": getattr(
                    record, "production_cost", None
                ),
                "projected_profit": getattr(
                    record, "projected_profit", None
                ),

                "created_at": utc_isoformat(record.created_at),
                "planting_date": (
                    record.planting_date.isoformat()
                    if record.planting_date
                    else None
                ),
            }
        )

    return results


@router.delete("/history/{prediction_id}")
def delete_yield_history(
    prediction_id: int,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    record = db.get(
        YieldPredictionHistory,
        prediction_id,
    )

    if record is None or record.user_id != user.user_id:
        raise HTTPException(
            status_code=404,
            detail="Yield history record not found.",
        )

    db.delete(record)
    db.commit()

    return {
        "message": "Yield history record deleted.",
        "prediction_id": prediction_id,
    }


@router.delete("/history/farm/{farm_id}")
def delete_all_yield_history(
    farm_id: int,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    farm = get_owned_farm(
        farm_id,
        db,
        user,
    )

    result = db.execute(
        delete(YieldPredictionHistory).where(
            YieldPredictionHistory.user_id == user.user_id,
            YieldPredictionHistory.farm_id == farm.farm_id,
        )
    )

    db.commit()

    return {
        "message": "Yield history deleted.",
        "deleted_count": result.rowcount or 0,
    }
