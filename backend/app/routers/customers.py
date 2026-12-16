"""Customers, for the invoice form's picker."""

from uuid import UUID

from fastapi import APIRouter, Request
from sqlalchemy import case, func, or_, select
from sqlalchemy.exc import IntegrityError

from ..deps import CurrentBiz, Session
from ..errors import AppError, not_found
from ..models import Counterparty, Invoice
from ..schemas.catalog import CustomerIn, CustomerOut, CustomerPatch
from ..schemas.common import normalize_phone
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


def _stats():
    unpaid = func.coalesce(func.sum(case((Invoice.status == "unpaid", Invoice.total_paisa - Invoice.returned_paisa), else_=0)), 0)
    count = func.count(Invoice.id).filter(Invoice.status != "draft")
    return unpaid.label("unpaid"), count.label("count")


def _query(biz_id):
    unpaid, count = _stats()
    return (
        select(Counterparty, unpaid, count)
        .outerjoin(Invoice, (Invoice.counterparty_id == Counterparty.id) & (Invoice.direction == "sale"))
        .where(Counterparty.business_id == biz_id, Counterparty.kind == "customer")
        .group_by(Counterparty.id)
    )


def customer_out(cp: Counterparty, unpaid: int = 0, count: int = 0) -> CustomerOut:
    return CustomerOut(id=str(cp.id), name=cp.name, phone=cp.phone, unpaid_paisa=int(unpaid),
                       invoice_count=int(count))


@router.get("/customers", response_model=list[CustomerOut])
async def list_customers(biz: CurrentBiz, session: Session, q: str | None = None,
                         limit: int = 50) -> list[CustomerOut]:
    query = _query(biz.id)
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
    return [customer_out(cp, unpaid, count) for cp, unpaid, count in rows]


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
    row = (await session.execute(_query(biz.id).where(Counterparty.id == customer_id))).first()
    if row is None:
        raise not_found("customer")
    return row


@router.get("/customers/{customer_id}", response_model=CustomerOut)
async def read_customer(customer_id: UUID, biz: CurrentBiz, session: Session) -> CustomerOut:
    cp, unpaid, count = await _get(session, biz, customer_id)
    return customer_out(cp, unpaid, count)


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
