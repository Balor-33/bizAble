from datetime import date, datetime
from decimal import Decimal
from typing import Any
from uuid import UUID

from sqlalchemy import ForeignKey, Numeric
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .base import Base, created, pk, utcnow


class Counterparty(Base):
    __tablename__ = "counterparties"
    id: Mapped[UUID] = pk()
    business_id: Mapped[UUID] = mapped_column(ForeignKey("businesses.id", ondelete="CASCADE"))
    kind: Mapped[str]
    name: Mapped[str]
    phone: Mapped[str | None]
    demo_dealer_id: Mapped[UUID | None] = mapped_column(ForeignKey("demo_dealers.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = created()
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)


class Invoice(Base):
    __tablename__ = "invoices"
    id: Mapped[UUID] = pk()
    business_id: Mapped[UUID] = mapped_column(ForeignKey("businesses.id", ondelete="CASCADE"))
    direction: Mapped[str]
    number: Mapped[str | None]
    counterparty_id: Mapped[UUID] = mapped_column(ForeignKey("counterparties.id"))
    status: Mapped[str]
    subtotal_paisa: Mapped[int] = mapped_column(default=0)
    discount_type: Mapped[str | None]
    discount_percent: Mapped[Decimal | None] = mapped_column(Numeric(5, 2))
    discount_paisa: Mapped[int] = mapped_column(default=0)
    total_paisa: Mapped[int] = mapped_column(default=0)
    returned_paisa: Mapped[int] = mapped_column(default=0)
    paid_paisa: Mapped[int] = mapped_column(default=0)
    due_on: Mapped[date | None]   # a sale invoice should be paid by this day
    cost_paisa: Mapped[int | None]
    note: Mapped[str | None]
    pay_token: Mapped[str | None]
    payment_method: Mapped[str | None]
    reject_reason: Mapped[str | None]
    issued_at: Mapped[datetime | None]
    decided_at: Mapped[datetime | None]
    paid_at: Mapped[datetime | None]
    cancelled_at: Mapped[datetime | None]
    created_by: Mapped[UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = created()
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)

    counterparty: Mapped[Counterparty] = relationship(lazy="raise")
    lines: Mapped[list["InvoiceLine"]] = relationship(
        order_by="InvoiceLine.position", cascade="all, delete-orphan", lazy="raise"
    )
    returns: Mapped[list["Return"]] = relationship(
        order_by="Return.created_at", cascade="all, delete-orphan", lazy="raise"
    )

    @property
    def amount_due_paisa(self) -> int:
        """What is still to be paid: the total less what was returned and what was paid."""
        return self.total_paisa - self.returned_paisa - self.paid_paisa


class InvoiceLine(Base):
    __tablename__ = "invoice_lines"
    id: Mapped[UUID] = pk()
    invoice_id: Mapped[UUID] = mapped_column(ForeignKey("invoices.id", ondelete="CASCADE"))
    position: Mapped[int]
    product_id: Mapped[UUID | None] = mapped_column(ForeignKey("products.id"))
    description: Mapped[str]
    unit: Mapped[str]
    quantity: Mapped[Decimal]
    rate_paisa: Mapped[int]
    line_total_paisa: Mapped[int]
    cost_paisa: Mapped[int | None]
    accept_action: Mapped[str | None]
    stock_quantity: Mapped[Decimal | None]
    returned_quantity: Mapped[Decimal] = mapped_column(Numeric(12, 3), default=Decimal(0))


class Return(Base):
    """Goods coming back on an invoice (from a customer) or going back on a bill (to a dealer)."""
    __tablename__ = "returns"
    id: Mapped[UUID] = pk()
    business_id: Mapped[UUID] = mapped_column(ForeignKey("businesses.id", ondelete="CASCADE"))
    invoice_id: Mapped[UUID] = mapped_column(ForeignKey("invoices.id", ondelete="CASCADE"))
    amount_paisa: Mapped[int]
    refund_method: Mapped[str]
    reason: Mapped[str | None]
    transaction_id: Mapped[UUID | None] = mapped_column(ForeignKey("transactions.id", ondelete="SET NULL"))
    created_by: Mapped[UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = created()

    lines: Mapped[list["ReturnLine"]] = relationship(cascade="all, delete-orphan", lazy="selectin")


class ReturnLine(Base):
    __tablename__ = "return_lines"
    id: Mapped[UUID] = pk()
    return_id: Mapped[UUID] = mapped_column(ForeignKey("returns.id", ondelete="CASCADE"))
    invoice_line_id: Mapped[UUID] = mapped_column(ForeignKey("invoice_lines.id", ondelete="CASCADE"))
    quantity: Mapped[Decimal]
    amount_paisa: Mapped[int]


class Payment(Base):
    __tablename__ = "payments"
    id: Mapped[UUID] = pk()
    invoice_id: Mapped[UUID] = mapped_column(ForeignKey("invoices.id", ondelete="CASCADE"))
    provider: Mapped[str]
    amount_paisa: Mapped[int]
    status: Mapped[str]
    provider_ref: Mapped[str | None]
    provider_status: Mapped[str | None]
    raw: Mapped[dict[str, Any] | None] = mapped_column(JSONB)
    needs_refund: Mapped[bool] = mapped_column(default=False)
    created_by: Mapped[UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = created()
    last_checked_at: Mapped[datetime | None]
    completed_at: Mapped[datetime | None]


class Transaction(Base):
    __tablename__ = "transactions"
    id: Mapped[UUID] = pk()
    business_id: Mapped[UUID] = mapped_column(ForeignKey("businesses.id", ondelete="CASCADE"))
    type: Mapped[str]
    description: Mapped[str]
    category: Mapped[str]
    amount_paisa: Mapped[int]
    occurred_at: Mapped[datetime]
    quantity: Mapped[Decimal | None]
    unit: Mapped[str | None]
    unit_price_paisa: Mapped[int | None]
    payment_method: Mapped[str | None]
    product_id: Mapped[UUID | None] = mapped_column(ForeignKey("products.id"))
    invoice_id: Mapped[UUID | None] = mapped_column(ForeignKey("invoices.id"))
    # Sales: what the goods sold cost the shop (null if unknown). Expenses: the part that bought stock.
    cost_paisa: Mapped[int | None]
    stock_paisa: Mapped[int] = mapped_column(default=0)
    source: Mapped[str]
    created_by: Mapped[UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = created()
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)
    deleted_at: Mapped[datetime | None]
