"""Payment status for the app, the public pay API and eSewa's return addresses."""

from typing import Any, Literal
from uuid import UUID

from fastapi import APIRouter, BackgroundTasks, Body, Request
from fastapi.responses import RedirectResponse
from sqlalchemy import select
from sqlalchemy.orm import selectinload

from ..config import get_settings
from ..deps import GoogleBiz, Session
from ..errors import AppError, not_found
from ..models import Business, Invoice, Payment
from ..schemas.common import CamelModel, OutModel, iso
from ..schemas.invoices import PaymentOut
from ..services import esewa, invoices, money, payments, push
from ..services.ratelimit import limit

router = APIRouter(tags=["payments"])


def payment_out(payment: Payment, invoice: Invoice, tz: str) -> PaymentOut:
    return PaymentOut(id=str(payment.id), invoice_id=str(invoice.id), provider=payment.provider,
                      status=payment.status, amount_paisa=payment.amount_paisa, invoice_status=invoice.status,
                      created_at=iso(payment.created_at, tz), completed_at=iso(payment.completed_at, tz))


@router.get("/payments/{payment_id}", response_model=PaymentOut)
async def payment_status(payment_id: UUID, biz: GoogleBiz, session: Session,
                         background: BackgroundTasks) -> PaymentOut:
    row = (await session.execute(
        select(Payment, Invoice).join(Invoice, Invoice.id == Payment.invoice_id)
        .where(Payment.id == payment_id, Invoice.business_id == biz.id)
    )).first()
    if row is None:
        raise not_found("payment")
    payment, notes = await payments.reconcile(session, payment_id, min_interval_seconds=5)
    background.add_task(push.dispatch, [n.id for n in notes])
    invoice = await session.get(Invoice, row[1].id, populate_existing=True)
    return payment_out(payment, invoice, biz.tz)  # type: ignore[arg-type]


# ---- public pay API (no sign-in) --------------------------------------------------------------

class PublicLine(OutModel):
    description: str
    quantity: str
    unit: str
    rate_paisa: int
    line_total_paisa: int


class PublicInvoice(OutModel):
    kind: str                   # "invoice" | "bill"
    business_name: str
    from_name: str              # who is asking to be paid
    to_name: str                # who pays (no phone number)
    number: str
    status: str
    lines: list[PublicLine]
    subtotal_paisa: int
    discount_paisa: int
    total_paisa: int
    returned_paisa: int = 0
    paid_paisa: int = 0
    amount_due_paisa: int = 0
    total_text: str             # the amount to pay now (after any returns)
    issued_at: str | None
    paid_at: str | None
    payment_method: str | None
    can_pay: bool


class StartIn(CamelModel):
    # "epay": eSewa's web checkout. "intent": opens the eSewa app (phones).
    flow: Literal["epay", "intent"] = "epay"


class EsewaStart(OutModel):
    payment_id: str
    flow: str
    form_url: str | None = None          # ePay: post `fields` here
    fields: dict[str, str] | None = None
    deeplink: str | None = None          # Intent: open this


async def invoice_by_token(session, token: str, *, lock: bool = False) -> tuple[Invoice, Business]:
    query = (
        select(Invoice).where(Invoice.pay_token == token)
        .options(selectinload(Invoice.lines), selectinload(Invoice.counterparty))
        .execution_options(populate_existing=True)
    )
    if lock:
        query = query.with_for_update(of=Invoice)
    invoice = (await session.execute(query)).scalar_one_or_none()
    if invoice is None or invoice.status in ("draft", "withdrawn"):
        raise AppError(404, "not_found", "This payment link is not valid.")
    business = await session.get(Business, invoice.business_id)
    return invoice, business  # type: ignore[return-value]


def public_out(invoice: Invoice, business: Business) -> PublicInvoice:
    is_sale = invoice.direction == "sale"
    cp = invoice.counterparty
    return PublicInvoice(
        kind="invoice" if is_sale else "bill", business_name=business.name,
        from_name=business.name if is_sale else cp.name, to_name=cp.name if is_sale else business.name,
        number=invoice.number or "", status=invoice.status,
        lines=[PublicLine(description=l.description, quantity=money.qty_str(l.quantity) or "0", unit=l.unit,
                          rate_paisa=l.rate_paisa, line_total_paisa=l.line_total_paisa) for l in invoice.lines],
        subtotal_paisa=invoice.subtotal_paisa, discount_paisa=invoice.discount_paisa,
        total_paisa=invoice.total_paisa, returned_paisa=invoice.returned_paisa, paid_paisa=invoice.paid_paisa,
        amount_due_paisa=invoice.amount_due_paisa, total_text=money.format_rs(invoice.amount_due_paisa if invoices.payable(invoice)
                                   else invoice.total_paisa - invoice.returned_paisa),
        issued_at=iso(invoice.issued_at, business.timezone), paid_at=iso(invoice.paid_at, business.timezone),
        payment_method=invoice.payment_method, can_pay=invoices.payable(invoice),
    )


async def refresh_open_attempts(session, invoice_id: UUID) -> list:
    """The pay page asks; check any open attempt (at most every 5 s each)."""
    ids = (await session.execute(
        select(Payment.id).where(Payment.invoice_id == invoice_id, Payment.status.in_(payments.OPEN),
                                 Payment.provider.in_(payments.ESEWA))
    )).scalars().all()
    notes = []
    for pid in ids:
        _, found = await payments.reconcile(session, pid, min_interval_seconds=5)
        notes.extend(n.id for n in found)
    return notes


@router.get("/public/pay/{token}", response_model=PublicInvoice)
async def public_invoice(token: str, request: Request, session: Session,
                         background: BackgroundTasks) -> PublicInvoice:
    limit(request, "public", 60)
    invoice, _ = await invoice_by_token(session, token)
    notes = await refresh_open_attempts(session, invoice.id) if invoices.payable(invoice) else []
    background.add_task(push.dispatch, notes)
    invoice, business = await invoice_by_token(session, token)
    return public_out(invoice, business)


@router.post("/public/pay/{token}/esewa", response_model=EsewaStart, status_code=201)
async def public_start_esewa(token: str, request: Request, session: Session,
                             body: StartIn | None = Body(None)) -> EsewaStart:
    limit(request, "public-pay", 20)
    flow = body.flow if body else "epay"
    invoice, business = await invoice_by_token(session, token, lock=True)
    payment = await payments.start_esewa(session, invoice, user_id=None, flow=flow)
    properties = payments.intent_properties(invoice, business.name)
    await session.commit()
    if flow == "intent":
        deeplink = await payments.book_intent(session, payment.id, properties)
        return EsewaStart(payment_id=str(payment.id), flow=flow, deeplink=deeplink)
    return EsewaStart(payment_id=str(payment.id), flow=flow, form_url=esewa.form_url(),
                      fields=esewa.form_fields(str(payment.id), payment.amount_paisa))


# ---- eSewa's return addresses ------------------------------------------------------------------

async def _back_to_pay_page(session, payment_id: UUID, result: str) -> RedirectResponse:
    invoice = (await session.execute(
        select(Invoice).join(Payment, Payment.invoice_id == Invoice.id).where(Payment.id == payment_id)
        .execution_options(populate_existing=True)
    )).scalar_one_or_none()
    base = get_settings().base_url
    if invoice is None or not invoice.pay_token:
        return RedirectResponse(f"{base}/", status_code=303)
    return RedirectResponse(f"{base}/pay/{invoice.pay_token}?result={result}", status_code=303)


@router.get("/payments/esewa/success/{payment_id}")
async def esewa_success(payment_id: UUID, request: Request, session: Session,
                        background: BackgroundTasks, data: str | None = None) -> RedirectResponse:
    limit(request, "esewa-return", 30)
    if data:
        decoded = esewa.decode_response(data)   # a forged signature stops here
        await payments.record_redirect(session, payment_id, decoded)
    payment, notes = await payments.reconcile(session, payment_id)
    background.add_task(push.dispatch, [n.id for n in notes])
    if payment is None:
        raise not_found("payment")
    result = "paid" if payment.status == "complete" and not payment.needs_refund else "pending"
    if payment.status in ("failed", "canceled", "expired"):
        result = "failed"
    return await _back_to_pay_page(session, payment_id, result)


@router.post("/payments/esewa/intent/callback/{payment_id}")
async def esewa_intent_callback(payment_id: UUID, request: Request, session: Session,
                                background: BackgroundTasks, body: dict[str, Any] = Body(...)) -> dict:
    """eSewa (Intent) reports how a payment ended. A forged signature stops here; the status
    API still decides."""
    limit(request, "esewa-return", 60)
    await payments.record_callback(session, payment_id, esewa.check_callback(body))
    _, notes = await payments.reconcile(session, payment_id)
    background.add_task(push.dispatch, [n.id for n in notes])
    return {"received": True}


@router.get("/payments/esewa/intent/return/{payment_id}")
async def esewa_intent_return(payment_id: UUID, request: Request, session: Session,
                              background: BackgroundTasks) -> RedirectResponse:
    """Where the eSewa app sends the payer back to."""
    limit(request, "esewa-return", 30)
    payment, notes = await payments.reconcile(session, payment_id)
    background.add_task(push.dispatch, [n.id for n in notes])
    if payment is None:
        raise not_found("payment")
    result = {"complete": "paid", "canceled": "cancelled", "failed": "failed",
              "expired": "failed"}.get(payment.status, "pending")
    if payment.needs_refund:
        result = "pending"
    return await _back_to_pay_page(session, payment_id, result)


@router.get("/payments/esewa/failure/{payment_id}")
async def esewa_failure(payment_id: UUID, request: Request, session: Session,
                        background: BackgroundTasks) -> RedirectResponse:
    limit(request, "esewa-return", 30)
    payment, notes = await payments.reconcile(session, payment_id, cancelled_by_payer=True)
    background.add_task(push.dispatch, [n.id for n in notes])
    if payment is None:
        raise not_found("payment")
    return await _back_to_pay_page(session, payment_id, "paid" if payment.status == "complete" else "cancelled")
