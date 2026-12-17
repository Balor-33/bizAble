from datetime import datetime
from uuid import UUID

from sqlalchemy import ForeignKey, Identity
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, created, pk


class DemoDealer(Base):
    __tablename__ = "demo_dealers"
    id: Mapped[UUID] = pk()
    name: Mapped[str]
    code: Mapped[str]
    phone: Mapped[str]
    location: Mapped[str]
    category: Mapped[str]
    bill_seq: Mapped[int] = mapped_column(default=0)


class DemoEvent(Base):
    __tablename__ = "demo_events"
    id: Mapped[int] = mapped_column(Identity(always=True), primary_key=True)
    demo_dealer_id: Mapped[UUID] = mapped_column(ForeignKey("demo_dealers.id", ondelete="CASCADE"))
    invoice_id: Mapped[UUID | None] = mapped_column(ForeignKey("invoices.id", ondelete="CASCADE"))
    order_id: Mapped[UUID | None] = mapped_column(ForeignKey("orders.id", ondelete="CASCADE"))
    type: Mapped[str]
    message: Mapped[str]
    created_at: Mapped[datetime] = created()


class DemoMessage(Base):
    __tablename__ = "demo_messages"
    id: Mapped[int] = mapped_column(Identity(always=True), primary_key=True)
    business_id: Mapped[UUID] = mapped_column(ForeignKey("businesses.id", ondelete="CASCADE"))
    invoice_id: Mapped[UUID] = mapped_column(ForeignKey("invoices.id", ondelete="CASCADE"))
    to_phone: Mapped[str]
    to_name: Mapped[str]
    body: Mapped[str]
    kind: Mapped[str] = mapped_column(default="bill")   # bill | return
    created_at: Mapped[datetime] = created()
