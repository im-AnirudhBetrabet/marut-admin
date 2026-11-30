-- MARUT Admin V2 — Customer Management
-- Migration 0024: Prevent Parent company / Subsidiary relationship cycles.
--
-- Depends on:
--   0018_customer_relationships.sql
--   0022_shared_admin_module_permission_helper.sql
--
-- Enforces the directional hierarchy rule:
--   customer_id_1 (parent) -> customer_id_2 (subsidiary)
--
-- A new or restored edge is rejected when the proposed parent is already
-- reachable from the proposed subsidiary through active parent/subsidiary
-- relationships. Other relationship types are unaffected.
--
-- A transaction-scoped advisory lock serializes hierarchy mutations so two
-- concurrent inserts cannot independently pass the cycle check and create
-- a cycle together.
--
-- This migration does not execute itself and does not alter existing
-- customer relationship records.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Preflight: refuse to install over an already-cyclic active hierarchy.
-- ---------------------------------------------------------------------------

DO $preflight$
BEGIN
  IF EXISTS (
    WITH RECURSIVE hierarchy AS (
      SELECT
        r.customer_id_1 AS start_customer_id,
        r.customer_id_2 AS current_customer_id,
        ARRAY[r.customer_id_1, r.customer_id_2]::uuid[] AS path,
        (r.customer_id_1 = r.customer_id_2) AS has_cycle
      FROM public.customer_relationships AS r
      JOIN public.customer_relationship_types AS t
        ON t.id = r.relationship_type_id
      WHERE r.deleted_at IS NULL
        AND t.relationship_code = 'parent_subsidiary'

      UNION ALL

      SELECT
        h.start_customer_id,
        r.customer_id_2,
        h.path || r.customer_id_2,
        r.customer_id_2 = ANY(h.path)
      FROM hierarchy AS h
      JOIN public.customer_relationships AS r
        ON r.customer_id_1 = h.current_customer_id
      JOIN public.customer_relationship_types AS t
        ON t.id = r.relationship_type_id
      WHERE r.deleted_at IS NULL
        AND t.relationship_code = 'parent_subsidiary'
        AND NOT h.has_cycle
    )
    SELECT 1
    FROM hierarchy
    WHERE has_cycle
  ) THEN
    RAISE EXCEPTION 'EXISTING_PARENT_SUBSIDIARY_CYCLE_FOUND'
      USING ERRCODE = '23514',
            HINT = 'Resolve existing active Parent company / Subsidiary cycles before applying migration 0024.';
  END IF;
END;
$preflight$;

-- ---------------------------------------------------------------------------
-- 2. Shared cycle assertion.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.assert_customer_parent_subsidiary_acyclic(
  p_parent_customer_id UUID,
  p_subsidiary_customer_id UUID
)
RETURNS VOID
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
BEGIN
  IF p_parent_customer_id IS NULL OR p_subsidiary_customer_id IS NULL THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_CUSTOMERS_REQUIRED'
      USING ERRCODE = '22023';
  END IF;

  IF p_parent_customer_id = p_subsidiary_customer_id THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_CANNOT_SELF_LINK'
      USING ERRCODE = '23514';
  END IF;

  -- Serialize all parent/subsidiary graph mutations within the transaction.
  PERFORM pg_advisory_xact_lock(7242026, 180024);

  -- Proposed edge: parent -> subsidiary.
  -- It creates a cycle exactly when parent is already reachable by following
  -- active parent -> subsidiary edges starting from the proposed subsidiary.
  IF EXISTS (
    WITH RECURSIVE descendants(customer_id) AS (
      SELECT r.customer_id_2
      FROM public.customer_relationships AS r
      JOIN public.customer_relationship_types AS t
        ON t.id = r.relationship_type_id
      WHERE r.customer_id_1 = p_subsidiary_customer_id
        AND r.deleted_at IS NULL
        AND t.relationship_code = 'parent_subsidiary'

      UNION

      SELECT r.customer_id_2
      FROM public.customer_relationships AS r
      JOIN public.customer_relationship_types AS t
        ON t.id = r.relationship_type_id
      JOIN descendants AS d
        ON r.customer_id_1 = d.customer_id
      WHERE r.deleted_at IS NULL
        AND t.relationship_code = 'parent_subsidiary'
    )
    SELECT 1
    FROM descendants
    WHERE customer_id = p_parent_customer_id
  ) THEN
    RAISE EXCEPTION 'CUSTOMER_PARENT_SUBSIDIARY_CYCLE_NOT_ALLOWED'
      USING ERRCODE = '23514',
            DETAIL = 'The proposed parent is already a descendant of the proposed subsidiary.';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.assert_customer_parent_subsidiary_acyclic(UUID, UUID)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assert_customer_parent_subsidiary_acyclic(UUID, UUID)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 3. Extend the existing relationship trigger with cycle enforcement.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.customer_relationship_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_is_active BOOLEAN;
  v_is_directional BOOLEAN;
  v_relationship_code TEXT;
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
    -- active. Re-check hierarchy acyclicity when restoring this edge.
    IF OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS NULL THEN
      SELECT t.is_active, t.is_directional, t.relationship_code
        INTO v_is_active, v_is_directional, v_relationship_code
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

      IF v_relationship_code = 'parent_subsidiary' THEN
        PERFORM public.assert_customer_parent_subsidiary_acyclic(
          NEW.customer_id_1,
          NEW.customer_id_2
        );
      END IF;
    END IF;
  ELSE
    SELECT t.is_active, t.is_directional, t.relationship_code
      INTO v_is_active, v_is_directional, v_relationship_code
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

    IF v_relationship_code = 'parent_subsidiary' THEN
      PERFORM public.assert_customer_parent_subsidiary_acyclic(
        NEW.customer_id_1,
        NEW.customer_id_2
      );
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

COMMENT ON FUNCTION public.customer_relationship_before_write()
IS 'Protects immutable customer relationship identity, relationship-type rules, and acyclic Parent company / Subsidiary hierarchy on insert and restore.';

COMMIT;
