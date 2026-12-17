"""Bills from dealers: accept (stock goes up), reject, pay now or later."""

from typing import Literal
from uuid import UUID

from fastapi import APIRouter, BackgroundTasks, Request
from sqlalchemy import select

from ..deps import GoogleBiz, Session
from ..models import Invoice
from ..schemas.common import Page
from ..schemas.invoices import (
    AcceptIn, AcceptOut, CheckoutOut, InvoiceOut, MarkPaidIn, RejectIn, ReturnIn, ReturnResult,
)
from ..services import bills as svc
from ..services import invoices, payments, push, returns
from ..services.idempotency import run_once

router = APIRouter(tags=["bills"])


@router.get("/bills", response_model=Page[InvoiceOut])
async def list_bills(biz: GoogleBiz, session: Session, status: str | None = None,
                     limit: int = 50) -> Page[InvoiceOut]:
    query = (
        select(Invoice).where(Invoice.business_id == biz.id, Invoice.direction == "purchase")
        .options(*invoices.FULL)
    )
    if status:
        query = query.where(Invoice.status.in_(status.split(",")))
    rows = (await session.execute(
        query.order_by(Invoice.issued_at.desc(), Invoice.id.desc()).limit(min(max(limit, 1), 200))
    )).scalars().all()
    return Page[InvoiceOut](items=[invoices.invoice_out(b, biz.tz) for b in rows], next_cursor=None)


@router.get("/bills/{bill_id}", response_model=InvoiceOut)
async def read_bill(bill_id: UUID, biz: GoogleBiz, session: Session) -> InvoiceOut:
    bill = await invoices.load(session, biz.id, bill_id, "purchase")
    matches = await svc.suggestions(session, biz.id, bill) if bill.status == "pending" else None
    return invoices.invoice_out(bill, biz.tz, matches)


@router.post("/bills/{bill_id}/accept", response_model=AcceptOut)
async def accept_bill(bill_id: UUID, body: AcceptIn, biz: GoogleBiz, session: Session,
                      background: BackgroundTasks) -> AcceptOut:
    bill = await invoices.load(session, biz.id, bill_id, "purchase", lock=True)
    notes = await svc.accept(session, biz.business, bill, body, user_id=biz.user.id)
    checkout = None
    if body.pay_now:
        await session.flush()
        payment = await payments.start_esewa(session, bill, user_id=biz.user.id)
        checkout = CheckoutOut(payment_id=str(payment.id), checkout_url=payments.checkout_url(payment))
    await session.commit()
    background.add_task(push.dispatch, [n.id for n in notes])
    return AcceptOut(bill=invoices.invoice_out(await invoices.reload(session, bill.id), biz.tz), payment=checkout)


@router.post("/bills/{bill_id}/reject", response_model=InvoiceOut)
async def reject_bill(bill_id: UUID, body: RejectIn, biz: GoogleBiz, session: Session) -> InvoiceOut:
    bill = await invoices.load(session, biz.id, bill_id, "purchase", lock=True)
    await svc.reject(session, biz.business, bill, body.reason, user_id=biz.user.id)
    await session.commit()
    return invoices.invoice_out(await invoices.reload(session, bill.id), biz.tz)


@router.post("/bills/{bill_id}/mark-paid", response_model=InvoiceOut)
async def mark_bill_paid(bill_id: UUID, request: Request, biz: GoogleBiz, session: Session,
                         body: MarkPaidIn | None = None):
    """The shop paid the dealer in cash: all that is owed, or a part (amountPaisa)."""
    body = body or MarkPaidIn()

    async def handler() -> InvoiceOut:
        bill = await invoices.load(session, biz.id, bill_id, "purchase", lock=True)
        await payments.pay_cash(session, bill, user_id=biz.user.id, amount_paisa=body.amount_paisa)
        await session.flush()
        return invoices.invoice_out(await invoices.reload(session, bill.id), biz.tz)

    return await run_once(request, session, biz.user.id, body, handler, status_code=200)


@router.post("/bills/{bill_id}/payments/esewa", response_model=CheckoutOut, status_code=201)
async def pay_bill_esewa(bill_id: UUID, biz: GoogleBiz, session: Session,
                         flow: Literal["epay", "intent"] = "epay") -> CheckoutOut:
    """flow=intent books the payment with eSewa and returns a link that opens the eSewa app."""
    bill = await invoices.load(session, biz.id, bill_id, "purchase", lock=True)
    payment = await payments.start_esewa(session, bill, user_id=biz.user.id, flow=flow)
    properties = payments.intent_properties(bill, biz.business.name)
    await session.commit()
    if flow == "intent":
        deeplink = await payments.book_intent(session, payment.id, properties)
        return CheckoutOut(payment_id=str(payment.id), flow=flow, checkout_url=deeplink)
    return CheckoutOut(payment_id=str(payment.id), checkout_url=payments.checkout_url(payment))


@router.post("/bills/{bill_id}/returns", status_code=201)
async def return_on_bill(bill_id: UUID, body: ReturnIn, request: Request, biz: GoogleBiz, session: Session):
    """Send goods back to the dealer: stock goes out; the dealer refunds (paid bill) or the amount
    comes off what is still owed (accepted bill). The dealer portal is told."""

    async def handler() -> ReturnResult:
        bill = await invoices.load(session, biz.id, bill_id, "purchase", lock=True)
        record, _, _ = await returns.create(session, biz.business, bill, body, user_id=biz.user.id)
        await session.flush()
        bill = await invoices.reload(session, bill.id)
        return ReturnResult(invoice=invoices.invoice_out(bill, biz.tz),
                            return_record=returns.return_out(record, bill, biz.tz))

    return await run_once(request, session, biz.user.id, body, handler)
