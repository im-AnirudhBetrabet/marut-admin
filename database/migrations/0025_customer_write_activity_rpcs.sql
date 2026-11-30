-- MARUT Admin V2 — Customer Management
-- Migration 0025: Atomic customer create/update with activity timeline events
-- Dependencies: 0010, 0021, 0022, 0023
--
-- The Express API must call these RPCs instead of directly inserting/updating
-- public.customers. Each customer mutation and its activity event commit or
-- roll back together.

BEGIN;

CREATE OR REPLACE FUNCTION public.create_customer_with_activity(
    p_customer_data jsonb,
    p_created_by uuid
)
RETURNS public.customers
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
    v_customer public.customers%ROWTYPE;
    v_customer_type public.customer_type;
    v_allowed_keys text[];
BEGIN
    IF p_customer_data IS NULL OR jsonb_typeof(p_customer_data) <> 'object' THEN
        RAISE EXCEPTION 'CUSTOMER_DATA_OBJECT_REQUIRED' USING ERRCODE = '22023';
    END IF;
    IF p_created_by IS NULL THEN
        RAISE EXCEPTION 'CUSTOMER_ACTOR_REQUIRED' USING ERRCODE = '22023';
    END IF;

    PERFORM public._admin_assert_module_permission(
        p_created_by,
        'customers'::public.admin_module,
        'manage'::public.admin_permission_level
    );

    BEGIN
        v_customer_type := (p_customer_data ->> 'customer_type')::public.customer_type;
    EXCEPTION WHEN invalid_text_representation THEN
        RAISE EXCEPTION 'CUSTOMER_TYPE_INVALID' USING ERRCODE = '22023';
    END;

    IF v_customer_type IS NULL THEN
        RAISE EXCEPTION 'CUSTOMER_TYPE_INVALID' USING ERRCODE = '22023';
    END IF;

    IF v_customer_type = 'individual'::public.customer_type THEN
        v_allowed_keys := ARRAY['customer_type', 'first_name', 'middle_name', 'last_name'];
        IF EXISTS (
            SELECT 1 FROM jsonb_object_keys(p_customer_data) AS k(key)
            WHERE NOT (k.key = ANY(v_allowed_keys))
        ) THEN
            RAISE EXCEPTION 'CUSTOMER_FIELDS_INVALID_FOR_TYPE' USING ERRCODE = '22023';
        END IF;
        IF NULLIF(btrim(p_customer_data ->> 'first_name'), '') IS NULL
           OR NULLIF(btrim(p_customer_data ->> 'last_name'), '') IS NULL THEN
            RAISE EXCEPTION 'CUSTOMER_NAME_REQUIRED' USING ERRCODE = '22023';
        END IF;
        INSERT INTO public.customers (
            customer_type, first_name, middle_name, last_name, created_by, updated_by
        ) VALUES (
            v_customer_type,
            btrim(p_customer_data ->> 'first_name'),
            NULLIF(btrim(p_customer_data ->> 'middle_name'), ''),
            btrim(p_customer_data ->> 'last_name'),
            p_created_by,
            p_created_by
        ) RETURNING * INTO v_customer;
    ELSE
        v_allowed_keys := ARRAY['customer_type', 'business_name', 'legal_registered_name', 'business_classification_id'];
        IF EXISTS (
            SELECT 1 FROM jsonb_object_keys(p_customer_data) AS k(key)
            WHERE NOT (k.key = ANY(v_allowed_keys))
        ) THEN
            RAISE EXCEPTION 'CUSTOMER_FIELDS_INVALID_FOR_TYPE' USING ERRCODE = '22023';
        END IF;
        IF NULLIF(btrim(p_customer_data ->> 'business_name'), '') IS NULL THEN
            RAISE EXCEPTION 'CUSTOMER_NAME_REQUIRED' USING ERRCODE = '22023';
        END IF;
        DECLARE
            v_classification_id uuid;
        BEGIN
            BEGIN
                v_classification_id := NULLIF(btrim(p_customer_data ->> 'business_classification_id'), '')::uuid;
            EXCEPTION WHEN invalid_text_representation THEN
                RAISE EXCEPTION 'CUSTOMER_CLASSIFICATION_ID_INVALID' USING ERRCODE = '22023';
            END;

            INSERT INTO public.customers (
                customer_type, business_name, legal_registered_name,
                business_classification_id, created_by, updated_by
            ) VALUES (
                v_customer_type,
                btrim(p_customer_data ->> 'business_name'),
                NULLIF(btrim(p_customer_data ->> 'legal_registered_name'), ''),
                v_classification_id,
                p_created_by,
                p_created_by
            ) RETURNING * INTO v_customer;
        END;
    END IF;

    INSERT INTO public.customer_activity_log (
        customer_id, branch_id, activity_type, activity_action,
        entity_type, entity_id, description, metadata, actor_id, actor_type
    ) VALUES (
        v_customer.id, NULL, 'customer', 'created', 'customer', v_customer.id,
        'Customer created',
        jsonb_build_object('customer_code', v_customer.customer_code,
                           'customer_type', v_customer.customer_type::text),
        p_created_by, 'admin'::public.activity_actor_type
    );

    RETURN v_customer;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_customer_with_activity(
    p_customer_id uuid,
    p_changes jsonb,
    p_updated_by uuid
)
RETURNS public.customers
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
    v_before public.customers%ROWTYPE;
    v_after public.customers%ROWTYPE;
    v_allowed_keys text[];
    v_changed_fields text[] := ARRAY[]::text[];
BEGIN
    IF p_customer_id IS NULL THEN
        RAISE EXCEPTION 'CUSTOMER_ID_REQUIRED' USING ERRCODE = '22023';
    END IF;
    IF p_changes IS NULL OR jsonb_typeof(p_changes) <> 'object'
       OR p_changes = '{}'::jsonb THEN
        RAISE EXCEPTION 'CUSTOMER_CHANGES_REQUIRED' USING ERRCODE = '22023';
    END IF;
    IF p_updated_by IS NULL THEN
        RAISE EXCEPTION 'CUSTOMER_ACTOR_REQUIRED' USING ERRCODE = '22023';
    END IF;

    PERFORM public._admin_assert_module_permission(
        p_updated_by,
        'customers'::public.admin_module,
        'manage'::public.admin_permission_level
    );

    SELECT * INTO v_before
      FROM public.customers
     WHERE id = p_customer_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002';
    END IF;

    IF v_before.status = 'archived'::public.customer_status THEN
        RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514';
    END IF;

    IF v_before.customer_type = 'individual'::public.customer_type THEN
        v_allowed_keys := ARRAY['first_name', 'middle_name', 'last_name'];
        IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_changes) AS k(key)
                   WHERE NOT (k.key = ANY(v_allowed_keys))) THEN
            RAISE EXCEPTION 'CUSTOMER_FIELDS_INVALID_FOR_TYPE' USING ERRCODE = '22023';
        END IF;
        IF (p_changes ? 'first_name' AND NULLIF(btrim(p_changes ->> 'first_name'), '') IS NULL)
           OR (p_changes ? 'last_name' AND NULLIF(btrim(p_changes ->> 'last_name'), '') IS NULL) THEN
            RAISE EXCEPTION 'CUSTOMER_NAME_REQUIRED' USING ERRCODE = '22023';
        END IF;
        IF p_changes ? 'first_name' AND v_before.first_name IS DISTINCT FROM btrim(p_changes ->> 'first_name') THEN v_changed_fields := array_append(v_changed_fields, 'first_name'); END IF;
        IF p_changes ? 'middle_name' AND v_before.middle_name IS DISTINCT FROM NULLIF(btrim(p_changes ->> 'middle_name'), '') THEN v_changed_fields := array_append(v_changed_fields, 'middle_name'); END IF;
        IF p_changes ? 'last_name' AND v_before.last_name IS DISTINCT FROM btrim(p_changes ->> 'last_name') THEN v_changed_fields := array_append(v_changed_fields, 'last_name'); END IF;
        IF cardinality(v_changed_fields) > 0 THEN
            UPDATE public.customers
               SET first_name = CASE WHEN p_changes ? 'first_name' THEN btrim(p_changes ->> 'first_name') ELSE first_name END,
                   middle_name = CASE WHEN p_changes ? 'middle_name' THEN NULLIF(btrim(p_changes ->> 'middle_name'), '') ELSE middle_name END,
                   last_name = CASE WHEN p_changes ? 'last_name' THEN btrim(p_changes ->> 'last_name') ELSE last_name END,
                   updated_by = p_updated_by
             WHERE id = p_customer_id
             RETURNING * INTO v_after;
        ELSE
            v_after := v_before;
        END IF;
    ELSE
        v_allowed_keys := ARRAY['business_name', 'legal_registered_name'];
        IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_changes) AS k(key)
                   WHERE NOT (k.key = ANY(v_allowed_keys))) THEN
            RAISE EXCEPTION 'CUSTOMER_FIELDS_INVALID_FOR_TYPE' USING ERRCODE = '22023';
        END IF;
        IF p_changes ? 'business_name'
           AND NULLIF(btrim(p_changes ->> 'business_name'), '') IS NULL THEN
            RAISE EXCEPTION 'CUSTOMER_NAME_REQUIRED' USING ERRCODE = '22023';
        END IF;
        IF p_changes ? 'business_name' AND v_before.business_name IS DISTINCT FROM btrim(p_changes ->> 'business_name') THEN v_changed_fields := array_append(v_changed_fields, 'business_name'); END IF;
        IF p_changes ? 'legal_registered_name' AND v_before.legal_registered_name IS DISTINCT FROM NULLIF(btrim(p_changes ->> 'legal_registered_name'), '') THEN v_changed_fields := array_append(v_changed_fields, 'legal_registered_name'); END IF;
        IF cardinality(v_changed_fields) > 0 THEN
            UPDATE public.customers
               SET business_name = CASE WHEN p_changes ? 'business_name' THEN btrim(p_changes ->> 'business_name') ELSE business_name END,
                   legal_registered_name = CASE WHEN p_changes ? 'legal_registered_name' THEN NULLIF(btrim(p_changes ->> 'legal_registered_name'), '') ELSE legal_registered_name END,
                   updated_by = p_updated_by
             WHERE id = p_customer_id
             RETURNING * INTO v_after;
        ELSE
            v_after := v_before;
        END IF;
    END IF;

    IF cardinality(v_changed_fields) > 0 THEN
        INSERT INTO public.customer_activity_log (
            customer_id, branch_id, activity_type, activity_action,
            entity_type, entity_id, description, metadata, actor_id, actor_type
        ) VALUES (
            v_after.id, NULL, 'customer', 'updated', 'customer', v_after.id,
            'Customer profile updated',
            jsonb_build_object('changed_fields', to_jsonb(v_changed_fields)),
            p_updated_by, 'admin'::public.activity_actor_type
        );
    END IF;

    RETURN v_after;
END;
$function$;

ALTER FUNCTION public.create_customer_with_activity(jsonb, uuid) OWNER TO postgres;
ALTER FUNCTION public.update_customer_with_activity(uuid, jsonb, uuid) OWNER TO postgres;

COMMENT ON FUNCTION public.create_customer_with_activity(jsonb, uuid) IS
'Creates a customer and its immutable activity event atomically after customers.manage authorization.';
COMMENT ON FUNCTION public.update_customer_with_activity(uuid, jsonb, uuid) IS
'Updates an allowed customer profile and records an immutable activity event atomically when values change.';

REVOKE ALL ON FUNCTION public.create_customer_with_activity(jsonb, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.update_customer_with_activity(uuid, jsonb, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_customer_with_activity(jsonb, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_customer_with_activity(uuid, jsonb, uuid) TO service_role;

COMMIT;
