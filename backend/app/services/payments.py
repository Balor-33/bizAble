"""Payment attempts. A payment counts only after eSewa's status API says COMPLETE."""

import logging
from datetime import UTC, datetime, timedelta
from typing import Any
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from ..config import get_settings
from ..errors import AppError
from ..models import Invoice, Notification, Payment
from . import esewa, invoices, money
from .audit import audit

log = logging.getLogger("bizable.payments")
OPEN = ("initiated", "ambiguous")


async def start_esewa(session: AsyncSession, invoice: Invoice, *, user_id: UUID | None) -> Payment:
    """New attempt for a locked invoice. Each attempt has its own transaction_uuid (= payment id)."""
    if not invoices.payable(invoice):
        raise invoices.not_payable(invoice)
    payment = Payment(invoice_id=invoice.id, provider="esewa", amount_paisa=invoice.total_paisa,
                      status="initiated", created_by=user_id)
    session.add(payment)
    await session.flush()
    return payment


def checkout_url(payment: Payment) -> str:
    return f"{get_settings().base_url}/pay/checkout/{payment.id}"


async def pay_cash(session: AsyncSession, invoice: Invoice, *, user_id: UUID) -> list[Notification]:
    """Owner says it was paid in cash. Invoice must be locked."""
    if not invoices.payable(invoice):
        raise invoices.not_payable(invoice)
    now = datetime.now(UTC)
    payment = Payment(invoice_id=invoice.id, provider="cash", amount_paisa=invoice.total_paisa,
                      status="complete", created_by=user_id, completed_at=now)
    session.add(payment)
    await session.flush()
    return await invoices.settle(session, invoice, payment, actor="user", user_id=user_id)


async def reconcile(session: AsyncSession, payment_id: UUID, *, cancelled_by_payer: bool = False,
                    min_interval_seconds: int = 0) -> tuple[Payment | None, list[Notification]]:
    """Ask eSewa about an open attempt and apply the answer. Commits. Safe to repeat.

    The status call happens with no database transaction open, then the invoice and the
    payment are locked (invoice first, the usual order) and the answer applied.
    """
    payment = await session.get(Payment, payment_id)
    if payment is None:
        return None, []
    if payment.status not in OPEN:
        await session.commit()
        return payment, []
    now = datetime.now(UTC)
    if (min_interval_seconds and payment.last_checked_at
            and now - payment.last_checked_at < timedelta(seconds=min_interval_seconds)
            and not cancelled_by_payer):
        await session.commit()
        return payment, []
    tx_uuid, amount = str(payment.id), payment.amount_paisa
    await session.commit()   # no transaction open while waiting on eSewa

    try:
        result = await esewa.check_status(tx_uuid, amount)
    except Exception:
        log.warning("eSewa status check failed for %s", tx_uuid, exc_info=True)
        result = None

    invoice = (await session.execute(
        select(Invoice).join(Payment, Payment.invoice_id == Invoice.id).where(Payment.id == payment_id)
        .options(selectinload(Invoice.counterparty)).with_for_update(of=Invoice)
        .execution_options(populate_existing=True)
    )).scalar_one()
    payment = (await session.execute(
        select(Payment).where(Payment.id == payment_id).with_for_update()
        .execution_options(populate_existing=True)
    )).scalar_one()
    if payment.status not in OPEN:      # another request got here first
        await session.commit()
        return payment, []

    notes: list[Notification] = []
    now = datetime.now(UTC)
    payment.last_checked_at = now
    expired = now - payment.created_at > timedelta(minutes=get_settings().payment_expiry_minutes)
    if result is None:
        if expired:
            payment.status = "expired"
    else:
        payment.provider_status = result.status
        payment.raw = _merge(payment.raw, {"status": result.raw})
        if result.status == "COMPLETE":
            paid = money.parse_amount(result.total_amount) if result.total_amount else payment.amount_paisa
            if paid != payment.amount_paisa:
                log.error("eSewa amount mismatch for %s: %s", tx_uuid, result.total_amount)
                payment.status = "failed"
            else:
                payment.status = "complete"
                payment.completed_at = now
                payment.provider_ref = result.ref_id
                if invoices.payable(invoice):
                    notes = await invoices.settle(session, invoice, payment, actor="esewa", user_id=None)
                else:
                    # Paid twice (or paid after cancelling). Keep the record and flag it.
                    payment.needs_refund = True
                    log.error("payment %s completed for invoice %s in status %s: needs refund",
                              tx_uuid, invoice.id, invoice.status)
                    audit(session, business_id=invoice.business_id, actor="esewa", table="payments",
                          record_id=payment.id, action="update", after={"needsRefund": True})
        elif result.status == "AMBIGUOUS":
            payment.status = "ambiguous"
        elif result.status in ("CANCELED", "FULL_REFUND", "PARTIAL_REFUND"):
            payment.status = "canceled"
        elif result.status in ("NOT_FOUND", "PENDING", "UNKNOWN"):
            if cancelled_by_payer and result.status == "NOT_FOUND":
                payment.status = "canceled"
            elif expired:
                payment.status = "expired"
    await session.commit()
    return payment, notes


def _merge(raw: dict[str, Any] | None, extra: dict[str, Any]) -> dict[str, Any]:
    merged = dict(raw or {})
    merged.update(extra)
    return merged


async def record_redirect(session: AsyncSession, payment_id: UUID, data: dict[str, Any]) -> None:
    """Keep eSewa's decoded redirect with the attempt, for disputes. The status API still decides."""
    payment = await session.get(Payment, payment_id)
    if payment is None:
        return
    if str(data.get("transaction_uuid")) != str(payment_id):
        raise AppError(400, "invalid_payment_response", "The payment response is for a different payment.")
    payment.raw = _merge(payment.raw, {"redirect": data})
    if data.get("transaction_code") and not payment.provider_ref:
        payment.provider_ref = str(data["transaction_code"])
    await session.commit()


async def open_payments(session: AsyncSession, older_than_seconds: int = 120) -> list[UUID]:
    cutoff = datetime.now(UTC) - timedelta(seconds=older_than_seconds)
    return list((await session.execute(
        select(Payment.id).where(Payment.status.in_(OPEN), Payment.provider == "esewa",
                                 Payment.created_at < cutoff)
        .order_by(Payment.created_at).limit(50)
    )).scalars().all())
