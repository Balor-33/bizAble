from datetime import datetime
from decimal import Decimal
from uuid import UUID

from sqlalchemy import ForeignKey
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, created, pk, utcnow


class Product(Base):
    __tablename__ = "products"
    id: Mapped[UUID] = pk()
    business_id: Mapped[UUID] = mapped_column(ForeignKey("businesses.id", ondelete="CASCADE"))
    name: Mapped[str]
    price_paisa: Mapped[int]
    cost_price_paisa: Mapped[int | None]
    unit: Mapped[str] = mapped_column(default="pcs")
    tracks_stock: Mapped[bool] = mapped_column(default=True)
    stock: Mapped[Decimal | None]
    low_stock_threshold: Mapped[Decimal | None]
    image_url: Mapped[str | None]
    archived_at: Mapped[datetime | None]
    created_at: Mapped[datetime] = created()
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)

    @property
    def is_low_stock(self) -> bool:
        return (
            self.tracks_stock
            and self.stock is not None
            and self.low_stock_threshold is not None
            and self.stock <= self.low_stock_threshold
        )


class StockMovement(Base):
    __tablename__ = "stock_movements"
    id: Mapped[UUID] = pk()
    business_id: Mapped[UUID] = mapped_column(ForeignKey("businesses.id", ondelete="CASCADE"))
    product_id: Mapped[UUID] = mapped_column(ForeignKey("products.id", ondelete="CASCADE"))
    delta: Mapped[Decimal]
    stock_after: Mapped[Decimal]
    reason: Mapped[str]
    invoice_id: Mapped[UUID | None] = mapped_column(ForeignKey("invoices.id", ondelete="SET NULL"))
    transaction_id: Mapped[UUID | None] = mapped_column(ForeignKey("transactions.id", ondelete="SET NULL"))
    return_id: Mapped[UUID | None] = mapped_column(ForeignKey("returns.id", ondelete="SET NULL"))
    note: Mapped[str | None]
    created_by: Mapped[UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = created()


class Order(Base):
    """A shop asks a dealer for more of something (usually from a low-stock alert)."""
    __tablename__ = "orders"
    id: Mapped[UUID] = pk()
    business_id: Mapped[UUID] = mapped_column(ForeignKey("businesses.id", ondelete="CASCADE"))
    counterparty_id: Mapped[UUID] = mapped_column(ForeignKey("counterparties.id", ondelete="CASCADE"))
    product_id: Mapped[UUID | None] = mapped_column(ForeignKey("products.id", ondelete="SET NULL"))
    description: Mapped[str]
    quantity: Mapped[Decimal]
    unit: Mapped[str]
    note: Mapped[str | None]
    status: Mapped[str] = mapped_column(default="sent")
    bill_id: Mapped[UUID | None] = mapped_column(ForeignKey("invoices.id", ondelete="SET NULL"))
    created_by: Mapped[UUID | None] = mapped_column(ForeignKey("users.id", ondelete="SET NULL"))
    created_at: Mapped[datetime] = created()
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)
