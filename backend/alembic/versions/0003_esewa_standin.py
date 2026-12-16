"""eSewa Intent payments and the stand-in eSewa's own records.

Revision ID: 0003
Revises: 0002
Create Date: 2026-12-16
"""
from alembic import op

revision = "0003"
down_revision = "0002"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("ALTER TABLE payments DROP CONSTRAINT payments_provider_check")
    op.execute("ALTER TABLE payments ADD CONSTRAINT payments_provider_check "
               "CHECK (provider IN ('cash','esewa','esewa_intent'))")
    # What the stand-in eSewa knows: one row per payment it was asked for, in eSewa's words.
    op.execute("""
        CREATE TABLE esewa_standin (
          id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
          flow              text NOT NULL CHECK (flow IN ('epay','intent')),
          product_code      text NOT NULL,
          transaction_uuid  text NOT NULL,
          amount            text NOT NULL,          -- as the merchant sent it
          amount_paisa      bigint NOT NULL CHECK (amount_paisa > 0),
          status            text NOT NULL,          -- eSewa's status words for this flow
          complete_after    timestamptz,            -- "stays pending" test scenario
          ref_code          text,
          booking_id        text UNIQUE,            -- Intent
          correlation_id    text,                   -- Intent
          success_url       text,                   -- ePay
          failure_url       text,                   -- ePay
          callback_url      text,                   -- Intent
          redirect_url      text,                   -- Intent
          properties        jsonb,
          created_at        timestamptz NOT NULL DEFAULT now(),
          updated_at        timestamptz NOT NULL DEFAULT now(),
          UNIQUE (product_code, transaction_uuid)
        )""")


def downgrade() -> None:
    op.execute("DROP TABLE esewa_standin")
    op.execute("DELETE FROM payments WHERE provider = 'esewa_intent'")
    op.execute("ALTER TABLE payments DROP CONSTRAINT payments_provider_check")
    op.execute("ALTER TABLE payments ADD CONSTRAINT payments_provider_check CHECK (provider IN ('cash','esewa'))")
