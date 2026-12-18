from datetime import date, datetime
from decimal import Decimal
from uuid import UUID

from sqlalchemy import ForeignKey, Numeric
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, created, pk, utcnow


class User(Base):
    __tablename__ = "users"
    id: Mapped[UUID] = pk()
    google_sub: Mapped[str | None]
    email: Mapped[str | None]
    name: Mapped[str] = mapped_column(default="")
    is_guest: Mapped[bool] = mapped_column(default=False)
    guest_device_id: Mapped[str | None]
    created_at: Mapped[datetime] = created()


class RefreshToken(Base):
    __tablename__ = "refresh_tokens"
    id: Mapped[UUID] = pk()
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    token_hash: Mapped[str]
    expires_at: Mapped[datetime]
    revoked_at: Mapped[datetime | None]
    created_at: Mapped[datetime] = created()


class Business(Base):
    __tablename__ = "businesses"
    id: Mapped[UUID] = pk()
    name: Mapped[str]
    owner_name: Mapped[str] = mapped_column(default="")
    location: Mapped[str] = mapped_column(default="")
    currency: Mapped[str] = mapped_column(default="NPR")
    timezone: Mapped[str] = mapped_column(default="Asia/Kathmandu")
    is_sample: Mapped[bool] = mapped_column(default=False)
    invoice_seq: Mapped[int] = mapped_column(default=0)
    overdue_reminded_on: Mapped[date | None]
    created_at: Mapped[datetime] = created()
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)


class Membership(Base):
    __tablename__ = "memberships"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    business_id: Mapped[UUID] = mapped_column(ForeignKey("businesses.id", ondelete="CASCADE"), primary_key=True)
    role: Mapped[str] = mapped_column(default="owner")
    created_at: Mapped[datetime] = created()


class Preferences(Base):
    __tablename__ = "preferences"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"), primary_key=True)
    language: Mapped[str] = mapped_column(default="en")
    high_contrast: Mapped[bool] = mapped_column(default=False)
    voice_assisted: Mapped[bool] = mapped_column(default=False)
    simplified: Mapped[bool] = mapped_column(default=False)
    reduced_motion: Mapped[bool] = mapped_column(default=False)
    text_size: Mapped[int] = mapped_column(default=100)
    speech_rate: Mapped[Decimal] = mapped_column(Numeric(3, 2), default=Decimal("1.00"))
    onboarding_completed: Mapped[bool] = mapped_column(default=False)
    calendar: Mapped[str] = mapped_column(default="bs")
    online_voice: Mapped[bool] = mapped_column(default=True)
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)


class Device(Base):
    __tablename__ = "devices"
    id: Mapped[UUID] = pk()
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id", ondelete="CASCADE"))
    fcm_token: Mapped[str]
    platform: Mapped[str]
    last_seen_at: Mapped[datetime] = mapped_column(default=utcnow)
    created_at: Mapped[datetime] = created()
