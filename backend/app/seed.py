"""Demo data: the two dealers, and a sample shop the dealers can bill.

    python -m app.seed                     # add what is missing
    python -m app.seed --reset             # wipe every table first (demo database only!)
    python -m app.seed --owner you@gmail.com   # also make that signed-in user own the sample shop
"""

import argparse
import asyncio

from sqlalchemy import select, text

from .config import get_settings
from .db import dispose_engine, sessionmaker
from .models import Business, DemoDealer, Membership, User
from .services.sample import create_sample_business

DEALERS = [
    {"name": "Ram Traders", "code": "RT", "phone": "+9779801234567", "location": "Kathmandu", "category": "Groceries"},
    {"name": "Himal Craft Supplies", "code": "HC", "phone": "+9779807654321", "location": "Pokhara",
     "category": "Craft materials"},
]

TABLES = ("esewa_standin, demo_messages, demo_events, audit_log, idempotency_keys, notifications, stock_movements, "
          "transactions, payments, invoice_lines, invoices, counterparties, demo_dealers, products, devices, "
          "preferences, memberships, businesses, refresh_tokens, users")


async def seed(reset: bool = False, owner: str | None = None) -> None:
    async with sessionmaker()() as session:
        if reset:
            if not get_settings().demo_mode:
                raise SystemExit("Refusing to reset: DEMO_MODE is not true.")
            await session.execute(text(f"TRUNCATE {TABLES} RESTART IDENTITY CASCADE"))
        for d in DEALERS:
            exists = (await session.execute(select(DemoDealer.id).where(DemoDealer.code == d["code"]))).first()
            if not exists:
                session.add(DemoDealer(**d))
        shop = (await session.execute(
            select(Business).where(Business.name == "Sarita Handicrafts", Business.is_sample)
            .order_by(Business.created_at).limit(1)
        )).scalar_one_or_none()
        if shop is None:
            shop = await create_sample_business(session)
        if owner:
            user = (await session.execute(select(User).where(User.email == owner))).scalar_one_or_none()
            if user is None:
                raise SystemExit(f"No user with email {owner}. Sign in once in the app first.")
            has = (await session.execute(select(Membership).where(Membership.user_id == user.id))).first()
            if has:
                raise SystemExit(f"{owner} already has a business.")
            session.add(Membership(user_id=user.id, business_id=shop.id, role="owner"))
        await session.commit()
        print("Seeded: dealers", ", ".join(d["name"] for d in DEALERS), "and shop", shop.name)
    await dispose_engine()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--reset", action="store_true")
    parser.add_argument("--owner")
    args = parser.parse_args()
    asyncio.run(seed(args.reset, args.owner))


if __name__ == "__main__":
    main()
