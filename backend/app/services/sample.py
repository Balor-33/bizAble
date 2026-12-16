"""Sample business: Sarita Handicrafts in Pokhara, as in the app's demo data.

Used by guest sign-in and by the demo seed. The history is made from a fixed
seed, so charts look the same every time.
"""

import random
from datetime import UTC, datetime, timedelta
from decimal import Decimal
from zoneinfo import ZoneInfo

from sqlalchemy.ext.asyncio import AsyncSession

from ..models import Business, Counterparty, Product, StockMovement, Transaction

TZ = ZoneInfo("Asia/Kathmandu")

PRODUCTS = [
    # name, price (Rs), unit, stock, low-stock threshold
    ("Dhaka tote bag", 800, "pcs", "3", "5"),
    ("Felt laptop sleeve", 1800, "pcs", "18", "5"),
    ("Woven coin purse", 550, "pcs", "9", "5"),
    ("Lokta paper journal", 650, "pcs", "2", "5"),
    ("Jeera masino rice", 120, "kg", "25", "10"),
    ("Mustard oil", 320, "l", "8", "3"),
    ("Head massage", 800, "hour", None, None),
]


async def create_sample_business(session: AsyncSession, *, name: str = "Sarita Handicrafts",
                                 owner_name: str = "Sarita Adhikari", location: str = "Pokhara, Nepal",
                                 now: datetime | None = None) -> Business:
    business = Business(name=name, owner_name=owner_name, location=location, is_sample=True)
    session.add(business)
    await session.flush()

    products: list[Product] = []
    for pname, price, unit, stock, threshold in PRODUCTS:
        product = Product(
            business_id=business.id, name=pname, price_paisa=price * 100, unit=unit,
            tracks_stock=stock is not None,
            stock=Decimal(stock) if stock is not None else None,
            low_stock_threshold=Decimal(threshold) if threshold is not None else None,
        )
        products.append(product)
    session.add_all(products)
    await session.flush()
    for product in products:
        if product.stock is not None:
            session.add(StockMovement(
                business_id=business.id, product_id=product.id, delta=product.stock,
                stock_after=product.stock, reason="restock", note="Opening stock",
            ))

    session.add(Counterparty(business_id=business.id, kind="customer", name="Sita Gurung",
                             phone="+9779812345678"))

    now = (now or datetime.now(UTC)).astimezone(TZ)
    session.add_all(_history(business.id, products, now))
    await session.flush()
    return business


def _history(business_id, products: list[Product], now: datetime) -> list[Transaction]:
    tote, sleeve, purse, journal = products[:4]
    today = now.replace(hour=0, minute=0, second=0, microsecond=0)

    def sale(p: Product, qty: int, when: datetime) -> Transaction:
        return Transaction(
            business_id=business_id, type="sale", description=f"{qty} × {p.name}", category="Sale",
            amount_paisa=qty * p.price_paisa, occurred_at=when, quantity=Decimal(qty), unit=p.unit,
            unit_price_paisa=p.price_paisa, payment_method="cash", product_id=p.id, source="manual",
        )

    def expense(description: str, category: str, rupees: int, when: datetime) -> Transaction:
        return Transaction(
            business_id=business_id, type="expense", description=description, category=category,
            amount_paisa=rupees * 100, occurred_at=when, payment_method="cash", source="manual",
        )

    items: list[Transaction] = []
    for hour, minute, product, qty in ((10, 42, tote, 5), (10, 5, sleeve, 2), (8, 48, purse, 4)):
        when = today + timedelta(hours=hour, minutes=minute)
        if when <= now:
            items.append(sale(product, qty, when))
    if today + timedelta(hours=9, minutes=15) <= now:
        items.append(expense("Packaging materials", "Supplies", 1250, today + timedelta(hours=9, minutes=15)))

    rng = random.Random(42)
    weighted = [tote, tote, tote, sleeve, purse, purse, journal]
    month, year = now.month - 5, now.year
    while month < 1:
        month += 12
        year -= 1
    start = today.replace(year=year, month=month, day=1)
    day = start
    while day < today:
        month_index = (day.year - start.year) * 12 + day.month - start.month
        for _ in range(2 if rng.random() < 0.35 + 0.08 * month_index else 1):
            product = rng.choice(weighted)
            items.append(sale(product, 1 + rng.randrange(4), day + timedelta(hours=10 + rng.randrange(7))))
        if day.weekday() == 6:
            items.append(expense("Materials restock", "Materials", 5000 + rng.randrange(25) * 100,
                                 day + timedelta(hours=9)))
        if day.day in (10, 25):
            items.append(expense("Packaging materials", "Supplies", 1000 + rng.randrange(6) * 100,
                                 day + timedelta(hours=9, minutes=30)))
        day = (day + timedelta(days=1, hours=2)).replace(hour=0)
    return items
