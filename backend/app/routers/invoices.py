"""Sales invoices."""

from datetime import datetime
from typing import Annotated
from uuid import UUID

import segno
from fastapi import APIRouter, BackgroundTasks, Query, Request, Response
from sqlalchemy import and_, or_, select

from ..config import get_settings
from ..deps import GoogleBiz, Session
from ..errors import AppError, not_found, validation
from ..models import Counterparty, DemoMessage, Invoice
from ..schemas.common import Page
from ..schemas.invoices import (
    InvoiceIn, InvoiceOut, InvoicePatch, IssueIn, MarkPaidIn, ReturnIn, ReturnResult, ShareIn, ShareOut,
)
from ..services.notifications import user_wording
from ..services import invoices as svc
from ..services import credit, payments, push, returns
from ..services.audit import audit
from ..services.counterparties import find_or_create
from ..services.idempotency import run_once
from .transactions import decode_cursor, encode_cursor

router = APIRouter(tags=["invoices"])


async def _customer(session, biz, body) -> Counterparty:
    if body.customer_id:
        try:
            cid = UUID(body.customer_id)
        except ValueError as exc:
            raise not_found("customer") from exc
        cp = (await session.execute(
            select(Counterparty).where(Counterparty.id == cid, Counterparty.business_id == biz.id,
                                       Counterparty.kind == "customer")
        )).scalar_one_or_none()
        if cp is None:
            raise not_found("customer")
        return cp
    if body.customer is None:
        cp = (await session.execute(
            select(Counterparty).where(Counterparty.business_id == biz.id, Counterparty.kind == "customer",
                                       Counterparty.name == CASH_CUSTOMER, Counterparty.phone.is_(None))
            .limit(1)
        )).scalar_one_or_none()
        return cp or await find_or_create(session, biz.id, "customer", CASH_CUSTOMER, None)
    return await find_or_create(session, biz.id, "customer", body.customer.name, body.customer.phone)


# The name on a cash sale with no customer details.
CASH_CUSTOMER = "Cash customer"


@router.get("/invoices", response_model=Page[InvoiceOut])
async def list_invoices(
    biz: GoogleBiz, session: Session, status: str | None = None, customerId: UUID | None = None,
    q: str | None = None, from_: Annotated[datetime | None, Query(alias="from")] = None,
    to: datetime | None = None, limit: int = 50, cursor: str | None = None, overdue: bool = False,
) -> Page[InvoiceOut]:
    """overdue=true: only invoices still owed after their due date."""
    limit = min(max(limit, 1), 200)
    query = (
        select(Invoice).join(Counterparty, Counterparty.id == Invoice.counterparty_id)
        .where(Invoice.business_id == biz.id, Invoice.direction == "sale")
        .options(*svc.FULL)
    )
    if status:
        query = query.where(Invoice.status.in_(status.split(",")))
    if customerId:
        query = query.where(Invoice.counterparty_id == customerId)
    if overdue:
        query = query.where(credit.is_overdue(credit.today(biz.tz)))
    if q and q.strip():
        term = f"%{q.strip()}%"
        query = query.where(or_(Invoice.number.ilike(term), Counterparty.name.ilike(term),
                                Counterparty.phone.like(term)))
    if from_:
        query = query.where(Invoice.created_at >= from_)
    if to:
        query = query.where(Invoice.created_at < to)
    if cursor:
        at, id_ = decode_cursor(cursor)
        query = query.where(or_(Invoice.created_at < at, and_(Invoice.created_at == at, Invoice.id < id_)))
    rows = (await session.execute(
        query.order_by(Invoice.created_at.desc(), Invoice.id.desc()).limit(limit + 1)
    )).scalars().all()
    items = rows[:limit]
    next_cursor = encode_cursor(items[-1].created_at, items[-1].id) if len(rows) > limit else None
    return Page[InvoiceOut](items=[svc.invoice_out(i, biz.tz) for i in items], next_cursor=next_cursor)


@router.post("/invoices", status_code=201)
async def create_invoice(body: InvoiceIn, request: Request, biz: GoogleBiz, session: Session,
                         background: BackgroundTasks):
    notes: list = []

    async def handler() -> InvoiceOut:
        issue = body.issue or body.cash_sale
        if issue:
            await svc.lock_business(session, biz.id)
        customer = await _customer(session, biz, body)
        lines = await svc.build_lines(session, biz.id, body.lines)
        invoice = Invoice(business_id=biz.id, direction="sale", counterparty_id=customer.id, status="draft",
                          note=body.note, due_on=body.due_on, created_by=biz.user.id)
        svc.apply_sums(invoice, lines, body.discount)
        invoice.lines = lines
        invoice.counterparty = customer
        session.add(invoice)
        await session.flush()
        audit(session, business_id=biz.id, user_id=biz.user.id, table="invoices", record_id=invoice.id,
              action="create", after={"status": "draft", "totalPaisa": invoice.total_paisa})
        if issue:
            notes.extend(n.id for n in await svc.issue(session, biz.id, invoice, user_id=biz.user.id,
                                                       allow_negative=body.allow_negative_stock))
            await session.flush()
        if body.cash_sale:
            notes.extend(n.id for n in await payments.pay_cash(session, invoice, user_id=biz.user.id))
            await session.flush()
        return svc.invoice_out(await svc.reload(session, invoice.id), biz.tz)

    response = await run_once(request, session, biz.user.id, body, handler)
    background.add_task(push.dispatch, notes)
    return response


@router.get("/invoices/{invoice_id}", response_model=InvoiceOut)
async def read_invoice(invoice_id: UUID, biz: GoogleBiz, session: Session) -> InvoiceOut:
    return svc.invoice_out(await svc.load(session, biz.id, invoice_id, "sale"), biz.tz)


@router.patch("/invoices/{invoice_id}", response_model=InvoiceOut)
async def update_invoice(invoice_id: UUID, body: InvoicePatch, biz: GoogleBiz, session: Session) -> InvoiceOut:
    invoice = await svc.load(session, biz.id, invoice_id, "sale", lock=True)
    changes = body.model_dump(exclude_unset=True)
    if invoice.status == "unpaid" and changes.keys() == {"due_on"}:
        # Moving the day it should be paid by is the one change an issued invoice takes.
        if body.due_on is None:
            raise validation("Choose the day it should be paid by.", dueOn="Required")
        audit(session, business_id=biz.id, user_id=biz.user.id, table="invoices", record_id=invoice.id,
              action="update", before={"dueOn": invoice.due_on.isoformat() if invoice.due_on else None},
              after={"dueOn": body.due_on.isoformat()})
        invoice.due_on = body.due_on
        await session.commit()
        return svc.invoice_out(await svc.reload(session, invoice.id), biz.tz)
    if invoice.status != "draft":
        raise AppError(409, "invalid_status", "An issued invoice cannot be changed. Cancel it and make a new one.")
    if "customer" in changes or "customer_id" in changes:
        if (body.customer is None) == (body.customer_id is None):
            raise AppError(422, "validation_failed", "Give either customer or customerId.")
        customer = await _customer(session, biz, body)
        invoice.counterparty_id = customer.id
        invoice.counterparty = customer
    lines = invoice.lines
    if body.lines is not None:
        invoice.lines.clear()
        await session.flush()
        lines = await svc.build_lines(session, biz.id, body.lines)
        invoice.lines.extend(lines)
    if "lines" in changes or "discount" in changes:
        discount = body.discount if "discount" in changes else _current_discount(invoice)
        svc.apply_sums(invoice, lines, discount)
    if "note" in changes:
        invoice.note = body.note
    if "due_on" in changes:
        invoice.due_on = body.due_on
    await session.flush()
    await session.commit()
    return svc.invoice_out(await svc.reload(session, invoice.id), biz.tz)


def _current_discount(invoice: Invoice):
    from ..schemas.invoices import DiscountIn
    if invoice.discount_type == "percent":
        return DiscountIn(type="percent", value=invoice.discount_percent)
    if invoice.discount_type == "amount":
        return DiscountIn(type="amount", value_paisa=invoice.discount_paisa)
    return None


@router.delete("/invoices/{invoice_id}", status_code=204)
async def delete_draft(invoice_id: UUID, biz: GoogleBiz, session: Session) -> None:
    invoice = await svc.load(session, biz.id, invoice_id, "sale", lock=True)
    if invoice.status != "draft":
        raise AppError(409, "invalid_status", "Only a draft can be deleted. Cancel an issued invoice instead.")
    await session.delete(invoice)
    await session.commit()


@router.post("/invoices/{invoice_id}/issue", response_model=InvoiceOut)
async def issue_invoice(invoice_id: UUID, biz: GoogleBiz, session: Session, background: BackgroundTasks,
                        body: IssueIn | None = None) -> InvoiceOut:
    await svc.lock_business(session, biz.id)
    invoice = await svc.load(session, biz.id, invoice_id, "sale", lock=True)
    notes = await svc.issue(session, biz.id, invoice, user_id=biz.user.id,
                            allow_negative=bool(body and body.allow_negative_stock))
    await session.commit()
    background.add_task(push.dispatch, [n.id for n in notes])
    return svc.invoice_out(await svc.reload(session, invoice.id), biz.tz)


@router.post("/invoices/{invoice_id}/cancel", response_model=InvoiceOut)
async def cancel_invoice(invoice_id: UUID, biz: GoogleBiz, session: Session) -> InvoiceOut:
    invoice = await svc.load(session, biz.id, invoice_id, "sale", lock=True)
    await svc.cancel(session, biz.id, invoice, user_id=biz.user.id)
    await session.commit()
    return svc.invoice_out(await svc.reload(session, invoice.id), biz.tz)


@router.post("/invoices/{invoice_id}/mark-paid", response_model=InvoiceOut)
async def mark_invoice_paid(invoice_id: UUID, request: Request, biz: GoogleBiz, session: Session,
                            body: MarkPaidIn | None = None):
    """The customer paid in cash: all that is owed, or a part (amountPaisa)."""
    body = body or MarkPaidIn()

    async def handler() -> InvoiceOut:
        invoice = await svc.load(session, biz.id, invoice_id, "sale", lock=True)
        await payments.pay_cash(session, invoice, user_id=biz.user.id, amount_paisa=body.amount_paisa)
        await session.flush()
        return svc.invoice_out(await svc.reload(session, invoice.id), biz.tz)

    return await run_once(request, session, biz.user.id, body, handler, status_code=200)


@router.post("/invoices/{invoice_id}/returns", status_code=201)
async def return_on_invoice(invoice_id: UUID, body: ReturnIn, request: Request, biz: GoogleBiz,
                            session: Session):
    """A customer brings goods back: stock goes back in; the money is refunded (paid invoice) or
    comes off what is still owed (unpaid invoice). The customer is told in the demo messenger."""

    async def handler() -> ReturnResult:
        invoice = await svc.load(session, biz.id, invoice_id, "sale", lock=True)
        record, text, sent = await returns.create(session, biz.business, invoice, body, user_id=biz.user.id)
        await session.flush()
        invoice = await svc.reload(session, invoice.id)
        return ReturnResult(invoice=svc.invoice_out(invoice, biz.tz),
                            return_record=returns.return_out(record, invoice, biz.tz),
                            message_text=text, customer_messaged=sent)

    return await run_once(request, session, biz.user.id, body, handler)


@router.post("/invoices/{invoice_id}/share", response_model=ShareOut)
async def share_invoice(invoice_id: UUID, biz: GoogleBiz, session: Session,
                        body: ShareIn | None = None) -> ShareOut:
    invoice = await svc.load(session, biz.id, invoice_id, "sale")
    if invoice.status == "draft" or not invoice.pay_token:
        raise AppError(409, "invalid_status", "Issue the invoice before sharing it.")
    text = svc.share_text(biz.business, invoice, await user_wording(session, biz.user.id))
    channel = body.channel if body else "native"
    if channel == "demo_messenger":
        if not get_settings().demo_mode:
            raise AppError(404, "not_found", "The demo messenger is not available here.")
        cp = invoice.counterparty
        if not cp.phone:
            raise AppError(422, "validation_failed", "Add the customer's phone number to send it to the messenger.")
        session.add(DemoMessage(business_id=biz.id, invoice_id=invoice.id, to_phone=cp.phone,
                                to_name=cp.name, body=text))
        await session.commit()
    base = get_settings().base_url
    return ShareOut(text=text, pay_url=svc.pay_url(invoice) or "", qr_png_url=f"{base}/v1/invoices/{invoice.id}/qr.png")


@router.get("/invoices/{invoice_id}/qr.png")
async def invoice_qr(invoice_id: UUID, biz: GoogleBiz, session: Session) -> Response:
    invoice = await svc.load(session, biz.id, invoice_id, "sale")
    if not invoice.pay_token:
        raise AppError(409, "invalid_status", "Issue the invoice before making its QR code.")
    return Response(qr_png(svc.pay_url(invoice) or ""), media_type="image/png",
                    headers={"Cache-Control": "private, max-age=3600"})


def qr_png(url: str) -> bytes:
    import io
    buffer = io.BytesIO()
    segno.make(url, error="m").save(buffer, kind="png", scale=8, border=2)
    return buffer.getvalue()
