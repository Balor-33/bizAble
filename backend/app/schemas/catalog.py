from typing import Literal

from pydantic import Field, model_validator

from .common import CamelModel, NonNegativeQty, OutModel, Qty, Unit


class ProductIn(CamelModel):
    name: str = Field(min_length=1, max_length=120)
    price_paisa: int = Field(ge=0)
    unit: Unit = "pcs"
    tracks_stock: bool = True
    stock: NonNegativeQty | None = None          # opening stock, written as a restock
    low_stock_threshold: NonNegativeQty | None = None
    image_url: str | None = None

    @model_validator(mode="after")
    def _service(self):
        if not self.tracks_stock and (self.stock or self.low_stock_threshold):
            raise ValueError("A product that does not track stock has no stock or threshold")
        return self


class ProductPatch(CamelModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    price_paisa: int | None = Field(default=None, ge=0)
    low_stock_threshold: NonNegativeQty | None = None
    image_url: str | None = None


class ProductOut(OutModel):
    id: str
    name: str
    price_paisa: int
    unit: str
    tracks_stock: bool
    stock: str | None
    low_stock_threshold: str | None
    is_low_stock: bool
    image_url: str | None
    archived: bool


class StockAdjustmentIn(CamelModel):
    delta: Qty
    reason: Literal["restock", "correction", "damaged"]
    note: str | None = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def _sign(self):
        if self.delta == 0:
            raise ValueError("The change cannot be zero")
        if self.reason == "restock" and self.delta < 0:
            raise ValueError("A restock adds stock; use correction or damaged to remove it")
        if self.reason == "damaged" and self.delta > 0:
            raise ValueError("Damaged stock is removed; send a negative change")
        return self


class StockMovementOut(OutModel):
    id: str
    delta: str
    stock_after: str
    reason: str
    note: str | None
    invoice_id: str | None
    invoice_number: str | None
    transaction_id: str | None
    created_at: str


class CustomerIn(CamelModel):
    name: str = Field(min_length=1, max_length=120)
    phone: str | None = None


class CustomerPatch(CamelModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    phone: str | None = None


class CustomerOut(OutModel):
    id: str
    name: str
    phone: str | None
    unpaid_paisa: int = 0
    invoice_count: int = 0
