from datetime import datetime
from typing import Literal

from pydantic import Field, model_validator

from .catalog import ProductOut
from .common import CamelModel, OutModel, PositiveQty, Unit, not_ahead

PaymentMethodApi = Literal["Cash", "eSewa", "Khalti", "Bank"]
METHOD_TO_DB = {"Cash": "cash", "eSewa": "esewa", "Khalti": "khalti", "Bank": "bank"}
METHOD_TO_API = {v: k for k, v in METHOD_TO_DB.items()}


class TransactionIn(CamelModel):
    type: Literal["sale", "expense"]
    description: str = Field(min_length=1, max_length=300)
    category: str = Field(min_length=1, max_length=80)
    amount_paisa: int = Field(gt=0)
    occurred_at: datetime | None = None
    quantity: PositiveQty | None = None
    unit: Unit | None = None
    unit_price_paisa: int | None = Field(default=None, ge=0)
    payment_method: PaymentMethodApi | None = None
    product_id: str | None = None
    source: Literal["manual", "assistant_text", "assistant_voice"] = "manual"
    # A purchase naming a product puts stock in and sets its cost price.
    # Ignored: nothing is ever sold beyond stock. Kept so requests from older apps still parse.
    allow_negative_stock: bool = False

    @model_validator(mode="after")
    def _product_sale(self):
        if self.occurred_at is not None and self.occurred_at.tzinfo is None:
            raise ValueError("occurredAt needs a time zone offset, such as +05:45")
        not_ahead(self.occurred_at)
        if self.product_id and self.quantity is None:
            raise ValueError("A record naming a product needs a quantity")
        return self


class TransactionPatch(CamelModel):
    description: str | None = Field(default=None, min_length=1, max_length=300)
    category: str | None = Field(default=None, min_length=1, max_length=80)
    amount_paisa: int | None = Field(default=None, gt=0)
    occurred_at: datetime | None = None
    payment_method: PaymentMethodApi | None = None
    unit_price_paisa: int | None = Field(default=None, ge=0)

    @model_validator(mode="after")
    def _when(self):
        not_ahead(self.occurred_at)
        return self


class TransactionOut(OutModel):
    id: str
    type: str
    description: str
    category: str
    amount_paisa: int
    occurred_at: str
    quantity: str | None
    unit: str | None
    unit_price_paisa: int | None
    payment_method: str | None
    product_id: str | None
    invoice_id: str | None
    source: str
    # Sales: what the goods sold cost the shop (null when a product had no cost price).
    cost_paisa: int | None = None
    # Expenses: the part that bought stock (it counts as cost when the goods sell).
    stock_paisa: int = 0
    created_at: str


class TransactionWithProduct(OutModel):
    transaction: TransactionOut
    product: ProductOut | None = None
