-- Migration: 0022_shared_admin_module_permission_helper.sql
-- Purpose: Reusable DB-side assertion for module-level admin permissions.
-- Dependencies:
--   - 0001_auth_user_management.sql
--   - 0002_admin_module_enum.sql
--   - 0009_add_customers_admin_module.sql
--   - 0021_activity_timeline_lifecycle_history.sql
--
-- The admin_user_permissions table has UNIQUE (admin_user_id, module_key),
-- so the permission lookup below can return at most one row.
-- This helper is called internally by trusted SECURITY DEFINER RPCs and is
-- not directly executable by application roles.

BEGIN;

CREATE OR REPLACE FUNCTION public._admin_assert_module_permission(
    p_actor_id uuid,
    p_module_key public.admin_module,
    p_required_level public.admin_permission_level
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
    v_role public.admin_role;
    v_is_active boolean;
    v_granted_level public.admin_permission_level;
BEGIN
    IF p_actor_id IS NULL THEN
        RAISE EXCEPTION 'Actor ID is required'
            USING ERRCODE = '22004';
    END IF;

    IF p_module_key IS NULL THEN
        RAISE EXCEPTION 'Module key is required'
            USING ERRCODE = '22004';
    END IF;

    IF p_required_level IS NULL THEN
        RAISE EXCEPTION 'Required permission level is required'
            USING ERRCODE = '22004';
    END IF;

    IF p_required_level NOT IN (
        'view'::public.admin_permission_level,
        'manage'::public.admin_permission_level
    ) THEN
        RAISE EXCEPTION 'Unsupported permission level: %', p_required_level
            USING ERRCODE = '22023';
    END IF;

    SELECT au.role, au.is_active
      INTO v_role, v_is_active
      FROM public.admin_users AS au
     WHERE au.id = p_actor_id
     FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Admin actor not found'
            USING ERRCODE = '42501';
    END IF;

    IF v_is_active IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Admin actor is inactive'
            USING ERRCODE = '42501';
    END IF;

    -- Owners have implicit access to all modules.
    IF v_role = 'owner'::public.admin_role THEN
        RETURN;
    END IF;

    IF v_role IS DISTINCT FROM 'staff'::public.admin_role THEN
        RAISE EXCEPTION 'Admin actor role is not permitted'
            USING ERRCODE = '42501';
    END IF;

    -- The unique constraint on (admin_user_id, module_key) guarantees
    -- at most one matching grant. Lock the exact row while checking it.
    SELECT aup.level
      INTO v_granted_level
      FROM public.admin_user_permissions AS aup
     WHERE aup.admin_user_id = p_actor_id
       AND aup.module_key = p_module_key
     FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Admin actor lacks required permission for module %', p_module_key
            USING ERRCODE = '42501';
    END IF;

    -- Manage satisfies both manage and view. View satisfies view only.
    IF p_required_level = 'manage'::public.admin_permission_level
       AND v_granted_level <> 'manage'::public.admin_permission_level THEN
        RAISE EXCEPTION 'Admin actor lacks required permission for module %', p_module_key
            USING ERRCODE = '42501';
    END IF;

    IF p_required_level = 'view'::public.admin_permission_level
       AND v_granted_level NOT IN (
            'view'::public.admin_permission_level,
            'manage'::public.admin_permission_level
       ) THEN
        RAISE EXCEPTION 'Admin actor lacks required permission for module %', p_module_key
            USING ERRCODE = '42501';
    END IF;
END;
$function$;

ALTER FUNCTION public._admin_assert_module_permission(
    uuid,
    public.admin_module,
    public.admin_permission_level
) OWNER TO postgres;

REVOKE ALL ON FUNCTION public._admin_assert_module_permission(
    uuid,
    public.admin_module,
    public.admin_permission_level
) FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
