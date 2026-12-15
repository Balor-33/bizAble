from decimal import Decimal

import pytest
from sqlalchemy import text
from sqlalchemy.exc import IntegrityError

from app.db import get_engine
from app.errors import AppError
from app.services import money
from app.services.esewa import sign


def test_line_total_rounds_half_up():
    assert money.line_total(Decimal("2.5"), 12000) == 30000
    assert money.line_total(Decimal("0.333"), 100) == 33         # 33.3 → 33
    assert money.line_total(Decimal("0.125"), 4) == 1            # 0.5 → 1 (half up)
    assert money.line_total(Decimal("1.005"), 100) == 101        # 100.5 → 101


def test_percent_discount_rounds_half_up():
    assert money.discount(110000, "percent", Decimal("10"), None) == 11000
    assert money.discount(105, "percent", Decimal("10"), None) == 11     # 10.5 → 11
    assert money.discount(999, "percent", Decimal("12.5"), None) == 125  # 124.875 → 125


def test_amount_discount_above_subtotal_refused():
    with pytest.raises(AppError):
        money.discount(1000, "amount", None, 1001)


def test_formats():
    assert money.esewa_amount(99000) == "990.00"
    assert money.esewa_amount(5) == "0.05"
    assert money.format_rs(99000) == "Rs 990"
    assert money.format_rs(12460050) == "Rs 1,24,600.50"
    assert money.parse_amount("1,000.0") == 100000
    assert money.qty_str(Decimal("2.500")) == "2.5"
    assert money.qty_str(Decimal("10.000")) == "10"


def test_esewa_signature_matches_published_example():
    message = "total_amount=110,transaction_uuid=241028,product_code=EPAYTEST"
    assert sign(message, "8gBm/:&EnhH.1/q") == "i94zsd3oXF6ZsSr/kGqT4sSzYQzjj1W/waxjWyRwaME="


async def test_database_refuses_wrong_total(owner):
    async with get_engine().connect() as conn:
        biz = (await conn.execute(text("SELECT id FROM businesses"))).scalar_one()
        cp = (await conn.execute(text(
            "INSERT INTO counterparties (business_id, kind, name) VALUES (:b, 'customer', 'X') RETURNING id"
        ), {"b": biz})).scalar_one()
        with pytest.raises(IntegrityError):
            await conn.execute(text(
                "INSERT INTO invoices (business_id, direction, counterparty_id, status, subtotal_paisa, total_paisa)"
                " VALUES (:b, 'sale', :c, 'draft', 1000, 999)"
            ), {"b": biz, "c": cp})
        await conn.rollback()
