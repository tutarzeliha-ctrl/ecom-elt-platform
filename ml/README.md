# Model serving and tracking (v0.6–v0.7)

A return-prediction model, tracked in MLflow, promoted by alias, and served with FastAPI in Docker. Tested in CI on every pull request.

The model is deliberately simple. The point of this layer is tracking, packaging, validation, testing and deployment, not accuracy.

## Results

| What | Result |
|---|---|
| Training data | 63,321 order items (complete or returned), return rate 28.50% |
| Split | By time: train 50,656 items up to 2026-08-04, test the newest 12,665 |
| Test ROC AUC | **0.4991** for the serving model: no better than chance (see below) |
| API tests | 9, on a tiny generated model, no BigQuery or MLflow needed |
| Docker image | 160 MB compressed, 707 MB on disk; python 3.12 slim, non-root user; no MLflow inside |
| Latency, `/predict` | p50 6.0 ms, p95 8.0 ms, max 50.6 ms (1,000 sequential requests after 20 warm-up, local Docker Desktop on Windows; measured on v0.6; not a load test) |

**Why ROC AUC is 0.50.** thelook is a synthetic dataset, and returns do not depend on category, price or order date in it. The return rate is the same in train (28.56%) and test (28.25%), so the split is not the cause. The model predicts about the average return rate for every item.

## Tracking and promotion (v0.7)

Every training run is logged to MLflow: parameters, metrics, the git commit and the model itself. The best run is registered as a new version of `return_model`. Registering does not deploy.

| Run | Regularisation | Test ROC AUC |
|---|---|---|
| logreg_alpha10.0 | alpha 10.0 | 0.4989 |
| logreg_alpha1.0 | alpha 1.0 | 0.4989 |
| logreg_alpha0.1 | alpha 0.1 | 0.4991 (registered as v2) |

With AUC this close to 0.5, the "best" run is effectively a coin toss. MLflow proves the process here, not model quality.

**Promotion is a separate step.** `promote.py VERSION` points the `champion` alias at a version and exports it to `artifacts/`, with its MLflow run ID, git commit and metrics in `metadata.json`. The Docker image is built from that export.

Verified: `champion` moved from v1 to v2, the image was rebuilt, and `/ready` changed from `return_model-v1` to `return_model-v2`. No code changed.

**Why MLflow is not in the serving image.** Training and promotion need MLflow; serving only needs the model file. Keeping MLflow out keeps the image small and the API free of a tracking-server dependency.

## Decisions

- **No leakage.** Only columns known at order time are features: category, department, sale price, product cost, order month and weekday. `item_status` builds the target only. Items still processing or shipped are left out, because their outcome is not known yet.
- **Time-based split.** The model is tested on newer items than it was trained on, as it would be used.
- **Month and weekday are categories**, not numbers: December is not "bigger" than January.
- **Same feature logic in training and serving.** The API converts `ordered_at` to UTC and builds month and weekday the same way `train.py` does, to avoid training/serving skew.
- **Validation before the model.** Pydantic rejects missing fields, unknown departments and negative prices with 422, so bad input never reaches the model.
- **Model loaded once at startup.** `/ready` returns 503 until it is loaded, so a platform does not send traffic to a container without a model. Every prediction returns `model_version`.
- **`def`, not `async def`, for `/predict`.** scikit-learn is CPU work; FastAPI runs `def` endpoints in a thread pool.
- **`alpha`, not `C`.** scikit-learn 1.10 deprecates `C` in LogisticRegression (alpha = 1/C). The test output showed the warning, and the code was switched before the commit.

## Run it

From `ml/`, with a promoted model in `artifacts/`:

    docker build -t return-api:0.7 .
    docker run --rm -p 8000:8000 return-api:0.7
    curl http://127.0.0.1:8000/ready

API docs: http://127.0.0.1:8000/docs

## Train and promote

From the repository root:

    python ml/export_training_data.py   # BigQuery -> ml/data/training.csv
    python ml/train.py                  # 3 runs in MLflow, best one registered
    python ml/promote.py 2              # champion -> version 2, export to ml/artifacts/
    mlflow ui --backend-store-uri sqlite:///C:/ecom-elt-platform/ml/mlflow.db

`data/`, `artifacts/`, `mlflow.db` and `mlruns/` are not in Git.

## CI

`.github/workflows/ml-ci.yml` runs on pull requests that change `ml/`:

1. **test**: the 9 API tests.
2. **docker** (only if tests pass): builds the image with a tiny CI model, starts the container, checks `/ready`, checks it runs as `appuser`, and sends one `/predict` request.

Verified on PR #11: Actions run 2 green; run 3 red after breaking one test expectation on purpose (the Docker job did not run); run 4 green after `git revert`.

## Found while building

- The first export returned 0 rows: `item_status` values are lower case (`returned`, not `Returned`). The export now compares in lower case, prints the status counts first, and stops if no rows come back.
- Version 2 was trained before the code change was committed, so its logged git commit is the previous one. See "Not done yet".

## Not done yet

- **Dirty-tree check.** Training should record a `git_dirty` flag, or refuse to run with uncommitted changes.
- **Local tracking only.** MLflow uses a local SQLite file; a team would use a shared tracking server.
- **No automatic promotion gate.** A person runs `promote.py`; next would be a check that a new version beats the current champion.
- **MLflow schema warning.** The inferred signature contains integer columns (likely the 0/1 prediction output); harmless with no missing values, but worth an explicit schema.
- No request logging or drift monitoring.
- Latency measured on one laptop with one client; no load test.