"""Customers: the invoice form's picker, and who owes the shop what (credit, "udharo")."""

from datetime import date
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Request
from pydantic import Field
from sqlalchemy import case, func, or_, select
from sqlalchemy.exc import IntegrityError

from ..config import get_settings
from ..deps import CurrentBiz, GoogleBiz, Session
from ..errors import AppError, not_found, validation
from ..models import Counterparty, Invoice, Transaction
from ..schemas.catalog import CustomerIn, CustomerOut, CustomerPatch
from ..schemas.common import CamelModel, OutModel, iso, normalize_phone
from ..schemas.transactions import METHOD_TO_API
from ..services.notifications import user_wording
from ..services import credit, invoices, money, payments
from ..services.idempotency import run_once

router = APIRouter(tags=["customers"])


def _phone(value: str | None) -> str | None:
    if value is None or not value.strip():
        return None
    try:
        return normalize_phone(value)
    except ValueError as exc:
        raise AppError(422, "validation_failed", "Enter a phone number such as 9812345678.",
                       {"phone": str(exc)}) from exc


def _stats(on=None):
    owed = Invoice.total_paisa - Invoice.returned_paisa - Invoice.paid_paisa
    unpaid = func.coalesce(func.sum(case((Invoice.status == "unpaid", owed), else_=0)), 0)
    count = func.count(Invoice.id).filter(Invoice.status != "draft")
    overdue = func.coalesce(func.sum(case((credit.is_overdue(on), owed), else_=0)), 0) if on else 0
    return unpaid.label("unpaid"), count.label("count"), overdue.label("overdue")


def _query(biz):
    unpaid, count, overdue = _stats(credit.today(biz.tz))
    return (
        select(Counterparty, unpaid, count, overdue)
        .outerjoin(Invoice, (Invoice.counterparty_id == Counterparty.id) & (Invoice.direction == "sale"))
        .where(Counterparty.business_id == biz.id, Counterparty.kind == "customer")
        .group_by(Counterparty.id)
    )


def customer_out(cp: Counterparty, unpaid: int = 0, count: int = 0, overdue: int = 0) -> CustomerOut:
    return CustomerOut(id=str(cp.id), name=cp.name, phone=cp.phone, unpaid_paisa=int(unpaid),
                       overdue_paisa=int(overdue), invoice_count=int(count))


@router.get("/customers", response_model=list[CustomerOut])
async def list_customers(biz: CurrentBiz, session: Session, q: str | None = None,
                         limit: int = 50, owing: bool = False) -> list[CustomerOut]:
    """owing=true: only customers who owe something, those overdue first, then most owed."""
    query = _query(biz)
    if owing:
        unpaid, _, overdue = _stats(credit.today(biz.tz))
        query = query.having(unpaid > 0).order_by(overdue.desc(), unpaid.desc())
    if q and q.strip():
        term = q.strip()
        digits = "".join(ch for ch in term if ch.isdigit())
        conditions = [Counterparty.name.ilike(f"%{term}%")]
        if digits:
            conditions.append(Counterparty.phone.like(f"%{digits}%"))
        query = query.where(or_(*conditions))
    rows = (await session.execute(
        query.order_by(func.lower(Counterparty.name)).limit(min(max(limit, 1), 200))
    )).all()
    return [customer_out(*row) for row in rows]


@router.post("/customers", status_code=201)
async def create_customer(body: CustomerIn, request: Request, biz: CurrentBiz, session: Session):
    async def handler() -> CustomerOut:
        cp = Counterparty(business_id=biz.id, kind="customer", name=body.name.strip(), phone=_phone(body.phone))
        session.add(cp)
        try:
            await session.flush()
        except IntegrityError as exc:
            raise AppError(409, "customer_exists", "You already have a customer with that phone number.") from exc
        return customer_out(cp)

    return await run_once(request, session, biz.user.id, body, handler)


async def _get(session, biz, customer_id: UUID):
    row = (await session.execute(_query(biz).where(Counterparty.id == customer_id))).first()
    if row is None:
        raise not_found("customer")
    return row


@router.get("/customers/{customer_id}", response_model=CustomerOut)
async def read_customer(customer_id: UUID, biz: CurrentBiz, session: Session) -> CustomerOut:
    return customer_out(*await _get(session, biz, customer_id))


@router.patch("/customers/{customer_id}", response_model=CustomerOut)
async def update_customer(customer_id: UUID, body: CustomerPatch, biz: CurrentBiz,
                          session: Session) -> CustomerOut:
    cp, unpaid, count = await _get(session, biz, customer_id)
    changes = body.model_dump(exclude_unset=True)
    if changes.get("name"):
        cp.name = changes["name"].strip()
    if "phone" in changes:
        cp.phone = _phone(changes["phone"])
    try:
        await session.flush()
    except IntegrityError as exc:
        raise AppError(409, "customer_exists", "You already have a customer with that phone number.") from exc
    await session.commit()
    return customer_out(cp, unpaid, count)


# ---- credit: statement, payments toward the account, reminders ----------------------------------

class StatementBill(OutModel):
    id: str
    number: str
    issued_at: str | None
    status: str
    total_paisa: int
    returned_paisa: int
    paid_paisa: int
    amount_due_paisa: int
    due_on: str | None = None
    overdue_days: int = 0


class StatementPayment(OutModel):
    occurred_at: str
    amount_paisa: int            # minus for money given back on a return
    method: str | None
    invoice_number: str | None


class Statement(OutModel):
    customer: CustomerOut
    balance_paisa: int           # what the customer still owes
    overdue_paisa: int = 0       # the part of it past its due date
    bills: list[StatementBill]   # newest first, drafts and cancelled ones left out
    payments: list[StatementPayment]


class AccountPaymentIn(CamelModel):
    amount_paisa: int = Field(gt=0)
    # eSewa: sent straight to the shop's eSewa, not through a pay link.
    method: Literal["cash", "esewa"] = "cash"


class ReminderOut(OutModel):
    text: str
    balance_paisa: int


async def _statement(session, biz, customer_id: UUID) -> Statement:
    cp, unpaid, count, overdue = await _get(session, biz, customer_id)
    on = credit.today(biz.tz)
    bills = (await session.execute(
        select(Invoice).where(Invoice.business_id == biz.id, Invoice.counterparty_id == cp.id,
                              Invoice.direction == "sale", Invoice.status.notin_(("draft", "cancelled")))
        .order_by(Invoice.issued_at.desc())
    )).scalars().all()
    numbers = {b.id: b.number for b in bills}
    paid = (await session.execute(
        select(Transaction).where(Transaction.business_id == biz.id, Transaction.invoice_id.in_(numbers),
                                  Transaction.deleted_at.is_(None))
        .order_by(Transaction.occurred_at.desc())
    )).scalars().all() if numbers else []
    return Statement(
        customer=customer_out(cp, unpaid, count, overdue),
        balance_paisa=int(unpaid), overdue_paisa=int(overdue),
        bills=[StatementBill(id=str(b.id), number=b.number or "", issued_at=iso(b.issued_at, biz.tz),
                             status=b.status, total_paisa=b.total_paisa, returned_paisa=b.returned_paisa,
                             paid_paisa=b.paid_paisa,
                             amount_due_paisa=b.amount_due_paisa if b.status == "unpaid" else 0,
                             due_on=b.due_on.isoformat() if b.due_on else None,
                             overdue_days=credit.overdue_days(b, on))
               for b in bills],
        payments=[StatementPayment(occurred_at=iso(t.occurred_at, biz.tz) or "", amount_paisa=t.amount_paisa,
                                   method=METHOD_TO_API.get(t.payment_method) if t.payment_method else None,
                                   invoice_number=numbers.get(t.invoice_id))
                  for t in paid],
    )


@router.get("/customers/{customer_id}/statement", response_model=Statement)
async def customer_statement(customer_id: UUID, biz: GoogleBiz, session: Session) -> Statement:
    """Every bill the customer has had, what they paid and what they still owe."""
    return await _statement(session, biz, customer_id)


@router.post("/customers/{customer_id}/payments")
async def pay_toward_account(customer_id: UUID, body: AccountPaymentIn, request: Request, biz: GoogleBiz,
                             session: Session):
    """The customer paid some money toward what they owe, not for one bill: it pays the oldest
    unpaid bills first."""

    async def handler() -> Statement:
        cp, unpaid, _, _ = await _get(session, biz, customer_id)
        if body.amount_paisa > int(unpaid):
            raise validation(f"{cp.name} owes {money.format_rs(int(unpaid))}. Enter that or less.",
                             amountPaisa=f"At most {int(unpaid)}")
        ids = (await session.execute(
            select(Invoice.id).where(Invoice.business_id == biz.id, Invoice.counterparty_id == cp.id,
                                     Invoice.direction == "sale", Invoice.status == "unpaid")
            .order_by(Invoice.issued_at, Invoice.id)
        )).scalars().all()
        left = body.amount_paisa
        for invoice_id in ids:
            if left <= 0:
                break
            invoice = await invoices.load(session, biz.id, invoice_id, "sale", lock=True)
            part = min(left, invoice.amount_due_paisa)
            if part > 0:
                await payments.pay_cash(session, invoice, user_id=biz.user.id, amount_paisa=part,
                                        method=body.method)
                left -= part
        await session.flush()
        return await _statement(session, biz, customer_id)

    return await run_once(request, session, biz.user.id, body, handler, status_code=200)


@router.post("/customers/{customer_id}/reminder", response_model=ReminderOut)
async def payment_reminder(customer_id: UUID, biz: GoogleBiz, session: Session) -> ReminderOut:
    """A polite message listing what the customer owes, with a pay link for each bill."""
    statement = await _statement(session, biz, customer_id)
    owing = [b for b in reversed(statement.bills) if b.amount_due_paisa > 0]
    if not owing:
        raise AppError(409, "nothing_owed", f"{statement.customer.name} does not owe anything.")
    tokens = dict((await session.execute(
        select(Invoice.number, Invoice.pay_token).where(Invoice.id.in_([UUID(b.id) for b in owing]))
    )).all())
    base = get_settings().base_url
    w = await user_wording(session, biz.user.id)

    def when(b: StatementBill) -> str:
        if not b.due_on:
            return ""
        return w("was_due" if b.overdue_days else "due", day=w.day(date.fromisoformat(b.due_on), year=False))

    lines = [f"• {b.number}: {w.rs(b.amount_due_paisa)}{when(b)}"
             + (w("pay_link", url=f"{base}/pay/{tokens[b.number]}") if tokens.get(b.number) else "") for b in owing]
    text = "\n".join([
        w("greeting", name=statement.customer.name),
        w("reminder", shop=biz.business.name, amount=w.rs(statement.balance_paisa)),
        *lines,
        w("reminder_end"),
    ])
    return ReminderOut(text=text, balance_paisa=statement.balance_paisa)
