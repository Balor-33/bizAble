"""Returns: a customer brings goods back on an invoice, or the shop sends goods back to a dealer.

Revision ID: 0004
Revises: 0003
Create Date: 2026-12-17
"""
from alembic import op

revision = "0004"
down_revision = "0003"
branch_labels = None
depends_on = None


def _drop_checks(table: str, *fragments: str) -> None:
    """Drop the unnamed CHECK constraints on `table` whose definition contains every fragment."""
    conditions = " AND ".join(f"pg_get_constraintdef(oid) LIKE '%{f}%'" for f in fragments)
    op.execute(f"""
        DO $$
        DECLARE c record;
        BEGIN
          FOR c IN SELECT conname FROM pg_constraint
                   WHERE conrelid = '{table}'::regclass AND contype = 'c' AND {conditions}
          LOOP
            EXECUTE format('ALTER TABLE {table} DROP CONSTRAINT %I', c.conname);
          END LOOP;
        END $$;
    """)


def upgrade() -> None:
    # Invoices and bills: how much of the total was returned, and a "returned" status for
    # when every line came back.
    op.execute("ALTER TABLE invoices ADD COLUMN returned_paisa bigint NOT NULL DEFAULT 0 "
               "CHECK (returned_paisa >= 0)")
    _drop_checks("invoices", "direction", "cancelled")
    _drop_checks("invoices", "paid_at IS NOT NULL", "status")
    op.execute("""
        ALTER TABLE invoices
          ADD CONSTRAINT invoices_status_check CHECK (
            (direction = 'sale'     AND status IN ('draft','unpaid','paid','cancelled','returned')) OR
            (direction = 'purchase' AND status IN ('pending','accepted','rejected','withdrawn','paid','returned'))),
          ADD CONSTRAINT invoices_paid_at_check CHECK (status <> 'paid' OR paid_at IS NOT NULL),
          ADD CONSTRAINT invoices_paid_at_status_check CHECK (paid_at IS NULL OR status IN ('paid','returned')),
          ADD CONSTRAINT invoices_returned_check CHECK (returned_paisa <= total_paisa)
    """)
    op.execute("ALTER TABLE invoice_lines ADD COLUMN returned_quantity numeric(12,3) NOT NULL DEFAULT 0 "
               "CHECK (returned_quantity >= 0 AND returned_quantity <= quantity)")

    op.execute("""
        CREATE TABLE returns (
          id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
          business_id     uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
          invoice_id      uuid NOT NULL REFERENCES invoices ON DELETE CASCADE,
          amount_paisa    bigint NOT NULL CHECK (amount_paisa >= 0),
          -- cash/esewa: money went back; none: it came off what was still owed
          refund_method   text NOT NULL CHECK (refund_method IN ('cash','esewa','none')),
          reason          text,
          transaction_id  uuid REFERENCES transactions ON DELETE SET NULL,
          created_by      uuid REFERENCES users ON DELETE SET NULL,
          created_at      timestamptz NOT NULL DEFAULT now()
        )
    """)
    op.execute("CREATE INDEX returns_invoice ON returns (invoice_id, created_at)")
    op.execute("""
        CREATE TABLE return_lines (
          id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
          return_id        uuid NOT NULL REFERENCES returns ON DELETE CASCADE,
          invoice_line_id  uuid NOT NULL REFERENCES invoice_lines ON DELETE CASCADE,
          quantity         numeric(12,3) NOT NULL CHECK (quantity > 0),
          amount_paisa     bigint NOT NULL CHECK (amount_paisa >= 0)
        )
    """)
    op.execute("CREATE INDEX return_lines_return ON return_lines (return_id)")

    # Stock goes back in (customer return) or out (back to the dealer).
    op.execute("ALTER TABLE stock_movements DROP CONSTRAINT stock_movements_reason_check")
    op.execute("""
        ALTER TABLE stock_movements ADD CONSTRAINT stock_movements_reason_check CHECK (reason IN (
          'restock','correction','damaged','sale','sale_deleted','invoice_issued','invoice_cancelled',
          'bill_accepted','sale_returned','purchase_returned'))
    """)
    op.execute("ALTER TABLE stock_movements ADD COLUMN return_id uuid REFERENCES returns ON DELETE SET NULL")

    # A refund is a minus sale (or a minus expense), so every report subtracts it.
    op.execute("ALTER TABLE transactions DROP CONSTRAINT transactions_amount_paisa_check")
    op.execute("ALTER TABLE transactions ADD CONSTRAINT transactions_amount_paisa_check CHECK (amount_paisa <> 0)")
    op.execute("ALTER TABLE transactions ADD CONSTRAINT transactions_minus_only_returns "
               "CHECK (amount_paisa > 0 OR source = 'return')")
    op.execute("ALTER TABLE transactions DROP CONSTRAINT transactions_source_check")
    op.execute("ALTER TABLE transactions ADD CONSTRAINT transactions_source_check CHECK (source IN "
               "('manual','assistant_text','assistant_voice','invoice','bill','return'))")
    # Still one payment record per invoice; refunds are extra records.
    op.execute("DROP INDEX transactions_one_per_invoice")
    op.execute("CREATE UNIQUE INDEX transactions_one_per_invoice ON transactions (invoice_id) "
               "WHERE invoice_id IS NOT NULL AND deleted_at IS NULL AND source <> 'return'")

    op.execute("ALTER TABLE demo_events DROP CONSTRAINT demo_events_type_check")
    op.execute("ALTER TABLE demo_events ADD CONSTRAINT demo_events_type_check CHECK (type IN "
               "('bill_sent','bill_accepted','bill_rejected','bill_withdrawn','bill_paid','goods_returned'))")
    op.execute("ALTER TABLE demo_messages ADD COLUMN kind text NOT NULL DEFAULT 'bill' "
               "CHECK (kind IN ('bill','return'))")


def downgrade() -> None:
    op.execute("ALTER TABLE demo_messages DROP COLUMN kind")
    op.execute("DELETE FROM demo_events WHERE type = 'goods_returned'")
    op.execute("ALTER TABLE demo_events DROP CONSTRAINT demo_events_type_check")
    op.execute("ALTER TABLE demo_events ADD CONSTRAINT demo_events_type_check CHECK (type IN "
               "('bill_sent','bill_accepted','bill_rejected','bill_withdrawn','bill_paid'))")
    op.execute("DELETE FROM transactions WHERE source = 'return'")
    op.execute("DROP INDEX transactions_one_per_invoice")
    op.execute("CREATE UNIQUE INDEX transactions_one_per_invoice ON transactions (invoice_id) "
               "WHERE invoice_id IS NOT NULL AND deleted_at IS NULL")
    op.execute("ALTER TABLE transactions DROP CONSTRAINT transactions_source_check")
    op.execute("ALTER TABLE transactions ADD CONSTRAINT transactions_source_check CHECK (source IN "
               "('manual','assistant_text','assistant_voice','invoice','bill'))")
    op.execute("ALTER TABLE transactions DROP CONSTRAINT transactions_minus_only_returns")
    op.execute("ALTER TABLE transactions DROP CONSTRAINT transactions_amount_paisa_check")
    op.execute("ALTER TABLE transactions ADD CONSTRAINT transactions_amount_paisa_check CHECK (amount_paisa > 0)")
    op.execute("ALTER TABLE stock_movements DROP COLUMN return_id")
    op.execute("DELETE FROM stock_movements WHERE reason IN ('sale_returned','purchase_returned')")
    op.execute("ALTER TABLE stock_movements DROP CONSTRAINT stock_movements_reason_check")
    op.execute("""
        ALTER TABLE stock_movements ADD CONSTRAINT stock_movements_reason_check CHECK (reason IN (
          'restock','correction','damaged','sale','sale_deleted','invoice_issued','invoice_cancelled',
          'bill_accepted'))
    """)
    op.execute("DROP TABLE return_lines")
    op.execute("DROP TABLE returns")
    op.execute("ALTER TABLE invoice_lines DROP COLUMN returned_quantity")
    op.execute("UPDATE invoices SET status = CASE WHEN paid_at IS NOT NULL THEN 'paid' "
               "WHEN direction = 'sale' THEN 'cancelled' ELSE 'rejected' END WHERE status = 'returned'")
    op.execute("""
        ALTER TABLE invoices
          DROP CONSTRAINT invoices_returned_check,
          DROP CONSTRAINT invoices_paid_at_status_check,
          DROP CONSTRAINT invoices_paid_at_check,
          DROP CONSTRAINT invoices_status_check,
          ADD CHECK (
            (direction = 'sale'     AND status IN ('draft','unpaid','paid','cancelled')) OR
            (direction = 'purchase' AND status IN ('pending','accepted','rejected','withdrawn','paid'))),
          ADD CHECK ((status = 'paid') = (paid_at IS NOT NULL)),
          DROP COLUMN returned_paisa
    """)
