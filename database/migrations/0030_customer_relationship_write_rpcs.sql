-- MARUT Admin V2 — Customer Management
-- Migration 0030: Customer relationship mutation RPCs + atomic activity events.
-- Depends on migrations 0018, 0021, 0022, 0024 and 0029.
-- Execute once, after confirming migrations 0001–0029 are applied.
-- This migration does not recreate or alter the relationship schema/cycle guard.

BEGIN;

CREATE OR REPLACE FUNCTION public.create_customer_relationship_with_activity(
  p_customer_id UUID,
  p_related_customer_id UUID,
  p_relationship_type_id UUID,
  p_current_customer_role TEXT,
  p_actor_id UUID
)
RETURNS public.customer_relationships
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_type public.customer_relationship_types%ROWTYPE;
  v_relationship public.customer_relationships%ROWTYPE;
  v_customer_name TEXT;
  v_related_name TEXT;
  v_customer_1 UUID;
  v_customer_2 UUID;
  v_description_1 TEXT;
  v_description_2 TEXT;
  v_customer_status TEXT;
  v_related_status TEXT;
BEGIN
  IF p_customer_id IS NULL OR p_related_customer_id IS NULL
     OR p_relationship_type_id IS NULL OR p_actor_id IS NULL THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_ARGUMENT_REQUIRED' USING ERRCODE = '22023';
  END IF;
  IF p_customer_id = p_related_customer_id THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_CANNOT_SELF_LINK' USING ERRCODE = '23514';
  END IF;

  PERFORM public._admin_assert_module_permission(
    p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level
  );
  PERFORM public._admin_assert_granular_permission(
    p_actor_id, 'customers.relationships.manage'
  );

  SELECT * INTO v_type
  FROM public.customer_relationship_types
  WHERE id = p_relationship_type_id
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_TYPE_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;
  IF v_type.is_active IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_TYPE_MUST_BE_ACTIVE' USING ERRCODE = '23514';
  END IF;

  -- Lock both participants in canonical UUID order to avoid opposite-direction deadlocks.
  PERFORM c.id
  FROM public.customers AS c
  WHERE c.id IN (p_customer_id, p_related_customer_id)
  ORDER BY c.id
  FOR KEY SHARE;

  SELECT status::text INTO v_customer_status
  FROM public.customers WHERE id = p_customer_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;
  SELECT status::text INTO v_related_status
  FROM public.customers WHERE id = p_related_customer_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'RELATED_CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;
  IF v_customer_status = 'archived' OR v_related_status = 'archived' THEN
    RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514';
  END IF;

  IF v_type.is_directional THEN
    IF p_current_customer_role IS NULL OR p_current_customer_role NOT IN ('parent', 'subsidiary') THEN
      RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_DIRECTION_REQUIRED' USING ERRCODE = '22023';
    END IF;
    IF v_type.relationship_code <> 'parent_subsidiary' THEN
      RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_DIRECTION_UNSUPPORTED' USING ERRCODE = '22023';
    END IF;
    IF p_current_customer_role = 'parent' THEN
      v_customer_1 := p_customer_id;
      v_customer_2 := p_related_customer_id;
    ELSE
      v_customer_1 := p_related_customer_id;
      v_customer_2 := p_customer_id;
    END IF;
  ELSE
    IF p_current_customer_role IS NOT NULL THEN
      RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_DIRECTION_NOT_ALLOWED' USING ERRCODE = '22023';
    END IF;
    v_customer_1 := LEAST(p_customer_id, p_related_customer_id);
    v_customer_2 := GREATEST(p_customer_id, p_related_customer_id);
  END IF;

  SELECT CASE
    WHEN customer_type = 'individual'::public.customer_type
      THEN concat_ws(' ', first_name, middle_name, last_name)
    ELSE business_name
  END
  INTO v_customer_name
  FROM public.customers WHERE id = p_customer_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  SELECT CASE
    WHEN customer_type = 'individual'::public.customer_type
      THEN concat_ws(' ', first_name, middle_name, last_name)
    ELSE business_name
  END
  INTO v_related_name
  FROM public.customers WHERE id = p_related_customer_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'RELATED_CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.customer_relationships (
    relationship_type_id, customer_id_1, customer_id_2, created_by
  ) VALUES (
    p_relationship_type_id, v_customer_1, v_customer_2, p_actor_id
  ) RETURNING * INTO v_relationship;

  v_description_1 := CASE
    WHEN v_type.is_directional AND p_current_customer_role = 'subsidiary'
      THEN v_related_name || ' is now the parent company of ' || v_customer_name
    WHEN v_type.is_directional
      THEN v_customer_name || ' is now the parent company of ' || v_related_name
    ELSE 'Relationship added with ' || v_related_name || ' (' || v_type.name || ')'
  END;
  v_description_2 := CASE
    WHEN v_type.is_directional AND p_current_customer_role = 'subsidiary'
      THEN v_customer_name || ' is now linked as a subsidiary of ' || v_related_name
    WHEN v_type.is_directional
      THEN v_related_name || ' is now linked as a subsidiary of ' || v_customer_name
    ELSE 'Relationship added with ' || v_customer_name || ' (' || v_type.name || ')'
  END;

  INSERT INTO public.customer_activity_log (
    customer_id, activity_type, activity_action, entity_type, entity_id,
    description, metadata, actor_id, actor_type
  ) VALUES
  (
    p_customer_id, 'relationship', 'created', 'customer_relationship', v_relationship.id,
    v_description_1,
    jsonb_build_object('relationship_id', v_relationship.id,
      'relationship_type_id', v_type.id, 'relationship_code', v_type.relationship_code,
      'related_customer_id', p_related_customer_id, 'related_customer_name', v_related_name,
      'customer_id_1', v_customer_1, 'customer_id_2', v_customer_2),
    p_actor_id, 'admin'::public.activity_actor_type
  ),
  (
    p_related_customer_id, 'relationship', 'created', 'customer_relationship', v_relationship.id,
    v_description_2,
    jsonb_build_object('relationship_id', v_relationship.id,
      'relationship_type_id', v_type.id, 'relationship_code', v_type.relationship_code,
      'related_customer_id', p_customer_id, 'related_customer_name', v_customer_name,
      'customer_id_1', v_customer_1, 'customer_id_2', v_customer_2),
    p_actor_id, 'admin'::public.activity_actor_type
  );

  RETURN v_relationship;
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_customer_relationship_with_activity(
  p_customer_id UUID,
  p_relationship_id UUID,
  p_actor_id UUID
)
RETURNS public.customer_relationships
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_relationship public.customer_relationships%ROWTYPE;
  v_type public.customer_relationship_types%ROWTYPE;
  v_other_customer_id UUID;
  v_customer_name TEXT;
  v_other_name TEXT;
  v_customer_status TEXT;
  v_other_status TEXT;
  v_first_customer_id UUID;
  v_second_customer_id UUID;
BEGIN
  IF p_customer_id IS NULL OR p_relationship_id IS NULL OR p_actor_id IS NULL THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_ARGUMENT_REQUIRED' USING ERRCODE = '22023';
  END IF;

  PERFORM public._admin_assert_module_permission(
    p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level
  );
  PERFORM public._admin_assert_granular_permission(
    p_actor_id, 'customers.relationships.manage'
  );

  -- Read the pair first, then lock both customer rows in canonical UUID order.
  SELECT * INTO v_relationship
  FROM public.customer_relationships
  WHERE id = p_relationship_id
    AND (customer_id_1 = p_customer_id OR customer_id_2 = p_customer_id);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  v_other_customer_id := CASE
    WHEN v_relationship.customer_id_1 = p_customer_id THEN v_relationship.customer_id_2
    ELSE v_relationship.customer_id_1
  END;
  v_first_customer_id := LEAST(p_customer_id, v_other_customer_id);
  v_second_customer_id := GREATEST(p_customer_id, v_other_customer_id);

  PERFORM c.id
  FROM public.customers AS c
  WHERE c.id IN (v_first_customer_id, v_second_customer_id)
  ORDER BY c.id
  FOR KEY SHARE;

  SELECT status::text INTO v_customer_status
  FROM public.customers WHERE id = p_customer_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;
  SELECT status::text INTO v_other_status
  FROM public.customers WHERE id = v_other_customer_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'RELATED_CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;
  IF v_customer_status = 'archived' OR v_other_status = 'archived' THEN
    RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514';
  END IF;

  -- Re-read and lock the relationship after participant locks; it may have changed meanwhile.
  SELECT * INTO v_relationship
  FROM public.customer_relationships
  WHERE id = p_relationship_id
    AND (customer_id_1 = p_customer_id OR customer_id_2 = p_customer_id)
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;
  IF v_relationship.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'CUSTOMER_RELATIONSHIP_ALREADY_DELETED' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_type FROM public.customer_relationship_types
  WHERE id = v_relationship.relationship_type_id;

  SELECT CASE
    WHEN customer_type = 'individual'::public.customer_type
      THEN concat_ws(' ', first_name, middle_name, last_name)
    ELSE business_name
  END INTO v_customer_name
  FROM public.customers WHERE id = p_customer_id;
  SELECT CASE
    WHEN customer_type = 'individual'::public.customer_type
      THEN concat_ws(' ', first_name, middle_name, last_name)
    ELSE business_name
  END INTO v_other_name
  FROM public.customers WHERE id = v_other_customer_id;

  UPDATE public.customer_relationships
  SET deleted_at = NOW(), deleted_by = p_actor_id
  WHERE id = p_relationship_id
  RETURNING * INTO v_relationship;

  INSERT INTO public.customer_activity_log (
    customer_id, activity_type, activity_action, entity_type, entity_id,
    description, metadata, actor_id, actor_type
  ) VALUES
  (
    p_customer_id, 'relationship', 'deleted', 'customer_relationship', v_relationship.id,
    'Relationship with ' || v_other_name || ' removed',
    jsonb_build_object('relationship_id', v_relationship.id,
      'relationship_type_id', v_type.id, 'relationship_code', v_type.relationship_code,
      'related_customer_id', v_other_customer_id, 'related_customer_name', v_other_name),
    p_actor_id, 'admin'::public.activity_actor_type
  ),
  (
    v_other_customer_id, 'relationship', 'deleted', 'customer_relationship', v_relationship.id,
    'Relationship with ' || v_customer_name || ' removed',
    jsonb_build_object('relationship_id', v_relationship.id,
      'relationship_type_id', v_type.id, 'relationship_code', v_type.relationship_code,
      'related_customer_id', p_customer_id, 'related_customer_name', v_customer_name),
    p_actor_id, 'admin'::public.activity_actor_type
  );

  RETURN v_relationship;
END;
$function$;

ALTER FUNCTION public.create_customer_relationship_with_activity(uuid, uuid, uuid, text, uuid) OWNER TO postgres;
ALTER FUNCTION public.delete_customer_relationship_with_activity(uuid, uuid, uuid) OWNER TO postgres;

COMMENT ON FUNCTION public.create_customer_relationship_with_activity(uuid, uuid, uuid, text, uuid) IS
'Creates a customer relationship and appends an activity event to both customer timelines atomically. Enforces customers.manage and customers.relationships.manage.';
COMMENT ON FUNCTION public.delete_customer_relationship_with_activity(uuid, uuid, uuid) IS
'Soft-deletes a customer relationship and appends an activity event to both customer timelines atomically. Enforces customers.manage and customers.relationships.manage.';

REVOKE ALL ON FUNCTION public.create_customer_relationship_with_activity(uuid, uuid, uuid, text, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.delete_customer_relationship_with_activity(uuid, uuid, uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_customer_relationship_with_activity(uuid, uuid, uuid, text, uuid)
  TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_customer_relationship_with_activity(uuid, uuid, uuid)
  TO service_role;

COMMIT;
