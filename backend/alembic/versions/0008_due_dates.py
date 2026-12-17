"""Due dates and overdue credit.

A sale invoice gets a date it should be paid by (due_on): chosen when it is made, or 30 days after
it is issued. Unpaid past that date it is overdue. Once a week the owner is told who is overdue
(notification type credit_overdue); businesses.overdue_reminded_on stops a second one that day.

Revision ID: 0008
Revises: 0007
"""

from alembic import op

revision = "0008"
down_revision = "0007"
branch_labels = None
depends_on = None

TYPES = "'invoice_paid','bill_received','bill_withdrawn','bill_paid','low_stock','weekly_summary'"


def upgrade() -> None:
    op.execute("ALTER TABLE invoices ADD COLUMN due_on date")
    op.execute("""
        UPDATE invoices i SET due_on = ((i.issued_at AT TIME ZONE b.timezone)::date + 30)
        FROM businesses b
        WHERE b.id = i.business_id AND i.direction = 'sale' AND i.issued_at IS NOT NULL
    """)
    op.execute("CREATE INDEX invoices_overdue ON invoices (business_id, due_on) "
               "WHERE direction = 'sale' AND status = 'unpaid'")
    op.execute("ALTER TABLE businesses ADD COLUMN overdue_reminded_on date")
    op.execute("ALTER TABLE notifications DROP CONSTRAINT notifications_type_check")
    op.execute(f"ALTER TABLE notifications ADD CONSTRAINT notifications_type_check "
               f"CHECK (type IN ({TYPES},'credit_overdue'))")


def downgrade() -> None:
    op.execute("DELETE FROM notifications WHERE type = 'credit_overdue'")
    op.execute("ALTER TABLE notifications DROP CONSTRAINT notifications_type_check")
    op.execute(f"ALTER TABLE notifications ADD CONSTRAINT notifications_type_check CHECK (type IN ({TYPES}))")
    op.execute("ALTER TABLE businesses DROP COLUMN overdue_reminded_on")
    op.execute("DROP INDEX invoices_overdue")
    op.execute("ALTER TABLE invoices DROP COLUMN due_on")
