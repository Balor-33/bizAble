"""Calendar preference: dates and months in Bikram Sambat (bs, the default) or Gregorian (ad).

Revision ID: 0009
Revises: 0008
"""

from alembic import op

revision = "0009"
down_revision = "0008"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("ALTER TABLE preferences ADD COLUMN calendar text NOT NULL DEFAULT 'bs' "
               "CHECK (calendar IN ('bs','ad'))")


def downgrade() -> None:
    op.execute("ALTER TABLE preferences DROP COLUMN calendar")
