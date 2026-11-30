-- MARUT Admin V2 — Customer Management
-- Migration 0015: Billing profiles and billing configuration.
--
-- Depends on:
--   0010_customer_core.sql
--   0012_customer_branches.sql
--   0014_customer_contacts_addresses.sql
--
-- Creates:
--   customer_billing_profiles
--   branch_billing_profiles
--   customer_billing_configuration
--   branch_billing_configuration
--
-- Implements the approved schema rules:
--   - Billing profile addresses are stored independently of physical addresses.
--   - GSTIN/PAN are optional; if either is supplied, GST registration type
--     is mandatory. If both are absent, registration type may be NULL.
--   - Customer/branch ownership is enforced by composite foreign keys.
--   - Parent default profile is optional.
--   - Branch inherit_parent mode requires a NULL branch profile reference.
--   - Branch independent mode requires a branch-owned profile reference.
--   - Selected profiles must be Active.
--   - A selected profile cannot be deactivated until replaced or, for a
--     branch, its configuration is switched to inherit_parent.
--   - Branch profile records are retained when switching to inheritance.
--   - Physical deletion and owner reassignment are prohibited.
--
-- Activity events and reason-bearing transactional RPCs are implemented
-- in the later Customer Management RPC/API work, not in this schema
-- foundation migration.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Enums
-- ---------------------------------------------------------------------------

DO $$
BEGIN
  CREATE TYPE public.billing_profile_status AS ENUM ('active', 'inactive');
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

DO $$
BEGIN
  CREATE TYPE public.gst_registration_type AS ENUM
    ('regular', 'composition', 'unregistered', 'other');
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

DO $$
BEGIN
  CREATE TYPE public.branch_billing_mode AS ENUM
    ('inherit_parent', 'independent');
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

-- ---------------------------------------------------------------------------
-- 2. Customer billing profiles
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_billing_profiles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  customer_id UUID NOT NULL
    REFERENCES public.customers(id) ON DELETE RESTRICT,

  billing_name TEXT NOT NULL,
  legal_registered_name TEXT NULL,

  gstin TEXT NULL,
  pan TEXT NULL,
  gst_registration_type public.gst_registration_type NULL,

  address_line_1 TEXT NOT NULL,
  address_line_2 TEXT NULL,
  area_locality TEXT NULL,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  pin_code TEXT NOT NULL,
  country TEXT NOT NULL,

  contact_name TEXT NULL,
  contact_phone TEXT NULL,
  contact_email TEXT NULL,

  status public.billing_profile_status NOT NULL DEFAULT 'active',

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT customer_billing_profiles_id_customer_id_key
    UNIQUE (id, customer_id),

  CONSTRAINT customer_billing_profiles_billing_name_nonempty_chk
    CHECK (length(btrim(billing_name)) > 0),
  CONSTRAINT customer_billing_profiles_legal_name_nonempty_chk
    CHECK (
      legal_registered_name IS NULL
      OR length(btrim(legal_registered_name)) > 0
    ),
  CONSTRAINT customer_billing_profiles_gst_presence_chk
    CHECK (
      (
        NULLIF(btrim(gstin), '') IS NULL
        AND NULLIF(btrim(pan), '') IS NULL
      )
      OR gst_registration_type IS NOT NULL
    ),
  CONSTRAINT customer_billing_profiles_gstin_nonempty_chk
    CHECK (gstin IS NULL OR length(btrim(gstin)) > 0),
  CONSTRAINT customer_billing_profiles_pan_nonempty_chk
    CHECK (pan IS NULL OR length(btrim(pan)) > 0),
  CONSTRAINT customer_billing_profiles_address_required_chk
    CHECK (
      length(btrim(address_line_1)) > 0
      AND length(btrim(city)) > 0
      AND length(btrim(state)) > 0
      AND length(btrim(pin_code)) > 0
      AND length(btrim(country)) > 0
    ),
  CONSTRAINT customer_billing_profiles_optional_text_nonempty_chk
    CHECK (
      (address_line_2 IS NULL OR length(btrim(address_line_2)) > 0)
      AND (area_locality IS NULL OR length(btrim(area_locality)) > 0)
      AND (contact_name IS NULL OR length(btrim(contact_name)) > 0)
      AND (contact_phone IS NULL OR length(btrim(contact_phone)) > 0)
      AND (contact_email IS NULL OR length(btrim(contact_email)) > 0)
    )
);

CREATE INDEX IF NOT EXISTS customer_billing_profiles_owner_status_idx
  ON public.customer_billing_profiles (customer_id, status, created_at DESC);

-- ---------------------------------------------------------------------------
-- 3. Branch billing profiles
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.branch_billing_profiles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  branch_id UUID NOT NULL
    REFERENCES public.customer_branches(id) ON DELETE RESTRICT,

  billing_name TEXT NOT NULL,
  legal_registered_name TEXT NULL,

  gstin TEXT NULL,
  pan TEXT NULL,
  gst_registration_type public.gst_registration_type NULL,

  address_line_1 TEXT NOT NULL,
  address_line_2 TEXT NULL,
  area_locality TEXT NULL,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  pin_code TEXT NOT NULL,
  country TEXT NOT NULL,

  contact_name TEXT NULL,
  contact_phone TEXT NULL,
  contact_email TEXT NULL,

  status public.billing_profile_status NOT NULL DEFAULT 'active',

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT branch_billing_profiles_id_branch_id_key
    UNIQUE (id, branch_id),

  CONSTRAINT branch_billing_profiles_billing_name_nonempty_chk
    CHECK (length(btrim(billing_name)) > 0),
  CONSTRAINT branch_billing_profiles_legal_name_nonempty_chk
    CHECK (
      legal_registered_name IS NULL
      OR length(btrim(legal_registered_name)) > 0
    ),
  CONSTRAINT branch_billing_profiles_gst_presence_chk
    CHECK (
      (
        NULLIF(btrim(gstin), '') IS NULL
        AND NULLIF(btrim(pan), '') IS NULL
      )
      OR gst_registration_type IS NOT NULL
    ),
  CONSTRAINT branch_billing_profiles_gstin_nonempty_chk
    CHECK (gstin IS NULL OR length(btrim(gstin)) > 0),
  CONSTRAINT branch_billing_profiles_pan_nonempty_chk
    CHECK (pan IS NULL OR length(btrim(pan)) > 0),
  CONSTRAINT branch_billing_profiles_address_required_chk
    CHECK (
      length(btrim(address_line_1)) > 0
      AND length(btrim(city)) > 0
      AND length(btrim(state)) > 0
      AND length(btrim(pin_code)) > 0
      AND length(btrim(country)) > 0
    ),
  CONSTRAINT branch_billing_profiles_optional_text_nonempty_chk
    CHECK (
      (address_line_2 IS NULL OR length(btrim(address_line_2)) > 0)
      AND (area_locality IS NULL OR length(btrim(area_locality)) > 0)
      AND (contact_name IS NULL OR length(btrim(contact_name)) > 0)
      AND (contact_phone IS NULL OR length(btrim(contact_phone)) > 0)
      AND (contact_email IS NULL OR length(btrim(contact_email)) > 0)
    )
);

CREATE INDEX IF NOT EXISTS branch_billing_profiles_owner_status_idx
  ON public.branch_billing_profiles (branch_id, status, created_at DESC);

-- ---------------------------------------------------------------------------
-- 4. Customer billing configuration
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_billing_configuration (
  customer_id UUID PRIMARY KEY
    REFERENCES public.customers(id) ON DELETE RESTRICT,

  default_billing_profile_id UUID NULL,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT customer_billing_configuration_profile_owner_fkey
    FOREIGN KEY (default_billing_profile_id, customer_id)
    REFERENCES public.customer_billing_profiles(id, customer_id)
    ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS customer_billing_configuration_default_profile_idx
  ON public.customer_billing_configuration (default_billing_profile_id)
  WHERE default_billing_profile_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 5. Branch billing configuration
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.branch_billing_configuration (
  branch_id UUID PRIMARY KEY
    REFERENCES public.customer_branches(id) ON DELETE RESTRICT,

  billing_mode public.branch_billing_mode NOT NULL
    DEFAULT 'inherit_parent',
  default_billing_profile_id UUID NULL,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT branch_billing_configuration_mode_profile_chk
    CHECK (
      (billing_mode = 'inherit_parent'
        AND default_billing_profile_id IS NULL)
      OR
      (billing_mode = 'independent'
        AND default_billing_profile_id IS NOT NULL)
    ),

  CONSTRAINT branch_billing_configuration_profile_owner_fkey
    FOREIGN KEY (default_billing_profile_id, branch_id)
    REFERENCES public.branch_billing_profiles(id, branch_id)
    ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS branch_billing_configuration_default_profile_idx
  ON public.branch_billing_configuration (default_billing_profile_id)
  WHERE default_billing_profile_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 6. Billing profile write guards
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.billing_profile_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'BILLING_PROFILE_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF TG_NARGS <> 1
       OR TG_ARGV[0] NOT IN ('customer_id', 'branch_id')
       OR NOT (to_jsonb(NEW) ? TG_ARGV[0])
       OR NOT (to_jsonb(OLD) ? TG_ARGV[0]) THEN
      RAISE EXCEPTION 'INVALID_BILLING_PROFILE_OWNER_GUARD_COLUMN'
        USING ERRCODE = '23514';
    END IF;

    IF (to_jsonb(NEW) ->> TG_ARGV[0])
       IS DISTINCT FROM (to_jsonb(OLD) ->> TG_ARGV[0]) THEN
      RAISE EXCEPTION 'BILLING_PROFILE_OWNER_IMMUTABLE'
        USING ERRCODE = '23514';
    END IF;

    IF OLD.status = 'active' AND NEW.status = 'inactive' THEN
      -- Lock any configuration rows selecting this profile. This serializes
      -- deactivation with configuration changes that lock the profile row.
      IF TG_ARGV[0] = 'customer_id' THEN
        PERFORM 1
        FROM public.customer_billing_configuration AS cfg
        WHERE cfg.default_billing_profile_id = OLD.id
        FOR UPDATE;

        IF EXISTS (
          SELECT 1
          FROM public.customer_billing_configuration AS cfg
          WHERE cfg.default_billing_profile_id = OLD.id
        ) THEN
          RAISE EXCEPTION 'BILLING_PROFILE_IS_CURRENTLY_SELECTED'
            USING ERRCODE = '23514';
        END IF;
      ELSE
        PERFORM 1
        FROM public.branch_billing_configuration AS cfg
        WHERE cfg.default_billing_profile_id = OLD.id
        FOR UPDATE;

        IF EXISTS (
          SELECT 1
          FROM public.branch_billing_configuration AS cfg
          WHERE cfg.default_billing_profile_id = OLD.id
        ) THEN
          RAISE EXCEPTION 'BILLING_PROFILE_IS_CURRENTLY_SELECTED'
            USING ERRCODE = '23514';
        END IF;
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_customer_billing_profiles_before_write
  ON public.customer_billing_profiles;
CREATE TRIGGER trg_customer_billing_profiles_before_write
BEFORE UPDATE OR DELETE ON public.customer_billing_profiles
FOR EACH ROW
EXECUTE FUNCTION public.billing_profile_before_write('customer_id');

DROP TRIGGER IF EXISTS trg_branch_billing_profiles_before_write
  ON public.branch_billing_profiles;
CREATE TRIGGER trg_branch_billing_profiles_before_write
BEFORE UPDATE OR DELETE ON public.branch_billing_profiles
FOR EACH ROW
EXECUTE FUNCTION public.billing_profile_before_write('branch_id');

-- ---------------------------------------------------------------------------
-- 7. Configuration guards: selected profile must be Active and owner-matched
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.customer_billing_configuration_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
DECLARE
  profile_status public.billing_profile_status;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'CUSTOMER_BILLING_CONFIGURATION_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE'
     AND NEW.customer_id IS DISTINCT FROM OLD.customer_id THEN
    RAISE EXCEPTION 'CUSTOMER_BILLING_CONFIGURATION_OWNER_IMMUTABLE'
      USING ERRCODE = '23514';
  END IF;

  IF NEW.default_billing_profile_id IS NOT NULL THEN
    SELECT p.status
      INTO profile_status
    FROM public.customer_billing_profiles AS p
    WHERE p.id = NEW.default_billing_profile_id
      AND p.customer_id = NEW.customer_id
    FOR UPDATE;

    IF profile_status IS DISTINCT FROM 'active'::public.billing_profile_status THEN
      RAISE EXCEPTION 'CUSTOMER_BILLING_PROFILE_MUST_BE_ACTIVE'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.branch_billing_configuration_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
DECLARE
  profile_status public.billing_profile_status;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'BRANCH_BILLING_CONFIGURATION_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE'
     AND NEW.branch_id IS DISTINCT FROM OLD.branch_id THEN
    RAISE EXCEPTION 'BRANCH_BILLING_CONFIGURATION_OWNER_IMMUTABLE'
      USING ERRCODE = '23514';
  END IF;

  IF NEW.billing_mode = 'independent' THEN
    SELECT p.status
      INTO profile_status
    FROM public.branch_billing_profiles AS p
    WHERE p.id = NEW.default_billing_profile_id
      AND p.branch_id = NEW.branch_id
    FOR UPDATE;

    IF profile_status IS DISTINCT FROM 'active'::public.billing_profile_status THEN
      RAISE EXCEPTION 'BRANCH_BILLING_PROFILE_MUST_BE_ACTIVE'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_customer_billing_configuration_before_write
  ON public.customer_billing_configuration;
CREATE TRIGGER trg_customer_billing_configuration_before_write
BEFORE INSERT OR UPDATE OR DELETE ON public.customer_billing_configuration
FOR EACH ROW
EXECUTE FUNCTION public.customer_billing_configuration_before_write();

DROP TRIGGER IF EXISTS trg_branch_billing_configuration_before_write
  ON public.branch_billing_configuration;
CREATE TRIGGER trg_branch_billing_configuration_before_write
BEFORE INSERT OR UPDATE OR DELETE ON public.branch_billing_configuration
FOR EACH ROW
EXECUTE FUNCTION public.branch_billing_configuration_before_write();

-- ---------------------------------------------------------------------------
-- 8. Updated-at triggers
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  table_name TEXT;
BEGIN
  FOREACH table_name IN ARRAY ARRAY[
    'customer_billing_profiles',
    'branch_billing_profiles',
    'customer_billing_configuration',
    'branch_billing_configuration'
  ]
  LOOP
    EXECUTE format(
      'DROP TRIGGER IF EXISTS %I ON public.%I',
      'trg_' || table_name || '_set_updated_at',
      table_name
    );
    EXECUTE format(
      'CREATE TRIGGER %I BEFORE UPDATE ON public.%I
       FOR EACH ROW EXECUTE FUNCTION public.set_updated_at()',
      'trg_' || table_name || '_set_updated_at',
      table_name
    );
  END LOOP;
END
$$;

-- ---------------------------------------------------------------------------
-- 9. RLS and least-privilege table access
-- ---------------------------------------------------------------------------

ALTER TABLE public.customer_billing_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branch_billing_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_billing_configuration ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branch_billing_configuration ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.customer_billing_profiles
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.branch_billing_profiles
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.customer_billing_configuration
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON TABLE public.branch_billing_configuration
  FROM PUBLIC, anon, authenticated, service_role;

GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
  ON TABLE public.customer_billing_profiles TO service_role;
GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
  ON TABLE public.branch_billing_profiles TO service_role;
GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
  ON TABLE public.customer_billing_configuration TO service_role;
GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
  ON TABLE public.branch_billing_configuration TO service_role;

COMMIT;
