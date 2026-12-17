"""Stock changes. Every change writes a stock_movements row; low stock is
announced only when the count crosses the threshold."""

from decimal import Decimal
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..errors import AppError
from ..models import Notification, Product, StockMovement
from .money import qty_str
from .notifications import notify


async def lock_products(session: AsyncSession, business_id: UUID, ids: set[UUID]) -> dict[UUID, Product]:
    """Lock in id order, so two requests never wait on each other in a circle."""
    if not ids:
        return {}
    rows = (await session.execute(
        select(Product).where(Product.business_id == business_id, Product.id.in_(ids))
        .order_by(Product.id).with_for_update()
    )).scalars().all()
    found = {p.id: p for p in rows}
    missing = ids - found.keys()
    if missing:
        raise AppError(404, "not_found", "One of the products was not found.", productId=str(next(iter(missing))))
    return found


def insufficient(product: Product, needed: Decimal) -> AppError:
    return AppError(
        409, "insufficient_stock",
        f"Only {qty_str(product.stock)} {product.unit} of {product.name} in stock.",
        productId=str(product.id), available=qty_str(product.stock), requested=qty_str(needed),
    )


async def move(
    session: AsyncSession,
    product: Product,
    delta: Decimal,
    reason: str,
    *,
    user_id: UUID | None = None,
    invoice_id: UUID | None = None,
    transaction_id: UUID | None = None,
    return_id: UUID | None = None,
    note: str | None = None,
) -> Notification | None:
    """Change a tracked product's stock. Returns a low_stock notification if it crossed the threshold.

    Stock never goes below zero: nothing is sold, removed or returned to a dealer that the count
    says is not there."""
    if not product.tracks_stock or delta == 0:
        return None
    before = product.stock or Decimal(0)
    after = before + delta
    if after < 0 and delta < 0:
        raise insufficient(product, -delta)
    product.stock = after
    session.add(StockMovement(
        business_id=product.business_id, product_id=product.id, delta=delta, stock_after=after,
        reason=reason, invoice_id=invoice_id, transaction_id=transaction_id, return_id=return_id, note=note,
        created_by=user_id,
    ))
    threshold = product.low_stock_threshold
    if threshold is not None and before > threshold >= after:
        return await notify(session, product.business_id, "low_stock", product_id=product.id,
                            product=product.name, stock=qty_str(after) or "0", unit=product.unit)
    return None
