from typing import Literal

from pydantic import Field, model_validator

from .common import CamelModel, NonNegativeQty, OutModel, Qty, Unit


def marked_up(cost_paisa: int) -> int:
    """The selling price when only the cost is known: cost plus 25%, to the rupee (half
    a rupee up, as the app shows it)."""
    return (cost_paisa * 125 + 5000) // 10000 * 100


class ProductIn(CamelModel):
    name: str = Field(min_length=1, max_length=120)
    # Selling price per unit; left out with a cost price, it is the cost plus 25%.
    price_paisa: int | None = Field(default=None, ge=0)
    cost_price_paisa: int | None = Field(default=None, ge=0)   # what the shop pays per unit
    unit: Unit = "pcs"
    tracks_stock: bool = True
    stock: NonNegativeQty | None = None          # opening stock, written as a restock
    low_stock_threshold: NonNegativeQty | None = None
    image_url: str | None = None

    @model_validator(mode="after")
    def _service(self):
        if not self.tracks_stock and (self.stock or self.low_stock_threshold):
            raise ValueError("A product that does not track stock has no stock or threshold")
        if self.price_paisa is None:
            if self.cost_price_paisa is None:
                raise ValueError("Give a selling price, or a cost price to sell at 25% above it")
            self.price_paisa = marked_up(self.cost_price_paisa)
        return self


class ProductPatch(CamelModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    price_paisa: int | None = Field(default=None, ge=0)
    cost_price_paisa: int | None = Field(default=None, ge=0)
    low_stock_threshold: NonNegativeQty | None = None
    image_url: str | None = None


class ProductOut(OutModel):
    id: str
    name: str
    price_paisa: int
    cost_price_paisa: int | None = None
    unit: str
    tracks_stock: bool
    stock: str | None
    low_stock_threshold: str | None
    is_low_stock: bool
    image_url: str | None
    archived: bool
    # From the last 30 days of sales, for suggestions in the app.
    sold_last_30_days: str = "0"
    usual_quantities: list[str] = []       # most common amounts sold at once, most common first
    suggested_order: str | None = None     # how much to order when stock is low
    on_order: str | None = None            # asked of a dealer and not billed yet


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
    overdue_paisa: int = 0      # the part of unpaid_paisa past its due date
    invoice_count: int = 0
