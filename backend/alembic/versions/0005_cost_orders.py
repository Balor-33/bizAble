"""Cost prices, purchases into stock, orders to dealers, imported records.

Revision ID: 0005
Revises: 0004
"""

from alembic import op

revision = "0005"
down_revision = "0004"
branch_labels = None
depends_on = None


def upgrade() -> None:
    # What the shop pays for one unit; the selling price stays in price_paisa.
    op.execute("ALTER TABLE products ADD COLUMN cost_price_paisa bigint CHECK (cost_price_paisa >= 0)")

    # A purchase (an expense naming a product) puts stock in; deleting it takes it back out.
    op.execute("ALTER TABLE stock_movements DROP CONSTRAINT stock_movements_reason_check")
    op.execute("""
        ALTER TABLE stock_movements ADD CONSTRAINT stock_movements_reason_check CHECK (reason IN (
          'restock','correction','damaged','sale','sale_deleted','invoice_issued','invoice_cancelled',
          'bill_accepted','sale_returned','purchase_returned','purchase','purchase_deleted','import'))
    """)

    # Records brought in from a CSV file.
    op.execute("ALTER TABLE transactions DROP CONSTRAINT transactions_source_check")
    op.execute("ALTER TABLE transactions ADD CONSTRAINT transactions_source_check CHECK (source IN "
               "('manual','assistant_text','assistant_voice','invoice','bill','return','import'))")

    # A shop asks a dealer for more of something.
    op.execute("""
        CREATE TABLE orders (
          id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
          business_id     uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
          counterparty_id uuid NOT NULL REFERENCES counterparties ON DELETE CASCADE,
          product_id      uuid REFERENCES products ON DELETE SET NULL,
          description     text NOT NULL,
          quantity        numeric(12,3) NOT NULL CHECK (quantity > 0),
          unit            unit_code NOT NULL,
          note            text,
          status          text NOT NULL DEFAULT 'sent' CHECK (status IN ('sent','billed','cancelled')),
          bill_id         uuid REFERENCES invoices ON DELETE SET NULL,
          created_by      uuid REFERENCES users ON DELETE SET NULL,
          created_at      timestamptz NOT NULL DEFAULT now(),
          updated_at      timestamptz NOT NULL DEFAULT now()
        )
    """)
    op.execute("CREATE INDEX orders_business ON orders (business_id, created_at DESC)")
    op.execute("CREATE INDEX orders_counterparty ON orders (counterparty_id, created_at DESC)")

    # The dealer portal hears about orders, which have no invoice yet.
    op.execute("ALTER TABLE demo_events ALTER COLUMN invoice_id DROP NOT NULL")
    op.execute("ALTER TABLE demo_events ADD COLUMN order_id uuid REFERENCES orders ON DELETE CASCADE")
    op.execute("ALTER TABLE demo_events DROP CONSTRAINT demo_events_type_check")
    op.execute("ALTER TABLE demo_events ADD CONSTRAINT demo_events_type_check CHECK (type IN "
               "('bill_sent','bill_accepted','bill_rejected','bill_withdrawn','bill_paid','goods_returned',"
               "'order_requested','order_cancelled'))")
    op.execute("ALTER TABLE demo_events ADD CONSTRAINT demo_events_about_check "
               "CHECK (invoice_id IS NOT NULL OR order_id IS NOT NULL)")


def downgrade() -> None:
    op.execute("DELETE FROM demo_events WHERE invoice_id IS NULL")
    op.execute("ALTER TABLE demo_events DROP CONSTRAINT demo_events_about_check")
    op.execute("ALTER TABLE demo_events DROP CONSTRAINT demo_events_type_check")
    op.execute("ALTER TABLE demo_events ADD CONSTRAINT demo_events_type_check CHECK (type IN "
               "('bill_sent','bill_accepted','bill_rejected','bill_withdrawn','bill_paid','goods_returned'))")
    op.execute("ALTER TABLE demo_events DROP COLUMN order_id")
    op.execute("ALTER TABLE demo_events ALTER COLUMN invoice_id SET NOT NULL")
    op.execute("DROP TABLE orders")

    op.execute("UPDATE transactions SET source = 'manual' WHERE source = 'import'")
    op.execute("ALTER TABLE transactions DROP CONSTRAINT transactions_source_check")
    op.execute("ALTER TABLE transactions ADD CONSTRAINT transactions_source_check CHECK (source IN "
               "('manual','assistant_text','assistant_voice','invoice','bill','return'))")

    op.execute("UPDATE stock_movements SET reason = 'restock' WHERE reason IN ('purchase','import')")
    op.execute("UPDATE stock_movements SET reason = 'correction' WHERE reason = 'purchase_deleted'")
    op.execute("ALTER TABLE stock_movements DROP CONSTRAINT stock_movements_reason_check")
    op.execute("""
        ALTER TABLE stock_movements ADD CONSTRAINT stock_movements_reason_check CHECK (reason IN (
          'restock','correction','damaged','sale','sale_deleted','invoice_issued','invoice_cancelled',
          'bill_accepted','sale_returned','purchase_returned'))
    """)
    op.execute("ALTER TABLE products DROP COLUMN cost_price_paisa")
