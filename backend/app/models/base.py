from datetime import UTC, datetime
from decimal import Decimal
from uuid import UUID, uuid4

from sqlalchemy import DateTime, Numeric
from sqlalchemy.dialects.postgresql import UUID as PgUUID
from sqlalchemy.orm import DeclarativeBase, mapped_column


def utcnow() -> datetime:
    return datetime.now(UTC)


class Base(DeclarativeBase):
    type_annotation_map = {
        UUID: PgUUID(as_uuid=True),
        Decimal: Numeric(12, 3),
        datetime: DateTime(timezone=True),
    }


def pk():
    return mapped_column(primary_key=True, default=uuid4)


def created():
    return mapped_column(default=utcnow)
