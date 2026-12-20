"""Train the return-prediction model and save it with its metadata.

The split is by time, not random: the model is trained on older items
and tested on the newest 20%, the same way it would be used in real life.
"""

import json
from datetime import datetime, timezone
from pathlib import Path

import joblib
import pandas as pd
import sklearn
from sklearn.compose import ColumnTransformer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import roc_auc_score
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler

BASE = Path(__file__).parent
DATA = BASE / "data" / "training.csv"
ARTIFACTS = BASE / "artifacts"

CATEGORICAL = ["category", "department", "order_month", "order_dayofweek"]
NUMERIC = ["sale_price", "product_cost"]
FEATURES = CATEGORICAL + NUMERIC
TARGET = "is_returned"
TEST_SHARE = 0.2


def add_time_features(df: pd.DataFrame) -> pd.DataFrame:
    ts = pd.to_datetime(df["created_at"], utc=True, format="ISO8601")
    df = df.assign(
        created_at=ts,
        order_month=ts.dt.month.astype(str),
        order_dayofweek=ts.dt.day_of_week.astype(str),
    )
    return df.sort_values("created_at").reset_index(drop=True)


def build_model() -> Pipeline:
    preprocess = ColumnTransformer(
        [
            ("cat", OneHotEncoder(handle_unknown="ignore"), CATEGORICAL),
            ("num", StandardScaler(), NUMERIC),
        ]
    )
    return Pipeline(
        [
            ("preprocess", preprocess),
            ("classifier", LogisticRegression(max_iter=1000)),
        ]
    )


def main() -> None:
    df = add_time_features(pd.read_csv(DATA))

    cutoff = int(len(df) * (1 - TEST_SHARE))
    train, test = df.iloc[:cutoff], df.iloc[cutoff:]

    model = build_model()
    model.fit(train[FEATURES], train[TARGET])

    proba = model.predict_proba(test[FEATURES])[:, 1]
    auc = roc_auc_score(test[TARGET], proba)

    model_version = datetime.now(timezone.utc).strftime("%Y%m%d%H%M%S")
    metadata = {
        "model_version": model_version,
        "trained_at": datetime.now(timezone.utc).isoformat(),
        "features": FEATURES,
        "train_rows": len(train),
        "test_rows": len(test),
        "train_until": train["created_at"].max().isoformat(),
        "test_roc_auc": round(auc, 4),
        "return_rate_train": round(train[TARGET].mean(), 4),
        "return_rate_test": round(test[TARGET].mean(), 4),
        "sklearn_version": sklearn.__version__,
    }

    ARTIFACTS.mkdir(exist_ok=True)
    joblib.dump(model, ARTIFACTS / "model.joblib")
    (ARTIFACTS / "metadata.json").write_text(json.dumps(metadata, indent=2))

    print(json.dumps(metadata, indent=2))


if __name__ == "__main__":
    main()