-- MARUT Admin V2 — Customer Management
-- Migration 0010: Customer core foundation.
--
-- Depends on migrations 0001–0008 and the separately committed
-- 0009_add_customers_admin_module.sql.
--
-- Creates customer enums, customer_code_seq, business_classifications,
-- customers, core integrity triggers, initial classification master data,
-- and the direct database access boundary.

BEGIN;

DO $$
BEGIN
  CREATE TYPE public.customer_type AS ENUM ('individual', 'business');
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

DO $$
BEGIN
  CREATE TYPE public.customer_status AS ENUM ('active', 'inactive', 'archived');
EXCEPTION WHEN duplicate_object THEN NULL;
END
$$;

CREATE SEQUENCE IF NOT EXISTS public.customer_code_seq
  AS BIGINT START WITH 1 INCREMENT BY 1 NO MINVALUE NO MAXVALUE CACHE 1;

CREATE TABLE IF NOT EXISTS public.business_classifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL REFERENCES public.admin_users(id) ON DELETE SET NULL,
  CONSTRAINT business_classifications_name_nonempty_chk
    CHECK (length(btrim(name)) > 0)
);

CREATE UNIQUE INDEX IF NOT EXISTS business_classifications_name_ci_uidx
  ON public.business_classifications (lower(btrim(name)));

CREATE INDEX IF NOT EXISTS business_classifications_active_name_idx
  ON public.business_classifications (is_active, lower(btrim(name)));

DROP TRIGGER IF EXISTS trg_business_classifications_set_updated_at
  ON public.business_classifications;
CREATE TRIGGER trg_business_classifications_set_updated_at
BEFORE UPDATE ON public.business_classifications
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE IF NOT EXISTS public.customers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_code TEXT NOT NULL UNIQUE,
  customer_type public.customer_type NOT NULL,
  first_name TEXT NULL,
  middle_name TEXT NULL,
  last_name TEXT NULL,
  business_name TEXT NULL,
  legal_registered_name TEXT NULL,
  business_classification_id UUID NULL
    REFERENCES public.business_classifications(id) ON DELETE RESTRICT,
  status public.customer_status NOT NULL DEFAULT 'active',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL REFERENCES public.admin_users(id) ON DELETE SET NULL,
  CONSTRAINT customers_customer_code_format_chk
    CHECK (customer_code ~ '^CUS-[0-9]{5,}$'),
  CONSTRAINT customers_name_by_type_chk CHECK (
    (
      customer_type = 'individual'
      AND first_name IS NOT NULL AND length(btrim(first_name)) > 0
      AND (middle_name IS NULL OR length(btrim(middle_name)) > 0)
      AND last_name IS NOT NULL AND length(btrim(last_name)) > 0
      AND business_name IS NULL
      AND legal_registered_name IS NULL
      AND business_classification_id IS NULL
    )
    OR
    (
      customer_type = 'business'
      AND business_name IS NOT NULL AND length(btrim(business_name)) > 0
      AND (legal_registered_name IS NULL OR length(btrim(legal_registered_name)) > 0)
      AND first_name IS NULL AND middle_name IS NULL AND last_name IS NULL
    )
  )
);

CREATE INDEX IF NOT EXISTS customers_customer_type_status_idx
  ON public.customers (customer_type, status);
CREATE INDEX IF NOT EXISTS customers_status_created_at_idx
  ON public.customers (status, created_at DESC);
CREATE INDEX IF NOT EXISTS customers_individual_name_ci_idx
  ON public.customers (lower(btrim(last_name)), lower(btrim(first_name)))
  WHERE customer_type = 'individual';
CREATE INDEX IF NOT EXISTS customers_business_name_ci_idx
  ON public.customers (lower(btrim(business_name)))
  WHERE customer_type = 'business';
CREATE INDEX IF NOT EXISTS customers_business_classification_idx
  ON public.customers (business_classification_id)
  WHERE business_classification_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.customer_core_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
DECLARE
  classification_is_active BOOLEAN;
  next_customer_number BIGINT;
  next_customer_number_text TEXT;
BEGIN
  IF TG_OP = 'DELETE' THEN
    -- Physical customer deletion is prohibited by the approved lifecycle
    -- model, even when the customer has no dependent records yet.
    RAISE EXCEPTION 'CUSTOMER_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'INSERT' THEN
    -- Ignore any supplied code: generation is database-owned.
    next_customer_number := nextval('public.customer_code_seq');
    next_customer_number_text := next_customer_number::TEXT;
    NEW.customer_code :=
      'CUS-' ||
      CASE
        WHEN length(next_customer_number_text) < 5
          THEN lpad(next_customer_number_text, 5, '0')
        ELSE next_customer_number_text
      END;

    IF NEW.customer_type = 'business'
       AND NEW.business_classification_id IS NOT NULL THEN
      SELECT bc.is_active
        INTO classification_is_active
      FROM public.business_classifications AS bc
      WHERE bc.id = NEW.business_classification_id;

      IF classification_is_active IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'BUSINESS_CLASSIFICATION_NOT_ACTIVE'
          USING ERRCODE = '23514';
      END IF;
    END IF;

    RETURN NEW;
  END IF;

  IF NEW.customer_code IS DISTINCT FROM OLD.customer_code THEN
    RAISE EXCEPTION 'CUSTOMER_CODE_IMMUTABLE' USING ERRCODE = '23514';
  END IF;

  IF NEW.customer_type IS DISTINCT FROM OLD.customer_type THEN
    RAISE EXCEPTION 'CUSTOMER_TYPE_IMMUTABLE' USING ERRCODE = '23514';
  END IF;

  IF NEW.business_classification_id
       IS DISTINCT FROM OLD.business_classification_id THEN
    RAISE EXCEPTION 'CUSTOMER_CLASSIFICATION_IMMUTABLE'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_customers_core_before_write ON public.customers;
CREATE TRIGGER trg_customers_core_before_write
BEFORE INSERT OR UPDATE OR DELETE ON public.customers
FOR EACH ROW EXECUTE FUNCTION public.customer_core_before_write();

DROP TRIGGER IF EXISTS trg_customers_set_updated_at ON public.customers;
CREATE TRIGGER trg_customers_set_updated_at
BEFORE UPDATE ON public.customers
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

INSERT INTO public.business_classifications (name, is_active)
VALUES
  ('Restaurant', TRUE),
  ('Retailer', TRUE),
  ('Distributor', TRUE),
  ('Corporate', TRUE),
  ('Other', TRUE)
ON CONFLICT DO NOTHING;

ALTER TABLE public.business_classifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.business_classifications
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.customers
  FROM PUBLIC, anon, authenticated;

GRANT ALL ON TABLE public.business_classifications TO service_role;
GRANT ALL ON TABLE public.customers TO service_role;

REVOKE ALL ON SEQUENCE public.customer_code_seq
  FROM PUBLIC, anon, authenticated;
GRANT USAGE, SELECT, UPDATE ON SEQUENCE public.customer_code_seq
  TO service_role;

COMMIT;
