"""Train the Random Forest yield model from the command line.

    python train_model.py              # from real harvest + climate records
    python train_model.py --synthetic  # DEMO ONLY: invented data
"""
import argparse
import json

from app.config import get_settings
from app.database import SessionLocal, init_db
from app.services import ml


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--synthetic", action="store_true", help="train on invented demo data")
    args = parser.parse_args()

    settings = get_settings()
    init_db()

    duration_result = {"status": "not_trained", "detail": "Synthetic data is never used for harvest-duration predictions."}
    yield_result = None
    if args.synthetic:
        X, y = ml.synthetic_dataset()
        bundle = ml.train(X, y, ml.SOURCE_SYNTHETIC, min_samples=1)
        yield_result = {"status": "trained", "n_samples": bundle["n_samples"]}
    else:
        with SessionLocal() as db:
            X, y = ml.build_training_data(db)
        try:
            bundle = ml.train(X, y, ml.SOURCE_REAL, settings.min_train_samples)
            yield_result = {"status": "trained", "n_samples": bundle["n_samples"]}
        except ml.ModelError as e:
            bundle = None
            yield_result = {"status": "unavailable", "detail": e.detail}

    if bundle is not None:
        ml.save(bundle, settings.model_path)
        print(f"Saved model to {settings.model_path}")
        print(json.dumps(ml.public_info(bundle), indent=2))

    if not args.synthetic:
        with SessionLocal() as db:
            Xd, yd, crops = ml.build_duration_training_data(db)
        try:
            duration_bundle = ml.train_duration(
                Xd, yd, crops, settings.min_train_samples
            )
            duration_path = settings.model_path.with_name("harvest_duration_rf.joblib")
            ml.save(duration_bundle, duration_path)
            duration_result = ml.public_duration_info(duration_bundle)
            duration_result["path"] = str(duration_path)
        except ml.ModelError as error:
            duration_result = {"status": "unavailable", "detail": error.detail}
        print(json.dumps({"yield_model": yield_result, "harvest_duration_model": duration_result}, indent=2))


if __name__ == "__main__":
    main()
