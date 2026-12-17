"""Notification rows. Written in the same transaction as the change they report;
push goes out after the commit (services/push.py)."""

from uuid import UUID

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..models import Membership, Notification, Preferences
from .texts import Wording, render


async def owner_language(session: AsyncSession, business_id: UUID) -> str:
    language = (await session.execute(
        select(Preferences.language)
        .join(Membership, Membership.user_id == Preferences.user_id)
        .where(Membership.business_id == business_id, Membership.role == "owner")
        .order_by(Membership.created_at)
        .limit(1)
    )).scalar_one_or_none()
    return language or "en"


async def user_wording(session: AsyncSession, user_id: UUID) -> Wording:
    """The language and calendar a person writes in, for messages they send to customers."""
    prefs = await session.get(Preferences, user_id)
    return Wording(prefs.language, prefs.calendar) if prefs else Wording()


async def notify(
    session: AsyncSession,
    business_id: UUID,
    kind: str,
    *,
    invoice_id: UUID | None = None,
    product_id: UUID | None = None,
    **params: str,
) -> Notification:
    title, body = render(kind, await owner_language(session, business_id), **params)
    note = Notification(business_id=business_id, type=kind, title=title, body=body,
                        invoice_id=invoice_id, product_id=product_id)
    session.add(note)
    await session.flush()
    return note
