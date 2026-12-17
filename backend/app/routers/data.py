"""CSV export and import of products and records (sales, purchases and expenses).

Exports come back as JSON ({filename, csv}) so the app can save or share them with its
usual signed-in client. Imports are checked first (commit=false gives a preview) and
then saved; rows with problems are skipped and listed."""

import csv
import io
import re
from datetime import UTC, date, datetime, time
from decimal import Decimal, InvalidOperation
from typing import Literal
from zoneinfo import ZoneInfo

from fastapi import APIRouter, Query, Request
from pydantic import Field
from sqlalchemy import func, select

from ..deps import CurrentBiz, Session
from ..errors import AppError
from ..models import Product, Transaction
from ..schemas.common import UNITS, CamelModel, OutModel
from ..services import profit, stock
from ..services.audit import audit
from ..services.ratelimit import limit
from ..services.money import QTY_PLACES, qty_str

router = APIRouter(prefix="/data", tags=["data"])

MAX_ROWS = 2000
MAX_BYTES = 1_000_000

PRODUCT_COLUMNS = ["name", "unit", "selling_price", "cost_price", "stock", "low_stock_at", "tracks_stock"]
RECORD_COLUMNS = ["date", "type", "description", "category", "product", "quantity", "unit", "unit_price",
                  "amount", "payment_method"]

# Other names people use for the same columns (lower case, spaces and dashes as underscores).
ALIASES = {
    "product": "product", "product_name": "product", "item": "product", "item_name": "product",
    "price": "selling_price", "sale_price": "selling_price", "selling_price": "selling_price", "mrp": "selling_price",
    "rate": "unit_price", "price_each": "unit_price", "unit_price": "unit_price",
    "cost": "cost_price", "cost_price": "cost_price", "purchase_price": "cost_price", "buying_price": "cost_price",
    "qty": "quantity", "quantity": "quantity", "in_stock": "stock", "stock": "stock",
    "low_stock": "low_stock_at", "low_stock_at": "low_stock_at", "reorder_level": "low_stock_at",
    "total": "amount", "amount": "amount", "payment": "payment_method", "paid_by": "payment_method",
    "kind": "type", "type": "type", "date": "date", "when": "date", "details": "description",
}
UNIT_WORDS = {"pc": "pcs", "piece": "pcs", "pieces": "pcs", "kgs": "kg", "kilo": "kg", "litre": "l", "liter": "l",
              "litres": "l", "liters": "l", "packets": "packet", "dozens": "dozen", "hours": "hour", "gm": "g"}
TYPE_WORDS = {"sale": "sale", "sold": "sale", "sales": "sale", "income": "sale",
              "purchase": "purchase", "bought": "purchase", "buy": "purchase", "expense": "expense",
              "expenses": "expense", "spent": "expense", "paid": "expense"}
METHODS = {"cash": "cash", "esewa": "esewa", "khalti": "khalti", "bank": "bank"}


class ExportOut(OutModel):
    filename: str
    csv: str
    rows: int


class ImportIn(CamelModel):
    csv: str = Field(min_length=1)
    commit: bool = False


class ImportRow(OutModel):
    line: int
    summary: str
    action: Literal["create", "update", "skip"]
    problem: str | None = None


class ImportOut(OutModel):
    rows: list[ImportRow]
    ready: int          # rows that will be (or were) saved
    skipped: int
    committed: bool


# ── helpers ──────────────────────────────────────────────────────────────

def _key(header: str) -> str:
    k = re.sub(r"[\s\-]+", "_", header.strip().lower()).strip("_")
    k = re.sub(r"_?\(.*\)$", "", k)           # "Price (Rs)" → "price"
    return ALIASES.get(k, k)


def _read(text: str) -> list[tuple[int, dict[str, str]]]:
    if len(text.encode()) > MAX_BYTES:
        raise AppError(413, "file_too_large", "The file is too large. Keep it under 1 MB.")
    text = text.lstrip("﻿")
    sample = text[:2000]
    try:
        dialect = csv.Sniffer().sniff(sample, delimiters=",;\t")
    except csv.Error:
        dialect = csv.excel
    reader = csv.reader(io.StringIO(text), dialect)
    rows = [r for r in reader]
    if not rows:
        raise AppError(422, "validation_failed", "The file is empty.")
    header = [_key(h) for h in rows[0]]
    out = []
    for i, r in enumerate(rows[1:], start=2):
        if not any(c.strip() for c in r):
            continue
        out.append((i, {header[j]: r[j].strip() for j in range(min(len(header), len(r))) if header[j]}))
    if len(out) > MAX_ROWS:
        raise AppError(422, "validation_failed", f"The file has {len(out)} rows. Import at most {MAX_ROWS} at a time.")
    return out


def _paisa(text: str | None, what: str) -> int | None:
    if not text:
        return None
    cleaned = re.sub(r"(?i)(rs\.?|npr|रु)", "", text).replace(",", "").strip()
    try:
        value = Decimal(cleaned)
    except InvalidOperation as exc:
        raise ValueError(f"{what} “{text}” is not a number") from exc
    if value < 0:
        raise ValueError(f"{what} cannot be below zero")
    return int((value * 100).quantize(Decimal(1)))


def _qty(text: str | None, what: str) -> Decimal | None:
    if not text:
        return None
    try:
        value = Decimal(text.replace(",", "").strip())
    except InvalidOperation as exc:
        raise ValueError(f"{what} “{text}” is not a number") from exc
    if value < 0:
        raise ValueError(f"{what} cannot be below zero")
    if value != value.quantize(QTY_PLACES):
        raise ValueError(f"{what} can have at most 3 decimal places")
    return value


def _unit(text: str | None) -> str:
    if not text:
        return "pcs"
    u = text.strip().lower().rstrip(".")
    u = UNIT_WORDS.get(u, u)
    if u not in UNITS:
        raise ValueError(f"Unit “{text}” is not one of {', '.join(UNITS)}")
    return u


def _yes(text: str | None) -> bool:
    return (text or "yes").strip().lower() not in ("no", "n", "false", "0", "service")


def _when(text: str | None, tz: str) -> datetime:
    zone = ZoneInfo(tz)
    if not text:
        raise ValueError("Date is missing")
    t = text.strip()
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%d %H:%M", "%Y-%m-%dT%H:%M:%S", "%Y-%m-%dT%H:%M"):
        try:
            return datetime.strptime(t[:19], fmt).replace(tzinfo=zone)
        except ValueError:
            pass
    for fmt in ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y", "%d.%m.%Y"):
        try:
            return datetime.combine(datetime.strptime(t[:10], fmt).date(), time(12), zone)
        except ValueError:
            pass
    raise ValueError(f"Date “{text}” is not like 2026-12-17 or 17/12/2026")


def _rs(paisa: int | None) -> str:
    if paisa is None:
        return ""
    return f"{Decimal(paisa) / 100:.2f}"


def _csv(header: list[str], rows: list[list]) -> str:
    buf = io.StringIO()
    w = csv.writer(buf, lineterminator="\n")
    w.writerow(header)
    w.writerows(rows)
    return buf.getvalue()


async def _products_by_name(session, business_id) -> dict[str, Product]:
    rows = (await session.execute(
        select(Product).where(Product.business_id == business_id, Product.archived_at.is_(None))
    )).scalars().all()
    return {p.name.lower(): p for p in rows}


# ── export ───────────────────────────────────────────────────────────────

@router.get("/export/products", response_model=ExportOut)
async def export_products(biz: CurrentBiz, session: Session) -> ExportOut:
    rows = (await session.execute(
        select(Product).where(Product.business_id == biz.id, Product.archived_at.is_(None))
        .order_by(func.lower(Product.name))
    )).scalars().all()
    data = [[p.name, p.unit, _rs(p.price_paisa), _rs(p.cost_price_paisa), qty_str(p.stock) or "",
             qty_str(p.low_stock_threshold) or "", "yes" if p.tracks_stock else "no"] for p in rows]
    stamp = datetime.now(ZoneInfo(biz.tz)).strftime("%Y-%m-%d")
    return ExportOut(filename=f"bizable-inventory-{stamp}.csv", csv=_csv(PRODUCT_COLUMNS, data), rows=len(data))


@router.get("/export/records", response_model=ExportOut)
async def export_records(biz: CurrentBiz, session: Session,
                         from_: date | None = Query(default=None, alias="from"),
                         to: date | None = None) -> ExportOut:
    zone = ZoneInfo(biz.tz)
    query = (select(Transaction, Product.name).outerjoin(Product, Product.id == Transaction.product_id)
             .where(Transaction.business_id == biz.id, Transaction.deleted_at.is_(None)))
    if from_:
        query = query.where(Transaction.occurred_at >= datetime.combine(from_, time(0), zone))
    if to:
        query = query.where(Transaction.occurred_at < datetime.combine(to, time(23, 59, 59), zone))
    rows = (await session.execute(query.order_by(Transaction.occurred_at))).all()
    data = []
    for t, product in rows:
        kind = "sale" if t.type == "sale" else ("purchase" if t.product_id else "expense")
        data.append([
            t.occurred_at.astimezone(zone).strftime("%Y-%m-%d %H:%M"), kind, t.description, t.category,
            product or "", qty_str(t.quantity) or "", t.unit or "", _rs(t.unit_price_paisa), _rs(t.amount_paisa),
            t.payment_method or "",
        ])
    stamp = datetime.now(zone).strftime("%Y-%m-%d")
    return ExportOut(filename=f"bizable-records-{stamp}.csv", csv=_csv(RECORD_COLUMNS, data), rows=len(data))


# ── import ───────────────────────────────────────────────────────────────

@router.post("/import/products", response_model=ImportOut)
async def import_products(request: Request, body: ImportIn, biz: CurrentBiz, session: Session) -> ImportOut:
    limit(request, "import", 10)
    rows = _read(body.csv)
    existing = await _products_by_name(session, biz.id)
    seen: set[str] = set()
    out: list[ImportRow] = []
    plans = []
    for line, r in rows:
        name = (r.get("name") or r.get("product") or "").strip()
        try:
            if not name:
                raise ValueError("Name is missing")
            if len(name) > 120:
                raise ValueError("Name is longer than 120 letters")
            if name.lower() in seen:
                raise ValueError(f"{name} is in the file twice")
            price = _paisa(r.get("selling_price"), "Selling price")
            cost = _paisa(r.get("cost_price"), "Cost price")
            tracks = _yes(r.get("tracks_stock"))
            count = _qty(r.get("stock") or r.get("quantity"), "Stock") if tracks else None
            low = _qty(r.get("low_stock_at"), "Low stock") if tracks else None
            product = existing.get(name.lower())
            if product is None:
                unit = _unit(r.get("unit"))
                if price is None:
                    raise ValueError("Selling price is missing")
            else:
                unit = product.unit
                if r.get("unit") and _unit(r.get("unit")) != product.unit:
                    raise ValueError(f"{product.name} is counted in {product.unit}, not {r.get('unit')}")
                if tracks != product.tracks_stock:
                    raise ValueError(f"{product.name} {'tracks' if product.tracks_stock else 'does not track'} stock")
        except ValueError as e:
            out.append(ImportRow(line=line, summary=name or "(no name)", action="skip", problem=str(e)))
            continue
        seen.add(name.lower())
        bits = [f"{qty_str(count)} {unit}" if count is not None else None,
                f"sells at Rs {_rs(price)}" if price is not None else None,
                f"costs Rs {_rs(cost)}" if cost is not None else None]
        out.append(ImportRow(line=line, summary=f"{name}: " + ", ".join(b for b in bits if b) if any(bits) else name,
                             action="update" if product else "create"))
        plans.append((name, product, unit, price, cost, tracks, count, low))

    if body.commit:
        for name, product, unit, price, cost, tracks, count, low in plans:
            if product is None:
                product = Product(business_id=biz.id, name=name, price_paisa=price or 0, cost_price_paisa=cost,
                                  unit=unit, tracks_stock=tracks, stock=Decimal(0) if tracks else None,
                                  low_stock_threshold=low)
                session.add(product)
                await session.flush()
            else:
                if price is not None:
                    product.price_paisa = price
                if cost is not None:
                    product.cost_price_paisa = cost
                if low is not None:
                    product.low_stock_threshold = low
            if tracks and count is not None and count != (product.stock or 0):
                await stock.move(session, product, count - (product.stock or Decimal(0)), "import",
                                 user_id=biz.user.id, note="CSV import")
        audit(session, business_id=biz.id, user_id=biz.user.id, table="products", record_id=biz.id,
              action="update", after={"imported": len(plans)})
        await session.commit()
    skipped = sum(1 for r in out if r.action == "skip")
    return ImportOut(rows=out, ready=len(plans), skipped=skipped, committed=body.commit)


@router.post("/import/records", response_model=ImportOut)
async def import_records(request: Request, body: ImportIn, biz: CurrentBiz, session: Session) -> ImportOut:
    limit(request, "import", 10)
    rows = _read(body.csv)
    products = await _products_by_name(session, biz.id)
    out: list[ImportRow] = []
    plans = []
    for line, r in rows:
        desc = (r.get("description") or r.get("product") or "").strip()
        try:
            kind = TYPE_WORDS.get((r.get("type") or "").strip().lower())
            if kind is None:
                raise ValueError("Type must be sale, purchase or expense")
            when = _when(r.get("date"), biz.tz)
            if when > datetime.now(UTC):
                raise ValueError("The date is in the future")
            product = None
            if r.get("product"):
                product = products.get(r["product"].strip().lower())
                if product is None:
                    raise ValueError(f"No product called {r['product']} in your inventory")
            quantity = _qty(r.get("quantity"), "Quantity")
            unit_price = _paisa(r.get("unit_price"), "Unit price")
            amount = _paisa(r.get("amount"), "Amount")
            if amount is None and quantity is not None and unit_price is not None:
                amount = int((quantity * unit_price).quantize(Decimal(1)))
            if not amount:
                raise ValueError("Amount is missing or zero")
            if product is not None and not quantity:
                raise ValueError("A record naming a product needs a quantity")
            if kind == "expense" and product is not None:
                kind = "purchase"
            if not desc:
                raise ValueError("Description is missing")
            method = METHODS.get((r.get("payment_method") or "").strip().lower())
            unit = (product.unit if product else _unit(r.get("unit")) if r.get("unit") else "pcs") if quantity else None
        except ValueError as e:
            out.append(ImportRow(line=line, summary=desc or "(no description)", action="skip", problem=str(e)))
            continue
        label = {"sale": "Sale", "purchase": "Purchase", "expense": "Expense"}[kind]
        out.append(ImportRow(line=line, action="create",
                             summary=f"{when.strftime('%Y-%m-%d')} · {label} · {desc} · Rs {_rs(amount)}"))
        plans.append(Transaction(
            business_id=biz.id, type="sale" if kind == "sale" else "expense", description=desc[:300],
            category=(r.get("category") or {"sale": "Sale", "purchase": "Stock purchase",
                                            "expense": "Other"}[kind]).strip()[:80],
            amount_paisa=amount, occurred_at=when, quantity=quantity if quantity else None,
            unit=unit,
            unit_price_paisa=unit_price, payment_method=method, product_id=product.id if product else None,
            source="import", created_by=biz.user.id,
            cost_paisa=profit.goods_cost(product, quantity) if kind == "sale" else None,
            stock_paisa=amount if kind == "purchase" else 0,
        ))

    if body.commit and plans:
        session.add_all(plans)
        audit(session, business_id=biz.id, user_id=biz.user.id, table="transactions", record_id=biz.id,
              action="create", after={"imported": len(plans)})
        await session.commit()
    skipped = sum(1 for r in out if r.action == "skip")
    return ImportOut(rows=out, ready=len(plans), skipped=skipped, committed=body.commit)
