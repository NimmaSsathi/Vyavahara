-- Vyavahara schema, SRS section 4 (the SRS calls this file 0001_init.sql).
-- Changes from the SRS DDL are marked DEVIATION (see docs/adr/0003).

CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE SEQUENCE sync_seq;
-- DEVIATION: let signed-in users run nextval in the sync trigger.
GRANT USAGE ON SEQUENCE sync_seq TO authenticated;

CREATE OR REPLACE FUNCTION set_sync_fields() RETURNS trigger AS $$
BEGIN
  NEW.server_seq := nextval('sync_seq');
  IF TG_OP = 'UPDATE' THEN NEW.updated_at := GREATEST(NEW.updated_at, OLD.updated_at); END IF;
  RETURN NEW;
END $$ LANGUAGE plpgsql;

-- Enums
CREATE TYPE member_role   AS ENUM ('owner','helper');
CREATE TYPE lang_code     AS ENUM ('kn','hi','en');
CREATE TYPE ledger_type   AS ENUM ('credit','payment','adjustment');
CREATE TYPE supplier_type AS ENUM ('purchase','payment','adjustment');
CREATE TYPE pay_mode      AS ENUM ('cash','upi','other');
CREATE TYPE unit_code     AS ENUM ('kg','g','l','ml','pcs','pkt','dozen','box');
CREATE TYPE move_type     AS ENUM ('opening','purchase','sale','return_in','damage','adjustment');
CREATE TYPE entry_source  AS ENUM ('manual','voice','import');
CREATE TYPE channel_code  AS ENUM ('sms','whatsapp');

CREATE TABLE shops (
  id UUID PRIMARY KEY,
  name TEXT NOT NULL CHECK (length(name) BETWEEN 2 AND 120),
  owner_name TEXT NOT NULL,
  phone TEXT,
  village TEXT, taluk TEXT, district TEXT, state TEXT,
  upi_vpa TEXT,
  default_lang lang_code NOT NULL DEFAULT 'kn',
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  helper_pin_limit_paise BIGINT NOT NULL DEFAULT 50000,      -- Rs 500
  plan TEXT NOT NULL DEFAULT 'free_intro',
  trial_ends_at DATE,
  gst_enabled BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID, device_id TEXT,
  server_seq BIGINT
);

CREATE TABLE shop_members (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  user_id UUID REFERENCES auth.users(id),          -- NULL until helper accepts invite
  invite_email TEXT,
  role member_role NOT NULL,
  display_name TEXT NOT NULL,
  pin_hash TEXT,                                   -- argon2id; verified on device
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID, device_id TEXT, server_seq BIGINT,
  UNIQUE (shop_id, user_id)
);

CREATE TABLE customers (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  full_name TEXT NOT NULL CHECK (length(full_name) BETWEEN 1 AND 100),
  name_latin TEXT NOT NULL,
  nickname TEXT,
  phonetic_key TEXT,
  phone TEXT CHECK (phone IS NULL OR phone ~ '^[6-9][0-9]{9}$'),
  village TEXT,
  photo_path TEXT,
  lang lang_code NOT NULL DEFAULT 'kn',
  credit_limit_paise BIGINT CHECK (credit_limit_paise IS NULL OR credit_limit_paise >= 0),
  opening_balance_paise BIGINT NOT NULL DEFAULT 0,
  reminder_opt_in BOOLEAN NOT NULL DEFAULT FALSE,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID, device_id TEXT, server_seq BIGINT
);
CREATE INDEX ix_customers_shop ON customers(shop_id) WHERE deleted_at IS NULL;
CREATE INDEX ix_customers_trgm ON customers USING gin (name_latin gin_trgm_ops);

CREATE TABLE suppliers (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  name TEXT NOT NULL, name_latin TEXT NOT NULL,
  phone TEXT, town TEXT,
  opening_due_paise BIGINT NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID, device_id TEXT, server_seq BIGINT
);

CREATE TABLE products (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  name_local TEXT NOT NULL,
  name_latin TEXT NOT NULL,
  aliases TEXT[] NOT NULL DEFAULT '{}',            -- e.g. {akki,chawal,rice}
  category TEXT,
  unit unit_code NOT NULL,
  sell_price_paise BIGINT NOT NULL CHECK (sell_price_paise >= 0),
  cost_price_paise BIGINT CHECK (cost_price_paise IS NULL OR cost_price_paise >= 0),
  reorder_level NUMERIC(12,3) NOT NULL DEFAULT 0,
  barcode TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID, device_id TEXT, server_seq BIGINT
);

CREATE TABLE sales (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  customer_id UUID REFERENCES customers(id),
  sale_time TIMESTAMPTZ NOT NULL,
  total_paise BIGINT NOT NULL CHECK (total_paise >= 0),
  cash_paise BIGINT NOT NULL DEFAULT 0 CHECK (cash_paise >= 0),
  upi_paise BIGINT NOT NULL DEFAULT 0 CHECK (upi_paise >= 0),
  credit_paise BIGINT NOT NULL DEFAULT 0 CHECK (credit_paise >= 0),
  CHECK (cash_paise + upi_paise + credit_paise = total_paise),
  CHECK (credit_paise = 0 OR customer_id IS NOT NULL),
  source entry_source NOT NULL DEFAULT 'manual',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID NOT NULL, device_id TEXT, server_seq BIGINT
);
CREATE INDEX ix_sales_shop_time ON sales(shop_id, sale_time);

CREATE TABLE sale_items (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  sale_id UUID NOT NULL REFERENCES sales(id),
  product_id UUID REFERENCES products(id),
  item_text TEXT,
  qty NUMERIC(12,3) NOT NULL CHECK (qty > 0),
  unit unit_code NOT NULL,
  unit_price_paise BIGINT NOT NULL CHECK (unit_price_paise >= 0),
  line_total_paise BIGINT NOT NULL CHECK (line_total_paise >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID, device_id TEXT, server_seq BIGINT
);

CREATE TABLE ledger_entries (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  customer_id UUID NOT NULL REFERENCES customers(id),
  entry_type ledger_type NOT NULL,
  amount_paise BIGINT NOT NULL,
  CHECK ((entry_type = 'credit' AND amount_paise > 0)
      OR (entry_type = 'payment' AND amount_paise < 0)
      OR (entry_type = 'adjustment' AND amount_paise <> 0)),
  payment_mode pay_mode,
  CHECK (entry_type <> 'payment' OR payment_mode IS NOT NULL),
  sale_id UUID REFERENCES sales(id),
  note TEXT,
  reason TEXT,
  CHECK (entry_type <> 'adjustment' OR length(reason) > 0),
  entry_time TIMESTAMPTZ NOT NULL,
  due_date DATE,
  source entry_source NOT NULL DEFAULT 'manual',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID NOT NULL, device_id TEXT, server_seq BIGINT
);
CREATE INDEX ix_ledger_customer ON ledger_entries(customer_id, entry_time);
CREATE INDEX ix_ledger_shop_time ON ledger_entries(shop_id, entry_time);

CREATE TABLE supplier_entries (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  supplier_id UUID NOT NULL REFERENCES suppliers(id),
  entry_type supplier_type NOT NULL,
  amount_paise BIGINT NOT NULL,
  CHECK ((entry_type = 'purchase' AND amount_paise > 0)
      OR (entry_type = 'payment' AND amount_paise < 0)
      OR (entry_type = 'adjustment' AND amount_paise <> 0)),
  payment_mode pay_mode,
  bill_photo_path TEXT,
  note TEXT, reason TEXT,
  entry_time TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID NOT NULL, device_id TEXT, server_seq BIGINT
);

CREATE TABLE stock_movements (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  product_id UUID NOT NULL REFERENCES products(id),
  movement_type move_type NOT NULL,
  qty_change NUMERIC(12,3) NOT NULL CHECK (qty_change <> 0),
  unit_cost_paise BIGINT,
  sale_id UUID REFERENCES sales(id),
  supplier_entry_id UUID REFERENCES supplier_entries(id),
  expiry_date DATE,
  reason TEXT,
  movement_time TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID NOT NULL, device_id TEXT, server_seq BIGINT
);
CREATE INDEX ix_stock_product ON stock_movements(product_id, movement_time);

CREATE TABLE reminders (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  customer_id UUID NOT NULL REFERENCES customers(id),
  channel channel_code NOT NULL,
  balance_paise BIGINT NOT NULL,
  message_text TEXT NOT NULL,
  lang lang_code NOT NULL,
  sent_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID NOT NULL, device_id TEXT, server_seq BIGINT
);

CREATE TABLE voice_logs (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  transcript TEXT NOT NULL,
  lang TEXT,
  intent TEXT,
  entities JSONB,
  confidence NUMERIC(4,3),
  engine TEXT,                                     -- android_ondevice, web_speech, bhashini
  outcome TEXT CHECK (outcome IN ('confirmed','corrected','cancelled','failed','answered')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID, device_id TEXT, server_seq BIGINT
);

CREATE TABLE audit_log (
  id UUID PRIMARY KEY,
  shop_id UUID NOT NULL REFERENCES shops(id),
  table_name TEXT NOT NULL,
  record_id UUID NOT NULL,
  action TEXT NOT NULL CHECK (action IN ('adjust','undo','update','settings','conflict')),
  old_values JSONB, new_values JSONB,
  reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  created_by UUID, device_id TEXT, server_seq BIGINT
);

-- Attach the sync trigger to every synced table
DO $$
DECLARE t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY['shops','shop_members','customers','suppliers','products','sales',
    'sale_items','ledger_entries','supplier_entries','stock_movements','reminders','voice_logs','audit_log']
  LOOP
    EXECUTE format('CREATE TRIGGER trg_sync_%1$s BEFORE INSERT OR UPDATE ON %1$s
                    FOR EACH ROW EXECUTE FUNCTION set_sync_fields()', t);
    IF t <> 'shops' THEN
      EXECUTE format('CREATE INDEX ix_%1$s_seq ON %1$s(shop_id, server_seq)', t);
    END IF;
  END LOOP;
END $$;

-- DEVIATION (ADR 0003, item 4): ledger rows are immutable after insert.
-- Only deleted_at (undo), updated_at and server_seq may change. Named
-- trg_immutable_* so it fires before trg_sync_* (Postgres fires triggers
-- in alphabetical order).
CREATE OR REPLACE FUNCTION reject_ledger_mutation() RETURNS trigger AS $$
BEGIN
  IF (to_jsonb(NEW) - 'deleted_at' - 'updated_at' - 'server_seq')
     IS DISTINCT FROM
     (to_jsonb(OLD) - 'deleted_at' - 'updated_at' - 'server_seq') THEN
    RAISE EXCEPTION 'ledger rows are immutable (table %)', TG_TABLE_NAME
      USING ERRCODE = 'integrity_constraint_violation';
  END IF;
  RETURN NEW;
END $$ LANGUAGE plpgsql;

DO $$
DECLARE t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY['ledger_entries','supplier_entries','stock_movements']
  LOOP
    EXECUTE format('CREATE TRIGGER trg_immutable_%1$s BEFORE UPDATE ON %1$s
                    FOR EACH ROW EXECUTE FUNCTION reject_ledger_mutation()', t);
  END LOOP;
END $$;

-- Views used by reports and voice answers.
-- DEVIATION (ADR 0003, item 3): security_invoker so RLS applies to the caller.
CREATE VIEW v_customer_balance WITH (security_invoker = true) AS
SELECT c.shop_id, c.id AS customer_id, c.full_name, c.village, c.phone, c.credit_limit_paise,
       c.opening_balance_paise + COALESCE(SUM(l.amount_paise), 0) AS balance_paise,
       MAX(l.entry_time) FILTER (WHERE l.entry_type = 'credit')  AS last_credit_at,
       MAX(l.entry_time) FILTER (WHERE l.entry_type = 'payment') AS last_payment_at
FROM customers c
LEFT JOIN ledger_entries l ON l.customer_id = c.id AND l.deleted_at IS NULL
WHERE c.deleted_at IS NULL
GROUP BY c.id;

CREATE VIEW v_supplier_due WITH (security_invoker = true) AS
SELECT s.shop_id, s.id AS supplier_id, s.name,
       s.opening_due_paise + COALESCE(SUM(e.amount_paise), 0) AS due_paise,
       MAX(e.entry_time) FILTER (WHERE e.entry_type = 'payment') AS last_payment_at
FROM suppliers s
LEFT JOIN supplier_entries e ON e.supplier_id = s.id AND e.deleted_at IS NULL
WHERE s.deleted_at IS NULL
GROUP BY s.id;

CREATE VIEW v_stock_on_hand WITH (security_invoker = true) AS
SELECT p.shop_id, p.id AS product_id, p.name_local, p.name_latin, p.unit, p.reorder_level,
       COALESCE(SUM(m.qty_change), 0) AS qty_on_hand
FROM products p
LEFT JOIN stock_movements m ON m.product_id = p.id AND m.deleted_at IS NULL
WHERE p.deleted_at IS NULL
GROUP BY p.id;

-- DEVIATION (SEC-01): turn RLS on for every table now, so nothing is open
-- before the policies in the next migration exist. No policy means no access.
DO $$
DECLARE t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY['shops','shop_members','customers','suppliers','products','sales',
    'sale_items','ledger_entries','supplier_entries','stock_movements','reminders','voice_logs','audit_log']
  LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
  END LOOP;
END $$;