-- MARUT Admin V2 — Customer Management
-- Migration 0023: Atomic customer and branch lifecycle transition RPCs
--
-- Dependencies:
--   0010_customer_core.sql
--   0012_customer_branches.sql
--   0021_activity_timeline_lifecycle_history.sql
--   0022_shared_admin_module_permission_helper.sql
--
-- Approved lifecycle contract:
--   * Allowed: active -> inactive, active -> archived,
--              inactive -> active, inactive -> archived.
--   * Archived is terminal.
--   * Every transition requires a non-empty reason and an admin actor.
--   * The actor must be active and have customers.manage permission.
--     Owners receive implicit module access; Staff require an explicit grant.
--   * Status update, lifecycle history, and activity event are atomic.
--   * Customer and branch lifecycles are independent.
--   * Activity actions are activated, deactivated, or archived according
--     to the resulting status; metadata records previous/new status and reason.
--
-- Execution:
--   Run once in Supabase SQL Editor after migrations 0010–0022.
--   This migration creates functions only; it does not change existing rows.
--
-- Trusted backend contract:
--   * Invoke only from the authenticated Express backend.
--   * p_changed_by must be the authenticated admin_users.id, never an
--     arbitrary client-supplied actor identifier.
--   * Do not expose direct status mutation through ordinary CRUD APIs.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Customer lifecycle transition
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.transition_customer_lifecycle(
    p_customer_id uuid,
    p_new_status public.customer_status,
    p_reason text,
    p_changed_by uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
    v_previous_status public.customer_status;
    v_changed_at timestamptz;
    v_activity_action text;
BEGIN
    -- Validate arguments before performing the permission check.
    IF p_customer_id IS NULL THEN
        RAISE EXCEPTION 'CUSTOMER_ID_REQUIRED'
            USING ERRCODE = '22023';
    END IF;

    IF p_new_status IS NULL THEN
        RAISE EXCEPTION 'CUSTOMER_NEW_STATUS_REQUIRED'
            USING ERRCODE = '22023';
    END IF;

    IF p_reason IS NULL OR length(btrim(p_reason)) = 0 THEN
        RAISE EXCEPTION 'LIFECYCLE_REASON_REQUIRED'
            USING ERRCODE = '22023';
    END IF;

    IF p_changed_by IS NULL THEN
        RAISE EXCEPTION 'LIFECYCLE_ACTOR_REQUIRED'
            USING ERRCODE = '22023';
    END IF;

    -- DB-side authorization: caller must be an active admin with customers.manage.
    PERFORM public._admin_assert_module_permission(
        p_changed_by,
        'customers'::public.admin_module,
        'manage'::public.admin_permission_level
    );

    -- Serialize concurrent transitions for this customer.
    SELECT c.status
      INTO v_previous_status
      FROM public.customers AS c
     WHERE c.id = p_customer_id
     FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'CUSTOMER_NOT_FOUND'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_previous_status = 'archived'::public.customer_status THEN
        RAISE EXCEPTION 'CUSTOMER_ARCHIVED_STATUS_TERMINAL'
            USING ERRCODE = '23514';
    END IF;

    IF NOT (
        (
            v_previous_status = 'active'::public.customer_status
            AND p_new_status IN (
                'inactive'::public.customer_status,
                'archived'::public.customer_status
            )
        )
        OR
        (
            v_previous_status = 'inactive'::public.customer_status
            AND p_new_status IN (
                'active'::public.customer_status,
                'archived'::public.customer_status
            )
        )
    ) THEN
        RAISE EXCEPTION 'CUSTOMER_LIFECYCLE_TRANSITION_NOT_ALLOWED'
            USING ERRCODE = '23514';
    END IF;

    v_activity_action := CASE p_new_status
        WHEN 'active'::public.customer_status THEN 'activated'
        WHEN 'inactive'::public.customer_status THEN 'deactivated'
        WHEN 'archived'::public.customer_status THEN 'archived'
    END;

    v_changed_at := now();

    UPDATE public.customers
       SET status = p_new_status,
           updated_by = p_changed_by
     WHERE id = p_customer_id;

    INSERT INTO public.customer_lifecycle_history (
        customer_id,
        previous_status,
        new_status,
        reason,
        changed_at,
        changed_by
    ) VALUES (
        p_customer_id,
        v_previous_status,
        p_new_status,
        btrim(p_reason),
        v_changed_at,
        p_changed_by
    );

    INSERT INTO public.customer_activity_log (
        customer_id,
        branch_id,
        activity_type,
        activity_action,
        entity_type,
        entity_id,
        description,
        metadata,
        actor_id,
        actor_type,
        occurred_at
    ) VALUES (
        p_customer_id,
        NULL,
        'lifecycle',
        v_activity_action,
        'customer',
        p_customer_id,
        'Customer ' || v_activity_action || ' ('
            || v_previous_status::text || ' → ' || p_new_status::text || ')',
        jsonb_build_object(
            'previous_status', v_previous_status::text,
            'new_status', p_new_status::text,
            'reason', btrim(p_reason)
        ),
        p_changed_by,
        'admin'::public.activity_actor_type,
        v_changed_at
    );

    RETURN jsonb_build_object(
        'customer_id', p_customer_id,
        'previous_status', v_previous_status::text,
        'new_status', p_new_status::text,
        'reason', btrim(p_reason),
        'activity_action', v_activity_action,
        'changed_at', v_changed_at
    );
END;
$function$;

ALTER FUNCTION public.transition_customer_lifecycle(
    uuid, public.customer_status, text, uuid
) OWNER TO postgres;

COMMENT ON FUNCTION public.transition_customer_lifecycle(
    uuid, public.customer_status, text, uuid
) IS
'Atomically transitions a customer lifecycle status after customers.manage authorization and records immutable lifecycle history plus a unified activity event.';

-- ---------------------------------------------------------------------------
-- 2. Branch lifecycle transition
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.transition_branch_lifecycle(
    p_branch_id uuid,
    p_new_status public.customer_status,
    p_reason text,
    p_changed_by uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
    v_customer_id uuid;
    v_previous_status public.customer_status;
    v_changed_at timestamptz;
    v_activity_action text;
BEGIN
    -- Validate arguments before performing the permission check.
    IF p_branch_id IS NULL THEN
        RAISE EXCEPTION 'BRANCH_ID_REQUIRED'
            USING ERRCODE = '22023';
    END IF;

    IF p_new_status IS NULL THEN
        RAISE EXCEPTION 'BRANCH_NEW_STATUS_REQUIRED'
            USING ERRCODE = '22023';
    END IF;

    IF p_reason IS NULL OR length(btrim(p_reason)) = 0 THEN
        RAISE EXCEPTION 'LIFECYCLE_REASON_REQUIRED'
            USING ERRCODE = '22023';
    END IF;

    IF p_changed_by IS NULL THEN
        RAISE EXCEPTION 'LIFECYCLE_ACTOR_REQUIRED'
            USING ERRCODE = '22023';
    END IF;

    -- DB-side authorization: caller must be an active admin with customers.manage.
    PERFORM public._admin_assert_module_permission(
        p_changed_by,
        'customers'::public.admin_module,
        'manage'::public.admin_permission_level
    );

    -- Serialize concurrent transitions for this branch. Its parent customer
    -- is read from the locked row; branch ownership is immutable.
    SELECT b.customer_id, b.status
      INTO v_customer_id, v_previous_status
      FROM public.customer_branches AS b
     WHERE b.id = p_branch_id
     FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'BRANCH_NOT_FOUND'
            USING ERRCODE = 'P0002';
    END IF;

    IF v_previous_status = 'archived'::public.customer_status THEN
        RAISE EXCEPTION 'BRANCH_ARCHIVED_STATUS_TERMINAL'
            USING ERRCODE = '23514';
    END IF;

    IF NOT (
        (
            v_previous_status = 'active'::public.customer_status
            AND p_new_status IN (
                'inactive'::public.customer_status,
                'archived'::public.customer_status
            )
        )
        OR
        (
            v_previous_status = 'inactive'::public.customer_status
            AND p_new_status IN (
                'active'::public.customer_status,
                'archived'::public.customer_status
            )
        )
    ) THEN
        RAISE EXCEPTION 'BRANCH_LIFECYCLE_TRANSITION_NOT_ALLOWED'
            USING ERRCODE = '23514';
    END IF;

    v_activity_action := CASE p_new_status
        WHEN 'active'::public.customer_status THEN 'activated'
        WHEN 'inactive'::public.customer_status THEN 'deactivated'
        WHEN 'archived'::public.customer_status THEN 'archived'
    END;

    v_changed_at := now();

    UPDATE public.customer_branches
       SET status = p_new_status,
           updated_by = p_changed_by
     WHERE id = p_branch_id;

    INSERT INTO public.branch_lifecycle_history (
        branch_id,
        customer_id,
        previous_status,
        new_status,
        reason,
        changed_at,
        changed_by
    ) VALUES (
        p_branch_id,
        v_customer_id,
        v_previous_status,
        p_new_status,
        btrim(p_reason),
        v_changed_at,
        p_changed_by
    );

    INSERT INTO public.customer_activity_log (
        customer_id,
        branch_id,
        activity_type,
        activity_action,
        entity_type,
        entity_id,
        description,
        metadata,
        actor_id,
        actor_type,
        occurred_at
    ) VALUES (
        v_customer_id,
        p_branch_id,
        'lifecycle',
        v_activity_action,
        'branch',
        p_branch_id,
        'Branch ' || v_activity_action || ' ('
            || v_previous_status::text || ' → ' || p_new_status::text || ')',
        jsonb_build_object(
            'previous_status', v_previous_status::text,
            'new_status', p_new_status::text,
            'reason', btrim(p_reason)
        ),
        p_changed_by,
        'admin'::public.activity_actor_type,
        v_changed_at
    );

    RETURN jsonb_build_object(
        'branch_id', p_branch_id,
        'customer_id', v_customer_id,
        'previous_status', v_previous_status::text,
        'new_status', p_new_status::text,
        'reason', btrim(p_reason),
        'activity_action', v_activity_action,
        'changed_at', v_changed_at
    );
END;
$function$;

ALTER FUNCTION public.transition_branch_lifecycle(
    uuid, public.customer_status, text, uuid
) OWNER TO postgres;

COMMENT ON FUNCTION public.transition_branch_lifecycle(
    uuid, public.customer_status, text, uuid
) IS
'Atomically transitions a branch lifecycle status after customers.manage authorization and records immutable lifecycle history plus a unified activity event.';

-- ---------------------------------------------------------------------------
-- 3. Restrict RPC execution to the trusted backend role
-- ---------------------------------------------------------------------------

REVOKE ALL ON FUNCTION public.transition_customer_lifecycle(
    uuid, public.customer_status, text, uuid
) FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.transition_branch_lifecycle(
    uuid, public.customer_status, text, uuid
) FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.transition_customer_lifecycle(
    uuid, public.customer_status, text, uuid
) TO service_role;

GRANT EXECUTE ON FUNCTION public.transition_branch_lifecycle(
    uuid, public.customer_status, text, uuid
) TO service_role;

COMMIT;
