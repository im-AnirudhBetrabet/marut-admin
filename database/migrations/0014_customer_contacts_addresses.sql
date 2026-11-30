-- MARUT Admin V2 — Customer Management
-- Migration 0014: Customer and branch contacts and addresses.
--
-- Depends on:
--   0010_customer_core.sql
--   0012_customer_branches.sql
--   0011/0013 privilege-hardening migrations
--
-- Creates:
--   customer_contacts
--   branch_contacts
--   customer_addresses
--   branch_addresses
--
-- Approved rules implemented:
--   - Parent and branch records are independent collections.
--   - At most one active primary contact per owner.
--   - Primary contact is optional; no automatic primary assignment/promotion.
--   - At most one active default billing address and one active default
--     delivery address per owner. The same address may be both.
--   - Default addresses are optional; no automatic promotion.
--   - Soft-deleted records free the relevant uniqueness slot.
--   - Owner identifiers are immutable.
--   - Physical deletion is prohibited.
--   - Restoring a record that conflicts with a current primary/default is
--     rejected by the partial unique indexes; no silent replacement occurs.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Fixed-value enums
-- ---------------------------------------------------------------------------

DO $$
BEGIN
  CREATE TYPE public.customer_contact_purpose AS ENUM
    ('general', 'orders', 'accounts', 'other');
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

DO $$
BEGIN
  CREATE TYPE public.customer_address_label AS ENUM
    ('head_office', 'billing', 'delivery', 'warehouse', 'other');
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

-- ---------------------------------------------------------------------------
-- 2. Customer contacts
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_contacts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  customer_id UUID NOT NULL
    REFERENCES public.customers(id) ON DELETE RESTRICT,

  name TEXT NOT NULL,
  designation TEXT NULL,
  phone TEXT NULL,
  email TEXT NULL,

  purpose public.customer_contact_purpose NOT NULL DEFAULT 'general',
  is_primary BOOLEAN NOT NULL DEFAULT FALSE,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  deleted_at TIMESTAMPTZ NULL,
  deleted_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT customer_contacts_name_nonempty_chk
    CHECK (length(btrim(name)) > 0),
  CONSTRAINT customer_contacts_designation_nonempty_chk
    CHECK (designation IS NULL OR length(btrim(designation)) > 0),
  CONSTRAINT customer_contacts_phone_nonempty_chk
    CHECK (phone IS NULL OR length(btrim(phone)) > 0),
  CONSTRAINT customer_contacts_email_nonempty_chk
    CHECK (email IS NULL OR length(btrim(email)) > 0)
);

CREATE UNIQUE INDEX IF NOT EXISTS customer_contacts_one_active_primary_uidx
  ON public.customer_contacts (customer_id)
  WHERE is_primary = TRUE AND deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS customer_contacts_customer_active_idx
  ON public.customer_contacts (customer_id, created_at DESC)
  WHERE deleted_at IS NULL;

-- ---------------------------------------------------------------------------
-- 3. Branch contacts
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.branch_contacts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  branch_id UUID NOT NULL
    REFERENCES public.customer_branches(id) ON DELETE RESTRICT,

  name TEXT NOT NULL,
  designation TEXT NULL,
  phone TEXT NULL,
  email TEXT NULL,

  purpose public.customer_contact_purpose NOT NULL DEFAULT 'general',
  is_primary BOOLEAN NOT NULL DEFAULT FALSE,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  deleted_at TIMESTAMPTZ NULL,
  deleted_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT branch_contacts_name_nonempty_chk
    CHECK (length(btrim(name)) > 0),
  CONSTRAINT branch_contacts_designation_nonempty_chk
    CHECK (designation IS NULL OR length(btrim(designation)) > 0),
  CONSTRAINT branch_contacts_phone_nonempty_chk
    CHECK (phone IS NULL OR length(btrim(phone)) > 0),
  CONSTRAINT branch_contacts_email_nonempty_chk
    CHECK (email IS NULL OR length(btrim(email)) > 0)
);

CREATE UNIQUE INDEX IF NOT EXISTS branch_contacts_one_active_primary_uidx
  ON public.branch_contacts (branch_id)
  WHERE is_primary = TRUE AND deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS branch_contacts_branch_active_idx
  ON public.branch_contacts (branch_id, created_at DESC)
  WHERE deleted_at IS NULL;

-- ---------------------------------------------------------------------------
-- 4. Customer addresses
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_addresses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  customer_id UUID NOT NULL
    REFERENCES public.customers(id) ON DELETE RESTRICT,

  address_label public.customer_address_label NOT NULL,

  address_line_1 TEXT NOT NULL,
  address_line_2 TEXT NULL,
  area_locality TEXT NULL,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  pin_code TEXT NOT NULL,
  country TEXT NOT NULL,
  landmark TEXT NULL,
  instructions TEXT NULL,

  is_default_billing BOOLEAN NOT NULL DEFAULT FALSE,
  is_default_delivery BOOLEAN NOT NULL DEFAULT FALSE,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  deleted_at TIMESTAMPTZ NULL,
  deleted_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT customer_addresses_line1_nonempty_chk
    CHECK (length(btrim(address_line_1)) > 0),
  CONSTRAINT customer_addresses_city_nonempty_chk
    CHECK (length(btrim(city)) > 0),
  CONSTRAINT customer_addresses_state_nonempty_chk
    CHECK (length(btrim(state)) > 0),
  CONSTRAINT customer_addresses_pin_nonempty_chk
    CHECK (length(btrim(pin_code)) > 0),
  CONSTRAINT customer_addresses_country_nonempty_chk
    CHECK (length(btrim(country)) > 0),
  CONSTRAINT customer_addresses_optional_text_nonempty_chk
    CHECK (
      (address_line_2 IS NULL OR length(btrim(address_line_2)) > 0)
      AND (area_locality IS NULL OR length(btrim(area_locality)) > 0)
      AND (landmark IS NULL OR length(btrim(landmark)) > 0)
      AND (instructions IS NULL OR length(btrim(instructions)) > 0)
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS customer_addresses_one_active_default_billing_uidx
  ON public.customer_addresses (customer_id)
  WHERE is_default_billing = TRUE AND deleted_at IS NULL;

CREATE UNIQUE INDEX IF NOT EXISTS customer_addresses_one_active_default_delivery_uidx
  ON public.customer_addresses (customer_id)
  WHERE is_default_delivery = TRUE AND deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS customer_addresses_customer_active_idx
  ON public.customer_addresses (customer_id, created_at DESC)
  WHERE deleted_at IS NULL;

-- ---------------------------------------------------------------------------
-- 5. Branch addresses
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.branch_addresses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  branch_id UUID NOT NULL
    REFERENCES public.customer_branches(id) ON DELETE RESTRICT,

  address_label public.customer_address_label NOT NULL,

  address_line_1 TEXT NOT NULL,
  address_line_2 TEXT NULL,
  area_locality TEXT NULL,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  pin_code TEXT NOT NULL,
  country TEXT NOT NULL,
  landmark TEXT NULL,
  instructions TEXT NULL,

  is_default_billing BOOLEAN NOT NULL DEFAULT FALSE,
  is_default_delivery BOOLEAN NOT NULL DEFAULT FALSE,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  deleted_at TIMESTAMPTZ NULL,
  deleted_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT branch_addresses_line1_nonempty_chk
    CHECK (length(btrim(address_line_1)) > 0),
  CONSTRAINT branch_addresses_city_nonempty_chk
    CHECK (length(btrim(city)) > 0),
  CONSTRAINT branch_addresses_state_nonempty_chk
    CHECK (length(btrim(state)) > 0),
  CONSTRAINT branch_addresses_pin_nonempty_chk
    CHECK (length(btrim(pin_code)) > 0),
  CONSTRAINT branch_addresses_country_nonempty_chk
    CHECK (length(btrim(country)) > 0),
  CONSTRAINT branch_addresses_optional_text_nonempty_chk
    CHECK (
      (address_line_2 IS NULL OR length(btrim(address_line_2)) > 0)
      AND (area_locality IS NULL OR length(btrim(area_locality)) > 0)
      AND (landmark IS NULL OR length(btrim(landmark)) > 0)
      AND (instructions IS NULL OR length(btrim(instructions)) > 0)
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS branch_addresses_one_active_default_billing_uidx
  ON public.branch_addresses (branch_id)
  WHERE is_default_billing = TRUE AND deleted_at IS NULL;

CREATE UNIQUE INDEX IF NOT EXISTS branch_addresses_one_active_default_delivery_uidx
  ON public.branch_addresses (branch_id)
  WHERE is_default_delivery = TRUE AND deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS branch_addresses_branch_active_idx
  ON public.branch_addresses (branch_id, created_at DESC)
  WHERE deleted_at IS NULL;

-- ---------------------------------------------------------------------------
-- 6. Shared owner immutability and physical-delete guard
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.customer_contact_address_guard()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'CUSTOMER_CONTACT_ADDRESS_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    -- Fail closed if this shared trigger is attached without exactly one
    -- valid owner-column argument. This prevents a misconfigured trigger
    -- from silently skipping the owner-immutability check.
    IF TG_NARGS <> 1
       OR TG_ARGV[0] NOT IN ('customer_id', 'branch_id')
       OR NOT (to_jsonb(NEW) ? TG_ARGV[0])
       OR NOT (to_jsonb(OLD) ? TG_ARGV[0]) THEN
      RAISE EXCEPTION 'INVALID_OWNER_GUARD_COLUMN'
        USING ERRCODE = '23514';
    END IF;

    IF (to_jsonb(NEW) ->> TG_ARGV[0])
       IS DISTINCT FROM (to_jsonb(OLD) ->> TG_ARGV[0]) THEN
      RAISE EXCEPTION 'CUSTOMER_CONTACT_ADDRESS_OWNER_IMMUTABLE'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- 7. Triggers
-- ---------------------------------------------------------------------------

DROP TRIGGER IF EXISTS trg_customer_contacts_owner_guard
  ON public.customer_contacts;
CREATE TRIGGER trg_customer_contacts_owner_guard
BEFORE UPDATE OR DELETE ON public.customer_contacts
FOR EACH ROW EXECUTE FUNCTION public.customer_contact_address_guard('customer_id');

DROP TRIGGER IF EXISTS trg_branch_contacts_owner_guard
  ON public.branch_contacts;
CREATE TRIGGER trg_branch_contacts_owner_guard
BEFORE UPDATE OR DELETE ON public.branch_contacts
FOR EACH ROW EXECUTE FUNCTION public.customer_contact_address_guard('branch_id');

DROP TRIGGER IF EXISTS trg_customer_addresses_owner_guard
  ON public.customer_addresses;
CREATE TRIGGER trg_customer_addresses_owner_guard
BEFORE UPDATE OR DELETE ON public.customer_addresses
FOR EACH ROW EXECUTE FUNCTION public.customer_contact_address_guard('customer_id');

DROP TRIGGER IF EXISTS trg_branch_addresses_owner_guard
  ON public.branch_addresses;
CREATE TRIGGER trg_branch_addresses_owner_guard
BEFORE UPDATE OR DELETE ON public.branch_addresses
FOR EACH ROW EXECUTE FUNCTION public.customer_contact_address_guard('branch_id');

DROP TRIGGER IF EXISTS trg_customer_contacts_set_updated_at
  ON public.customer_contacts;
CREATE TRIGGER trg_customer_contacts_set_updated_at
BEFORE UPDATE ON public.customer_contacts
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_branch_contacts_set_updated_at
  ON public.branch_contacts;
CREATE TRIGGER trg_branch_contacts_set_updated_at
BEFORE UPDATE ON public.branch_contacts
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_customer_addresses_set_updated_at
  ON public.customer_addresses;
CREATE TRIGGER trg_customer_addresses_set_updated_at
BEFORE UPDATE ON public.customer_addresses
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_branch_addresses_set_updated_at
  ON public.branch_addresses;
CREATE TRIGGER trg_branch_addresses_set_updated_at
BEFORE UPDATE ON public.branch_addresses
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- ---------------------------------------------------------------------------
-- 8. RLS and least-privilege access
-- ---------------------------------------------------------------------------

ALTER TABLE public.customer_contacts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branch_contacts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_addresses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branch_addresses ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.customer_contacts
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.branch_contacts
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.customer_addresses
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.branch_addresses
  FROM PUBLIC, anon, authenticated, service_role;

GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
  ON TABLE public.customer_contacts TO service_role;
GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
  ON TABLE public.branch_contacts TO service_role;
GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
  ON TABLE public.customer_addresses TO service_role;
GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
  ON TABLE public.branch_addresses TO service_role;

COMMIT;
