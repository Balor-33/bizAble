"""Cost of goods sold, so profit is sales less what the goods cost less the other expenses.

A sale record carries cost_paisa: what the goods it sold cost the shop, taken when it was made.
It is null when a stocked product had no cost price yet (the report then says how much of the
sales had no known cost). An expense carries stock_paisa: the part of it that bought stock,
which is not an expense of the month it was paid but becomes cost when the goods sell.
"""

from decimal import Decimal
from uuid import UUID

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..models import Invoice, InvoiceLine, Product
from . import money


def goods_cost(product: Product | None, quantity: Decimal | None) -> int | None:
    """What `quantity` of a product cost the shop. A service costs nothing in goods; a product with
    no cost price, or no product at all, is unknown."""
    if product is None:
        return None
    if not product.tracks_stock:
        return 0
    if product.cost_price_paisa is None or quantity is None:
        return None
    return money.to_paisa(quantity * product.cost_price_paisa)


def receive(product: Product, quantity: Decimal, unit_cost: int, stock_before: Decimal | None) -> None:
    """Goods came in at `unit_cost` each: the product's cost price becomes the average of what is
    already on the shelf and the new goods, weighted by quantity. Buying 10 kg at 100 then 10 kg at
    120 costs 110 a kg. Stock below zero, or a product with no cost yet, takes the new cost."""
    held = max(stock_before or Decimal(0), Decimal(0)) if product.tracks_stock else Decimal(0)
    if product.cost_price_paisa is None or held == 0 or quantity <= 0:
        product.cost_price_paisa = unit_cost
        return
    total = held * product.cost_price_paisa + quantity * unit_cost
    product.cost_price_paisa = int((total / (held + quantity)).quantize(Decimal(1)))


def set_invoice_cost(invoice: Invoice, products: dict[UUID, Product]) -> None:
    """At issue: each line's cost and the invoice's (null if a product line's is unknown). A line
    with no product, such as a delivery charge, takes nothing off the shelf and costs nothing."""
    total: int | None = 0
    for line in invoice.lines:
        line.cost_paisa = goods_cost(products.get(line.product_id), line.quantity) if line.product_id else 0
        total = None if total is None or line.cost_paisa is None else total + line.cost_paisa
    invoice.cost_paisa = total


def share(amount: int, part: int | None, whole: int) -> int | None:
    """`amount`'s share of `part` out of `whole`, rounded: a payment's share of an invoice's cost."""
    if part is None or whole <= 0:
        return None
    return money.to_paisa(Decimal(amount) * part / whole)


def payment_cost(invoice: Invoice, amount: int) -> int | None:
    """Cost of goods for a payment (or a minus refund) on a sale invoice."""
    return share(amount, invoice.cost_paisa, invoice.total_paisa)


async def bill_stock_part(session: AsyncSession, invoice: Invoice, amount: int) -> int:
    """The part of a payment (or refund) on a dealer's bill that paid for goods put into stock."""
    stocked = (await session.execute(
        select(func.coalesce(func.sum(InvoiceLine.line_total_paisa), 0))
        .where(InvoiceLine.invoice_id == invoice.id, InvoiceLine.stock_quantity.is_not(None))
    )).scalar_one()
    return share(amount, int(stocked), invoice.subtotal_paisa) or 0
