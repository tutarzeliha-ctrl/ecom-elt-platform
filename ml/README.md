# Model serving (v0.6)

A return-prediction model served with FastAPI in Docker, tested in CI on every pull request.

The model is deliberately simple. The point of this layer is packaging, validation, testing and deployment, not accuracy.

## Results

| What | Result |
|---|---|
| Training data | 63,321 order items (complete or returned), return rate 28.50% |
| Split | By time: train 50,656 items up to 2026-08-04, test the newest 12,665 |
| Test ROC AUC | **0.4989**: no better than chance (see below) |
| API tests | 9, on a tiny generated model, no BigQuery needed |
| Docker image | 160 MB compressed, 707 MB on disk; python 3.12 slim, non-root user |
| Latency, `/predict` | p50 6.0 ms, p95 8.0 ms, max 50.6 ms (1,000 sequential requests after 20 warm-up, local Docker Desktop on Windows; not a load test) |

**Why ROC AUC is 0.50.** thelook is a synthetic dataset, and returns do not depend on category, price or order date in it. The return rate is the same in train (28.56%) and test (28.25%), so the split is not the cause. The model predicts about the average return rate for every item.

## Decisions

- **No leakage.** Only columns known at order time are features: category, department, sale price, product cost, order month and weekday. `item_status` builds the target only. Items still processing or shipped are left out, because their outcome is not known yet.
- **Time-based split.** The model is tested on newer items than it was trained on, as it would be used.
- **Month and weekday are categories**, not numbers: December is not "bigger" than January.
- **Same feature logic in training and serving.** The API converts `ordered_at` to UTC and builds month and weekday the same way `train.py` does, to avoid training/serving skew.
- **Validation before the model.** Pydantic rejects missing fields, unknown departments and negative prices with 422, so bad input never reaches the model.
- **Model loaded once at startup.** `/ready` returns 503 until it is loaded, so a platform does not send traffic to a container without a model. Every prediction returns `model_version`.
- **`def`, not `async def`, for `/predict`.** scikit-learn is CPU work; FastAPI runs `def` endpoints in a thread pool.
- **Small serving image.** `requirements-serve.txt` has only what serving needs. scikit-learn is pinned to the training version (1.10.0).

## Run it

From `ml/`, with the model in `artifacts/` (see "Train" below):

    docker build -t return-api:0.6 .
    docker run --rm -p 8000:8000 return-api:0.6
    curl http://127.0.0.1:8000/ready

API docs: http://127.0.0.1:8000/docs

## Train

    python export_training_data.py   # BigQuery -> data/training.csv
    python train.py                  # -> artifacts/model.joblib + metadata.json
    pytest -v                        # 9 API tests
    python measure_latency.py        # needs the API running on port 8000

`data/` and `artifacts/` are not in Git.

## CI

`.github/workflows/ml-ci.yml` runs on pull requests that change `ml/`:

1. **test**: the 9 API tests.
2. **docker** (only if tests pass): builds the image with a tiny CI model, starts the container, checks `/ready`, checks it runs as `appuser`, and sends one `/predict` request.

Verified on PR #11: run #2 green; run #3 red after breaking one test expectation on purpose (the Docker job did not run); run #4 green after `git revert`.

## Found while building

- The first export returned 0 rows: `item_status` values are lower case (`returned`, not `Returned`). The export now compares in lower case, prints the status counts first, and stops if no rows come back.

## Not done yet

- Model loaded from a file, not from a registry (next: MLflow, v0.7).
- No request logging or drift monitoring.
- Latency measured on one laptop with one client; no load test.