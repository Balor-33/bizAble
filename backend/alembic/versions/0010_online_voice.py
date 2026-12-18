"""Online voice preference: whether the app may send the owner's recordings to ElevenLabs
(through this server) for better speech to text and its spoken questions. On by default, and
said during setup; off keeps all speech on the phone.

Revision ID: 0010
Revises: 0009
"""

from alembic import op

revision = "0010"
down_revision = "0009"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("ALTER TABLE preferences ADD COLUMN online_voice boolean NOT NULL DEFAULT true")


def downgrade() -> None:
    op.execute("ALTER TABLE preferences DROP COLUMN online_voice")
