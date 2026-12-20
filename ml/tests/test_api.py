"""API tests. They train a tiny model on made-up rows, so they need
no BigQuery access and no real model file, and can run in CI.
"""

import json

import joblib
import pandas as pd
import pytest
from fastapi.testclient import TestClient

import app.main as main
from train import FEATURES, build_model

VALID_REQUEST = {
    "category": "Jeans",
    "department": "Women",
    "sale_price": 59.9,
    "product_cost": 25.0,
    "ordered_at": "2026-12-20T10:00:00Z",
}


def write_test_model(model_dir) -> None:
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
    target = [0, 1] * (n // 2)
    model = build_model()
    model.fit(rows[FEATURES], target)
    joblib.dump(model, model_dir / "model.joblib")
    (model_dir / "metadata.json").write_text(json.dumps({"model_version": "test-1"}))


@pytest.fixture
def client(tmp_path, monkeypatch):
    write_test_model(tmp_path)
    monkeypatch.setattr(main, "MODEL_DIR", tmp_path)
    with TestClient(main.app) as test_client:
        yield test_client


@pytest.fixture
def client_without_model(tmp_path, monkeypatch):
    monkeypatch.setattr(main, "MODEL_DIR", tmp_path)  # empty folder
    with TestClient(main.app) as test_client:
        yield test_client


def test_health(client):
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "okay"}


def test_ready_returns_model_version(client):
    response = client.get("/ready")
    assert response.status_code == 200
    assert response.json()["model_version"] == "test-1"


def test_predict_valid_request(client):
    response = client.post("/predict", json=VALID_REQUEST)
    assert response.status_code == 200
    body = response.json()
    assert 0.0 <= body["return_probability"] <= 1.0
    assert body["model_version"] == "test-1"


def test_predict_is_deterministic(client):
    first = client.post("/predict", json=VALID_REQUEST).json()
    second = client.post("/predict", json=VALID_REQUEST).json()
    assert first == second


def test_missing_field_returns_422(client):
    request = {k: v for k, v in VALID_REQUEST.items() if k != "sale_price"}
    assert client.post("/predict", json=request).status_code == 422


def test_unknown_department_returns_422(client):
    request = {**VALID_REQUEST, "department": "Female"}
    assert client.post("/predict", json=request).status_code == 422


def test_negative_price_returns_422(client):
    request = {**VALID_REQUEST, "sale_price": -5}
    assert client.post("/predict", json=request).status_code == 422


def test_time_without_zone_is_treated_as_utc(client):
    with_zone = client.post("/predict", json=VALID_REQUEST).json()
    request = {**VALID_REQUEST, "ordered_at": "2026-12-20T10:00:00"}
    without_zone = client.post("/predict", json=request).json()
    assert with_zone == without_zone


def test_no_model_ready_and_predict_return_503(client_without_model):
    assert client_without_model.get("/ready").status_code == 503
    assert client_without_model.post("/predict", json=VALID_REQUEST).status_code == 503
