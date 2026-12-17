"""Real profit and customer credit.

Each sale record carries the cost of the goods it sold (cost_paisa), and each expense the part
that bought stock (stock_paisa), so profit is sales less the cost of what was sold less the other
expenses. Invoices and bills can be paid in parts (paid_paisa).

Revision ID: 0006
Revises: 0005
"""

from alembic import op

revision = "0006"
down_revision = "0005"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # Cost of the goods a sale record sold; null when a product's cost price was not known.
    # Negative on a refund, like the amount.
    op.execute("ALTER TABLE transactions ADD COLUMN cost_paisa bigint")
    # The part of an expense that bought stock: it becomes cost of sales later, not an expense now.
    op.execute("ALTER TABLE transactions ADD COLUMN stock_paisa bigint NOT NULL DEFAULT 0")

    # A sale invoice's cost of goods, taken when it is issued.
    op.execute("ALTER TABLE invoice_lines ADD COLUMN cost_paisa bigint")
    op.execute("ALTER TABLE invoices ADD COLUMN cost_paisa bigint")
    # Paid so far. What is still owed is total - returned - paid.
    op.execute("ALTER TABLE invoices ADD COLUMN paid_paisa bigint NOT NULL DEFAULT 0 CHECK (paid_paisa >= 0)")
    # An invoice can now take several payments. Paying twice is still caught: the invoice row is
    # locked while a payment is applied, and a payment larger than what is owed is flagged for refund.
    op.execute("DROP INDEX payments_one_counted")
    op.execute("DROP INDEX transactions_one_per_invoice")

    # ---- backfill ----
    op.execute("""
        UPDATE invoice_lines l SET cost_paisa = CASE
            WHEN p.id IS NULL THEN NULL
            WHEN NOT p.tracks_stock THEN 0
            WHEN p.cost_price_paisa IS NULL THEN NULL
            ELSE round(l.quantity * p.cost_price_paisa)::bigint END
        FROM invoices i LEFT JOIN products p ON true
        WHERE i.id = l.invoice_id AND i.direction = 'sale' AND i.status <> 'draft'
          AND p.id IS NOT DISTINCT FROM l.product_id
    """)
    op.execute("""
        UPDATE invoices i SET cost_paisa = s.cost
        FROM (SELECT invoice_id, CASE WHEN bool_or(cost_paisa IS NULL) THEN NULL ELSE sum(cost_paisa) END AS cost
              FROM invoice_lines GROUP BY invoice_id) s
        WHERE s.invoice_id = i.id AND i.direction = 'sale' AND i.status <> 'draft'
    """)
    op.execute("UPDATE invoices SET paid_paisa = total_paisa - returned_paisa WHERE status = 'paid'")

    # Quick sales: quantity x the product's cost price.
    op.execute("""
        UPDATE transactions t SET cost_paisa = CASE
            WHEN NOT p.tracks_stock THEN 0
            WHEN p.cost_price_paisa IS NULL OR t.quantity IS NULL THEN NULL
            ELSE round(t.quantity * p.cost_price_paisa)::bigint END
        FROM products p
        WHERE p.id = t.product_id AND t.type = 'sale' AND t.invoice_id IS NULL
    """)
    # Invoice payments and refunds: their share of the invoice's cost.
    op.execute("""
        UPDATE transactions t SET cost_paisa = round(t.amount_paisa::numeric * i.cost_paisa / i.total_paisa)::bigint
        FROM invoices i
        WHERE i.id = t.invoice_id AND t.type = 'sale' AND i.cost_paisa IS NOT NULL AND i.total_paisa > 0
    """)
    # Purchases of a product are all stock.
    op.execute("""
        UPDATE transactions SET stock_paisa = amount_paisa
        WHERE type = 'expense' AND product_id IS NOT NULL AND invoice_id IS NULL
    """)
    # Bill payments and refunds: the share of the bill that went into stock.
    op.execute("""
        UPDATE transactions t SET stock_paisa = round(t.amount_paisa::numeric * s.stocked / i.subtotal_paisa)::bigint
        FROM invoices i
        JOIN (SELECT invoice_id, sum(line_total_paisa) FILTER (WHERE stock_quantity IS NOT NULL) AS stocked
              FROM invoice_lines GROUP BY invoice_id) s ON s.invoice_id = i.id
        WHERE i.id = t.invoice_id AND t.type = 'expense' AND i.direction = 'purchase'
          AND i.subtotal_paisa > 0 AND s.stocked IS NOT NULL
    """)


def downgrade() -> None:
    # Fails if an invoice has more than one counted payment; that history can't go back to 0005.
    op.execute("""CREATE UNIQUE INDEX payments_one_counted ON payments (invoice_id)
                  WHERE status = 'complete' AND NOT needs_refund""")
    op.execute("CREATE UNIQUE INDEX transactions_one_per_invoice ON transactions (invoice_id) "
               "WHERE invoice_id IS NOT NULL AND deleted_at IS NULL AND source <> 'return'")
    op.execute("ALTER TABLE invoices DROP COLUMN paid_paisa")
    op.execute("ALTER TABLE invoices DROP COLUMN cost_paisa")
    op.execute("ALTER TABLE invoice_lines DROP COLUMN cost_paisa")
    op.execute("ALTER TABLE transactions DROP COLUMN stock_paisa")
    op.execute("ALTER TABLE transactions DROP COLUMN cost_paisa")
