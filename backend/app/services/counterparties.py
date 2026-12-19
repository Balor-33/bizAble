from uuid import UUID

from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..models import Counterparty


async def find_or_create(session: AsyncSession, business_id: UUID, kind: str, name: str,
                         phone: str | None, demo_dealer_id: UUID | None = None) -> Counterparty:
    """One counterparty per (business, kind, phone). A known phone keeps its row and takes the new name.

    No phone: the one counterparty already of that name (case aside), so "Hari" on credit twice
    is one customer who owes for both; a new one when there is none, or several to choose from."""
    name = name.strip()
    if phone is None:
        same = (await session.execute(
            select(Counterparty).where(Counterparty.business_id == business_id, Counterparty.kind == kind,
                                       func.lower(Counterparty.name) == name.lower()).limit(2)
        )).scalars().all()
        if len(same) == 1:
            return same[0]
        cp = Counterparty(business_id=business_id, kind=kind, name=name, demo_dealer_id=demo_dealer_id)
        session.add(cp)
        await session.flush()
        return cp
    await session.execute(
        insert(Counterparty)
        .values(business_id=business_id, kind=kind, name=name, phone=phone, demo_dealer_id=demo_dealer_id)
        .on_conflict_do_nothing(index_elements=["business_id", "kind", "phone"])
    )
    cp = (await session.execute(
        select(Counterparty).where(Counterparty.business_id == business_id, Counterparty.kind == kind,
                                   Counterparty.phone == phone)
        .execution_options(populate_existing=True)
    )).scalar_one()
    if name and cp.name != name:
        cp.name = name
    if demo_dealer_id and cp.demo_dealer_id is None:
        cp.demo_dealer_id = demo_dealer_id
    return cp
