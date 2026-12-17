"""Sales and expenses. A product sale takes stock out in the same transaction."""

import base64
from datetime import UTC, datetime
from decimal import Decimal
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, BackgroundTasks, Query, Request
from sqlalchemy import and_, func, or_, select

from ..deps import Biz, CurrentBiz, Session
from ..errors import AppError, not_found
from ..models import StockMovement, Transaction
from ..schemas.common import Page, iso
from ..schemas.transactions import (
    METHOD_TO_API, METHOD_TO_DB, TransactionIn, TransactionOut, TransactionPatch, TransactionWithProduct,
)
from ..services import profit, push, stock
from ..services.audit import audit
from ..services.idempotency import run_once
from ..services.money import qty_str
from .products import get_product, with_stats

router = APIRouter(tags=["transactions"])


def transaction_out(t: Transaction, tz: str) -> TransactionOut:
    return TransactionOut(
        id=str(t.id), type=t.type, description=t.description, category=t.category,
        amount_paisa=t.amount_paisa, occurred_at=iso(t.occurred_at, tz), quantity=qty_str(t.quantity),
        unit=t.unit, unit_price_paisa=t.unit_price_paisa,
        payment_method=METHOD_TO_API.get(t.payment_method) if t.payment_method else None,
        product_id=str(t.product_id) if t.product_id else None,
        invoice_id=str(t.invoice_id) if t.invoice_id else None, source=t.source,
        cost_paisa=t.cost_paisa, stock_paisa=t.stock_paisa,
        created_at=iso(t.created_at, tz),
    )


def encode_cursor(at: datetime, id_: UUID) -> str:
    return base64.urlsafe_b64encode(f"{at.isoformat()}|{id_}".encode()).decode().rstrip("=")


def decode_cursor(cursor: str) -> tuple[datetime, UUID]:
    try:
        raw = base64.urlsafe_b64decode(cursor + "=" * (-len(cursor) % 4)).decode()
        at, id_ = raw.split("|")
        return datetime.fromisoformat(at), UUID(id_)
    except Exception as exc:
        raise AppError(422, "validation_failed", "The page cursor is not valid.") from exc


async def get_transaction(session, biz: Biz, txn_id: UUID, *, lock: bool = False) -> Transaction:
    query = select(Transaction).where(Transaction.id == txn_id, Transaction.business_id == biz.id,
                                      Transaction.deleted_at.is_(None))
    if lock:
        query = query.with_for_update()
    txn = (await session.execute(query)).scalar_one_or_none()
    if txn is None:
        raise not_found("record")
    return txn


@router.get("/transactions", response_model=Page[TransactionOut])
async def list_transactions(
    biz: CurrentBiz, session: Session, type: str | None = None, q: str | None = None,
    productId: UUID | None = None, from_: Annotated[datetime | None, Query(alias="from")] = None,
    to: datetime | None = None, limit: int = 50, cursor: str | None = None,
) -> Page[TransactionOut]:
    limit = min(max(limit, 1), 200)
    query = select(Transaction).where(Transaction.business_id == biz.id, Transaction.deleted_at.is_(None))
    if type in ("sale", "expense"):
        query = query.where(Transaction.type == type)
    if q:
        pattern = f"%{q.strip()}%"
        query = query.where(or_(Transaction.description.ilike(pattern), Transaction.category.ilike(pattern)))
    if productId:
        query = query.where(Transaction.product_id == productId)
    if from_:
        query = query.where(Transaction.occurred_at >= _aware(from_, biz.tz))
    if to:
        query = query.where(Transaction.occurred_at < _aware(to, biz.tz))
    if cursor:
        at, id_ = decode_cursor(cursor)
        query = query.where(or_(Transaction.occurred_at < at,
                                and_(Transaction.occurred_at == at, Transaction.id < id_)))
    rows = (await session.execute(
        query.order_by(Transaction.occurred_at.desc(), Transaction.id.desc()).limit(limit + 1)
    )).scalars().all()
    items = rows[:limit]
    next_cursor = encode_cursor(items[-1].occurred_at, items[-1].id) if len(rows) > limit else None
    return Page[TransactionOut](items=[transaction_out(t, biz.tz) for t in items], next_cursor=next_cursor)


def _aware(dt: datetime, tz: str) -> datetime:
    from zoneinfo import ZoneInfo
    return dt if dt.tzinfo else dt.replace(tzinfo=ZoneInfo(tz))


@router.post("/transactions", status_code=201)
async def create_transaction(body: TransactionIn, request: Request, biz: CurrentBiz, session: Session,
                             background: BackgroundTasks):
    notes = []

    async def handler() -> TransactionWithProduct:
        product = None
        if body.product_id:
            try:
                product_id = UUID(body.product_id)
            except ValueError as exc:
                raise not_found("product") from exc
            product = await get_product(session, biz, product_id, lock=True)
            if product.archived_at is not None:
                raise AppError(409, "product_archived", f"{product.name} is archived.")
        txn = Transaction(
            business_id=biz.id, type=body.type, description=body.description.strip(),
            category=body.category.strip(), amount_paisa=body.amount_paisa,
            occurred_at=body.occurred_at or datetime.now(UTC), quantity=body.quantity,
            unit=(product.unit if product else body.unit) if body.quantity is not None else None,
            unit_price_paisa=body.unit_price_paisa,
            payment_method=METHOD_TO_DB[body.payment_method] if body.payment_method else None,
            product_id=product.id if product else None, source=body.source, created_by=biz.user.id,
        )
        if body.type == "sale":
            txn.cost_paisa = profit.goods_cost(product, body.quantity)
        elif product is not None:
            txn.stock_paisa = body.amount_paisa
        session.add(txn)
        await session.flush()
        stock_before = product.stock if product is not None else None
        if product is not None and body.quantity is not None and product.tracks_stock:
            if body.type == "sale":
                note = await stock.move(session, product, -body.quantity, "sale", user_id=biz.user.id,
                                        transaction_id=txn.id, allow_negative=body.allow_negative_stock)
                if note:
                    notes.append(note.id)
            else:
                await stock.move(session, product, body.quantity, "purchase", user_id=biz.user.id,
                                 transaction_id=txn.id)
        if product is not None and body.type == "expense" and body.quantity:
            profit.receive(product, body.quantity,
                           body.unit_price_paisa if body.unit_price_paisa is not None
                           else int((body.amount_paisa / body.quantity).quantize(Decimal(1))),
                           stock_before)
        audit(session, business_id=biz.id, user_id=biz.user.id, table="transactions", record_id=txn.id,
              action="create", after={"type": txn.type, "amountPaisa": txn.amount_paisa})
        await session.flush()
        return TransactionWithProduct(transaction=transaction_out(txn, biz.tz),
                                      product=(await with_stats(session, biz.id, [product]))[0] if product else None)

    response = await run_once(request, session, biz.user.id, body, handler)
    background.add_task(push.dispatch, notes)
    return response


@router.get("/transactions/{txn_id}", response_model=TransactionOut)
async def read_transaction(txn_id: UUID, biz: CurrentBiz, session: Session) -> TransactionOut:
    return transaction_out(await get_transaction(session, biz, txn_id), biz.tz)


def _locked_by_invoice(txn: Transaction) -> None:
    if txn.invoice_id is not None:
        raise AppError(409, "linked_to_invoice",
                       "This record came from an invoice or bill. Cancel the invoice instead.")


@router.patch("/transactions/{txn_id}", response_model=TransactionOut)
async def update_transaction(txn_id: UUID, body: TransactionPatch, biz: CurrentBiz,
                             session: Session) -> TransactionOut:
    txn = await get_transaction(session, biz, txn_id, lock=True)
    _locked_by_invoice(txn)
    changes = body.model_dump(exclude_unset=True)
    before = {k: getattr(txn, k) for k in changes}
    for field, value in changes.items():
        if value is None and field in ("description", "category", "amount_paisa", "occurred_at"):
            continue
        if field == "payment_method":
            value = METHOD_TO_DB[value] if value else None
        if field == "occurred_at" and value.tzinfo is None:
            raise AppError(422, "validation_failed", "occurredAt needs a time zone offset, such as +05:45.")
        setattr(txn, field, value)
    if txn.type == "expense" and txn.product_id is not None:
        txn.stock_paisa = txn.amount_paisa   # a purchase stays all stock
    audit(session, business_id=biz.id, user_id=biz.user.id, table="transactions", record_id=txn.id,
          action="update", before=before, after={k: getattr(txn, k) for k in changes})
    await session.commit()
    return transaction_out(txn, biz.tz)


@router.delete("/transactions/{txn_id}", status_code=204)
async def delete_transaction(txn_id: UUID, biz: CurrentBiz, session: Session) -> None:
    txn = await get_transaction(session, biz, txn_id, lock=True)
    _locked_by_invoice(txn)
    if txn.product_id:
        # Undo only what this record actually moved in stock.
        reasons = ("sale", "sale_deleted") if txn.type == "sale" else ("purchase", "purchase_deleted")
        moved = (await session.execute(
            select(func.coalesce(func.sum(StockMovement.delta), 0))
            .where(StockMovement.transaction_id == txn.id, StockMovement.reason.in_(reasons))
        )).scalar_one()
        if Decimal(moved) != 0:
            product = await get_product(session, biz, txn.product_id, lock=True)
            # A purchase can't be taken back if the goods are already sold.
            await stock.move(session, product, -Decimal(moved), reasons[1], user_id=biz.user.id,
                             transaction_id=txn.id, allow_negative=txn.type == "sale")
    txn.deleted_at = datetime.now(UTC)
    audit(session, business_id=biz.id, user_id=biz.user.id, table="transactions", record_id=txn.id,
          action="delete")
    await session.commit()
