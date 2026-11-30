-- MARUT Admin V2 — Customer Management
-- Migration 0012: Business customer branches.
--
-- Depends on:
--   0009_add_customers_admin_module.sql
--   0010_customer_core.sql
--   0011_customer_core_privilege_hardening.sql
--
-- Creates:
--   public.customer_branches
--
-- Approved rules implemented:
--   - Only Business customers may own branches.
--   - Branch names are unique case-insensitively within a parent customer,
--     across all lifecycle statuses.
--   - Branch ownership (customer_id) is immutable after creation.
--   - Branch status is stored independently from parent customer status.
--   - Physical branch deletion is prohibited.
--   - Historical/related records will use restrictive foreign keys.
--
-- No branch is created automatically for a business customer.

BEGIN;

CREATE TABLE IF NOT EXISTS public.customer_branches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  customer_id UUID NOT NULL
    REFERENCES public.customers(id) ON DELETE RESTRICT,

  branch_name TEXT NOT NULL,

  status public.customer_status NOT NULL DEFAULT 'active',

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT customer_branches_name_nonempty_chk
    CHECK (length(btrim(branch_name)) > 0),

  -- Supports composite ownership references from branch-scoped records.
  CONSTRAINT customer_branches_id_customer_id_key
    UNIQUE (id, customer_id)
);

-- Names remain reserved even when a branch is inactive or archived.
CREATE UNIQUE INDEX IF NOT EXISTS customer_branches_parent_name_ci_uidx
  ON public.customer_branches (customer_id, lower(btrim(branch_name)));

CREATE INDEX IF NOT EXISTS customer_branches_customer_status_idx
  ON public.customer_branches (customer_id, status);

CREATE OR REPLACE FUNCTION public.customer_branches_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
DECLARE
  parent_type public.customer_type;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'CUSTOMER_BRANCH_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'INSERT' THEN
    SELECT c.customer_type
      INTO parent_type
    FROM public.customers AS c
    WHERE c.id = NEW.customer_id;

    IF parent_type IS DISTINCT FROM 'business'::public.customer_type THEN
      RAISE EXCEPTION 'CUSTOMER_BRANCH_REQUIRES_BUSINESS_CUSTOMER'
        USING ERRCODE = '23514';
    END IF;

    RETURN NEW;
  END IF;

  IF NEW.customer_id IS DISTINCT FROM OLD.customer_id THEN
    RAISE EXCEPTION 'CUSTOMER_BRANCH_OWNER_IMMUTABLE'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_customer_branches_before_write
  ON public.customer_branches;

CREATE TRIGGER trg_customer_branches_before_write
BEFORE INSERT OR UPDATE OR DELETE ON public.customer_branches
FOR EACH ROW
EXECUTE FUNCTION public.customer_branches_before_write();

DROP TRIGGER IF EXISTS trg_customer_branches_set_updated_at
  ON public.customer_branches;

CREATE TRIGGER trg_customer_branches_set_updated_at
BEFORE UPDATE ON public.customer_branches
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

ALTER TABLE public.customer_branches ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.customer_branches
  FROM PUBLIC, anon, authenticated;

-- No DELETE or TRUNCATE privilege is granted to service_role.
GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
  ON TABLE public.customer_branches
  TO service_role;

COMMIT;
