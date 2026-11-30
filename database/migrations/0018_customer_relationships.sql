-- MARUT Admin V2 — Customer Management
-- Migration 0018: Customer relationships.
--
-- Depends on:
--   0010_customer_core.sql
--   0012_customer_branches.sql
--   0017_customer_commercial_terms_credit_limits.sql (migration order only)
--
-- Creates:
--   customer_relationship_types
--   customer_relationships
--
-- Implements the approved relationship model:
--   - Stable relationship codes and configurable active/inactive types.
--   - Four initial relationship types.
--   - Directional relationships preserve source/target order.
--   - Non-directional relationships use canonical customer UUID order.
--   - No self-relationships.
--   - No duplicate active relationship of the same type and ordered pair.
--   - Soft deletion; physical deletion is prohibited.
--   - Inactive types remain attached to existing relationships but cannot
--     be newly assigned or restored.
--
-- Relationship mutation RPCs and activity-log integration are intentionally
-- deferred until customer_activity_log and the corresponding authorization
-- layer are implemented. This migration creates schema protections only.
--
-- Execute only after confirming migrations 0010–0017 are present.
-- Do not modify or rerun migrations 0001–0017.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Relationship types
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_relationship_types (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  name TEXT NOT NULL,
  relationship_code TEXT NOT NULL,
  is_directional BOOLEAN NOT NULL DEFAULT FALSE,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT customer_relationship_types_name_nonempty_chk
    CHECK (length(btrim(name)) > 0),
  CONSTRAINT customer_relationship_types_code_nonempty_chk
    CHECK (length(btrim(relationship_code)) > 0),
  CONSTRAINT customer_relationship_types_code_unique
    UNIQUE (relationship_code)
);

CREATE UNIQUE INDEX IF NOT EXISTS customer_relationship_types_code_ci_uidx
  ON public.customer_relationship_types (lower(btrim(relationship_code)));

CREATE INDEX IF NOT EXISTS customer_relationship_types_active_name_idx
  ON public.customer_relationship_types (is_active, lower(btrim(name)));

-- Seed the approved initial vocabulary. Code is the stable identity;
-- existing type labels are not overwritten on subsequent safe re-runs.
INSERT INTO public.customer_relationship_types
  (name, relationship_code, is_directional, is_active)
VALUES
  ('Same business / Same ownership', 'same_ownership', FALSE, TRUE),
  ('Parent company / Subsidiary', 'parent_subsidiary', TRUE, TRUE),
  ('Sister company', 'sister_company', FALSE, TRUE),
  ('Other', 'other', FALSE, TRUE)
ON CONFLICT (relationship_code) DO NOTHING;

CREATE OR REPLACE FUNCTION public.customer_relationship_type_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_TYPE_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.relationship_code IS DISTINCT FROM OLD.relationship_code
       OR NEW.is_directional IS DISTINCT FROM OLD.is_directional THEN
      RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_TYPE_IDENTITY_IMMUTABLE'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_customer_relationship_types_before_write
  ON public.customer_relationship_types;
CREATE TRIGGER trg_customer_relationship_types_before_write
BEFORE UPDATE OR DELETE ON public.customer_relationship_types
FOR EACH ROW
EXECUTE FUNCTION public.customer_relationship_type_before_write();

DROP TRIGGER IF EXISTS trg_customer_relationship_types_set_updated_at
  ON public.customer_relationship_types;
CREATE TRIGGER trg_customer_relationship_types_set_updated_at
BEFORE UPDATE ON public.customer_relationship_types
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

-- ---------------------------------------------------------------------------
-- 2. Customer relationships
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_relationships (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  relationship_type_id UUID NOT NULL
    REFERENCES public.customer_relationship_types(id) ON DELETE RESTRICT,
  customer_id_1 UUID NOT NULL
    REFERENCES public.customers(id) ON DELETE RESTRICT,
  customer_id_2 UUID NOT NULL
    REFERENCES public.customers(id) ON DELETE RESTRICT,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  deleted_at TIMESTAMPTZ NULL,
  deleted_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT customer_relationships_not_self_chk
    CHECK (customer_id_1 <> customer_id_2),

  CONSTRAINT customer_relationships_soft_delete_pair_chk
    CHECK (
      (deleted_at IS NULL AND deleted_by IS NULL)
      OR deleted_at IS NOT NULL
    )
);

CREATE INDEX IF NOT EXISTS customer_relationships_customer_1_idx
  ON public.customer_relationships (customer_id_1, created_at DESC);

CREATE INDEX IF NOT EXISTS customer_relationships_customer_2_idx
  ON public.customer_relationships (customer_id_2, created_at DESC);

CREATE INDEX IF NOT EXISTS customer_relationships_type_idx
  ON public.customer_relationships (relationship_type_id);

-- A relationship type and ordered pair may have only one active row.
-- For non-directional types, the trigger below canonicalizes the pair.
CREATE UNIQUE INDEX IF NOT EXISTS customer_relationships_active_pair_uidx
  ON public.customer_relationships
    (relationship_type_id, customer_id_1, customer_id_2)
  WHERE deleted_at IS NULL;

CREATE OR REPLACE FUNCTION public.customer_relationship_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_is_active BOOLEAN;
  v_is_directional BOOLEAN;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.relationship_type_id IS DISTINCT FROM OLD.relationship_type_id
       OR NEW.customer_id_1 IS DISTINCT FROM OLD.customer_id_1
       OR NEW.customer_id_2 IS DISTINCT FROM OLD.customer_id_2
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.created_by IS DISTINCT FROM OLD.created_by THEN
      RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_IDENTITY_IMMUTABLE'
        USING ERRCODE = '23514';
    END IF;

    -- A soft-deleted relationship can be restored only while its type is
    -- active. An already-active relationship may remain after type deactivation.
    IF OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS NULL THEN
      SELECT t.is_active, t.is_directional
        INTO v_is_active, v_is_directional
      FROM public.customer_relationship_types AS t
      WHERE t.id = NEW.relationship_type_id
      FOR SHARE;

      IF v_is_active IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_TYPE_MUST_BE_ACTIVE'
          USING ERRCODE = '23514';
      END IF;

      IF v_is_directional = FALSE AND NEW.customer_id_1 > NEW.customer_id_2 THEN
        RAISE EXCEPTION 'NON_DIRECTIONAL_RELATIONSHIP_PAIR_NOT_CANONICAL'
          USING ERRCODE = '23514';
      END IF;
    END IF;
  ELSE
    SELECT t.is_active, t.is_directional
      INTO v_is_active, v_is_directional
    FROM public.customer_relationship_types AS t
    WHERE t.id = NEW.relationship_type_id
    FOR SHARE;

    IF v_is_active IS DISTINCT FROM TRUE THEN
      RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_TYPE_MUST_BE_ACTIVE'
        USING ERRCODE = '23514';
    END IF;

    IF v_is_directional = FALSE AND NEW.customer_id_1 > NEW.customer_id_2 THEN
      RAISE EXCEPTION 'NON_DIRECTIONAL_RELATIONSHIP_PAIR_NOT_CANONICAL'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_customer_relationships_before_write
  ON public.customer_relationships;
CREATE TRIGGER trg_customer_relationships_before_write
BEFORE INSERT OR UPDATE OR DELETE ON public.customer_relationships
FOR EACH ROW
EXECUTE FUNCTION public.customer_relationship_before_write();

-- ---------------------------------------------------------------------------
-- 3. RLS and least-privilege grants
-- ---------------------------------------------------------------------------

ALTER TABLE public.customer_relationship_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_relationships ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
  public.customer_relationship_types,
  public.customer_relationships
FROM PUBLIC, anon, authenticated, service_role;

GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
ON TABLE public.customer_relationship_types
TO service_role;

GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
ON TABLE public.customer_relationships
TO service_role;

COMMIT;
