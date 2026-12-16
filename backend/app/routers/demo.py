"""Demo web app API (DEMO_MODE=true only): dealer portal and demo messenger."""

import asyncio
import json
from collections.abc import AsyncIterator
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, BackgroundTasks, Request
from fastapi.responses import StreamingResponse
from pydantic import Field
from sqlalchemy import func, select
from sqlalchemy.orm import selectinload

from ..config import get_settings
from ..db import sessionmaker
from ..deps import Session
from ..errors import AppError, not_found
from ..models import Business, Counterparty, DemoDealer, DemoEvent, DemoMessage, Invoice, Membership, Order
from ..schemas.common import CamelModel, OutModel, PositiveQty, Unit, iso, local_phone
from ..schemas.invoices import DiscountIn
from ..services import demo as svc
from ..services import invoices, money, push

router = APIRouter(prefix="/demo/api", tags=["demo"])


class DealerOut(OutModel):
    id: str
    name: str
    code: str
    phone: str
    location: str
    category: str


class ShopOut(OutModel):
    id: str
    name: str
    owner_name: str
    location: str
    is_sample: bool
    has_owner: bool          # someone signs in to this shop, so its phone gets the alerts
    open_bills: int


class DemoLineIn(CamelModel):
    description: str = Field(min_length=1, max_length=200)
    quantity: PositiveQty
    unit: Unit
    rate_paisa: int = Field(ge=0, le=10**11)


class DemoBillIn(CamelModel):
    shop_id: UUID
    lines: list[DemoLineIn] = Field(min_length=1, max_length=50)
    discount: DiscountIn | None = None
    note: str | None = Field(default=None, max_length=300)
    order_id: UUID | None = None      # the shop's order this bill answers


class DemoOrderOut(OutModel):
    id: str
    shop_id: str
    shop_name: str
    product_id: str | None
    description: str
    quantity: str
    unit: str
    note: str | None
    status: str
    bill_id: str | None
    created_at: str


class DemoBillOut(OutModel):
    id: str
    number: str
    shop_id: str
    shop_name: str
    status: Literal["pending", "accepted", "rejected", "withdrawn", "paid", "returned"]
    total_paisa: int
    total_text: str
    returned_paisa: int = 0
    returned_text: str | None = None
    due_text: str = ""
    reject_reason: str | None
    payment_method: str | None
    issued_at: str | None
    decided_at: str | None
    paid_at: str | None
    pay_url: str | None
    qr_url: str | None
    lines: list[dict]


def _bill_out(bill: Invoice, shop: Business) -> DemoBillOut:
    url = invoices.pay_url(bill)
    return DemoBillOut(
        id=str(bill.id), number=bill.number or "", shop_id=str(shop.id), shop_name=shop.name, status=bill.status,
        total_paisa=bill.total_paisa, total_text=money.format_rs(bill.total_paisa), reject_reason=bill.reject_reason,
        returned_paisa=bill.returned_paisa,
        returned_text=money.format_rs(bill.returned_paisa) if bill.returned_paisa else None,
        due_text=money.format_rs(bill.amount_due_paisa),
        payment_method=bill.payment_method, issued_at=iso(bill.issued_at), decided_at=iso(bill.decided_at),
        paid_at=iso(bill.paid_at), pay_url=url,
        qr_url=f"{get_settings().base_url}/pay/{bill.pay_token}/qr.png" if bill.pay_token else None,
        lines=[{"description": l.description, "quantity": money.qty_str(l.quantity), "unit": l.unit,
                "ratePaisa": l.rate_paisa, "lineTotalPaisa": l.line_total_paisa,
                "returnedQuantity": money.qty_str(l.returned_quantity) or "0"} for l in bill.lines],
    )


@router.get("/dealers", response_model=list[DealerOut])
async def dealers(session: Session) -> list[DealerOut]:
    # Ram Traders (RT) first, as in the demo script.
    rows = (await session.execute(select(DemoDealer).order_by(DemoDealer.code.desc()))).scalars().all()
    return [DealerOut(id=str(d.id), name=d.name, code=d.code, phone=d.phone, location=d.location,
                      category=d.category) for d in rows]


@router.get("/shops", response_model=list[ShopOut])
async def shops(session: Session) -> list[ShopOut]:
    open_bills = (
        select(Invoice.business_id, func.count().label("n"))
        .where(Invoice.direction == "purchase", Invoice.status.in_(("pending", "accepted")))
        .group_by(Invoice.business_id).subquery()
    )
    has_owner = select(Membership.business_id).where(Membership.business_id == Business.id).exists()
    rows = (await session.execute(
        select(Business, func.coalesce(open_bills.c.n, 0), has_owner)
        .outerjoin(open_bills, open_bills.c.business_id == Business.id)
        .order_by(has_owner.desc(), Business.created_at.desc()).limit(200)
    )).all()
    return [ShopOut(id=str(b.id), name=b.name, owner_name=b.owner_name, location=b.location,
                    is_sample=b.is_sample, has_owner=bool(owned), open_bills=int(n)) for b, n, owned in rows]


@router.post("/dealers/{dealer_id}/bills", response_model=DemoBillOut, status_code=201)
async def send_bill(dealer_id: UUID, body: DemoBillIn, session: Session,
                    background: BackgroundTasks) -> DemoBillOut:
    order = None
    if body.order_id:
        order = (await session.execute(
            select(Order).join(Counterparty, Counterparty.id == Order.counterparty_id)
            .where(Order.id == body.order_id, Counterparty.demo_dealer_id == dealer_id,
                   Order.business_id == body.shop_id).with_for_update(of=Order)
        )).scalar_one_or_none()
        if order is None:
            raise not_found("order")
        if order.status != "sent":
            raise AppError(409, "invalid_status", f"This order is already {order.status}.")
    bill, notes = await svc.send_bill(session, dealer_id, body.shop_id, body.lines, body.discount, body.note)
    if order is not None:
        order.status = "billed"
        order.bill_id = bill.id
    await session.commit()
    background.add_task(push.dispatch, [n.id for n in notes])
    shop = await session.get(Business, bill.business_id)
    return _bill_out(await invoices.reload(session, bill.id), shop)  # type: ignore[arg-type]


@router.get("/dealers/{dealer_id}/bills", response_model=list[DemoBillOut])
async def dealer_bills(dealer_id: UUID, session: Session) -> list[DemoBillOut]:
    rows = (await session.execute(
        select(Invoice, Business).join(Counterparty, Counterparty.id == Invoice.counterparty_id)
        .join(Business, Business.id == Invoice.business_id)
        .where(Counterparty.demo_dealer_id == dealer_id, Invoice.direction == "purchase")
        .options(selectinload(Invoice.lines))
        .order_by(Invoice.issued_at.desc()).limit(100)
    )).all()
    return [_bill_out(bill, shop) for bill, shop in rows]


@router.get("/dealers/{dealer_id}/orders", response_model=list[DemoOrderOut])
async def dealer_orders(dealer_id: UUID, session: Session) -> list[DemoOrderOut]:
    rows = (await session.execute(
        select(Order, Business).join(Counterparty, Counterparty.id == Order.counterparty_id)
        .join(Business, Business.id == Order.business_id)
        .where(Counterparty.demo_dealer_id == dealer_id)
        .order_by(Order.created_at.desc()).limit(100)
    )).all()
    return [DemoOrderOut(id=str(o.id), shop_id=str(b.id), shop_name=b.name,
                         product_id=str(o.product_id) if o.product_id else None, description=o.description,
                         quantity=money.qty_str(o.quantity) or "0", unit=o.unit, note=o.note, status=o.status,
                         bill_id=str(o.bill_id) if o.bill_id else None, created_at=iso(o.created_at) or "")
            for o, b in rows]


@router.post("/dealers/{dealer_id}/bills/{bill_id}/withdraw", response_model=DemoBillOut)
async def withdraw(dealer_id: UUID, bill_id: UUID, session: Session,
                   background: BackgroundTasks) -> DemoBillOut:
    bill, notes = await svc.withdraw_bill(session, dealer_id, bill_id)
    await session.commit()
    background.add_task(push.dispatch, [n.id for n in notes])
    shop = await session.get(Business, bill.business_id)
    return _bill_out(await invoices.reload(session, bill.id), shop)  # type: ignore[arg-type]


def _sse(event: str, data: dict, id_: int | None = None) -> str:
    head = f"id: {id_}\n" if id_ is not None else ""
    return f"{head}event: {event}\ndata: {json.dumps(data, ensure_ascii=False)}\n\n"


async def _stream(request: Request, poll) -> AsyncIterator[str]:
    yield ": connected\n\n"
    idle = 0
    while not await request.is_disconnected():
        chunks = await poll()
        for chunk in chunks:
            yield chunk
        idle = 0 if chunks else idle + 1
        if idle >= 15:
            idle = 0
            yield ": keep-alive\n\n"
        await asyncio.sleep(1)


async def _last_id(request: Request, after: int | None, model) -> int:
    """Resume after Last-Event-ID or ?after=; with neither, send only what happens from now on."""
    header = request.headers.get("last-event-id")
    if header and header.isdigit():
        return int(header)
    if after is not None:
        return after
    async with sessionmaker()() as session:
        return int((await session.execute(select(func.coalesce(func.max(model.id), 0)))).scalar_one())


SSE_HEADERS = {"Cache-Control": "no-cache", "X-Accel-Buffering": "no"}


@router.get("/dealers/{dealer_id}/events")
async def dealer_events(dealer_id: UUID, request: Request, after: int | None = None) -> StreamingResponse:
    state = {"last": await _last_id(request, after, DemoEvent)}

    async def poll() -> list[str]:
        async with sessionmaker()() as session:
            rows = (await session.execute(
                select(DemoEvent).where(DemoEvent.demo_dealer_id == dealer_id, DemoEvent.id > state["last"])
                .order_by(DemoEvent.id).limit(50)
            )).scalars().all()
        out = []
        for e in rows:
            state["last"] = e.id
            out.append(_sse("bill", {"id": e.id, "type": e.type,
                                     "billId": str(e.invoice_id) if e.invoice_id else None,
                                     "orderId": str(e.order_id) if e.order_id else None,
                                     "message": e.message, "createdAt": iso(e.created_at)}, e.id))
        return out

    return StreamingResponse(_stream(request, poll), media_type="text/event-stream", headers=SSE_HEADERS)


class ConversationOut(OutModel):
    phone: str
    local_phone: str
    name: str
    last_message: str
    last_at: str
    unpaid: int


class MessageOut(OutModel):
    id: int
    shop_name: str
    to_name: str
    to_phone: str
    body: str
    kind: str                   # bill | return
    invoice_id: str
    number: str
    total_text: str             # still to pay
    status: str
    pay_url: str | None
    created_at: str


@router.get("/messenger/conversations", response_model=list[ConversationOut])
async def conversations(session: Session) -> list[ConversationOut]:
    latest = (
        select(DemoMessage.to_phone, func.max(DemoMessage.id).label("last_id"))
        .group_by(DemoMessage.to_phone).subquery()
    )
    rows = (await session.execute(
        select(DemoMessage).join(latest, latest.c.last_id == DemoMessage.id).order_by(DemoMessage.id.desc())
    )).scalars().all()
    unpaid = dict((await session.execute(
        select(DemoMessage.to_phone, func.count(func.distinct(Invoice.id)))
        .join(Invoice, Invoice.id == DemoMessage.invoice_id).where(Invoice.status == "unpaid")
        .group_by(DemoMessage.to_phone)
    )).all())
    return [ConversationOut(phone=m.to_phone, local_phone=local_phone(m.to_phone) or m.to_phone, name=m.to_name,
                            last_message=m.body.split("\n")[0], last_at=iso(m.created_at) or "",
                            unpaid=int(unpaid.get(m.to_phone, 0))) for m in rows]


async def _messages(session, *conditions) -> list[MessageOut]:
    rows = (await session.execute(
        select(DemoMessage, Invoice, Business).join(Invoice, Invoice.id == DemoMessage.invoice_id)
        .join(Business, Business.id == DemoMessage.business_id).where(*conditions)
        .order_by(DemoMessage.id).limit(200)
        .execution_options(populate_existing=True)
    )).all()
    return [MessageOut(id=m.id, shop_name=b.name, to_name=m.to_name, to_phone=m.to_phone, body=m.body,
                       kind=m.kind, invoice_id=str(i.id), number=i.number or "",
                       total_text=money.format_rs(i.amount_due_paisa if invoices.payable(i) else i.total_paisa - i.returned_paisa),
                       status=i.status, pay_url=invoices.pay_url(i), created_at=iso(m.created_at) or "")
            for m, i, b in rows]


@router.get("/messenger/conversations/{phone}", response_model=list[MessageOut])
async def conversation(phone: str, session: Session) -> list[MessageOut]:
    return await _messages(session, DemoMessage.to_phone == phone)


@router.get("/messenger/events")
async def messenger_events(request: Request, after: int | None = None) -> StreamingResponse:
    state: dict = {"last": await _last_id(request, after, DemoMessage), "status": {}}

    async def poll() -> list[str]:
        out = []
        async with sessionmaker()() as session:
            new = await _messages(session, DemoMessage.id > state["last"])
            for m in new:
                state["last"] = m.id
                state["status"][m.invoice_id] = m.status
                out.append(_sse("message", m.model_dump(by_alias=True), m.id))
            watched = list(state["status"])[-200:]
            if watched:
                rows = (await session.execute(
                    select(Invoice.id, Invoice.status).where(Invoice.id.in_([UUID(w) for w in watched]))
                )).all()
                for invoice_id, status in rows:
                    key = str(invoice_id)
                    if state["status"].get(key) != status:
                        state["status"][key] = status
                        out.append(_sse("status", {"invoiceId": key, "status": status}))
        return out

    # Watch the invoices of messages sent before this connection too.
    async with sessionmaker()() as session:
        for m in await _messages(session, DemoMessage.id <= state["last"]):
            state["status"][m.invoice_id] = m.status
    return StreamingResponse(_stream(request, poll), media_type="text/event-stream", headers=SSE_HEADERS)
