"""Products and the stock history."""

from datetime import UTC, datetime
from decimal import Decimal
from uuid import UUID

from fastapi import APIRouter, BackgroundTasks, Request
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError

from ..deps import CurrentBiz, Session
from ..errors import AppError, not_found
from ..models import Invoice, Product, StockMovement
from ..schemas.catalog import ProductIn, ProductOut, ProductPatch, StockAdjustmentIn, StockMovementOut
from ..schemas.common import iso
from ..services import product_stats, push, stock
from ..services.audit import audit
from ..services.idempotency import run_once
from ..services.money import qty_str

router = APIRouter(tags=["products"])


def product_out(p: Product, extra: dict | None = None) -> ProductOut:
    return ProductOut(
        id=str(p.id), name=p.name, price_paisa=p.price_paisa, cost_price_paisa=p.cost_price_paisa, unit=p.unit,
        tracks_stock=p.tracks_stock, stock=qty_str(p.stock), low_stock_threshold=qty_str(p.low_stock_threshold),
        is_low_stock=p.is_low_stock, image_url=p.image_url, archived=p.archived_at is not None, **(extra or {}),
    )


async def with_stats(session, business_id, products: list[Product]) -> list[ProductOut]:
    extra = await product_stats.stats(session, business_id, products)
    return [product_out(p, extra.get(p.id)) for p in products]


async def get_product(session, biz, product_id: UUID, *, lock: bool = False) -> Product:
    query = select(Product).where(Product.id == product_id, Product.business_id == biz.id)
    if lock:
        query = query.with_for_update()
    product = (await session.execute(query)).scalar_one_or_none()
    if product is None:
        raise not_found("product")
    return product


def _duplicate(exc: IntegrityError) -> AppError:
    if "products_name_key" in str(exc.orig):
        return AppError(409, "product_exists", "You already have a product with that name.")
    raise exc


@router.get("/products", response_model=list[ProductOut])
async def list_products(biz: CurrentBiz, session: Session, q: str | None = None, lowStock: bool = False,
                        includeArchived: bool = False) -> list[ProductOut]:
    query = select(Product).where(Product.business_id == biz.id)
    if not includeArchived:
        query = query.where(Product.archived_at.is_(None))
    if q:
        query = query.where(Product.name.ilike(f"%{q.strip()}%"))
    if lowStock:
        query = query.where(Product.tracks_stock, Product.low_stock_threshold.is_not(None),
                            Product.stock <= Product.low_stock_threshold)
    products = (await session.execute(query.order_by(func.lower(Product.name)))).scalars().all()
    return await with_stats(session, biz.id, list(products))


@router.post("/products", status_code=201)
async def create_product(body: ProductIn, request: Request, biz: CurrentBiz, session: Session):
    async def handler() -> ProductOut:
        product = Product(
            business_id=biz.id, name=body.name.strip(), price_paisa=body.price_paisa,
            cost_price_paisa=body.cost_price_paisa, unit=body.unit,
            tracks_stock=body.tracks_stock, stock=Decimal(0) if body.tracks_stock else None,
            low_stock_threshold=body.low_stock_threshold, image_url=body.image_url,
        )
        session.add(product)
        try:
            await session.flush()
        except IntegrityError as exc:
            raise _duplicate(exc) from exc
        if body.tracks_stock and body.stock:
            await stock.move(session, product, body.stock, "restock", user_id=biz.user.id, note="Opening stock")
        audit(session, business_id=biz.id, user_id=biz.user.id, table="products", record_id=product.id,
              action="create", after={"name": product.name, "pricePaisa": product.price_paisa})
        return product_out(product)

    return await run_once(request, session, biz.user.id, body, handler)


@router.get("/products/{product_id}", response_model=ProductOut)
async def read_product(product_id: UUID, biz: CurrentBiz, session: Session) -> ProductOut:
    return (await with_stats(session, biz.id, [await get_product(session, biz, product_id)]))[0]


@router.patch("/products/{product_id}", response_model=ProductOut)
async def update_product(product_id: UUID, body: ProductPatch, biz: CurrentBiz, session: Session) -> ProductOut:
    product = await get_product(session, biz, product_id, lock=True)
    changes = body.model_dump(exclude_unset=True)
    if "low_stock_threshold" in changes and not product.tracks_stock and changes["low_stock_threshold"] is not None:
        raise AppError(422, "validation_failed", "This product does not track stock.")
    before = {k: getattr(product, k) for k in changes}
    for field, value in changes.items():
        if field == "name":
            if value is None:
                continue
            value = value.strip()
        if field == "price_paisa" and value is None:
            continue
        setattr(product, field, value)
    try:
        await session.flush()
    except IntegrityError as exc:
        raise _duplicate(exc) from exc
    audit(session, business_id=biz.id, user_id=biz.user.id, table="products", record_id=product.id,
          action="update", before=before, after={k: getattr(product, k) for k in changes})
    await session.commit()
    return (await with_stats(session, biz.id, [product]))[0]


@router.delete("/products/{product_id}", status_code=204)
async def archive_product(product_id: UUID, biz: CurrentBiz, session: Session) -> None:
    product = await get_product(session, biz, product_id, lock=True)
    if product.archived_at is None:
        product.archived_at = datetime.now(UTC)
        audit(session, business_id=biz.id, user_id=biz.user.id, table="products", record_id=product.id,
              action="delete")
        await session.commit()


@router.post("/products/{product_id}/stock-adjustments", status_code=201)
async def adjust_stock(product_id: UUID, body: StockAdjustmentIn, request: Request, biz: CurrentBiz,
                       session: Session, background: BackgroundTasks):
    notes = []

    async def handler() -> ProductOut:
        product = await get_product(session, biz, product_id, lock=True)
        if not product.tracks_stock:
            raise AppError(422, "validation_failed", f"{product.name} does not track stock.")
        if product.archived_at is not None:
            raise AppError(409, "product_archived", f"{product.name} is archived.")
        # Taking stock away cannot leave less than none: that is a mistyped count, not a correction.
        note = await stock.move(session, product, body.delta, body.reason, user_id=biz.user.id, note=body.note,
                                allow_negative=False)
        if note:
            notes.append(note.id)
        await session.flush()
        return (await with_stats(session, biz.id, [product]))[0]

    response = await run_once(request, session, biz.user.id, body, handler)
    background.add_task(push.dispatch, notes)
    return response


@router.get("/products/{product_id}/stock-adjustments", response_model=list[StockMovementOut])
async def stock_history(product_id: UUID, biz: CurrentBiz, session: Session,
                        limit: int = 100) -> list[StockMovementOut]:
    await get_product(session, biz, product_id)
    rows = (await session.execute(
        select(StockMovement, Invoice.number)
        .outerjoin(Invoice, Invoice.id == StockMovement.invoice_id)
        .where(StockMovement.product_id == product_id, StockMovement.business_id == biz.id)
        .order_by(StockMovement.created_at.desc()).limit(min(max(limit, 1), 500))
    )).all()
    return [
        StockMovementOut(
            id=str(m.id), delta=qty_str(m.delta), stock_after=qty_str(m.stock_after), reason=m.reason,
            note=m.note, invoice_id=str(m.invoice_id) if m.invoice_id else None, invoice_number=number,
            transaction_id=str(m.transaction_id) if m.transaction_id else None, created_at=iso(m.created_at, biz.tz),
        )
        for m, number in rows
    ]
