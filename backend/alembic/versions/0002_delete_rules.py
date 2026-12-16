"""Let a business be deleted when its invoices and sales point at its products.

Deleting a business cascades to products, invoices and transactions, but the links
from invoice lines and transactions to products and invoices had no delete rule,
and Postgres checked them before the cascade reached those rows.

Revision ID: 0002
Revises: 0001
Create Date: 2026-12-16
"""
from alembic import op

revision = "0002"
down_revision = "0001"
branch_labels = None
depends_on = None

# (table, column, referenced table)
LINKS = [
    ("invoice_lines", "product_id", "products"),
    ("transactions", "product_id", "products"),
    ("transactions", "invoice_id", "invoices"),
]


def _set(rule: str) -> None:
    for table, column, target in LINKS:
        name = f"{table}_{column}_fkey"
        op.execute(f"ALTER TABLE {table} DROP CONSTRAINT {name}")
        op.execute(f"ALTER TABLE {table} ADD CONSTRAINT {name} "
                   f"FOREIGN KEY ({column}) REFERENCES {target} {rule}")


def upgrade() -> None:
    _set("ON DELETE SET NULL")


def downgrade() -> None:
    _set("")
