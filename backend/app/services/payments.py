"""Payment attempts. A payment counts only after eSewa's status API says it is complete.

Two eSewa flows: ePay (provider "esewa", the web checkout) and Intent (provider
"esewa_intent", which opens the eSewa app). Both settle through reconcile()."""

import logging
from datetime import UTC, datetime, timedelta
from typing import Any
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from ..config import get_settings
from ..errors import AppError, validation
from ..models import Invoice, Notification, Payment
from . import esewa, invoices, money
from .audit import audit

log = logging.getLogger("bizable.payments")
OPEN = ("initiated", "ambiguous")
ESEWA = ("esewa", "esewa_intent")


async def start_esewa(session: AsyncSession, invoice: Invoice, *, user_id: UUID | None,
                      flow: str = "epay") -> Payment:
    """New attempt for a locked invoice. Each attempt has its own transaction_uuid (= payment id).
    For Intent, commit and then call book_intent()."""
    if not invoices.payable(invoice):
        raise invoices.not_payable(invoice)
    payment = Payment(invoice_id=invoice.id, provider="esewa_intent" if flow == "intent" else "esewa",
                      amount_paisa=invoice.amount_due_paisa, status="initiated", created_by=user_id)
    session.add(payment)
    await session.flush()
    return payment


async def book_intent(session: AsyncSession, payment_id: UUID, properties: dict[str, str]) -> str:
    """Book a committed Intent attempt with eSewa (no transaction open meanwhile). Returns the deeplink."""
    payment = await session.get(Payment, payment_id)
    assert payment is not None and payment.provider == "esewa_intent"
    tx_uuid, amount = str(payment.id), payment.amount_paisa
    await session.commit()
    try:
        booking = await esewa.intent_book(tx_uuid, amount, properties)
    except AppError:
        payment = await session.get(Payment, payment_id, populate_existing=True)
        if payment is not None and payment.status == "initiated":
            payment.status = "failed"
            payment.provider_status = "NOT_BOOKED"
        await session.commit()
        raise
    payment = await session.get(Payment, payment_id, with_for_update=True, populate_existing=True)
    assert payment is not None
    payment.raw = _merge(payment.raw, {"booking": booking})
    payment.provider_ref = str(booking["booking_id"])
    await session.commit()
    return str(booking["deeplink"])


def intent_properties(invoice: Invoice, business_name: str) -> dict[str, str]:
    """Shown to the payer inside the eSewa app. Counterparty must be loaded."""
    payee = business_name if invoice.direction == "sale" else invoice.counterparty.name
    return {"bill_number": invoice.number or "", "pay_to": payee}


def checkout_url(payment: Payment) -> str:
    return f"{get_settings().base_url}/pay/checkout/{payment.id}"


async def pay_cash(session: AsyncSession, invoice: Invoice, *, user_id: UUID,
                   amount_paisa: int | None = None, method: str = "cash") -> list[Notification]:
    """Owner says it was paid in cash (or straight into their eSewa, `method="esewa"`): all that is
    owed, or `amount_paisa` of it. Invoice must be locked."""
    if not invoices.payable(invoice):
        raise invoices.not_payable(invoice)
    due = invoice.amount_due_paisa
    amount = due if amount_paisa is None else amount_paisa
    if amount <= 0 or amount > due:
        raise validation(f"Enter an amount up to {money.format_rs(due)}, the amount still owed.",
                         amountPaisa=f"From 1 to {due}")
    # An eSewa attempt still open is left alone: if it completes later, reconcile() flags it
    # for a refund, as it would be more than is now owed.
    now = datetime.now(UTC)
    payment = Payment(invoice_id=invoice.id, provider=method, amount_paisa=amount,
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
    tx_uuid, amount, provider = str(payment.id), payment.amount_paisa, payment.provider
    booking = (payment.raw or {}).get("booking") or {}
    await session.commit()   # no transaction open while waiting on eSewa

    result: esewa.StatusResult | None = None
    try:
        if provider == "esewa_intent":
            if booking.get("booking_id"):
                result = await esewa.intent_status(str(booking["booking_id"]),
                                                   str(booking.get("correlation_id", "")))
        else:
            result = await esewa.check_status(tx_uuid, amount)
    except esewa.Unavailable:
        log.warning("eSewa status check failed for %s", tx_uuid, exc_info=True)
    except AppError:
        log.warning("eSewa status check not possible for %s", tx_uuid, exc_info=True)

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
                if invoices.payable(invoice) and payment.amount_paisa <= invoice.amount_due_paisa:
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
        elif result.status == "FAILED":
            payment.status = "failed"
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


async def record_callback(session: AsyncSession, payment_id: UUID, body: dict[str, Any]) -> None:
    """Keep Intent's signed callback with the attempt. The status API still decides."""
    payment = await session.get(Payment, payment_id)
    if payment is None or payment.provider != "esewa_intent":
        raise AppError(404, "not_found", "Unknown payment.")
    booking = (payment.raw or {}).get("booking") or {}
    if str(body.get("correlation_id")) != str(booking.get("correlation_id")):
        raise AppError(400, "invalid_payment_response", "The payment callback is for a different payment.")
    payment.raw = _merge(payment.raw, {"callback": body})
    await session.commit()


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
        select(Payment.id).where(Payment.status.in_(OPEN), Payment.provider.in_(ESEWA),
                                 Payment.created_at < cutoff)
        .order_by(Payment.created_at).limit(50)
    )).scalars().all())
