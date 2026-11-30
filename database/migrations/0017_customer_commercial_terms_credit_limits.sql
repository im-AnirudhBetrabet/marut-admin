-- MARUT Admin V2 — Customer Management
-- Migration 0017: Commercial terms and credit-limit configuration.
--
-- Depends on:
--   0010_customer_core.sql
--   0012_customer_branches.sql
--   0015_customer_billing_profiles_configuration.sql
--   0016_billing_profile_lock_order_correction.sql (billing lock discipline)
--
-- Creates:
--   payment_term_options
--   customer_commercial_configuration
--   branch_commercial_configuration
--   customer_credit_limit_history
--
-- This migration creates schema, constraints, triggers, RLS and grants only.
-- Transactional mutation RPCs and customer_activity_log integration are
-- intentionally deferred until their supporting schema and authorization
-- layer are implemented.
--
-- IMPORTANT:
-- Execute only after confirming migrations 0010–0016 are present in the
-- target database. Do not rerun or modify migrations 0001–0016.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Enums
-- ---------------------------------------------------------------------------

DO $$
BEGIN
  CREATE TYPE public.payment_term_type AS ENUM (
    'due_immediately',
    'due_on_delivery',
    'net_days',
    'fixed_day_monthly',
    'custom'
  );
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

DO $$
BEGIN
  CREATE TYPE public.payment_terms_mode AS ENUM (
    'inherit_parent',
    'independent'
  );
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

DO $$
BEGIN
  CREATE TYPE public.credit_limit_mode AS ENUM (
    'inherit_parent',
    'independent'
  );
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

-- ---------------------------------------------------------------------------
-- 2. Payment-term options
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.payment_term_options (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  name TEXT NOT NULL,
  term_type public.payment_term_type NOT NULL,

  net_days INTEGER NULL,
  monthly_due_day SMALLINT NULL,
  last_day_of_month BOOLEAN NOT NULL DEFAULT FALSE,
  due_month_offset SMALLINT NULL,

  custom_description TEXT NULL,

  is_active BOOLEAN NOT NULL DEFAULT TRUE,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT payment_term_options_name_nonempty_chk
    CHECK (length(btrim(name)) > 0),

  CONSTRAINT payment_term_options_custom_description_nonempty_chk
    CHECK (
      custom_description IS NULL
      OR length(btrim(custom_description)) > 0
    ),

  CONSTRAINT payment_term_options_term_fields_chk
    CHECK (
      (
        term_type IN ('due_immediately', 'due_on_delivery')
        AND net_days IS NULL
        AND monthly_due_day IS NULL
        AND last_day_of_month = FALSE
        AND due_month_offset IS NULL
        AND custom_description IS NULL
      )
      OR
      (
        term_type = 'net_days'
        AND net_days IS NOT NULL
        AND net_days > 0
        AND monthly_due_day IS NULL
        AND last_day_of_month = FALSE
        AND due_month_offset IS NULL
      )
      OR
      (
        term_type = 'fixed_day_monthly'
        AND net_days IS NULL
        AND (
          (monthly_due_day BETWEEN 1 AND 31 AND last_day_of_month = FALSE)
          OR
          (monthly_due_day IS NULL AND last_day_of_month = TRUE)
        )
        AND due_month_offset IN (0, 1)
      )
      OR
      (
        term_type = 'custom'
        AND custom_description IS NOT NULL
        AND length(btrim(custom_description)) > 0
        AND net_days IS NULL
        AND monthly_due_day IS NULL
        AND last_day_of_month = FALSE
        AND due_month_offset IS NULL
      )
    )
);

-- Names are unique case-insensitively across active and inactive options.
CREATE UNIQUE INDEX IF NOT EXISTS payment_term_options_name_ci_uidx
  ON public.payment_term_options (lower(btrim(name)));

CREATE INDEX IF NOT EXISTS payment_term_options_active_name_idx
  ON public.payment_term_options (is_active, lower(btrim(name)));

CREATE INDEX IF NOT EXISTS payment_term_options_type_active_idx
  ON public.payment_term_options (term_type, is_active);

DROP TRIGGER IF EXISTS trg_payment_term_options_set_updated_at
  ON public.payment_term_options;
CREATE TRIGGER trg_payment_term_options_set_updated_at
BEFORE UPDATE ON public.payment_term_options
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Prevent physical deletion. Options may be deactivated, while historical
-- configurations retain their references.
CREATE OR REPLACE FUNCTION public.payment_term_option_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'PAYMENT_TERM_OPTION_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_payment_term_options_before_write
  ON public.payment_term_options;
CREATE TRIGGER trg_payment_term_options_before_write
BEFORE DELETE ON public.payment_term_options
FOR EACH ROW EXECUTE FUNCTION public.payment_term_option_before_write();

-- ---------------------------------------------------------------------------
-- 3. Customer commercial configuration
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_commercial_configuration (
  customer_id UUID PRIMARY KEY
    REFERENCES public.customers(id) ON DELETE RESTRICT,

  payment_term_option_id UUID NULL
    REFERENCES public.payment_term_options(id) ON DELETE RESTRICT,
  custom_payment_terms TEXT NULL,

  credit_limit_amount NUMERIC(12,2) NULL,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT customer_commercial_custom_terms_nonempty_chk
    CHECK (
      custom_payment_terms IS NULL
      OR length(btrim(custom_payment_terms)) > 0
    ),
  CONSTRAINT customer_commercial_credit_limit_nonnegative_chk
    CHECK (
      credit_limit_amount IS NULL
      OR credit_limit_amount >= 0
    )
);

CREATE INDEX IF NOT EXISTS customer_commercial_payment_term_idx
  ON public.customer_commercial_configuration (payment_term_option_id)
  WHERE payment_term_option_id IS NOT NULL;

DROP TRIGGER IF EXISTS trg_customer_commercial_configuration_set_updated_at
  ON public.customer_commercial_configuration;
CREATE TRIGGER trg_customer_commercial_configuration_set_updated_at
BEFORE UPDATE ON public.customer_commercial_configuration
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE OR REPLACE FUNCTION public.customer_commercial_configuration_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_is_active BOOLEAN;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'CUSTOMER_COMMERCIAL_CONFIGURATION_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE'
     AND NEW.customer_id IS DISTINCT FROM OLD.customer_id THEN
    RAISE EXCEPTION 'CUSTOMER_COMMERCIAL_CONFIGURATION_OWNER_IMMUTABLE'
      USING ERRCODE = '23514';
  END IF;

  -- An inactive option cannot be newly assigned. Existing references remain
  -- valid if the option is deactivated later; unrelated updates must not fail.
  IF NEW.payment_term_option_id IS NOT NULL
     AND (
       TG_OP = 'INSERT'
       OR (
         TG_OP = 'UPDATE'
         AND NEW.payment_term_option_id IS DISTINCT FROM OLD.payment_term_option_id
       )
     ) THEN
    SELECT p.is_active
      INTO v_is_active
    FROM public.payment_term_options AS p
    WHERE p.id = NEW.payment_term_option_id
    FOR SHARE;

    IF v_is_active IS DISTINCT FROM TRUE THEN
      RAISE EXCEPTION 'PAYMENT_TERM_OPTION_MUST_BE_ACTIVE_FOR_NEW_ASSIGNMENT'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_customer_commercial_configuration_before_write
  ON public.customer_commercial_configuration;
CREATE TRIGGER trg_customer_commercial_configuration_before_write
BEFORE INSERT OR UPDATE OR DELETE
ON public.customer_commercial_configuration
FOR EACH ROW
EXECUTE FUNCTION public.customer_commercial_configuration_before_write();

-- ---------------------------------------------------------------------------
-- 4. Branch commercial configuration
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.branch_commercial_configuration (
  branch_id UUID PRIMARY KEY
    REFERENCES public.customer_branches(id) ON DELETE RESTRICT,

  payment_terms_mode public.payment_terms_mode NOT NULL DEFAULT 'inherit_parent',
  payment_term_option_id UUID NULL
    REFERENCES public.payment_term_options(id) ON DELETE RESTRICT,
  custom_payment_terms TEXT NULL,

  credit_limit_mode public.credit_limit_mode NOT NULL DEFAULT 'inherit_parent',
  credit_limit_amount NUMERIC(12,2) NULL,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT branch_commercial_custom_terms_nonempty_chk
    CHECK (
      custom_payment_terms IS NULL
      OR length(btrim(custom_payment_terms)) > 0
    ),

  CONSTRAINT branch_commercial_payment_mode_chk
    CHECK (
      (
        payment_terms_mode = 'inherit_parent'
        AND payment_term_option_id IS NULL
        AND custom_payment_terms IS NULL
      )
      OR
      (
        payment_terms_mode = 'independent'
        AND (
          payment_term_option_id IS NOT NULL
          OR custom_payment_terms IS NOT NULL
        )
      )
    ),

  CONSTRAINT branch_commercial_credit_mode_chk
    CHECK (
      (
        credit_limit_mode = 'inherit_parent'
        AND credit_limit_amount IS NULL
      )
      OR
      (
        credit_limit_mode = 'independent'
        AND credit_limit_amount IS NOT NULL
        AND credit_limit_amount >= 0
      )
    )
);

CREATE INDEX IF NOT EXISTS branch_commercial_payment_term_idx
  ON public.branch_commercial_configuration (payment_term_option_id)
  WHERE payment_term_option_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS branch_commercial_credit_mode_idx
  ON public.branch_commercial_configuration (credit_limit_mode, branch_id);

DROP TRIGGER IF EXISTS trg_branch_commercial_configuration_set_updated_at
  ON public.branch_commercial_configuration;
CREATE TRIGGER trg_branch_commercial_configuration_set_updated_at
BEFORE UPDATE ON public.branch_commercial_configuration
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE OR REPLACE FUNCTION public.branch_commercial_configuration_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_is_active BOOLEAN;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'BRANCH_COMMERCIAL_CONFIGURATION_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE'
     AND NEW.branch_id IS DISTINCT FROM OLD.branch_id THEN
    RAISE EXCEPTION 'BRANCH_COMMERCIAL_CONFIGURATION_OWNER_IMMUTABLE'
      USING ERRCODE = '23514';
  END IF;

  -- An inactive option cannot be newly assigned. Existing references remain
  -- valid if the option is deactivated later; unrelated updates must not fail.
  IF NEW.payment_term_option_id IS NOT NULL
     AND (
       TG_OP = 'INSERT'
       OR (
         TG_OP = 'UPDATE'
         AND NEW.payment_term_option_id IS DISTINCT FROM OLD.payment_term_option_id
       )
     ) THEN
    SELECT p.is_active
      INTO v_is_active
    FROM public.payment_term_options AS p
    WHERE p.id = NEW.payment_term_option_id
    FOR SHARE;

    IF v_is_active IS DISTINCT FROM TRUE THEN
      RAISE EXCEPTION 'PAYMENT_TERM_OPTION_MUST_BE_ACTIVE_FOR_NEW_ASSIGNMENT'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_branch_commercial_configuration_before_write
  ON public.branch_commercial_configuration;
CREATE TRIGGER trg_branch_commercial_configuration_before_write
BEFORE INSERT OR UPDATE OR DELETE
ON public.branch_commercial_configuration
FOR EACH ROW
EXECUTE FUNCTION public.branch_commercial_configuration_before_write();

-- ---------------------------------------------------------------------------
-- 5. Credit-limit history
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_credit_limit_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  customer_id UUID NOT NULL
    REFERENCES public.customers(id) ON DELETE RESTRICT,
  branch_id UUID NULL,

  previous_limit NUMERIC(12,2) NULL,
  new_limit NUMERIC(12,2) NULL,

  previous_mode public.credit_limit_mode NULL,
  new_mode public.credit_limit_mode NULL,

  reason TEXT NOT NULL,
  changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  -- Preserve the identity of the actor for financially significant history.
  -- Physical deletion of a referenced admin account is intentionally blocked.
  changed_by UUID NOT NULL
    REFERENCES public.admin_users(id) ON DELETE RESTRICT,

  CONSTRAINT customer_credit_limit_history_reason_nonempty_chk
    CHECK (length(btrim(reason)) > 0),

  CONSTRAINT customer_credit_limit_history_previous_nonnegative_chk
    CHECK (previous_limit IS NULL OR previous_limit >= 0),

  CONSTRAINT customer_credit_limit_history_new_nonnegative_chk
    CHECK (new_limit IS NULL OR new_limit >= 0),

  CONSTRAINT customer_credit_limit_history_customer_branch_fkey
    FOREIGN KEY (branch_id, customer_id)
    REFERENCES public.customer_branches (id, customer_id)
    MATCH SIMPLE
    ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS customer_credit_limit_history_customer_changed_idx
  ON public.customer_credit_limit_history (customer_id, changed_at DESC);

CREATE INDEX IF NOT EXISTS customer_credit_limit_history_branch_changed_idx
  ON public.customer_credit_limit_history (branch_id, changed_at DESC)
  WHERE branch_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.customer_credit_limit_history_append_only()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
BEGIN
  RAISE EXCEPTION 'CUSTOMER_CREDIT_LIMIT_HISTORY_APPEND_ONLY'
    USING ERRCODE = '23514';
END;
$function$;

DROP TRIGGER IF EXISTS trg_customer_credit_limit_history_append_only
  ON public.customer_credit_limit_history;
CREATE TRIGGER trg_customer_credit_limit_history_append_only
BEFORE UPDATE OR DELETE
ON public.customer_credit_limit_history
FOR EACH ROW
EXECUTE FUNCTION public.customer_credit_limit_history_append_only();

-- ---------------------------------------------------------------------------
-- 6. RLS and least-privilege grants
-- ---------------------------------------------------------------------------

ALTER TABLE public.payment_term_options ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_commercial_configuration ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branch_commercial_configuration ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_credit_limit_history ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
  public.payment_term_options,
  public.customer_commercial_configuration,
  public.branch_commercial_configuration,
  public.customer_credit_limit_history
FROM PUBLIC, anon, authenticated, service_role;

GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
ON TABLE public.payment_term_options
TO service_role;

GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
ON TABLE public.customer_commercial_configuration
TO service_role;

GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
ON TABLE public.branch_commercial_configuration
TO service_role;

GRANT SELECT, INSERT, REFERENCES, TRIGGER
ON TABLE public.customer_credit_limit_history
TO service_role;

COMMIT;
