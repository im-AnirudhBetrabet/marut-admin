-- MARUT Admin V2 — Customer Management
-- Migration 0026: Atomic branch create/update with unified activity events
-- Dependencies: 0012_customer_branches.sql, 0021_activity_timeline_lifecycle_history.sql,
--               0022_shared_admin_module_permission_helper.sql, 0023_lifecycle_transition_rpcs.sql
--
-- Branch lifecycle transitions continue to use transition_branch_lifecycle().
-- This migration adds atomic create/update RPCs; it does not alter existing data.

BEGIN;

CREATE OR REPLACE FUNCTION public.create_customer_branch_with_activity(
    p_customer_id uuid,
    p_branch_name text,
    p_created_by uuid
)
RETURNS public.customer_branches
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
    v_parent_type public.customer_type;
    v_parent_status public.customer_status;
    v_branch public.customer_branches%ROWTYPE;
BEGIN
    IF p_customer_id IS NULL THEN
        RAISE EXCEPTION 'BRANCH_CUSTOMER_ID_REQUIRED' USING ERRCODE = '22023';
    END IF;
    IF p_branch_name IS NULL OR NULLIF(btrim(p_branch_name), '') IS NULL THEN
        RAISE EXCEPTION 'BRANCH_NAME_REQUIRED' USING ERRCODE = '22023';
    END IF;
    IF length(btrim(p_branch_name)) > 200 THEN
        RAISE EXCEPTION 'BRANCH_NAME_TOO_LONG' USING ERRCODE = '22023';
    END IF;
    IF p_created_by IS NULL THEN
        RAISE EXCEPTION 'BRANCH_ACTOR_REQUIRED' USING ERRCODE = '22023';
    END IF;

    PERFORM public._admin_assert_module_permission(
        p_created_by,
        'customers'::public.admin_module,
        'manage'::public.admin_permission_level
    );

    SELECT c.customer_type, c.status
      INTO v_parent_type, v_parent_status
      FROM public.customers AS c
     WHERE c.id = p_customer_id
     FOR KEY SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002';
    END IF;
    IF v_parent_type IS DISTINCT FROM 'business'::public.customer_type THEN
        RAISE EXCEPTION 'BRANCH_REQUIRES_BUSINESS_CUSTOMER' USING ERRCODE = '23514';
    END IF;
    IF v_parent_status = 'archived'::public.customer_status THEN
        RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514';
    END IF;

    INSERT INTO public.customer_branches (
        customer_id, branch_name, created_by, updated_by
    ) VALUES (
        p_customer_id, btrim(p_branch_name), p_created_by, p_created_by
    ) RETURNING * INTO v_branch;

    INSERT INTO public.customer_activity_log (
        customer_id, branch_id, activity_type, activity_action,
        entity_type, entity_id, description, metadata, actor_id, actor_type
    ) VALUES (
        p_customer_id, v_branch.id, 'branch', 'created', 'branch', v_branch.id,
        'Branch created',
        jsonb_build_object('branch_name', v_branch.branch_name),
        p_created_by, 'admin'::public.activity_actor_type
    );

    RETURN v_branch;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_customer_branch_with_activity(
    p_branch_id uuid,
    p_changes jsonb,
    p_updated_by uuid
)
RETURNS public.customer_branches
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
    v_before public.customer_branches%ROWTYPE;
    v_after public.customer_branches%ROWTYPE;
    v_changed_fields text[] := ARRAY[]::text[];
    v_branch_name text;
BEGIN
    IF p_branch_id IS NULL THEN
        RAISE EXCEPTION 'BRANCH_ID_REQUIRED' USING ERRCODE = '22023';
    END IF;
    IF p_changes IS NULL OR jsonb_typeof(p_changes) <> 'object'
       OR p_changes = '{}'::jsonb THEN
        RAISE EXCEPTION 'BRANCH_CHANGES_REQUIRED' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (
        SELECT 1 FROM jsonb_object_keys(p_changes) AS k(key)
        WHERE k.key <> 'branch_name'
    ) THEN
        RAISE EXCEPTION 'BRANCH_FIELDS_INVALID' USING ERRCODE = '22023';
    END IF;
    IF NOT (p_changes ? 'branch_name') THEN
        RAISE EXCEPTION 'BRANCH_NAME_REQUIRED' USING ERRCODE = '22023';
    END IF;
    IF NULLIF(btrim(p_changes ->> 'branch_name'), '') IS NULL THEN
        RAISE EXCEPTION 'BRANCH_NAME_REQUIRED' USING ERRCODE = '22023';
    END IF;
    v_branch_name := btrim(p_changes ->> 'branch_name');
    IF length(v_branch_name) > 200 THEN
        RAISE EXCEPTION 'BRANCH_NAME_TOO_LONG' USING ERRCODE = '22023';
    END IF;
    IF p_updated_by IS NULL THEN
        RAISE EXCEPTION 'BRANCH_ACTOR_REQUIRED' USING ERRCODE = '22023';
    END IF;

    PERFORM public._admin_assert_module_permission(
        p_updated_by,
        'customers'::public.admin_module,
        'manage'::public.admin_permission_level
    );

    SELECT * INTO v_before
      FROM public.customer_branches
     WHERE id = p_branch_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE = 'P0002';
    END IF;
    IF v_before.status = 'archived'::public.customer_status THEN
        RAISE EXCEPTION 'BRANCH_ARCHIVED_READ_ONLY' USING ERRCODE = '23514';
    END IF;

    IF v_before.branch_name IS DISTINCT FROM v_branch_name THEN
        v_changed_fields := ARRAY['branch_name'];
        UPDATE public.customer_branches
           SET branch_name = v_branch_name,
               updated_by = p_updated_by
         WHERE id = p_branch_id
         RETURNING * INTO v_after;

        INSERT INTO public.customer_activity_log (
            customer_id, branch_id, activity_type, activity_action,
            entity_type, entity_id, description, metadata, actor_id, actor_type
        ) VALUES (
            v_after.customer_id, v_after.id, 'branch', 'updated', 'branch', v_after.id,
            'Branch profile updated',
            jsonb_build_object('changed_fields', to_jsonb(v_changed_fields)),
            p_updated_by, 'admin'::public.activity_actor_type
        );
    ELSE
        v_after := v_before;
    END IF;

    RETURN v_after;
END;
$function$;

ALTER FUNCTION public.create_customer_branch_with_activity(uuid, text, uuid) OWNER TO postgres;
ALTER FUNCTION public.update_customer_branch_with_activity(uuid, jsonb, uuid) OWNER TO postgres;

COMMENT ON FUNCTION public.create_customer_branch_with_activity(uuid, text, uuid) IS
'Creates a Business customer branch and its immutable activity event atomically after customers.manage authorization.';
COMMENT ON FUNCTION public.update_customer_branch_with_activity(uuid, jsonb, uuid) IS
'Updates a non-archived branch name and records an immutable activity event atomically when the name changes.';

REVOKE ALL ON FUNCTION public.create_customer_branch_with_activity(uuid, text, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.update_customer_branch_with_activity(uuid, jsonb, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_customer_branch_with_activity(uuid, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_customer_branch_with_activity(uuid, jsonb, uuid) TO service_role;

COMMIT;
