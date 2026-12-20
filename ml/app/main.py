"""FastAPI service for the return-prediction model.

The model is loaded once at startup. /ready returns 503 until it is
loaded, so a container platform never sends traffic to a service
without a model.
"""

import json
import os
from contextlib import asynccontextmanager
from datetime import timezone
from pathlib import Path

import joblib
import pandas as pd
from fastapi import FastAPI, HTTPException

from .schemas import PredictRequest, PredictResponse

DEFAULT_MODEL_DIR = Path(__file__).resolve().parent.parent / "artifacts"
MODEL_DIR = Path(os.environ.get("MODEL_DIR", DEFAULT_MODEL_DIR))

state: dict = {}


def load_model(model_dir: Path) -> tuple:
    model = joblib.load(model_dir / "model.joblib")
    metadata = json.loads((model_dir / "metadata.json").read_text())
    return model, metadata


@asynccontextmanager
async def lifespan(app: FastAPI):
    try:
        state["model"], state["metadata"] = load_model(MODEL_DIR)
    except FileNotFoundError:
        state.clear()
    yield
    state.clear()


app = FastAPI(title="Return prediction API", lifespan=lifespan)


@app.get("/health")
def health() -> dict:
    return {"status": "ok"}


@app.get("/ready")
def ready() -> dict:
    if "model" not in state:
        raise HTTPException(status_code=503, detail="Model not loaded")
    return {"status": "ready", "model_version": state["metadata"]["model_version"]}


@app.post("/predict", response_model=PredictResponse)
def predict(request: PredictRequest) -> PredictResponse:
    if "model" not in state:
        raise HTTPException(status_code=503, detail="Model not loaded")

    ordered_at = request.ordered_at
    if ordered_at.tzinfo is None:
        ordered_at = ordered_at.replace(tzinfo=timezone.utc)
    ordered_at = ordered_at.astimezone(timezone.utc)

    row = pd.DataFrame(
        [
            {
                "category": request.category,
                "department": request.department,
                "order_month": str(ordered_at.month),
                "order_dayofweek": str(ordered_at.weekday()),
                "sale_price": request.sale_price,
                "product_cost": request.product_cost,
            }
        ]
    )
    probability = float(state["model"].predict_proba(row)[0, 1])

    return PredictResponse(
        return_probability=round(probability, 4),
        model_version=state["metadata"]["model_version"],
    )