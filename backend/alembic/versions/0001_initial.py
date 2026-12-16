"""Initial schema: every table in docs/BACKEND_PLAN.md.

Revision ID: 0001
Revises:
Create Date: 2026-12-15
"""
import re
from pathlib import Path

from alembic import op

revision = "0001"
down_revision = None
branch_labels = None
depends_on = None

_SQL = Path(__file__).with_name("0001_initial.sql")


def _statements() -> list[str]:
    text = _SQL.read_text(encoding="utf-8")
    text = re.sub(r"--[^\n]*", "", text)  # comments hold semicolons
    return [s.strip() for s in text.split(";") if s.strip()]


def upgrade() -> None:
    for statement in _statements():
        op.execute(statement)


def downgrade() -> None:
    for table in (
        "demo_messages", "demo_events", "audit_log", "idempotency_keys", "notifications",
        "stock_movements", "transactions", "payments", "invoice_lines", "invoices",
        "counterparties", "demo_dealers", "products", "devices", "preferences",
        "memberships", "businesses", "refresh_tokens", "users",
    ):
        op.execute(f"DROP TABLE IF EXISTS {table} CASCADE")
    op.execute("DROP DOMAIN IF EXISTS unit_code")
