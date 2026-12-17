"""Average cost price.

A product's cost price used to be the price of its latest purchase. It is now the average of what
is on the shelf, weighted by quantity: buying 10 kg at 100 then 10 kg at 120 costs 110 a kg.

This recalculates each product's current cost by replaying its stock history. A product whose cost
was typed in by hand after its last purchase keeps it: only a cost that still equals the latest
purchase price is replaced. Past sales keep the cost they were recorded with.

Revision ID: 0007
Revises: 0006
"""

from collections import defaultdict
from decimal import Decimal

import sqlalchemy as sa
from alembic import op

revision = "0007"
down_revision = "0006"
branch_labels = None
depends_on = None


def _unit_costs(conn) -> dict:
    """Movement id -> unit cost, for movements that brought goods in at a known price."""
    costs: dict = {}
    # A purchase record: its unit price, or its amount over its quantity.
    for mid, unit_price, amount, qty in conn.execute(sa.text("""
        SELECT m.id, t.unit_price_paisa, t.amount_paisa, t.quantity
        FROM stock_movements m JOIN transactions t ON t.id = m.transaction_id
        WHERE m.reason = 'purchase' AND m.delta > 0 AND t.quantity > 0
    """)):
        costs[mid] = int(unit_price) if unit_price is not None else int((Decimal(amount) / qty).quantize(Decimal(1)))
    # An accepted dealer bill: the line's total with the bill's discount shared out, per unit put in stock.
    for mid, line_total, qty, total, subtotal in conn.execute(sa.text("""
        SELECT m.id, sum(l.line_total_paisa), sum(l.stock_quantity), i.total_paisa, i.subtotal_paisa
        FROM stock_movements m
        JOIN invoices i ON i.id = m.invoice_id
        JOIN invoice_lines l ON l.invoice_id = i.id AND l.product_id = m.product_id
        WHERE m.reason = 'bill_accepted' AND m.delta > 0 AND l.stock_quantity > 0
        GROUP BY m.id, i.total_paisa, i.subtotal_paisa
    """)):
        share = Decimal(total) / subtotal if subtotal else Decimal(1)
        costs[mid] = int((Decimal(line_total) * share / qty).quantize(Decimal(1)))
    return costs


def upgrade() -> None:
    conn = op.get_bind()
    costs = _unit_costs(conn)
    if not costs:
        return
    history = defaultdict(list)
    for mid, pid, delta, stock_after in conn.execute(sa.text("""
        SELECT id, product_id, delta, stock_after FROM stock_movements ORDER BY created_at, id
    """)):
        history[pid].append((mid, delta, stock_after))
    current = dict(conn.execute(sa.text(
        "SELECT id, cost_price_paisa FROM products WHERE tracks_stock AND archived_at IS NULL")).all())

    for pid, moves in history.items():
        if pid not in current:
            continue
        average = last = None
        for mid, delta, stock_after in moves:
            if mid not in costs:
                continue
            held = max(stock_after - delta, Decimal(0))
            unit = costs[mid]
            average = unit if average is None or held == 0 else int(
                ((held * average + delta * unit) / (held + delta)).quantize(Decimal(1)))
            last = unit
        # Only a cost that is still the latest purchase price was set by the old rule.
        if average is not None and current[pid] == last and average != last:
            conn.execute(sa.text("UPDATE products SET cost_price_paisa = :c WHERE id = :id"),
                         {"c": average, "id": pid})


def downgrade() -> None:
    # Data only: the averaged costs stay. Every later purchase sets them again either way.
    pass
