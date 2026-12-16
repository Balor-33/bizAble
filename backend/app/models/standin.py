from datetime import datetime
from typing import Any
from uuid import UUID

from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, created, pk, utcnow


class EsewaStandin(Base):
    """A payment the stand-in eSewa was asked for. Only used with ESEWA_MODE=standin."""
    __tablename__ = "esewa_standin"
    id: Mapped[UUID] = pk()
    flow: Mapped[str]
    product_code: Mapped[str]
    transaction_uuid: Mapped[str]
    amount: Mapped[str]
    amount_paisa: Mapped[int]
    status: Mapped[str]
    complete_after: Mapped[datetime | None]
    ref_code: Mapped[str | None]
    booking_id: Mapped[str | None]
    correlation_id: Mapped[str | None]
    success_url: Mapped[str | None]
    failure_url: Mapped[str | None]
    callback_url: Mapped[str | None]
    redirect_url: Mapped[str | None]
    properties: Mapped[dict[str, Any] | None] = mapped_column(JSONB)
    created_at: Mapped[datetime] = created()
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)
