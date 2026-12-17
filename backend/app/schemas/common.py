"""Shared pieces of request and response models."""

import re
from datetime import UTC, datetime, timedelta
from decimal import Decimal, InvalidOperation
from typing import Annotated, Generic, Literal, TypeVar
from zoneinfo import ZoneInfo

from pydantic import AfterValidator, BaseModel, BeforeValidator, ConfigDict
from pydantic.alias_generators import to_camel

UNITS = ("pcs", "dozen", "packet", "kg", "g", "l", "ml", "m", "hour", "session", "job")
Unit = Literal["pcs", "dozen", "packet", "kg", "g", "l", "ml", "m", "hour", "session", "job"]


class CamelModel(BaseModel):
    # Text is trimmed first, so a name of only spaces counts as empty and is refused.
    model_config = ConfigDict(alias_generator=to_camel, populate_by_name=True, extra="forbid",
                              str_strip_whitespace=True)


class OutModel(BaseModel):
    model_config = ConfigDict(alias_generator=to_camel, populate_by_name=True)


T = TypeVar("T")


class Page(OutModel, Generic[T]):
    items: list[T]
    next_cursor: str | None = None


def _decimal(value: object) -> Decimal:
    if isinstance(value, bool):
        raise ValueError("Must be a number")
    if isinstance(value, float):
        value = repr(value)
    try:
        d = Decimal(str(value).strip())
    except (InvalidOperation, ValueError) as exc:
        raise ValueError("Must be a number such as \"2.5\"") from exc
    if not d.is_finite():
        raise ValueError("Must be a number such as \"2.5\"")
    if d.as_tuple().exponent < -3:  # type: ignore[operator]
        raise ValueError("Use at most 3 decimal places")
    if abs(d) >= Decimal("1000000000"):
        raise ValueError("Too large")
    return d


Qty = Annotated[Decimal, BeforeValidator(_decimal)]


def _positive(d: Decimal) -> Decimal:
    if d <= 0:
        raise ValueError("Must be above zero")
    return d


def _non_negative(d: Decimal) -> Decimal:
    if d < 0:
        raise ValueError("Must be zero or more")
    return d


PositiveQty = Annotated[Decimal, BeforeValidator(_decimal), AfterValidator(_positive)]
NonNegativeQty = Annotated[Decimal, BeforeValidator(_decimal), AfterValidator(_non_negative)]


_NEPALI_DIGITS = str.maketrans("०१२३४५६७८९", "0123456789")


def not_ahead(at: datetime | None) -> None:
    """A record's time can be a little ahead (a phone's clock runs fast), never days ahead."""
    if at is not None and at.tzinfo is not None and at > datetime.now(UTC) + timedelta(hours=12):
        raise ValueError("That date has not come yet. Pick today or an earlier day.")


def normalize_phone(value: str) -> str:
    """Accept 98…, 0977…, +977…; return E.164. Nepali mobiles get +977."""
    raw = re.sub(r"[\s\-()]", "", (value or "").translate(_NEPALI_DIGITS))
    if raw.startswith("00"):
        raw = "+" + raw[2:]
    if not raw.startswith("+"):
        if re.fullmatch(r"9[78]\d{8}", raw) or re.fullmatch(r"0?1\d{6,7}", raw):
            raw = "+977" + raw.lstrip("0")
        elif re.fullmatch(r"977\d{8,10}", raw):
            raw = "+" + raw
        else:
            raise ValueError("Enter a phone number such as 9812345678")
    if not re.fullmatch(r"\+[1-9]\d{6,14}", raw):
        raise ValueError("Enter a phone number such as 9812345678")
    return raw


Phone = Annotated[str, AfterValidator(normalize_phone)]


def local_phone(e164: str | None) -> str | None:
    """+9779812345678 → 9812345678 for messages people read."""
    if e164 and e164.startswith("+977"):
        return e164[4:]
    return e164


def iso(dt: datetime | None, tz: str = "Asia/Kathmandu") -> str | None:
    if dt is None:
        return None
    return dt.astimezone(ZoneInfo(tz)).isoformat(timespec="seconds")
