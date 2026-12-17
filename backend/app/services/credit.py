"""Due dates and overdue credit ("udharo").

A sale invoice should be paid by its due_on day: chosen when it is made (older apps), otherwise DEFAULT_DAYS
after it is issued. Unpaid after that day, it is overdue. Once a week, on Sunday morning in the
shop's time zone (the first working day of the week in Nepal), the owner is told who is overdue.
"""

import logging
from datetime import UTC, date, datetime, timedelta
from zoneinfo import ZoneInfo

from sqlalchemy import func, select

from ..models import Business, Invoice
from . import money, push
from .notifications import notify

log = logging.getLogger("bizable.credit")
DEFAULT_DAYS = 7     # a week: the app sets no day, so this is when an invoice becomes overdue
REMIND_WEEKDAY = 6     # Sunday
REMIND_HOUR = 9


def today(tz: str) -> date:
    return datetime.now(ZoneInfo(tz)).date()


def set_due(invoice: Invoice, tz: str) -> None:
    """At issue: a sale invoice with no due date gets one DEFAULT_DAYS from today."""
    if invoice.direction == "sale" and invoice.due_on is None:
        invoice.due_on = today(tz) + timedelta(days=DEFAULT_DAYS)


def overdue_days(invoice: Invoice, on: date) -> int:
    """Days past the due date while something is still owed; 0 when not overdue."""
    if invoice.status != "unpaid" or invoice.due_on is None or invoice.amount_due_paisa <= 0:
        return 0
    return max((on - invoice.due_on).days, 0)


def is_overdue(on: date):
    """SQL condition: a sale invoice still owed after its due date."""
    return ((Invoice.direction == "sale") & (Invoice.status == "unpaid") & (Invoice.due_on < on)
            & (Invoice.total_paisa - Invoice.returned_paisa - Invoice.paid_paisa > 0))


async def overdue_summary(session, business_id, on: date) -> tuple[int, int]:
    """(customers overdue, amount overdue)."""
    owed = Invoice.total_paisa - Invoice.returned_paisa - Invoice.paid_paisa
    customers, amount = (await session.execute(
        select(func.count(func.distinct(Invoice.counterparty_id)), func.coalesce(func.sum(owed), 0))
        .where(Invoice.business_id == business_id, is_overdue(on))
    )).one()
    return int(customers), int(amount)


def _due_now(business: Business, now: datetime) -> bool:
    local = now.astimezone(ZoneInfo(business.timezone))
    return (local.weekday() == REMIND_WEEKDAY and local.hour >= REMIND_HOUR
            and business.overdue_reminded_on != local.date())


async def remind_overdue(now: datetime | None = None) -> int:
    """The weekly job: one notification per business that has overdue credit. Returns how many."""
    from ..db import sessionmaker

    now = now or datetime.now(UTC)
    sent = []
    async with sessionmaker()() as session:
        businesses = (await session.execute(
            select(Business).where(Business.is_sample.is_(False),
                                   Business.id.in_(select(Invoice.business_id).where(
                                       is_overdue(now.date() - timedelta(days=1)))))
        )).scalars().all()
        for business in businesses:
            if not _due_now(business, now):
                continue
            on = now.astimezone(ZoneInfo(business.timezone)).date()
            business.overdue_reminded_on = on
            customers, amount = await overdue_summary(session, business.id, on)
            if customers == 0:
                continue
            note = await notify(session, business.id, "credit_overdue", count=str(customers),
                                amount=money.format_rs(amount))
            sent.append(note.id)
        await session.commit()
    await push.dispatch(sent)
    return len(sent)


