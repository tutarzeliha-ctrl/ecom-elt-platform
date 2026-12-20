"""Request and response shapes for the prediction API.

Invalid input is rejected here, before it reaches the model.
"""

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field


class PredictRequest(BaseModel):
    category: str = Field(min_length=1, max_length=100)
    department: Literal["Men", "Women"]
    sale_price: float = Field(gt=0)
    product_cost: float = Field(ge=0)
    ordered_at: datetime


class PredictResponse(BaseModel):
    return_probability: float
    model_version: str