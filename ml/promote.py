"""Promote a registered model version: point the "champion" alias at it
and export that version to artifacts/ for the Docker image.

Usage: python ml/promote.py VERSION

Promotion is a separate, explicit step from training: training only
registers versions; a person decides which one serves traffic.
"""

import json
import sys
from datetime import datetime, timezone
from pathlib import Path

import joblib
import mlflow
import mlflow.sklearn
from mlflow import MlflowClient

from train import MODEL_NAME, TRACKING_URI

ARTIFACTS = Path(__file__).parent / "artifacts"
ALIAS = "champion"


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("Usage: python ml/promote.py VERSION")
    version = sys.argv[1]

    mlflow.set_tracking_uri(TRACKING_URI)
    client = MlflowClient()
    model_version = client.get_model_version(MODEL_NAME, version)
    client.set_registered_model_alias(MODEL_NAME, ALIAS, version)

    model = mlflow.sklearn.load_model(f"models:/{MODEL_NAME}@{ALIAS}")
    run = client.get_run(model_version.run_id) if model_version.run_id else None
    params = run.data.params if run else {}

    ARTIFACTS.mkdir(exist_ok=True)
    joblib.dump(model, ARTIFACTS / "model.joblib")
    metadata = {
        "model_version": f"{MODEL_NAME}-v{version}",
        "registry_alias": ALIAS,
        "mlflow_run_id": model_version.run_id,
        "test_roc_auc": run.data.metrics.get("test_roc_auc") if run else None,
        "alpha": params.get("alpha", params.get("C")),
        "git_commit": params.get("git_commit"),
        "promoted_at": datetime.now(timezone.utc).isoformat(),
    }
    (ARTIFACTS / "metadata.json").write_text(json.dumps(metadata, indent=2))
    print(json.dumps(metadata, indent=2))


if __name__ == "__main__":
    main()