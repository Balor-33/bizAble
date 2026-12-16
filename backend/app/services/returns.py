"""Returns. A customer brings goods back on a sales invoice; the shop sends goods back to a dealer
on a bill.

- Stock: back in for a customer return, out for a return to the dealer.
- Money: before paying, the return comes off what is still owed (amount due). After paying, the
  money goes back by cash or eSewa and is written as a minus sale (customer) or a minus expense
  (dealer), so every report subtracts it.
- The value of a return is its lines' share of the subtotal, less the same share of the discount.
  The last return takes whatever is left, so the returns add up to the total exactly.
"""

from decimal import Decimal
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..config import get_settings
from ..errors import AppError, validation
from ..models import Business, DemoEvent, DemoMessage, Invoice, InvoiceLine, Payment, Return, ReturnLine, Transaction
from ..schemas.common import iso
from ..schemas.invoices import ReturnIn, ReturnLineOut, ReturnOut
from ..schemas.transactions import METHOD_TO_DB
from . import profit, money, stock
from .audit import audit
from .payments import OPEN

RETURNABLE = {"sale": ("unpaid", "paid"), "purchase": ("accepted", "paid")}


def _items(pairs: list[tuple[InvoiceLine, Decimal]]) -> str:
    def one(line: InvoiceLine, q: Decimal) -> str:
        qty = money.qty_str(q)
        return f"{qty} {line.description}" if line.unit == "pcs" else f"{qty} {line.unit} {line.description}"
    return ", ".join(one(line, q) for line, q in pairs)


async def create(session: AsyncSession, business: Business, invoice: Invoice, body: ReturnIn, *,
                 user_id: UUID) -> tuple[Return, str | None, bool]:
    """Record a return on a locked invoice or bill (lines and counterparty loaded).
    Returns the return, the text for the customer (sales only) and whether the demo messenger got it."""
    is_sale = invoice.direction == "sale"
    what = "invoice" if is_sale else "bill"
    if invoice.status not in RETURNABLE[invoice.direction]:
        if invoice.status == "returned":
            raise AppError(409, "invalid_status", f"Everything on this {what} was already returned.")
        if is_sale:
            raise AppError(409, "invalid_status", "Only an issued invoice, paid or not, can take a return.")
        raise AppError(409, "invalid_status", "Only an accepted or paid bill can take a return.")
    open_payment = (await session.execute(
        select(Payment.id).where(Payment.invoice_id == invoice.id, Payment.status.in_(OPEN)).limit(1)
    )).first()
    if open_payment:
        raise AppError(409, "payment_in_progress",
                       f"A payment for this {what} is in progress. Try again once it finishes.")

    by_id = {str(line.id): line for line in invoice.lines}
    wanted: dict[str, Decimal] = {}
    for i, item in enumerate(body.lines):
        line = by_id.get(item.line_id)
        if line is None:
            raise validation(f"A line on the {what} was not found.", **{f"lines.{i}.lineId": f"Not on this {what}"})
        wanted[item.line_id] = wanted.get(item.line_id, Decimal(0)) + item.quantity
    pairs: list[tuple[InvoiceLine, Decimal]] = []
    for line_id, q in wanted.items():
        line = by_id[line_id]
        left = line.quantity - line.returned_quantity
        if q > left:
            unit = "" if line.unit == "pcs" else f" {line.unit}"
            raise validation(
                f"Only {money.qty_str(left)}{unit} of {line.description} can still be returned.",
                **{"lines": f"At most {money.qty_str(left)} for {line.description}"},
            )
        pairs.append((line, q))
    pairs.sort(key=lambda p: p[0].position)

    # Value: each line's share of its total, then the same share of the discount.
    line_amounts = [money.to_paisa(Decimal(line.line_total_paisa) * q / line.quantity) for line, q in pairs]
    subtotal_share = sum(line_amounts)
    left_to_return = invoice.total_paisa - invoice.returned_paisa
    everything = all(line.returned_quantity + q == line.quantity for line, q in pairs) and all(
        line.returned_quantity == line.quantity for line in invoice.lines if str(line.id) not in wanted
    )
    if everything:
        amount = left_to_return
    elif invoice.subtotal_paisa:
        amount = min(money.to_paisa(Decimal(subtotal_share) * invoice.total_paisa / invoice.subtotal_paisa),
                     left_to_return)
    else:
        amount = 0

    # Money goes back only for what was paid beyond what the invoice is now worth; the rest of
    # the return just comes off what is still owed.
    refund = max(0, invoice.paid_paisa - (invoice.total_paisa - invoice.returned_paisa - amount))
    paid = refund > 0
    if paid and body.refund_method is None:
        raise validation("Say how the money went back: Cash or eSewa.", refundMethod="Cash or eSewa")
    method = METHOD_TO_DB[body.refund_method] if paid and body.refund_method else "none"

    record = Return(business_id=business.id, invoice_id=invoice.id, amount_paisa=amount, refund_method=method,
                    reason=(body.reason or "").strip() or None, created_by=user_id)
    record.lines = [ReturnLine(invoice_line_id=line.id, quantity=q, amount_paisa=a)
                    for (line, q), a in zip(pairs, line_amounts, strict=True)]
    session.add(record)
    await session.flush()

    # Stock, products locked in id order.
    moves: dict[UUID, Decimal] = {}
    for line, q in pairs:
        if not line.product_id:
            continue
        if is_sale:
            moves[line.product_id] = moves.get(line.product_id, Decimal(0)) + q
        elif line.stock_quantity:   # bill lines that added stock, in the product's unit
            back = (line.stock_quantity * q / line.quantity).quantize(money.QTY_PLACES)
            moves[line.product_id] = moves.get(line.product_id, Decimal(0)) - back
    products = await stock.lock_products(session, business.id, set(moves))
    for pid in sorted(moves):
        if moves[pid] != 0:
            await stock.move(session, products[pid], moves[pid], "sale_returned" if is_sale else "purchase_returned",
                             user_id=user_id, invoice_id=invoice.id, return_id=record.id, note=invoice.number,
                             allow_negative=is_sale)

    for line, q in pairs:
        line.returned_quantity += q
    invoice.returned_paisa += amount
    invoice.paid_paisa -= refund
    counterparty = invoice.counterparty

    if paid:
        txn = Transaction(
            business_id=business.id, type="sale" if is_sale else "expense",
            description=(f"Return on {invoice.number} · {counterparty.name}" if is_sale
                         else f"Return to {counterparty.name} · {invoice.number}"),
            category="Return" if is_sale else "Stock return",
            amount_paisa=-refund, occurred_at=record.created_at, payment_method=method,
            invoice_id=invoice.id, source="return", created_by=user_id,
            cost_paisa=profit.payment_cost(invoice, -refund) if is_sale else None,
            stock_paisa=0 if is_sale else await profit.bill_stock_part(session, invoice, -refund),
        )
        session.add(txn)
        await session.flush()
        record.transaction_id = txn.id

    before = invoice.status
    if all(line.returned_quantity == line.quantity for line in invoice.lines):
        invoice.status = "returned"
    elif invoice.status != "paid" and invoice.paid_paisa > 0 and invoice.amount_due_paisa <= 0:
        # Part-paid, and the return covered the rest.
        invoice.status = "paid"
        invoice.paid_at = record.created_at
    audit(session, business_id=business.id, user_id=user_id, table="invoices", record_id=invoice.id,
          action="update", before={"status": before},
          after={"status": invoice.status, "returnId": str(record.id), "returnedPaisa": amount,
                 "refundMethod": method})

    items = _items(pairs)
    amount_text = money.format_rs(refund if paid else amount)
    if not is_sale:
        if counterparty.demo_dealer_id:
            money_part = (f"refund of {amount_text} due by {'eSewa' if method == 'esewa' else 'cash'}" if paid
                          else f"{amount_text} taken off the bill")
            session.add(DemoEvent(demo_dealer_id=counterparty.demo_dealer_id, invoice_id=invoice.id,
                                  type="goods_returned",
                                  message=f"{business.name} returned {items} on {invoice.number}: {money_part}"))
        return record, None, False

    text = message_text(business, invoice, items, refund if paid else amount, method)
    sent = False
    if get_settings().demo_mode and counterparty.phone:
        session.add(DemoMessage(business_id=business.id, invoice_id=invoice.id, to_phone=counterparty.phone,
                                to_name=counterparty.name, body=text, kind="return"))
        sent = True
    return record, text, sent


def message_text(business: Business, invoice: Invoice, items: str, amount: int, method: str) -> str:
    from .invoices import pay_url

    lines = [f"{business.name} — Return on {invoice.number}", f"For: {invoice.counterparty.name}",
             f"Returned: {items}"]
    if method == "none":
        due = invoice.amount_due_paisa
        if due > 0:
            lines.append(f"Amount to pay is now {money.format_rs(due)}")
            lines.append(f"Pay with eSewa: {pay_url(invoice)}")
        else:
            lines.append("Nothing is left to pay on this invoice.")
    elif amount:
        lines.append(f"Refunded: {money.format_rs(amount)} by {'eSewa' if method == 'esewa' else 'cash'}")
    lines.append("Thank you.")
    return "\n".join(lines)


def return_out(record: Return, invoice: Invoice, tz: str) -> ReturnOut:
    by_id = {line.id: line for line in invoice.lines}
    return ReturnOut(
        id=str(record.id), amount_paisa=record.amount_paisa, refund_method=record.refund_method,  # type: ignore[arg-type]
        reason=record.reason, created_at=iso(record.created_at, tz) or "",
        lines=[ReturnLineOut(line_id=str(rl.invoice_line_id), description=by_id[rl.invoice_line_id].description,
                             quantity=money.qty_str(rl.quantity) or "0", unit=by_id[rl.invoice_line_id].unit,
                             amount_paisa=rl.amount_paisa)
               for rl in record.lines if rl.invoice_line_id in by_id],
    )
