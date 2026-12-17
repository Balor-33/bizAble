from datetime import date
from decimal import Decimal
from typing import Annotated, Literal

from pydantic import AfterValidator, BeforeValidator, Field, model_validator

from .common import CamelModel, OutModel, Phone, PositiveQty, Unit, _decimal


def _percent(d: Decimal) -> Decimal:
    if d < 0 or d > 100:
        raise ValueError("A percent discount is from 0 to 100")
    if d.as_tuple().exponent < -2:  # type: ignore[operator]
        raise ValueError("Use at most 2 decimal places")
    return d


Percent = Annotated[Decimal, BeforeValidator(_decimal), AfterValidator(_percent)]


class CustomerRef(CamelModel):
    name: str = Field(min_length=1, max_length=120)
    phone: Phone | None = None


class LineIn(CamelModel):
    product_id: str | None = None
    description: str | None = Field(default=None, max_length=200)
    quantity: PositiveQty
    unit: Unit | None = None
    rate_paisa: int | None = Field(default=None, ge=0, le=10**11)

    @model_validator(mode="after")
    def _needs(self):
        if not self.product_id:
            if not (self.description and self.description.strip()):
                raise ValueError("A line without a product needs a description")
            if self.rate_paisa is None:
                raise ValueError("A line without a product needs a rate")
        return self


class DiscountIn(CamelModel):
    type: Literal["percent", "amount"]
    value: Percent | None = None          # percent
    value_paisa: int | None = Field(default=None, ge=0)   # amount

    @model_validator(mode="after")
    def _shape(self):
        if self.type == "percent" and self.value is None:
            raise ValueError("A percent discount needs value, such as \"10\"")
        if self.type == "amount" and self.value_paisa is None:
            raise ValueError("An amount discount needs valuePaisa")
        return self


class InvoiceIn(CamelModel):
    customer: CustomerRef | None = None
    customer_id: str | None = None
    lines: list[LineIn] = Field(min_length=1, max_length=100)
    discount: DiscountIn | None = None
    note: str | None = Field(default=None, max_length=500)
    issue: bool = False
    # Ignored: nothing is ever sold beyond stock. Kept so requests from older apps still parse.
    allow_negative_stock: bool = False
    # Paid on the spot in cash: issued and marked paid at once; the customer is optional.
    cash_sale: bool = False
    # The day it should be paid by; left out, 30 days after it is issued.
    due_on: date | None = None

    @model_validator(mode="after")
    def _one_customer(self):
        if self.customer is not None and self.customer_id is not None:
            raise ValueError("Give either customer or customerId")
        if self.customer is None and self.customer_id is None and not self.cash_sale:
            raise ValueError("Give either customer or customerId")
        return self


class InvoicePatch(CamelModel):
    customer: CustomerRef | None = None
    customer_id: str | None = None
    lines: list[LineIn] | None = Field(default=None, min_length=1, max_length=100)
    discount: DiscountIn | None = None
    note: str | None = Field(default=None, max_length=500)
    # The only change an issued, unpaid invoice takes.
    due_on: date | None = None


class IssueIn(CamelModel):
    # Ignored: nothing is ever sold beyond stock. Kept so requests from older apps still parse.
    allow_negative_stock: bool = False


class MarkPaidIn(CamelModel):
    method: Literal["cash"] = "cash"
    # A part payment; leave it out to pay all that is still owed.
    amount_paisa: int | None = Field(default=None, gt=0)


class ShareIn(CamelModel):
    channel: Literal["native", "demo_messenger"] = "native"


class PartyOut(OutModel):
    id: str
    name: str
    phone: str | None


class MatchOut(OutModel):
    product_id: str
    product_name: str
    reason: Literal["same_name", "similar_name", "previous_bill"]


class LineOut(OutModel):
    id: str
    product_id: str | None
    description: str
    quantity: str
    unit: str
    rate_paisa: int
    line_total_paisa: int
    match: MatchOut | None = None
    accept_action: str | None = None
    stock_quantity: str | None = None
    returned_quantity: str = "0"


class DiscountOut(OutModel):
    type: str
    value: str | None = None
    value_paisa: int | None = None


class ReturnLineOut(OutModel):
    line_id: str
    description: str
    quantity: str
    unit: str
    amount_paisa: int


class ReturnOut(OutModel):
    id: str
    amount_paisa: int
    refund_method: Literal["cash", "esewa", "none"]   # none: it came off what was still owed
    reason: str | None
    lines: list[ReturnLineOut]
    created_at: str


class InvoiceOut(OutModel):
    id: str
    number: str | None
    status: str
    customer: PartyOut | None = None
    dealer: PartyOut | None = None
    lines: list[LineOut]
    subtotal_paisa: int
    discount: DiscountOut | None
    discount_paisa: int
    total_paisa: int
    returned_paisa: int = 0
    paid_paisa: int = 0                 # paid so far, in one payment or several
    amount_due_paisa: int = 0           # total less returns less what was paid
    returns: list[ReturnOut] = []
    note: str | None
    issued_at: str | None
    due_on: str | None = None           # YYYY-MM-DD: should be paid by this day
    overdue_days: int = 0               # days past due_on while still owed
    paid_at: str | None
    cancelled_at: str | None = None
    decided_at: str | None = None
    reject_reason: str | None = None
    payment_method: str | None
    pay_url: str | None
    created_at: str


class ShareOut(OutModel):
    text: str
    pay_url: str
    qr_png_url: str


class AcceptLineIn(CamelModel):
    line_id: str
    action: Literal["add_to_product", "create_product", "no_stock"]
    product_id: str | None = None
    stock_quantity: PositiveQty | None = None
    name: str | None = Field(default=None, max_length=120)
    price_paisa: int | None = Field(default=None, ge=0)
    unit: Unit | None = None
    low_stock_threshold: PositiveQty | None = None

    @model_validator(mode="after")
    def _shape(self):
        if self.action == "add_to_product" and not self.product_id:
            raise ValueError("add_to_product needs productId")
        return self


class AcceptIn(CamelModel):
    lines: list[AcceptLineIn] = Field(min_length=1)
    pay_now: bool = False


class RejectIn(CamelModel):
    reason: str = Field(min_length=1, max_length=300)


class CheckoutOut(OutModel):
    payment_id: str
    flow: str = "epay"          # "epay": open checkout_url in a browser; "intent": it opens the eSewa app
    checkout_url: str


class AcceptOut(OutModel):
    bill: InvoiceOut
    payment: CheckoutOut | None = None


class PaymentOut(OutModel):
    id: str
    invoice_id: str
    provider: str
    status: str
    amount_paisa: int
    invoice_status: str
    created_at: str
    completed_at: str | None


class ReturnLineIn(CamelModel):
    line_id: str
    quantity: PositiveQty


class ReturnIn(CamelModel):
    lines: list[ReturnLineIn] = Field(min_length=1, max_length=100)
    # How the money went back, when the invoice or bill was already paid.
    refund_method: Literal["Cash", "eSewa"] | None = None
    reason: str | None = Field(default=None, max_length=300)


class ReturnResult(OutModel):
    invoice: InvoiceOut
    return_record: ReturnOut
    message_text: str | None = None     # for the customer, ready to share
    customer_messaged: bool = False     # sent to the demo messenger
