"""How fast products sell, for the app's quantity and reorder suggestions."""

import math
from collections import defaultdict
from datetime import UTC, datetime, timedelta
from decimal import Decimal
from uuid import UUID

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..models import Order, Product, StockMovement
from .money import qty_str

# Stock leaving (or coming back) because of a sale.
SALE_REASONS = ("sale", "invoice_issued", "sale_deleted", "invoice_cancelled", "sale_returned")
# Cover this many days of sales when ordering more.
COVER_DAYS = 14


def suggested_order(product: Product, sold_30: Decimal, on_order: Decimal) -> Decimal | None:
    """Enough for two weeks of sales plus the low-stock line, less what is there and on order.
    Whole units, at least 1, and only when the product is low or will be soon."""
    if not product.tracks_stock or product.stock is None:
        return None
    daily = sold_30 / 30
    threshold = product.low_stock_threshold or Decimal(0)
    need = daily * COVER_DAYS + threshold - product.stock - on_order
    soon = product.is_low_stock or (daily > 0 and product.stock - daily * 7 <= threshold)
    if not soon or need <= 0:
        return None
    return Decimal(max(1, math.ceil(need)))


async def stats(session: AsyncSession, business_id: UUID, products: list[Product]) -> dict[UUID, dict]:
    ids = [p.id for p in products]
    if not ids:
        return {}
    now = datetime.now(UTC)
    sold = dict((await session.execute(
        select(StockMovement.product_id, -func.sum(StockMovement.delta))
        .where(StockMovement.business_id == business_id, StockMovement.product_id.in_(ids),
               StockMovement.reason.in_(SALE_REASONS), StockMovement.created_at >= now - timedelta(days=30))
        .group_by(StockMovement.product_id)
    )).all())
    usual: dict[UUID, list[str]] = defaultdict(list)
    rows = (await session.execute(
        select(StockMovement.product_id, -StockMovement.delta, func.count())
        .where(StockMovement.business_id == business_id, StockMovement.product_id.in_(ids),
               StockMovement.reason.in_(("sale", "invoice_issued")),
               StockMovement.created_at >= now - timedelta(days=90))
        .group_by(StockMovement.product_id, StockMovement.delta)
        .order_by(func.count().desc(), (-StockMovement.delta).asc())
    )).all()
    for product_id, quantity, _ in rows:
        if len(usual[product_id]) < 3:
            usual[product_id].append(qty_str(quantity))
    ordered = dict((await session.execute(
        select(Order.product_id, func.sum(Order.quantity))
        .where(Order.business_id == business_id, Order.product_id.in_(ids), Order.status == "sent")
        .group_by(Order.product_id)
    )).all())
    out = {}
    for p in products:
        sold_30 = max(Decimal(sold.get(p.id) or 0), Decimal(0))
        on_order = Decimal(ordered.get(p.id) or 0)
        out[p.id] = {
            "sold_last_30_days": qty_str(sold_30),
            "usual_quantities": usual.get(p.id, []),
            "suggested_order": qty_str(suggested_order(p, sold_30, on_order)),
            "on_order": qty_str(on_order) if on_order else None,
        }
    return out
