from datetime import datetime, timedelta
from statistics import median
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel
from sqlalchemy import delete
from sqlalchemy.orm import Session

from ..config import get_settings
from ..database import get_db
from ..deps import get_owned_farm
from ..models import Farm, ProductivityRecord, User, YieldPredictionHistory, utc_isoformat, utcnow
from ..security import get_current_user, require_admin
from ..services import ml

router = APIRouter(prefix="/predictions", tags=["Yield prediction (Random Forest)"])

def _next_season_inputs(db: Session, farm: Farm) -> dict:
    """Find real prior-season climate and an observed farm planting interval."""
    records = db.query(ProductivityRecord).filter(
        ProductivityRecord.farm_id == farm.farm_id,
        ProductivityRecord.harvested_sacks >= 0,
    ).all()
    matching = [r for r in records
                if r.crop_name.strip().casefold() == farm.crop_type.strip().casefold()]
    planting_records = [r for r in matching
                        if r.planting_date is not None
                        and 0 < (r.harvest_date - r.planting_date).days]

    climate_rows = []
    for record in matching:
        end = datetime.combine(record.harvest_date, datetime.max.time())
        start = end - timedelta(days=ml.CLIMATE_LOOKBACK_DAYS)
        climate = ml.climate_features(db, farm.farm_id, start, end)
        if climate is not None:
            climate_rows.append((record, climate[0]))
    latest_climate = max(climate_rows, key=lambda row: row[0].harvest_date) if climate_rows else None

    planting_dates = {r.planting_date for r in planting_records}
    if farm.planting_date is not None:
        planting_dates.add(farm.planting_date)
    ordered_dates = sorted(planting_dates)
    intervals = [(b - a).days for a, b in zip(ordered_dates, ordered_dates[1:]) if (b - a).days > 0]
    next_planting = None
    if intervals:
        candidate = ordered_dates[-1] + timedelta(days=round(median(intervals)))
        latest_harvest = max((r.harvest_date for r in matching), default=None)
        if candidate > utcnow().date() and (latest_harvest is None or candidate > latest_harvest):
            next_planting = candidate
    return {
        "climate": latest_climate[1] if latest_climate else None,
        "source_harvest_date": latest_climate[0].harvest_date if latest_climate else None,
        "next_planting_date": next_planting,
        "planting_interval_samples": len(intervals),
    }


def _load_model(path):
    try:
        return ml.load(path)
    except ml.ModelError as exc:
        raise HTTPException(status_code=exc.status_code, detail=exc.detail) from exc


@router.get("/model")
def model_info(_: User = Depends(get_current_user)):
    settings = get_settings()
    result = ml.public_info(_load_model(settings.model_path))
    try:
        duration = ml.load(settings.model_path.with_name("harvest_duration_rf.joblib"))
        result["harvest_duration_model"] = ml.public_duration_info(duration)
    except ml.ModelError as exc:
        result["harvest_duration_model"] = {
            "status": "unavailable",
            "training_status": "unavailable",
            "model_name": "harvest_duration_random_forest",
            "model_type": "RandomForestRegressor",
            "detail": exc.detail,
            "known_limitation": "Actual planting and harvest records with eligible climate inputs are needed before this model can be trained.",
        }
    return result


class TrainIn(BaseModel):
    source: Literal["real", "synthetic"] = "real"


class YieldPredictionIn(BaseModel):
    farm_id: int


@router.post("/train")
def train_model(body: TrainIn, db: Session = Depends(get_db), _: User = Depends(require_admin)):
    settings = get_settings()
    bundle = None
    yield_result = None
    if body.source == "synthetic":
        X, y = ml.synthetic_dataset()
        bundle = ml.train(X, y, ml.SOURCE_SYNTHETIC, min_samples=1)
        ml.save(bundle, settings.model_path)
        yield_result = {"status": "trained", "n_samples": bundle["n_samples"], "metrics": bundle["metrics"]}
    else:
        try:
            X, y = ml.build_training_data(db)
            bundle = ml.train(X, y, ml.SOURCE_REAL, settings.min_train_samples)
            ml.save(bundle, settings.model_path)
            yield_result = {"status": "trained", "n_samples": bundle["n_samples"], "metrics": bundle["metrics"]}
        except ml.ModelError as exc:
            yield_result = {"status": "unavailable", "detail": exc.detail}

    duration_result = None
    if body.source == "real":
        try:
            Xd, yd, crops = ml.build_duration_training_data(db)
            duration_bundle = ml.train_duration(Xd, yd, crops, settings.min_train_samples)
            ml.save(duration_bundle, settings.model_path.with_name("harvest_duration_rf.joblib"))
            duration_result = ml.public_duration_info(duration_bundle)
        except ml.ModelError as exc:
            duration_result = {"status": "unavailable", "detail": exc.detail}
    return {
        "message": "Training completed independently for each model.",
        "yield_model": yield_result,
        "model": ml.public_info(bundle) if bundle else None,
        "harvest_duration_model": duration_result,
    }



@router.get("/yield")
def get_saved_yield_prediction(
    farm_id: int = Query(..., gt=0),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    """Return the latest saved prediction for a farm without recalculating it."""
    farm = get_owned_farm(farm_id, db, user)
    record = (
        db.query(YieldPredictionHistory)
        .filter(
            YieldPredictionHistory.user_id == user.user_id,
            YieldPredictionHistory.farm_id == farm.farm_id,
        )
        .order_by(YieldPredictionHistory.created_at.desc(), YieldPredictionHistory.prediction_id.desc())
        .first()
    )
    if record is None:
        raise HTTPException(status_code=404, detail="No saved yield prediction exists for this farm.")

    days = record.predicted_duration_days
    current_date = record.estimated_harvest_date
    next_date = record.next_planting_date
    next_days = record.next_predicted_duration_days
    next_harvest_date = record.next_harvest_date
    coverage = None
    duration_coverage = None
    if record.created_at is not None:
        coverage = ml.climate_feature_summary(
            db, farm.farm_id,
            record.created_at - timedelta(days=ml.CLIMATE_LOOKBACK_DAYS), record.created_at,
            min_readings=1,
        )
        duration_coverage = coverage
    readings_used = record.readings_used if record.readings_used is not None else (coverage[1] if coverage else None)
    recorded_days = record.climate_days_used if record.climate_days_used is not None else (coverage[2] if coverage else None)
    rainfall_days = record.rainfall_days_used if record.rainfall_days_used is not None else (coverage[3] if coverage else None)
    observation_start = record.climate_observation_start or (coverage[4] if coverage else None)
    observation_end = record.climate_observation_end or (coverage[5] if coverage else None)
    saved_duration_model: dict = {
        "model_name": "harvest_duration_random_forest",
        "model_version": record.harvest_duration_model_version,
        "training_records": record.harvest_duration_training_records,
        "training_status": record.harvest_duration_status or ("unavailable" if days is None else "trained"),
    }
    if days is None:
        if record.planting_date is None:
            saved_duration_model["detail"] = "This farm had no planting date when the prediction was saved."
        else:
            try:
                current_bundle = ml.load(get_settings().model_path.with_name("harvest_duration_rf.joblib"))
                if current_bundle.get("source") != ml.SOURCE_REAL:
                    raise ml.ModelError("The available harvest-duration model was not trained on actual records.")
                saved_duration_model.update(ml.public_duration_info(current_bundle))
                if record.yield_model_version == ml.YIELD_FEATURE_VERSION:
                    duration_climate = [record.temperature, record.rainfall, record.humidity]
                elif duration_coverage is not None:
                    duration_climate = duration_coverage[0]
                else:
                    raise ml.ModelError("This older prediction has no retained climate readings to rebuild compatible duration inputs.")
                days = ml.predict_duration(
                    current_bundle,
                    record.crop_type,
                    record.planting_date,
                    duration_climate,
                )
                current_date = record.planting_date + timedelta(days=days)
                saved_duration_model["prediction_status"] = "reconstructed_from_saved_inputs"
                saved_duration_model["detail"] = "Recomputed from this prediction's saved climate inputs and planting date using the currently trained model; this result was not present in the original history row."
            except ml.ModelError as exc:
                saved_duration_model["training_status"] = "unavailable"
                saved_duration_model["detail"] = exc.detail
    limitation = None if days is not None else saved_duration_model.get("detail", "No harvest-duration result was saved.")

    range_values = None
    range_limitation = None
    if record.range_low_total_sacks is not None and record.range_high_total_sacks is not None:
        range_values = [record.range_low_total_sacks, record.range_high_total_sacks]
    else:
        try:
            yield_bundle = ml.load(get_settings().model_path)
            if yield_bundle.get("source") != ml.SOURCE_REAL:
                raise ml.ModelError("The available yield model was not trained on actual harvest records.")
            if (yield_bundle.get("target") != "rice_sacks_per_hectare"
                    or yield_bundle.get("feature_version") != ml.YIELD_FEATURE_VERSION):
                raise ml.ModelError("The available yield model is not verified for current rice sacks-per-hectare features.")
            reconstructed = ml.predict(yield_bundle, [record.temperature, record.rainfall, record.humidity])
            if abs(reconstructed["sacks_per_hectare"] - record.predicted_sacks_per_hectare) <= 0.02:
                range_values = [
                    round(reconstructed["range_low"] * record.area_hectares, 1),
                    round(reconstructed["range_high"] * record.area_hectares, 1),
                ]
            else:
                raise ml.ModelError("The current yield model does not match the model output saved with this historical prediction.")
        except ml.ModelError as exc:
            range_limitation = f"This prediction did not save a range, and it cannot be safely reconstructed: {exc.detail}"
    return {
        "prediction_id": record.prediction_id,
        "farm_id": record.farm_id,
        "crop_type": record.crop_type,
        "planting_date": record.planting_date.isoformat() if record.planting_date else None,
        "area_hectares": record.area_hectares,
        "predicted_days_until_harvest": days,
        "estimated_harvest_date": current_date.isoformat() if current_date else None,
        "harvest_date_limitation": limitation,
        "estimated_harvest": ({"earliest": current_date.isoformat(), "latest": current_date.isoformat()} if current_date else None),
        "future_harvest_forecast": {
            "predicted_sacks_per_hectare": record.next_predicted_sacks_per_hectare,
            "predicted_total_sacks": record.next_predicted_total_sacks,
            "predicted_days_until_harvest": next_days,
            "next_planting_date": next_date.isoformat() if next_date else None,
            "estimated_harvest_date": next_harvest_date.isoformat() if next_harvest_date else None,
            "estimated_harvest": ({"earliest": next_harvest_date.isoformat(), "latest": next_harvest_date.isoformat()} if next_harvest_date else None),
            "basis": "random_forest_historical_climate_scenario" if record.next_predicted_total_sacks is not None else "unavailable",
            "climate_basis": record.next_season_climate_basis or ("legacy_recent_climate_proxy" if record.next_predicted_total_sacks is not None else "unavailable"),
            "planting_schedule_basis": record.next_planting_basis or ("legacy_fixed_interval" if next_date else "unavailable"),
            "source_harvest_date": record.next_climate_source_harvest_date.isoformat() if record.next_climate_source_harvest_date else None,
            "yield_limitation": None if record.next_predicted_sacks_per_hectare is not None else "No next-season yield result was saved with this prediction.",
            "harvest_limitation": None if next_days is not None else "No next-season duration result was saved with this prediction.",
            "planting_limitation": None if next_date else "No next-season planting date was saved with this prediction.",
            "note": "Next-season Random Forest values use climate from an actual prior crop season and are scenarios, not future-weather forecasts. The planting date is a projection from historical planting intervals, not an ML prediction." if record.next_season_climate_basis else ("No next-season result was saved with this prediction." if record.next_predicted_total_sacks is None else "This legacy prediction used recent historical climate and a fixed replant interval; it is not a future-weather forecast or an ML planting-date prediction."),
        },
        "climate_inputs": dict(zip(ml.FEATURES, [record.temperature, record.rainfall, record.humidity])),
        "readings_used": readings_used,
        "recorded_days_used": recorded_days,
        "rainfall_days_used": rainfall_days,
        "climate_observation_period": {
            "start": utc_isoformat(observation_start),
            "end": utc_isoformat(observation_end),
        } if observation_start and observation_end else None,
        "climate_coverage_basis": "saved_prediction_metadata" if record.readings_used is not None else ("reconstructed_from_retained_climate_records" if coverage else "unavailable"),
        "climate_basis": ("saved_30_day_valid_readings" if record.yield_model_version == ml.YIELD_FEATURE_VERSION
                          else "legacy_saved_climate_window"),
        "predicted_sacks_per_hectare": record.predicted_sacks_per_hectare,
        "predicted_total_sacks": record.predicted_total_sacks,
        "range_total_sacks": range_values,
        "range_basis": "saved_with_prediction" if record.range_low_total_sacks is not None else ("reconstructed_from_matching_real_model" if range_values is not None else "unavailable"),
        "range_limitation": range_limitation,
        "yield_model": {
            "model_name": "rice_crop_yield_random_forest",
            "model_version": record.yield_model_version,
            "training_data_source": record.yield_model_source,
            "training_records": record.yield_model_training_records,
        },
        "model": {
            "model_name": "rice_crop_yield_random_forest",
            "model_version": record.yield_model_version,
            "training_data_source": record.yield_model_source,
            "n_samples": record.yield_model_training_records,
            "feature_compatibility_warning": (
                "This saved prediction predates the current rice-only training and climate features; retrain the model and generate a new prediction for aligned inputs."
                if record.yield_model_version != ml.YIELD_FEATURE_VERSION else None
            ),
        },
        "harvest_duration_model": saved_duration_model,
        "projected_profit_if_all_sold": record.projected_profit,
        "created_at": utc_isoformat(record.created_at),
    }


@router.post("/yield")
def predict_yield(
    body: "YieldPredictionIn",
    temperature: float | None = Query(None, ge=-20, le=60, description="Override mean temperature, deg C"),
    rainfall: float | None = Query(None, ge=0, le=500, description="Override mean daily rainfall, mm"),
    humidity: float | None = Query(None, ge=0, le=100, description="Override mean humidity, %"),
    price_per_sack: float | None = Query(None, ge=0),
    production_cost: float | None = Query(None, ge=0),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    farm = get_owned_farm(body.farm_id, db, user)
    if not farm.area_hectares:
        raise HTTPException(status_code=400, detail="Set this farm's area (hectares) to get a yield prediction.")
    if farm.crop_type.strip().casefold() != ml.TARGET_CROP:
        raise HTTPException(
            status_code=409,
            detail="The current Random Forest yield model predicts Rice only. Select a Rice farm or train a model with verified records for this crop.",
        )

    bundle = _load_model(get_settings().model_path)
    if bundle.get("source") != ml.SOURCE_REAL:
        raise HTTPException(status_code=409, detail="The saved yield model was trained on synthetic demo data. Train it from actual farm harvest and climate records before generating decision predictions.")
    if (bundle.get("target") != "rice_sacks_per_hectare"
            or bundle.get("feature_version") != ml.YIELD_FEATURE_VERSION):
        raise HTTPException(
            status_code=409,
            detail="The saved Random Forest model is not verified for current rice yield features. Retrain it from actual rice harvest and climate records.",
        )

    overrides = {"temperature": temperature, "rainfall": rainfall, "humidity": humidity}
    given = {k: v for k, v in overrides.items() if v is not None}
    if given:
        raise HTTPException(status_code=400, detail="Predictions require saved climate readings from this farm; manual climate overrides are not accepted.")
    else:
        now = utcnow()
        recent = ml.climate_feature_summary(
            db, farm.farm_id, now - timedelta(days=ml.CLIMATE_LOOKBACK_DAYS), now,
        )
        if recent is None:
            raise HTTPException(
                status_code=409,
                detail=f"Need at least {ml.MIN_READINGS_PER_RECORD} valid saved climate readings in the "
                       f"{ml.CLIMATE_LOOKBACK_DAYS}-day maximum observation window. Valid temperature, rainfall, "
                       "and humidity readings are all required; missing rainfall is not treated as zero.",
            )
        climate, n_readings, n_days, rainfall_days, observation_start, observation_end = recent
        basis = "recent_readings"
        for i, key in enumerate(("temperature", "rainfall", "humidity")):
            if overrides[key] is not None:
                climate[i] = overrides[key]
                basis = "mixed"

    p = ml.predict(bundle, climate)
    area = farm.area_hectares
    total = round(p["sacks_per_hectare"] * area, 1)
    duration_path = get_settings().model_path.with_name("harvest_duration_rf.joblib")
    current_duration = None
    duration_error = None
    duration_bundle = None
    duration_info = None
    duration_status = "missing_planting_date"
    if farm.planting_date:
        try:
            duration_bundle = ml.load(duration_path)
            duration_info = ml.public_duration_info(duration_bundle)
            duration_status = "trained"
            current_duration = ml.predict_duration(duration_bundle, farm.crop_type, farm.planting_date, climate)
        except ml.ModelError as exc:
            duration_error = exc.detail
            duration_status = "unavailable"
            duration_info = {
                "status": "unavailable",
                "training_status": "unavailable",
                "model_name": "harvest_duration_random_forest",
                "model_type": "RandomForestRegressor",
                "detail": exc.detail,
            }
    else:
        duration_error = "Set a planting date for this farm to estimate its harvest date."

    current_harvest_date = farm.planting_date + timedelta(days=current_duration) if current_duration else None
    next_inputs = _next_season_inputs(db, farm)
    next_planting_date = next_inputs["next_planting_date"]
    next_climate = next_inputs["climate"]
    future_per_hectare = None
    next_yield_limitation = None
    if next_climate is not None:
        future_per_hectare = ml.predict(bundle, next_climate)["sacks_per_hectare"]
    else:
        next_yield_limitation = "No eligible historical climate readings were found in the 30 days before a recorded harvest for this crop."

    next_duration = None
    next_harvest_date = None
    next_duration_limitation = None
    if next_planting_date is None:
        next_duration_limitation = "At least two actual planting dates are needed to estimate the farm's historical planting interval."
    elif next_climate is None:
        next_duration_limitation = next_yield_limitation
    else:
        try:
            duration_bundle = ml.load(duration_path)
            next_duration = ml.predict_duration(duration_bundle, farm.crop_type, next_planting_date, next_climate)
            next_harvest_date = next_planting_date + timedelta(days=next_duration)
        except ml.ModelError as exc:
            next_duration_limitation = exc.detail

    next_climate_basis = "most_recent_actual_harvest_30_day_climate_proxy" if next_climate is not None else None
    next_planting_basis = "median_actual_planting_interval" if next_planting_date is not None else None
    if next_climate is not None and next_planting_date is not None:
        next_note = "Yield and duration are Random Forest scenario estimates using climate readings from an actual prior crop season; this is not future weather. The next planting date is projected from the median interval between recorded planting dates, not predicted by the ML model."
    elif next_climate is not None:
        next_note = "Yield is a Random Forest scenario estimate using climate readings from an actual prior crop season; this is not future weather. Harvest timing is unavailable until actual planting-date history supports an interval."
    elif next_planting_date is not None:
        next_note = "The next planting date is a historical interval estimate, not an ML prediction. Yield and harvest timing are unavailable because eligible prior-season climate readings are missing."
    else:
        next_note = "Next-season predictions need actual planting-date history and eligible saved climate readings from a prior completed season."
    result = {
        "farm_id": farm.farm_id,
        "crop_type": farm.crop_type,
        "planting_date": farm.planting_date.isoformat() if farm.planting_date else None,

        "area_hectares": area,
        "predicted_days_until_harvest": current_duration,
        "estimated_harvest_date": current_harvest_date.isoformat() if current_harvest_date else None,
        "harvest_date_limitation": duration_error,
        "harvest_duration_model": duration_info or {
            "status": "not_run",
            "training_status": "not_run",
            "model_name": "harvest_duration_random_forest",
            "detail": duration_error,
        },
        "estimated_harvest": ({"earliest": current_harvest_date.isoformat(), "latest": current_harvest_date.isoformat()} if current_harvest_date else None),
        "future_harvest_forecast": {
            "predicted_sacks_per_hectare": round(future_per_hectare, 2) if future_per_hectare is not None else None,
            "predicted_total_sacks": round(future_per_hectare * area, 1) if future_per_hectare is not None else None,
            "predicted_days_until_harvest": next_duration,
            "next_planting_date": next_planting_date.isoformat() if next_planting_date else None,
            "estimated_harvest_date": next_harvest_date.isoformat() if next_harvest_date else None,
            "estimated_harvest": ({"earliest": next_harvest_date.isoformat(), "latest": next_harvest_date.isoformat()} if next_harvest_date else None),
            "basis": "random_forest_historical_climate_scenario" if future_per_hectare is not None else "unavailable",
            "climate_basis": next_climate_basis or "unavailable",
            "planting_schedule_basis": next_planting_basis or "unavailable",
            "yield_limitation": next_yield_limitation,
            "harvest_limitation": next_duration_limitation,
            "planting_limitation": None if next_planting_date else "At least two actual planting dates are needed to estimate the farm's historical planting interval.",
            "source_harvest_date": next_inputs["source_harvest_date"].isoformat() if next_inputs["source_harvest_date"] else None,
            "planting_interval_samples": next_inputs["planting_interval_samples"],
            "note": next_note,
        },
        "climate_basis": basis,
        "readings_used": n_readings,
        "recorded_days_used": n_days,
        "rainfall_days_used": rainfall_days,
        "climate_observation_period": {
            "start": utc_isoformat(observation_start),
            "end": utc_isoformat(observation_end),
        },
        "climate_inputs": dict(zip(ml.FEATURES, [round(c, 2) for c in climate])),
        "predicted_sacks_per_hectare": p["sacks_per_hectare"],
        "predicted_total_sacks": total,
        "range_total_sacks": [round(p["range_low"] * area, 1), round(p["range_high"] * area, 1)],
        "range_note": "10th-90th percentile of the individual trees in the forest; not a guarantee.",
        "model": ml.public_info(bundle),
    }
    projected_profit = None

    if price_per_sack is not None and production_cost is not None:
        projected_profit = round(total * price_per_sack - production_cost, 2)
        result["projected_profit_if_all_sold"] = projected_profit

    history = YieldPredictionHistory(
        user_id=user.user_id,
        farm_id=farm.farm_id,
        crop_type=farm.crop_type,
        area_hectares=area,
        temperature=climate[0],
        rainfall=climate[1],
        humidity=climate[2],
        readings_used=n_readings,
        climate_days_used=n_days,
        rainfall_days_used=rainfall_days,
        climate_observation_start=observation_start,
        climate_observation_end=observation_end,
        predicted_sacks_per_hectare=p["sacks_per_hectare"],
        predicted_total_sacks=total,
        range_low_total_sacks=round(p["range_low"] * area, 1),
        range_high_total_sacks=round(p["range_high"] * area, 1),
        yield_model_version=bundle.get("feature_version"),
        yield_model_training_records=bundle.get("n_samples"),
        yield_model_source=bundle.get("source"),
        price_per_sack=price_per_sack,
        production_cost=production_cost,
        projected_profit=projected_profit,
        planting_date=farm.planting_date,
        predicted_duration_days=current_duration,
        estimated_harvest_date=current_harvest_date,
        harvest_duration_status=duration_status,
        harvest_duration_model_version=duration_bundle.get("feature_version") if duration_bundle else None,
        harvest_duration_training_records=duration_bundle.get("n_samples") if duration_bundle else None,
        next_predicted_sacks_per_hectare=round(future_per_hectare, 2) if future_per_hectare is not None else None,
        next_predicted_total_sacks=round(future_per_hectare * area, 1) if future_per_hectare is not None else None,
        next_predicted_duration_days=next_duration,
        next_planting_date=next_planting_date,
        next_harvest_date=next_harvest_date,
        next_season_climate_basis=next_climate_basis,
        next_climate_source_harvest_date=next_inputs["source_harvest_date"],
        next_planting_basis=next_planting_basis,
        created_at=utcnow(),

    )

    db.add(history)
    db.commit()
    db.refresh(history)
    result["created_at"] = utc_isoformat(history.created_at)

    return result
@router.get("/history")
def get_yield_history(
    farm_id: int | None = Query(None, gt=0),
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    query = db.query(YieldPredictionHistory).filter(
        YieldPredictionHistory.user_id == user.user_id
    )

    if farm_id is not None:
        query = query.filter(YieldPredictionHistory.farm_id == farm_id)

    records = query.order_by(
        YieldPredictionHistory.created_at.desc()
    ).all()

    return [
        {
            "prediction_id": record.prediction_id,
            "farm_id": record.farm_id,
            "farm_name": (db.get(Farm, record.farm_id).farm_name if db.get(Farm, record.farm_id) else None),
            "farm_location": (db.get(Farm, record.farm_id).location if db.get(Farm, record.farm_id) else None),
            "crop_type": record.crop_type,
            "area_hectares": record.area_hectares,
            "temperature": record.temperature,
            "rainfall": record.rainfall,
            "humidity": record.humidity,
            "readings_used": record.readings_used,
            "recorded_days_used": record.climate_days_used,
            "rainfall_days_used": record.rainfall_days_used,
            "climate_observation_period": {
                "start": utc_isoformat(record.climate_observation_start),
                "end": utc_isoformat(record.climate_observation_end),
            } if record.climate_observation_start and record.climate_observation_end else None,
            "predicted_sacks_per_hectare": record.predicted_sacks_per_hectare,
            "predicted_total_sacks": record.predicted_total_sacks,
            "range_total_sacks": ([record.range_low_total_sacks, record.range_high_total_sacks] if record.range_low_total_sacks is not None and record.range_high_total_sacks is not None else None),
            "range_limitation": None if record.range_low_total_sacks is not None and record.range_high_total_sacks is not None else "Range was not saved with this older prediction.",
            "yield_model_version": record.yield_model_version,
            "yield_model_training_records": record.yield_model_training_records,
            "yield_model_source": record.yield_model_source,
            "harvest_duration_status": record.harvest_duration_status,
            "harvest_duration_model_version": record.harvest_duration_model_version,
            "harvest_duration_training_records": record.harvest_duration_training_records,
            "next_season_climate_basis": record.next_season_climate_basis,
            "next_climate_source_harvest_date": record.next_climate_source_harvest_date.isoformat() if record.next_climate_source_harvest_date else None,
            "next_planting_basis": record.next_planting_basis,
            "predicted_duration_days": record.predicted_duration_days,
            "estimated_harvest_date": record.estimated_harvest_date.isoformat() if record.estimated_harvest_date else None,
            "next_predicted_sacks_per_hectare": record.next_predicted_sacks_per_hectare,
            "next_predicted_total_sacks": record.next_predicted_total_sacks,
            "next_predicted_duration_days": record.next_predicted_duration_days,
            "next_planting_date": record.next_planting_date.isoformat() if record.next_planting_date else None,
            "next_harvest_date": record.next_harvest_date.isoformat() if record.next_harvest_date else None,
            "price_per_sack": record.price_per_sack,
            "production_cost": record.production_cost,
            "projected_profit": record.projected_profit,
            "created_at": utc_isoformat(record.created_at),
            "planting_date": record.planting_date.isoformat() if record.planting_date else None,

        }
        for record in records
    ]


@router.delete("/history/{prediction_id}")
def delete_yield_history(
    prediction_id: int,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    record = db.get(YieldPredictionHistory, prediction_id)
    if record is None or record.user_id != user.user_id:
        raise HTTPException(status_code=404, detail="Yield history record not found.")

    db.delete(record)
    db.commit()
    return {"message": "Yield history record deleted.", "prediction_id": prediction_id}


@router.delete("/history/farm/{farm_id}")
def delete_all_yield_history(
    farm_id: int,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    farm = get_owned_farm(farm_id, db, user)
    if farm.farmer_id != user.user_id:
        raise HTTPException(status_code=404, detail="Farm not found.")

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
