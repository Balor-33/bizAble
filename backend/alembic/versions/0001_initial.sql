CREATE DOMAIN unit_code AS text
  CHECK (VALUE IN ('pcs','dozen','packet','kg','g','l','ml','m','hour','session','job'));

CREATE TABLE users (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  google_sub       text UNIQUE,                   -- Google's user id; null for guests
  email            text,
  name             text NOT NULL DEFAULT '',
  is_guest         boolean NOT NULL DEFAULT false,
  guest_device_id  text UNIQUE,
  created_at       timestamptz NOT NULL DEFAULT now(),
  CHECK (is_guest OR google_sub IS NOT NULL)
);

CREATE TABLE refresh_tokens (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  token_hash  text NOT NULL UNIQUE,               -- SHA-256; the token itself is never stored
  expires_at  timestamptz NOT NULL,
  revoked_at  timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE businesses (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name         text NOT NULL,
  owner_name   text NOT NULL DEFAULT '',
  location     text NOT NULL DEFAULT '',
  currency     char(3) NOT NULL DEFAULT 'NPR',
  timezone     text NOT NULL DEFAULT 'Asia/Kathmandu',
  is_sample    boolean NOT NULL DEFAULT false,
  invoice_seq  integer NOT NULL DEFAULT 0,        -- last sales invoice number given out
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE memberships (
  user_id      uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  business_id  uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
  role         text NOT NULL DEFAULT 'owner' CHECK (role IN ('owner','helper')),
  created_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, business_id)
);

CREATE TABLE preferences (
  user_id               uuid PRIMARY KEY REFERENCES users ON DELETE CASCADE,
  language              text NOT NULL DEFAULT 'en' CHECK (language IN ('en','ne')),
  high_contrast         boolean NOT NULL DEFAULT false,
  voice_assisted        boolean NOT NULL DEFAULT false,
  simplified            boolean NOT NULL DEFAULT false,
  reduced_motion        boolean NOT NULL DEFAULT false,
  text_size             smallint NOT NULL DEFAULT 100 CHECK (text_size BETWEEN 100 AND 200),
  speech_rate           numeric(3,2) NOT NULL DEFAULT 1.00 CHECK (speech_rate BETWEEN 0.5 AND 2.0),
  onboarding_completed  boolean NOT NULL DEFAULT false,
  updated_at            timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE devices (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  fcm_token     text NOT NULL UNIQUE,
  platform      text NOT NULL CHECK (platform IN ('android','ios')),
  last_seen_at  timestamptz NOT NULL DEFAULT now(),
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX devices_user ON devices (user_id);

CREATE TABLE products (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id          uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
  name                 text NOT NULL,
  price_paisa          bigint NOT NULL CHECK (price_paisa >= 0),  -- selling price per unit
  unit                 unit_code NOT NULL DEFAULT 'pcs',
  tracks_stock         boolean NOT NULL DEFAULT true,             -- false for services
  stock                numeric(12,3),                             -- may go below zero if the owner allows it
  low_stock_threshold  numeric(12,3) CHECK (low_stock_threshold >= 0),
  image_url            text,
  archived_at          timestamptz,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now(),
  CHECK (tracks_stock = (stock IS NOT NULL))
);
CREATE INDEX products_business ON products (business_id) WHERE archived_at IS NULL;
CREATE UNIQUE INDEX products_name_key ON products (business_id, lower(name)) WHERE archived_at IS NULL;

CREATE TABLE stock_movements (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id     uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
  product_id      uuid NOT NULL REFERENCES products ON DELETE CASCADE,
  delta           numeric(12,3) NOT NULL CHECK (delta <> 0),
  stock_after     numeric(12,3) NOT NULL,
  reason          text NOT NULL CHECK (reason IN (
                    'restock','correction','damaged',            -- the restock form
                    'sale','sale_deleted',                       -- quick sales in /transactions
                    'invoice_issued','invoice_cancelled',        -- sales invoices
                    'bill_accepted')),                           -- dealer bills
  invoice_id      uuid,                                          -- foreign key added below
  transaction_id  uuid,                                          -- foreign key added below
  note            text,
  created_by      uuid REFERENCES users ON DELETE SET NULL,
  created_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX stock_movements_product ON stock_movements (product_id, created_at DESC);

CREATE TABLE counterparties (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id     uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
  kind            text NOT NULL CHECK (kind IN ('customer','supplier')),
  name            text NOT NULL,
  phone           text CHECK (phone ~ '^\+[1-9][0-9]{6,14}$'),   -- E.164
  demo_dealer_id  uuid,                                          -- foreign key added in the demo section
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, kind, phone)
);
CREATE INDEX counterparties_search ON counterparties (business_id, kind, lower(name));

CREATE TABLE invoices (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id       uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
  direction         text NOT NULL CHECK (direction IN ('sale','purchase')),
  number            text,                                  -- null only for a draft
  counterparty_id   uuid NOT NULL REFERENCES counterparties,
  status            text NOT NULL,
  subtotal_paisa    bigint NOT NULL DEFAULT 0 CHECK (subtotal_paisa >= 0),
  discount_type     text CHECK (discount_type IN ('amount','percent')),
  discount_percent  numeric(5,2) CHECK (discount_percent BETWEEN 0 AND 100),
  discount_paisa    bigint NOT NULL DEFAULT 0 CHECK (discount_paisa >= 0),
  total_paisa       bigint NOT NULL DEFAULT 0,
  note              text,
  pay_token         text UNIQUE,                           -- random, URL-safe; set when issued or sent
  payment_method    text CHECK (payment_method IN ('cash','esewa')),
  reject_reason     text,
  issued_at         timestamptz,                           -- sale: issued; purchase: sent by the dealer
  decided_at        timestamptz,                           -- purchase: accepted, rejected or withdrawn
  paid_at           timestamptz,
  cancelled_at      timestamptz,
  created_by        uuid REFERENCES users ON DELETE SET NULL,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  CHECK (
    (direction = 'sale'     AND status IN ('draft','unpaid','paid','cancelled')) OR
    (direction = 'purchase' AND status IN ('pending','accepted','rejected','withdrawn','paid'))
  ),
  CHECK (discount_paisa <= subtotal_paisa),
  CHECK (total_paisa = subtotal_paisa - discount_paisa),
  CHECK (discount_type IS NOT NULL OR discount_paisa = 0),
  CHECK ((discount_type = 'percent') = (discount_percent IS NOT NULL)),
  CHECK ((status = 'paid') = (paid_at IS NOT NULL)),
  CHECK (status <> 'paid' OR payment_method IS NOT NULL),
  CHECK (status = 'draft' OR (number IS NOT NULL AND issued_at IS NOT NULL AND total_paisa > 0))
);
CREATE UNIQUE INDEX invoices_sale_number ON invoices (business_id, number) WHERE direction = 'sale';
CREATE INDEX invoices_list ON invoices (business_id, direction, status, issued_at DESC);
CREATE INDEX invoices_counterparty ON invoices (counterparty_id);

CREATE TABLE invoice_lines (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id        uuid NOT NULL REFERENCES invoices ON DELETE CASCADE,
  position          smallint NOT NULL,
  product_id        uuid REFERENCES products,   -- sale: product sold; purchase: product stocked on accept
  description       text NOT NULL,
  unit              unit_code NOT NULL,
  quantity          numeric(12,3) NOT NULL CHECK (quantity > 0),
  rate_paisa        bigint NOT NULL CHECK (rate_paisa >= 0),
  line_total_paisa  bigint NOT NULL CHECK (line_total_paisa >= 0),
  accept_action     text CHECK (accept_action IN ('add_to_product','create_product','no_stock')),
  stock_quantity    numeric(12,3) CHECK (stock_quantity > 0),  -- purchase: amount added, in the product's unit
  UNIQUE (invoice_id, position)
);

ALTER TABLE stock_movements
  ADD FOREIGN KEY (invoice_id) REFERENCES invoices ON DELETE SET NULL;

CREATE TABLE payments (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),   -- sent to eSewa as transaction_uuid
  invoice_id       uuid NOT NULL REFERENCES invoices ON DELETE CASCADE,
  provider         text NOT NULL CHECK (provider IN ('cash','esewa')),
  amount_paisa     bigint NOT NULL CHECK (amount_paisa > 0),
  status           text NOT NULL CHECK (status IN ('initiated','complete','failed','canceled','expired','ambiguous')),
  provider_ref     text,               -- eSewa's transaction code / ref id
  provider_status  text,               -- the last status eSewa reported
  raw              jsonb,              -- eSewa's decoded response, kept for disputes
  needs_refund     boolean NOT NULL DEFAULT false,   -- a second completed payment for the same invoice
  created_by       uuid REFERENCES users ON DELETE SET NULL,  -- null when a customer paid on the pay page
  created_at       timestamptz NOT NULL DEFAULT now(),
  last_checked_at  timestamptz,
  completed_at     timestamptz
);
-- At most one payment counts for each invoice.
CREATE UNIQUE INDEX payments_one_counted ON payments (invoice_id)
  WHERE status = 'complete' AND NOT needs_refund;
CREATE INDEX payments_open ON payments (created_at) WHERE status = 'initiated';

CREATE TABLE transactions (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id       uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
  type              text NOT NULL CHECK (type IN ('sale','expense')),
  description       text NOT NULL,
  category          text NOT NULL,
  amount_paisa      bigint NOT NULL CHECK (amount_paisa > 0),
  occurred_at       timestamptz NOT NULL,
  quantity          numeric(12,3),
  unit              unit_code,
  unit_price_paisa  bigint CHECK (unit_price_paisa >= 0),
  payment_method    text CHECK (payment_method IN ('cash','esewa','khalti','bank')),
  product_id        uuid REFERENCES products,
  invoice_id        uuid REFERENCES invoices,
  source            text NOT NULL CHECK (source IN ('manual','assistant_text','assistant_voice','invoice','bill')),
  created_by        uuid REFERENCES users ON DELETE SET NULL,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  deleted_at        timestamptz                     -- hidden, not removed
);
CREATE INDEX transactions_list ON transactions (business_id, occurred_at DESC) WHERE deleted_at IS NULL;
-- A paid invoice or bill makes exactly one transaction.
CREATE UNIQUE INDEX transactions_one_per_invoice ON transactions (invoice_id)
  WHERE invoice_id IS NOT NULL AND deleted_at IS NULL;

ALTER TABLE stock_movements
  ADD FOREIGN KEY (transaction_id) REFERENCES transactions ON DELETE SET NULL;

CREATE TABLE notifications (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id    uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
  type           text NOT NULL CHECK (type IN ('invoice_paid','bill_received','bill_withdrawn','bill_paid','low_stock','weekly_summary')),
  title          text NOT NULL,               -- written in the owner's language when created
  body           text NOT NULL,
  invoice_id     uuid REFERENCES invoices ON DELETE CASCADE,
  product_id     uuid REFERENCES products ON DELETE CASCADE,
  read_at        timestamptz,
  push_status    text NOT NULL DEFAULT 'queued' CHECK (push_status IN ('queued','sent','failed','skipped')),
  push_attempts  smallint NOT NULL DEFAULT 0,
  created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX notifications_list ON notifications (business_id, created_at DESC);
CREATE INDEX notifications_push_queue ON notifications (created_at) WHERE push_status = 'queued';

CREATE TABLE idempotency_keys (
  user_id          uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  key              text NOT NULL,
  request_hash     text NOT NULL,             -- the same key with a different body is refused
  response_status  smallint NOT NULL,
  response_body    jsonb NOT NULL,
  created_at       timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, key)
);

CREATE TABLE audit_log (
  id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  business_id  uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
  user_id      uuid REFERENCES users ON DELETE SET NULL,
  actor        text NOT NULL CHECK (actor IN ('user','esewa','demo_dealer','job')),
  table_name   text NOT NULL,
  record_id    uuid NOT NULL,
  action       text NOT NULL CHECK (action IN ('create','update','delete')),
  before       jsonb,
  after        jsonb,
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX audit_log_record ON audit_log (table_name, record_id);

CREATE TABLE demo_dealers (
  id        uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name      text NOT NULL UNIQUE,
  code      text NOT NULL UNIQUE,         -- bill number prefix, such as 'RT'
  phone     text NOT NULL,
  location  text NOT NULL,
  category  text NOT NULL,
  bill_seq  integer NOT NULL DEFAULT 0
);

ALTER TABLE counterparties
  ADD FOREIGN KEY (demo_dealer_id) REFERENCES demo_dealers ON DELETE SET NULL;

CREATE TABLE demo_events (
  id              bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  demo_dealer_id  uuid NOT NULL REFERENCES demo_dealers ON DELETE CASCADE,
  invoice_id      uuid NOT NULL REFERENCES invoices ON DELETE CASCADE,
  type            text NOT NULL CHECK (type IN ('bill_sent','bill_accepted','bill_rejected','bill_withdrawn','bill_paid')),
  message         text NOT NULL,          -- "Sarita Handicrafts accepted RT-0012"
  created_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX demo_events_feed ON demo_events (demo_dealer_id, id);

CREATE TABLE demo_messages (
  id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  business_id  uuid NOT NULL REFERENCES businesses ON DELETE CASCADE,
  invoice_id   uuid NOT NULL REFERENCES invoices ON DELETE CASCADE,
  to_phone     text NOT NULL,
  to_name      text NOT NULL,
  body         text NOT NULL,             -- the same text as the share sheet
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX demo_messages_chat ON demo_messages (to_phone, id);
