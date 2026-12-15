"""Demo web app: a dealer sends, withdraws and follows bills."""

from datetime import UTC, datetime
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..errors import AppError, not_found
from ..models import Business, DemoDealer, DemoEvent, Invoice, InvoiceLine, Notification
from . import invoices, money
from .counterparties import find_or_create
from .notifications import notify


async def send_bill(session: AsyncSession, dealer_id: UUID, business_id: UUID, lines_in, discount,
                    note: str | None) -> tuple[Invoice, list[Notification]]:
    dealer = (await session.execute(
        select(DemoDealer).where(DemoDealer.id == dealer_id).with_for_update()
    )).scalar_one_or_none()
    if dealer is None:
        raise not_found("dealer")
    business = await session.get(Business, business_id)
    if business is None:
        raise not_found("shop")
    dealer.bill_seq += 1
    supplier = await find_or_create(session, business.id, "supplier", dealer.name, dealer.phone,
                                    demo_dealer_id=dealer.id)
    lines = [
        InvoiceLine(position=i + 1, description=line.description.strip(), unit=line.unit, quantity=line.quantity,
                    rate_paisa=line.rate_paisa, line_total_paisa=money.line_total(line.quantity, line.rate_paisa))
        for i, line in enumerate(lines_in)
    ]
    bill = Invoice(business_id=business.id, direction="purchase", number=f"{dealer.code}-{dealer.bill_seq:04d}",
                   counterparty_id=supplier.id, status="pending", note=note, issued_at=datetime.now(UTC),
                   pay_token=invoices.new_pay_token())
    invoices.apply_sums(bill, lines, discount)
    if bill.total_paisa <= 0:
        raise AppError(422, "validation_failed", "The bill total must be above zero.")
    bill.lines = lines
    bill.counterparty = supplier
    session.add(bill)
    await session.flush()
    note_row = await notify(session, business.id, "bill_received", invoice_id=bill.id, dealer=dealer.name,
                            amount=money.format_rs(bill.total_paisa))
    session.add(DemoEvent(demo_dealer_id=dealer.id, invoice_id=bill.id, type="bill_sent",
                          message=f"Sent {bill.number} to {business.name}: {money.format_rs(bill.total_paisa)}"))
    return bill, [note_row]


async def withdraw_bill(session: AsyncSession, dealer_id: UUID, bill_id: UUID) -> tuple[Invoice, list[Notification]]:
    bill = (await session.execute(
        select(Invoice).join(Invoice.counterparty)
        .where(Invoice.id == bill_id, Invoice.direction == "purchase")
        .with_for_update(of=Invoice)
    )).scalar_one_or_none()
    if bill is None:
        raise not_found("bill")
    bill = await invoices.reload(session, bill.id)
    if bill.counterparty.demo_dealer_id != dealer_id:
        raise not_found("bill")
    if bill.status != "pending":
        raise AppError(409, "invalid_status", f"Only a pending bill can be taken back. This one is {bill.status}.")
    bill.status = "withdrawn"
    bill.decided_at = datetime.now(UTC)
    business = await session.get(Business, bill.business_id)
    note = await notify(session, bill.business_id, "bill_withdrawn", invoice_id=bill.id,
                        dealer=bill.counterparty.name, number=bill.number or "")
    session.add(DemoEvent(demo_dealer_id=dealer_id, invoice_id=bill.id, type="bill_withdrawn",
                          message=f"Took back {bill.number} from {business.name}"))  # type: ignore[union-attr]
    return bill, [note]
