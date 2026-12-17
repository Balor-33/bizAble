"""Sales invoices and dealer bills: lines and sums, issue, cancel, mark paid, share text."""

import secrets
from datetime import UTC, datetime
from decimal import Decimal
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import func, inspect, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from ..config import get_settings
from ..errors import AppError, not_found, validation
from ..models import (
    Business, Counterparty, DemoEvent, Invoice, InvoiceLine, Notification, Payment, Product, StockMovement,
    Transaction,
)
from ..schemas.common import iso, local_phone
from ..schemas.invoices import DiscountIn, DiscountOut, InvoiceOut, LineIn, LineOut, PartyOut
from . import credit, money, profit, stock
from .audit import audit
from .notifications import notify
from .texts import Wording


def pay_url(invoice: Invoice) -> str | None:
    return f"{get_settings().base_url}/pay/{invoice.pay_token}" if invoice.pay_token else None


FULL = (selectinload(Invoice.lines), selectinload(Invoice.counterparty), selectinload(Invoice.returns))


async def load(session: AsyncSession, business_id: UUID, invoice_id: UUID, direction: str, *,
               lock: bool = False) -> Invoice:
    query = (
        select(Invoice)
        .where(Invoice.id == invoice_id, Invoice.business_id == business_id, Invoice.direction == direction)
        .options(*FULL)
    )
    if lock:
        query = query.with_for_update(of=Invoice)
    invoice = (await session.execute(query)).scalar_one_or_none()
    if invoice is None:
        raise not_found("invoice" if direction == "sale" else "bill")
    return invoice


async def reload(session: AsyncSession, invoice_id: UUID) -> Invoice:
    return (await session.execute(
        select(Invoice).where(Invoice.id == invoice_id)
        .options(*FULL)
        .execution_options(populate_existing=True)
    )).scalar_one()


async def lock_business(session: AsyncSession, business_id: UUID) -> Business:
    return (await session.execute(
        select(Business).where(Business.id == business_id).with_for_update()
        .execution_options(populate_existing=True)
    )).scalar_one()


# ---- lines and sums ---------------------------------------------------------------------------

async def build_lines(session: AsyncSession, business_id: UUID, lines_in: list[LineIn]) -> list[InvoiceLine]:
    ids: set[UUID] = set()
    for i, line in enumerate(lines_in):
        if line.product_id:
            try:
                ids.add(UUID(line.product_id))
            except ValueError as exc:
                raise validation("A product on the invoice was not found.", **{f"lines.{i}.productId": "Not found"}) from exc
    products: dict[UUID, Product] = {}
    if ids:
        found = (await session.execute(
            select(Product).where(Product.business_id == business_id, Product.id.in_(ids))
        )).scalars().all()
        products = {p.id: p for p in found}
    lines: list[InvoiceLine] = []
    for i, line in enumerate(lines_in):
        product = products.get(UUID(line.product_id)) if line.product_id else None
        if line.product_id and product is None:
            raise validation("A product on the invoice was not found.", **{f"lines.{i}.productId": "Not found"})
        if product is not None and product.archived_at is not None:
            raise validation(f"{product.name} is archived.", **{f"lines.{i}.productId": "Archived"})
        if product is not None and line.unit and line.unit != product.unit:
            raise validation(
                f"{product.name} is sold by {product.unit}, not {line.unit}.",
                **{f"lines.{i}.unit": f"Must be {product.unit}"},
            )
        rate = line.rate_paisa if line.rate_paisa is not None else product.price_paisa  # type: ignore[union-attr]
        unit = product.unit if product else (line.unit or "pcs")
        description = (line.description or "").strip() or (product.name if product else "")
        lines.append(InvoiceLine(
            position=i + 1, product_id=product.id if product else None, description=description, unit=unit,
            quantity=line.quantity, rate_paisa=rate, line_total_paisa=money.line_total(line.quantity, rate),
        ))
    return lines


def apply_sums(invoice: Invoice, lines: list[InvoiceLine], discount: DiscountIn | None) -> None:
    subtotal = sum(line.line_total_paisa for line in lines)
    invoice.subtotal_paisa = subtotal
    if discount is None:
        invoice.discount_type = None
        invoice.discount_percent = None
        invoice.discount_paisa = 0
    elif discount.type == "percent":
        invoice.discount_type = "percent"
        invoice.discount_percent = discount.value
        invoice.discount_paisa = money.discount(subtotal, "percent", discount.value, None)
    else:
        invoice.discount_type = "amount"
        invoice.discount_percent = None
        invoice.discount_paisa = money.discount(subtotal, "amount", None, discount.value_paisa)
    invoice.total_paisa = subtotal - invoice.discount_paisa


def new_pay_token() -> str:
    return secrets.token_urlsafe(16)  # 128 bits, 22 characters


# ---- status changes ---------------------------------------------------------------------------

async def issue(session: AsyncSession, business_id: UUID, invoice: Invoice, *,
                user_id: UUID | None) -> list[Notification]:
    """Draft → unpaid. Locks the business (for the number), then the products. Callers that
    lock the invoice first must lock the business before it, to keep the lock order."""
    if invoice.status != "draft":
        raise AppError(409, "invalid_status", "Only a draft invoice can be issued.")
    if invoice.total_paisa <= 0:
        raise validation("The invoice total must be above zero.", totalPaisa="Must be above zero")
    business = await lock_business(session, business_id)
    business.invoice_seq += 1
    invoice.number = f"INV-{business.invoice_seq:04d}"
    notes: list[Notification] = []
    wanted: dict[UUID, Decimal] = {}
    for line in invoice.lines:
        if line.product_id:
            wanted[line.product_id] = wanted.get(line.product_id, Decimal(0)) + line.quantity
    products = await stock.lock_products(session, business_id, set(wanted))
    # Checked for every line before any stock moves, so nothing is half done.
    for pid, qty in wanted.items():
        p = products[pid]
        if p.tracks_stock and (p.stock or 0) - qty < 0:
            raise stock.insufficient(p, qty)
    for pid in sorted(wanted):
        note = await stock.move(session, products[pid], -wanted[pid], "invoice_issued", user_id=user_id,
                                invoice_id=invoice.id, note=invoice.number)
        if note:
            notes.append(note)
    profit.set_invoice_cost(invoice, products)
    credit.set_due(invoice, business.timezone)
    invoice.status = "unpaid"
    invoice.issued_at = datetime.now(UTC)
    invoice.pay_token = new_pay_token()
    audit(session, business_id=business_id, user_id=user_id, table="invoices", record_id=invoice.id,
          action="update", before={"status": "draft"},
          after={"status": "unpaid", "number": invoice.number, "totalPaisa": invoice.total_paisa})
    return notes


async def cancel(session: AsyncSession, business_id: UUID, invoice: Invoice, *, user_id: UUID | None) -> None:
    if invoice.status != "unpaid":
        message = ("A paid invoice cannot be cancelled." if invoice.status == "paid"
                   else "Only an unpaid invoice can be cancelled.")
        raise AppError(409, "invalid_status", message)
    if invoice.paid_paisa > 0:
        raise AppError(409, "partly_paid", "Part of this invoice is paid, so it cannot be cancelled. "
                       "If the goods came back, record a return instead.")
    taken = (await session.execute(
        select(StockMovement.product_id, func.sum(StockMovement.delta))
        .where(StockMovement.invoice_id == invoice.id)
        .group_by(StockMovement.product_id)
    )).all()
    products = await stock.lock_products(session, business_id, {pid for pid, _ in taken})
    for pid, delta in sorted(taken):
        if delta != 0:
            await stock.move(session, products[pid], -delta, "invoice_cancelled", user_id=user_id,
                             invoice_id=invoice.id, note=invoice.number)
    invoice.status = "cancelled"
    invoice.cancelled_at = datetime.now(UTC)
    audit(session, business_id=business_id, user_id=user_id, table="invoices", record_id=invoice.id,
          action="update", before={"status": "unpaid"}, after={"status": "cancelled"})


def payable(invoice: Invoice) -> bool:
    return (invoice.direction == "sale" and invoice.status == "unpaid") or (
        invoice.direction == "purchase" and invoice.status == "accepted"
    )


def not_payable(invoice: Invoice) -> AppError:
    if invoice.status == "paid":
        return AppError(409, "already_paid", "This bill is already paid.")
    if invoice.direction == "purchase":
        return AppError(409, "invalid_status", "Only an accepted bill can be paid.")
    return AppError(409, "invalid_status", "Only an unpaid invoice can be paid.")


async def settle(session: AsyncSession, invoice: Invoice, payment: Payment, *, actor: str,
                 user_id: UUID | None) -> list[Notification]:
    """Apply `payment` (already complete) to a locked, payable invoice or bill. It may pay all
    that is owed or a part; the invoice is paid once nothing is owed."""
    now = payment.completed_at or datetime.now(UTC)
    counterparty = invoice.counterparty
    method = "esewa" if payment.provider in ("esewa", "esewa_intent") else payment.provider
    invoice.payment_method = method
    amount = payment.amount_paisa
    earlier = invoice.paid_paisa
    invoice.paid_paisa += amount
    full = invoice.amount_due_paisa <= 0
    if full:
        invoice.status = "paid"
        invoice.paid_at = now
    is_sale = invoice.direction == "sale"
    which = "" if full and not earlier else (" · final payment" if full else " · part payment")
    txn = Transaction(
        business_id=invoice.business_id,
        type="sale" if is_sale else "expense",
        description=f"{'Invoice' if is_sale else 'Bill'} {invoice.number} · {counterparty.name}{which}",
        category="Sale" if is_sale else "Stock purchase",
        amount_paisa=amount, occurred_at=now, payment_method=method,
        invoice_id=invoice.id, source="invoice" if is_sale else "bill", created_by=user_id,
        cost_paisa=profit.payment_cost(invoice, amount) if is_sale else None,
        stock_paisa=0 if is_sale else await profit.bill_stock_part(session, invoice, amount),
    )
    session.add(txn)
    audit(session, business_id=invoice.business_id, user_id=user_id, actor=actor, table="invoices",
          record_id=invoice.id, action="update",
          after={"status": invoice.status, "paymentMethod": method, "paidPaisa": invoice.paid_paisa})
    notes: list[Notification] = []
    amount = money.format_rs(payment.amount_paisa)
    if method == "esewa":
        if is_sale:
            notes.append(await notify(session, invoice.business_id, "invoice_paid", invoice_id=invoice.id,
                                      customer=counterparty.name, amount=amount, number=invoice.number or ""))
        else:
            notes.append(await notify(session, invoice.business_id, "bill_paid", invoice_id=invoice.id,
                                      dealer=counterparty.name, amount=amount))
    if not is_sale and counterparty.demo_dealer_id:
        business = await session.get(Business, invoice.business_id)
        session.add(DemoEvent(
            demo_dealer_id=counterparty.demo_dealer_id, invoice_id=invoice.id, type="bill_paid",
            message=f"{business.name} paid {invoice.number}: {amount}",  # type: ignore[union-attr]
        ))
    return notes


# ---- output -----------------------------------------------------------------------------------

def discount_out(invoice: Invoice) -> DiscountOut | None:
    if invoice.discount_type == "percent":
        return DiscountOut(type="percent", value=money.qty_str(invoice.discount_percent))
    if invoice.discount_type == "amount":
        return DiscountOut(type="amount", value_paisa=invoice.discount_paisa)
    return None


def invoice_out(invoice: Invoice, tz: str, matches: dict | None = None) -> InvoiceOut:
    from .returns import return_out

    returns = [] if "returns" in inspect(invoice).unloaded else invoice.returns
    cp: Counterparty = invoice.counterparty
    party = PartyOut(id=str(cp.id), name=cp.name, phone=cp.phone)
    is_sale = invoice.direction == "sale"
    return InvoiceOut(
        id=str(invoice.id), number=invoice.number, status=invoice.status,
        customer=party if is_sale else None, dealer=None if is_sale else party,
        lines=[
            LineOut(
                id=str(line.id), product_id=str(line.product_id) if line.product_id else None,
                description=line.description, quantity=money.qty_str(line.quantity), unit=line.unit,
                rate_paisa=line.rate_paisa, line_total_paisa=line.line_total_paisa,
                match=(matches or {}).get(line.id), accept_action=line.accept_action,
                stock_quantity=money.qty_str(line.stock_quantity),
                returned_quantity=money.qty_str(line.returned_quantity) or "0",
            )
            for line in invoice.lines
        ],
        subtotal_paisa=invoice.subtotal_paisa, discount=discount_out(invoice),
        discount_paisa=invoice.discount_paisa, total_paisa=invoice.total_paisa,
        returned_paisa=invoice.returned_paisa, paid_paisa=invoice.paid_paisa,
        amount_due_paisa=invoice.amount_due_paisa,
        returns=[return_out(r, invoice, tz) for r in returns], note=invoice.note,
        issued_at=iso(invoice.issued_at, tz),
        due_on=invoice.due_on.isoformat() if invoice.due_on and is_sale else None,
        overdue_days=credit.overdue_days(invoice, credit.today(tz)) if is_sale else 0,
        paid_at=iso(invoice.paid_at, tz),
        cancelled_at=iso(invoice.cancelled_at, tz), decided_at=iso(invoice.decided_at, tz),
        reject_reason=invoice.reject_reason, payment_method=invoice.payment_method,
        pay_url=pay_url(invoice), created_at=iso(invoice.created_at, tz),
    )


def share_text(business: Business, invoice: Invoice, w: Wording | None = None) -> str:
    """The bill or receipt the owner sends the customer, in the owner's language and calendar."""
    w = w or Wording()
    cp = invoice.counterparty
    who = cp.name + (f" ({local_phone(cp.phone)})" if cp.phone else "")
    if invoice.status == "paid":
        # A receipt: what was bought and that it is paid. No pay link.
        lines = [f"{l.description}: {w.digits(money.qty_str(l.quantity))} {w.unit(l.unit)} × {w.rs(l.rate_paisa)}"
                 f" = {w.rs(l.line_total_paisa)}" for l in invoice.lines]
        if invoice.discount_paisa:
            lines.append(w("discount", amount=w.rs(invoice.discount_paisa)))
        paid_on = w("on", day=w.day(invoice.paid_at.astimezone(ZoneInfo(business.timezone)).date())) \
            if invoice.paid_at else ""
        return "\n".join([
            w("receipt", shop=business.name, number=invoice.number),
            *([] if cp.name == "Cash customer" else [w("for", who=who)]),
            *lines,
            w("total", amount=w.rs(invoice.total_paisa - invoice.returned_paisa)),
            w("paid_cash" if invoice.payment_method in (None, "cash") else "paid_esewa", on=paid_on),
        ])
    return "\n".join([
        w("bill", shop=business.name, number=invoice.number),
        w("for", who=who),
        *([w("total_paid", total=w.rs(invoice.total_paisa - invoice.returned_paisa),
             paid=w.rs(invoice.paid_paisa))] if invoice.paid_paisa else []),
        w("to_pay", amount=w.rs(invoice.amount_due_paisa)),
        # No pay-by day: the shop doesn't set one; it only decides when an invoice is overdue.
        w("pay_esewa", url=pay_url(invoice)),
    ])
