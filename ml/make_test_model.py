"""Write a tiny model to artifacts/ so CI can build and smoke-test the
Docker image without BigQuery access. Not a real model.

Locally it refuses to overwrite a real model; in CI (CI=true) it always runs.
"""

import json
import os
from pathlib import Path

import joblib
import pandas as pd

from train import FEATURES, build_model

ARTIFACTS = Path(__file__).parent / "artifacts"


def main() -> None:
    if (ARTIFACTS / "model.joblib").exists() and not os.environ.get("CI"):
        raise SystemExit("A model already exists in artifacts/. Not overwriting it.")

    n = 20
    rows = pd.DataFrame(
        {
            "category": ["Jeans", "Tops"] * (n // 2),
            "department": ["Women", "Men", "Men", "Women"] * (n // 4),
            "order_month": [str(1 + i % 12) for i in range(n)],
            "order_dayofweek": [str(i % 7) for i in range(n)],
            "sale_price": [10.0 + i for i in range(n)],
            "product_cost": [5.0 + i / 2 for i in range(n)],
        }
    )
    model = build_model()
    model.fit(rows[FEATURES], [0, 1] * (n // 2))

    ARTIFACTS.mkdir(exist_ok=True)
    joblib.dump(model, ARTIFACTS / "model.joblib")
    (ARTIFACTS / "metadata.json").write_text(
        json.dumps({"model_version": "ci-test", "note": "tiny CI model, not trained on real data"})
    )
    print("Wrote test model to", ARTIFACTS)


if __name__ == "__main__":
    main()