"""Dealer bills: suggestions, accept, reject."""

from datetime import UTC, datetime
from decimal import Decimal
from uuid import UUID

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..errors import AppError, validation
from ..models import Business, DemoEvent, Invoice, InvoiceLine, Notification, Product
from ..schemas.catalog import marked_up
from ..schemas.invoices import AcceptIn, MatchOut
from . import profit, stock
from .audit import audit


async def suggestions(session: AsyncSession, business_id: UUID, bill: Invoice) -> dict[UUID, MatchOut]:
    """A product for each line: the one used for the same item on an earlier bill, else one with
    the same name, else one whose name contains the line's (or the other way round)."""
    products = (await session.execute(
        select(Product).where(Product.business_id == business_id, Product.archived_at.is_(None))
    )).scalars().all()
    by_id = {p.id: p for p in products}
    previous = dict((await session.execute(
        select(func.lower(InvoiceLine.description), InvoiceLine.product_id)
        .join(Invoice, Invoice.id == InvoiceLine.invoice_id)
        .where(Invoice.business_id == business_id, Invoice.direction == "purchase",
               Invoice.counterparty_id == bill.counterparty_id, InvoiceLine.product_id.is_not(None),
               Invoice.id != bill.id)
        .order_by(Invoice.decided_at.asc().nulls_first())
    )).all())
    matches: dict[UUID, MatchOut] = {}
    for line in bill.lines:
        if line.product_id and line.product_id in by_id:
            p = by_id[line.product_id]
            matches[line.id] = MatchOut(product_id=str(p.id), product_name=p.name, reason="previous_bill")
            continue
        name = line.description.lower().strip()
        prev = previous.get(name)
        if prev in by_id:
            p = by_id[prev]
            matches[line.id] = MatchOut(product_id=str(p.id), product_name=p.name, reason="previous_bill")
            continue
        same = [p for p in products if p.name.lower().strip() == name]
        if same:
            matches[line.id] = MatchOut(product_id=str(same[0].id), product_name=same[0].name, reason="same_name")
            continue
        similar = [p for p in products if name and (name in p.name.lower() or p.name.lower() in name)]
        if similar:
            matches[line.id] = MatchOut(product_id=str(similar[0].id), product_name=similar[0].name,
                                        reason="similar_name")
    return matches


async def accept(session: AsyncSession, business: Business, bill: Invoice, body: AcceptIn, *,
                 user_id: UUID) -> list[Notification]:
    if bill.status != "pending":
        raise AppError(409, "invalid_status", f"This bill is already {bill.status}.")
    by_line = {str(line.id): line for line in bill.lines}
    actions = {}
    for i, item in enumerate(body.lines):
        if item.line_id not in by_line:
            raise validation("A line on the bill was not found.", **{f"lines.{i}.lineId": "Not on this bill"})
        actions[item.line_id] = item
    missing = set(by_line) - set(actions)
    if missing:
        raise validation("Choose what to do with every line on the bill.", lines="Every line needs an action")

    # Lock the products being added to, in id order.
    product_ids: set[UUID] = set()
    for i, item in enumerate(body.lines):
        if item.action == "add_to_product":
            try:
                product_ids.add(UUID(item.product_id))  # type: ignore[arg-type]
            except ValueError as exc:
                raise validation("A product was not found.", **{f"lines.{i}.productId": "Not found"}) from exc
    products = await stock.lock_products(session, business.id, product_ids)

    notes: list[Notification] = []
    for line in bill.lines:
        item = actions[str(line.id)]
        line.accept_action = item.action
        if item.action == "no_stock":
            continue
        if item.action == "add_to_product":
            product = products[UUID(item.product_id)]  # type: ignore[arg-type]
            if product.archived_at is not None:
                raise validation(f"{product.name} is archived.")
            if not product.tracks_stock:
                raise validation(f"{product.name} does not track stock. Choose no_stock for this line.")
            quantity = item.stock_quantity
            if quantity is None:
                if line.unit != product.unit:
                    raise validation(
                        f"The bill counts {line.description} in {line.unit} but {product.name} is counted in "
                        f"{product.unit}. Say how many {product.unit} to add.",
                        **{f"lines.{line.position - 1}.stockQuantity": f"Needed in {product.unit}"},
                    )
                quantity = line.quantity
        else:  # create_product
            name = (item.name or line.description).strip()
            exists = (await session.execute(
                select(Product.id).where(Product.business_id == business.id, Product.archived_at.is_(None),
                                         func.lower(Product.name) == name.lower())
            )).first()
            if exists:
                raise AppError(409, "product_exists",
                               f"You already have a product called {name}. Add the stock to it instead.")
            product = Product(
                business_id=business.id, name=name,
                # The bill's rate is what the shop paid: sold at 25% above it unless told.
                price_paisa=item.price_paisa if item.price_paisa is not None else marked_up(line.rate_paisa),
                unit=item.unit or line.unit, tracks_stock=True, stock=Decimal(0),
                low_stock_threshold=item.low_stock_threshold,
            )
            session.add(product)
            await session.flush()
            quantity = item.stock_quantity or line.quantity
        line.product_id = product.id
        line.stock_quantity = quantity
        if quantity > 0:
            # What one unit cost, with the bill's discount shared out.
            share = Decimal(bill.total_paisa) / bill.subtotal_paisa if bill.subtotal_paisa else Decimal(1)
            profit.receive(product, quantity, int((line.line_total_paisa * share / quantity).quantize(Decimal(1))),
                           product.stock)
        note = await stock.move(session, product, quantity, "bill_accepted", user_id=user_id,
                                invoice_id=bill.id, note=bill.number)
        if note:
            notes.append(note)

    bill.status = "accepted"
    bill.decided_at = datetime.now(UTC)
    audit(session, business_id=business.id, user_id=user_id, table="invoices", record_id=bill.id,
          action="update", before={"status": "pending"}, after={"status": "accepted"})
    if bill.counterparty.demo_dealer_id:
        session.add(DemoEvent(demo_dealer_id=bill.counterparty.demo_dealer_id, invoice_id=bill.id,
                              type="bill_accepted", message=f"{business.name} accepted {bill.number}"))
    return notes


async def reject(session: AsyncSession, business: Business, bill: Invoice, reason: str, *, user_id: UUID) -> None:
    if bill.status != "pending":
        raise AppError(409, "invalid_status", f"This bill is already {bill.status}.")
    bill.status = "rejected"
    bill.reject_reason = reason.strip()
    bill.decided_at = datetime.now(UTC)
    audit(session, business_id=business.id, user_id=user_id, table="invoices", record_id=bill.id,
          action="update", before={"status": "pending"}, after={"status": "rejected"})
    if bill.counterparty.demo_dealer_id:
        session.add(DemoEvent(demo_dealer_id=bill.counterparty.demo_dealer_id, invoice_id=bill.id,
                              type="bill_rejected",
                              message=f"{business.name} rejected {bill.number}: {bill.reject_reason}"))
