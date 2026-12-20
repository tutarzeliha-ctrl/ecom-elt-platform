"""Train the return-prediction model, track every run in MLflow and
register the best run as a new version of "return_model".

Three runs with different regularisation strengths (alpha = 1/C; scikit-learn
1.10 deprecates C). Registering a version does not deploy it: promotion is a
separate step (promote.py).

MLflow is imported inside main(), so tests and the CI test model can
import build_model and FEATURES without MLflow installed.
"""

import subprocess
from pathlib import Path

import pandas as pd
import sklearn
from sklearn.compose import ColumnTransformer
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import roc_auc_score
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler

BASE = Path(__file__).parent
DATA = BASE / "data" / "training.csv"
TRACKING_URI = f"sqlite:///{(BASE / 'mlflow.db').as_posix()}"
ARTIFACT_ROOT = (BASE / "mlruns").as_uri()
EXPERIMENT = "return-prediction"
MODEL_NAME = "return_model"

CATEGORICAL = ["category", "department", "order_month", "order_dayofweek"]
NUMERIC = ["sale_price", "product_cost"]
FEATURES = CATEGORICAL + NUMERIC
TARGET = "is_returned"
TEST_SHARE = 0.2
ALPHAS = [10.0, 1.0, 0.1]


def add_time_features(df: pd.DataFrame) -> pd.DataFrame:
    ts = pd.to_datetime(df["created_at"], utc=True, format="ISO8601")
    df = df.assign(
        created_at=ts,
        order_month=ts.dt.month.astype(str),
        order_dayofweek=ts.dt.day_of_week.astype(str),
    )
    return df.sort_values("created_at").reset_index(drop=True)


def build_model(alpha: float = 1.0) -> Pipeline:
    preprocess = ColumnTransformer(
        [
            ("cat", OneHotEncoder(handle_unknown="ignore"), CATEGORICAL),
            ("num", StandardScaler(), NUMERIC),
        ]
    )
    return Pipeline(
        [
            ("preprocess", preprocess),
            ("classifier", LogisticRegression(alpha=alpha, max_iter=1000)),
        ]
    )


def git_commit() -> str:
    try:
        result = subprocess.run(
            ["git", "rev-parse", "--short", "HEAD"],
            capture_output=True, text=True, check=True,
        )
        return result.stdout.strip()
    except Exception:
        return "unknown"


def main() -> None:
    import mlflow
    import mlflow.sklearn
    from mlflow import MlflowClient

    mlflow.set_tracking_uri(TRACKING_URI)
    client = MlflowClient()
    if client.get_experiment_by_name(EXPERIMENT) is None:
        client.create_experiment(EXPERIMENT, artifact_location=ARTIFACT_ROOT)
    mlflow.set_experiment(EXPERIMENT)

    df = add_time_features(pd.read_csv(DATA))
    cutoff = int(len(df) * (1 - TEST_SHARE))
    train, test = df.iloc[:cutoff], df.iloc[cutoff:]
    commit = git_commit()

    results = []
    for alpha in ALPHAS:
        with mlflow.start_run(run_name=f"logreg_alpha{alpha}"):
            model = build_model(alpha)
            model.fit(train[FEATURES], train[TARGET])
            auc = roc_auc_score(test[TARGET], model.predict_proba(test[FEATURES])[:, 1])

            mlflow.log_params(
                {
                    "model": "logistic_regression",
                    "alpha": alpha,
                    "features": ",".join(FEATURES),
                    "split": "time",
                    "test_share": TEST_SHARE,
                    "train_until": train["created_at"].max().isoformat(),
                    "git_commit": commit,
                    "sklearn_version": sklearn.__version__,
                }
            )
            mlflow.log_metrics(
                {
                    "test_roc_auc": auc,
                    "train_rows": len(train),
                    "test_rows": len(test),
                    "return_rate_train": train[TARGET].mean(),
                    "return_rate_test": test[TARGET].mean(),
                }
            )
            info = mlflow.sklearn.log_model(
                model, name="model", input_example=test[FEATURES].head(3)
            )
            results.append((auc, alpha, info.model_uri))
            print(f"alpha={alpha}: test ROC AUC {auc:.4f}")

    best_auc, best_alpha, best_uri = max(results)
    version = mlflow.register_model(best_uri, MODEL_NAME)
    print(f"\nRegistered {MODEL_NAME} version {version.version} (alpha={best_alpha}, test ROC AUC {best_auc:.4f})")
    print(f"Not deployed yet. Promote it with: python ml/promote.py {version.version}")


if __name__ == "__main__":
    main()