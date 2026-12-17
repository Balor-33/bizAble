"""Orders to dealers: a shop asks for more of something, usually from a low-stock alert.

The dealer gets it in the demo dealer portal (for demo dealers) or as a message the
owner shares; the dealer answers with a bill."""

from uuid import UUID

from fastapi import APIRouter, Request
from pydantic import Field, model_validator
from sqlalchemy import func, select

from ..config import get_settings
from ..deps import GoogleBiz, Session
from ..errors import AppError, not_found
from ..models import Counterparty, DemoDealer, DemoEvent, Invoice, InvoiceLine, Order, Product
from ..schemas.common import CamelModel, OutModel, PositiveQty, Unit, iso
from ..services.audit import audit
from ..services.counterparties import find_or_create
from ..services.idempotency import run_once
from ..services.money import qty_str

router = APIRouter(tags=["orders"])


class DealerOut(OutModel):
    id: str
    name: str
    phone: str | None
    location: str | None
    category: str | None
    in_portal: bool                 # a demo dealer: orders show up in the dealer portal
    product_ids: list[str]          # products this dealer has billed the shop for before
    owed_paisa: int = 0             # what the shop still owes on accepted bills
    open_bills: int = 0


class OrderIn(CamelModel):
    dealer_id: str
    product_id: str | None = None
    description: str | None = Field(default=None, min_length=1, max_length=200)
    quantity: PositiveQty
    unit: Unit | None = None
    note: str | None = Field(default=None, max_length=300)

    @model_validator(mode="after")
    def _what(self):
        if not self.product_id and not self.description:
            raise ValueError("Say what to order: productId or description")
        return self


class OrderOut(OutModel):
    id: str
    dealer_id: str
    dealer_name: str
    dealer_phone: str | None
    product_id: str | None
    description: str
    quantity: str
    unit: str
    note: str | None
    status: str
    bill_id: str | None
    in_portal: bool
    message_text: str
    created_at: str


def message_text(shop: str, dealer: str, order: Order) -> str:
    quantity = qty_str(order.quantity)
    amount = f"{quantity} {order.unit}" if order.unit != "pcs" else f"{quantity} pcs"
    lines = [f"Namaste {dealer},", f"{shop} would like to order {amount} of {order.description}."]
    if order.note:
        lines.append(order.note)
    lines.append("Please send the bill. Thank you.")
    return "\n".join(lines)


def order_out(order: Order, dealer: Counterparty, shop_name: str) -> OrderOut:
    return OrderOut(
        id=str(order.id), dealer_id=str(dealer.id), dealer_name=dealer.name, dealer_phone=dealer.phone,
        product_id=str(order.product_id) if order.product_id else None, description=order.description,
        quantity=qty_str(order.quantity) or "0", unit=order.unit, note=order.note, status=order.status,
        bill_id=str(order.bill_id) if order.bill_id else None, in_portal=dealer.demo_dealer_id is not None,
        message_text=message_text(shop_name, dealer.name, order), created_at=iso(order.created_at) or "",
    )


@router.get("/dealers", response_model=list[DealerOut])
async def list_dealers(biz: GoogleBiz, session: Session) -> list[DealerOut]:
    suppliers = (await session.execute(
        select(Counterparty).where(Counterparty.business_id == biz.id, Counterparty.kind == "supplier")
        .order_by(Counterparty.name)
    )).scalars().all()
    supplied: dict[UUID, set[str]] = {}
    for cp_id, product_id in (await session.execute(
        select(Invoice.counterparty_id, InvoiceLine.product_id).join(InvoiceLine, InvoiceLine.invoice_id == Invoice.id)
        .where(Invoice.business_id == biz.id, Invoice.direction == "purchase", InvoiceLine.product_id.is_not(None))
        .distinct()
    )).all():
        supplied.setdefault(cp_id, set()).add(str(product_id))
    owed = {cp_id: (int(amount), int(count)) for cp_id, amount, count in (await session.execute(
        select(Invoice.counterparty_id,
               func.sum(Invoice.total_paisa - Invoice.returned_paisa - Invoice.paid_paisa), func.count())
        .where(Invoice.business_id == biz.id, Invoice.direction == "purchase", Invoice.status == "accepted")
        .group_by(Invoice.counterparty_id)
    )).all()}

    out: list[DealerOut] = []
    linked = {cp.demo_dealer_id: cp for cp in suppliers if cp.demo_dealer_id}
    if get_settings().demo_mode:
        for d in (await session.execute(select(DemoDealer).order_by(DemoDealer.code.desc()))).scalars():
            cp = linked.get(d.id)
            amount, count = owed.get(cp.id, (0, 0)) if cp else (0, 0)
            out.append(DealerOut(id=str(cp.id if cp else d.id), name=d.name, phone=d.phone, location=d.location,
                                 category=d.category, in_portal=True,
                                 product_ids=sorted(supplied.get(cp.id, set())) if cp else [],
                                 owed_paisa=amount, open_bills=count))
    for cp in suppliers:
        if cp.demo_dealer_id and get_settings().demo_mode:
            continue
        amount, count = owed.get(cp.id, (0, 0))
        out.append(DealerOut(id=str(cp.id), name=cp.name, phone=cp.phone, location=None, category=None,
                             in_portal=False, product_ids=sorted(supplied.get(cp.id, set())),
                             owed_paisa=amount, open_bills=count))
    return out


async def _dealer(session, biz, dealer_id: str) -> Counterparty:
    try:
        did = UUID(dealer_id)
    except ValueError as exc:
        raise not_found("dealer") from exc
    cp = (await session.execute(
        select(Counterparty).where(Counterparty.id == did, Counterparty.business_id == biz.id,
                                   Counterparty.kind == "supplier")
    )).scalar_one_or_none()
    if cp is not None:
        return cp
    dealer = await session.get(DemoDealer, did) if get_settings().demo_mode else None
    if dealer is None:
        raise not_found("dealer")
    existing = (await session.execute(
        select(Counterparty).where(Counterparty.business_id == biz.id, Counterparty.kind == "supplier",
                                   Counterparty.demo_dealer_id == dealer.id).limit(1)
    )).scalar_one_or_none()
    return existing or await find_or_create(session, biz.id, "supplier", dealer.name, dealer.phone,
                                            demo_dealer_id=dealer.id)


@router.post("/orders", status_code=201)
async def create_order(body: OrderIn, request: Request, biz: GoogleBiz, session: Session):
    async def handler() -> OrderOut:
        dealer = await _dealer(session, biz, body.dealer_id)
        product = None
        if body.product_id:
            try:
                product = await session.get(Product, UUID(body.product_id))
            except ValueError:
                product = None
            if product is None or product.business_id != biz.id:
                raise not_found("product")
        order = Order(
            business_id=biz.id, counterparty_id=dealer.id, product_id=product.id if product else None,
            description=(body.description or (product.name if product else "")).strip(),
            quantity=body.quantity, unit=product.unit if product else (body.unit or "pcs"),
            note=(body.note or "").strip() or None, created_by=biz.user.id,
        )
        session.add(order)
        await session.flush()
        if dealer.demo_dealer_id:
            amount = f"{qty_str(order.quantity)} {order.unit}"
            session.add(DemoEvent(demo_dealer_id=dealer.demo_dealer_id, order_id=order.id, type="order_requested",
                                  message=f"{biz.business.name} ordered {amount} of {order.description}"))
        audit(session, business_id=biz.id, user_id=biz.user.id, table="orders", record_id=order.id,
              action="create", after={"description": order.description, "quantity": qty_str(order.quantity)})
        return order_out(order, dealer, biz.business.name)

    return await run_once(request, session, biz.user.id, body, handler)


@router.get("/orders", response_model=list[OrderOut])
async def list_orders(biz: GoogleBiz, session: Session, status: str | None = None) -> list[OrderOut]:
    query = (select(Order, Counterparty).join(Counterparty, Counterparty.id == Order.counterparty_id)
             .where(Order.business_id == biz.id))
    if status:
        query = query.where(Order.status.in_(status.split(",")))
    rows = (await session.execute(query.order_by(Order.created_at.desc()).limit(200))).all()
    return [order_out(o, cp, biz.business.name) for o, cp in rows]


@router.post("/orders/{order_id}/cancel", response_model=OrderOut)
async def cancel_order(order_id: UUID, biz: GoogleBiz, session: Session) -> OrderOut:
    row = (await session.execute(
        select(Order, Counterparty).join(Counterparty, Counterparty.id == Order.counterparty_id)
        .where(Order.id == order_id, Order.business_id == biz.id).with_for_update(of=Order)
    )).first()
    if row is None:
        raise not_found("order")
    order, dealer = row
    if order.status != "sent":
        raise AppError(409, "invalid_status", f"This order is already {order.status}.")
    order.status = "cancelled"
    if dealer.demo_dealer_id:
        session.add(DemoEvent(demo_dealer_id=dealer.demo_dealer_id, order_id=order.id, type="order_cancelled",
                              message=f"{biz.business.name} cancelled the order for {order.description}"))
    await session.commit()
    return order_out(order, dealer, biz.business.name)
