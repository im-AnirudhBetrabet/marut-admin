-- MARUT Admin V2 — Customer Management
-- Migration 0027: atomic contact/address mutations + activity timeline
-- Existing tables/indexes from 0014 are intentionally reused.
-- Apply only after reviewing against the live database migration ledger.

BEGIN;

CREATE OR REPLACE FUNCTION public.mutate_customer_contact_address(
  p_entity text,
  p_action text,
  p_owner_id uuid,
  p_record_id uuid,
  p_data jsonb,
  p_actor_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_table text;
  v_owner_column text;
  v_customer_id uuid;
  v_branch_id uuid;
  v_owner_status text;
  v_before jsonb;
  v_after jsonb;
  v_allowed text[];
  v_columns text;
  v_insert_values text;
  v_assignments text;
  v_sql text;
  v_changed text[] := ARRAY[]::text[];
  v_key text;
  v_description text;
BEGIN
  IF p_actor_id IS NULL OR p_owner_id IS NULL THEN
    RAISE EXCEPTION 'CONTACT_ADDRESS_REQUIRED_ARGUMENT_MISSING' USING ERRCODE = '22023';
  END IF;
  PERFORM public._admin_assert_module_permission(
    p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level
  );

  CASE p_entity
    WHEN 'customer_contact' THEN
      v_table := 'customer_contacts'; v_owner_column := 'customer_id';
      v_allowed := ARRAY['name','designation','phone','email','purpose','is_primary'];
    WHEN 'branch_contact' THEN
      v_table := 'branch_contacts'; v_owner_column := 'branch_id';
      v_allowed := ARRAY['name','designation','phone','email','purpose','is_primary'];
    WHEN 'customer_address' THEN
      v_table := 'customer_addresses'; v_owner_column := 'customer_id';
      v_allowed := ARRAY['address_label','address_line_1','address_line_2','area_locality','city','state','pin_code','country','landmark','instructions','is_default_billing','is_default_delivery'];
    WHEN 'branch_address' THEN
      v_table := 'branch_addresses'; v_owner_column := 'branch_id';
      v_allowed := ARRAY['address_label','address_line_1','address_line_2','area_locality','city','state','pin_code','country','landmark','instructions','is_default_billing','is_default_delivery'];
    ELSE RAISE EXCEPTION 'CONTACT_ADDRESS_ENTITY_INVALID' USING ERRCODE = '22023';
  END CASE;

  IF p_action NOT IN ('create','update','delete','restore') THEN
    RAISE EXCEPTION 'CONTACT_ADDRESS_ACTION_INVALID' USING ERRCODE = '22023';
  END IF;
  IF p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'CONTACT_ADDRESS_DATA_INVALID' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_data) AS k(key) WHERE NOT (k.key = ANY(v_allowed))) THEN
    RAISE EXCEPTION 'CONTACT_ADDRESS_FIELDS_INVALID' USING ERRCODE = '22023';
  END IF;
  IF p_action IN ('update','delete','restore') AND p_record_id IS NULL THEN
    RAISE EXCEPTION 'CONTACT_ADDRESS_RECORD_ID_REQUIRED' USING ERRCODE = '22023';
  END IF;
  IF p_action = 'create' AND p_record_id IS NOT NULL THEN
    RAISE EXCEPTION 'CONTACT_ADDRESS_RECORD_ID_NOT_ALLOWED' USING ERRCODE = '22023';
  END IF;
  IF p_action IN ('create','update') AND p_data = '{}'::jsonb THEN
    RAISE EXCEPTION 'CONTACT_ADDRESS_DATA_EMPTY' USING ERRCODE = '22023';
  END IF;

  -- Resolve ownership and enforce archived-parent/branch read-only behaviour.
  IF v_owner_column = 'customer_id' THEN
    SELECT id, status::text INTO v_customer_id, v_owner_status
      FROM public.customers WHERE id = p_owner_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
    IF v_owner_status = 'archived' THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  ELSE
    SELECT b.id, b.customer_id, b.status::text, c.status::text
      INTO v_branch_id, v_customer_id, v_owner_status, v_key
      FROM public.customer_branches b JOIN public.customers c ON c.id = b.customer_id
     WHERE b.id = p_owner_id FOR UPDATE OF b, c;
    IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
    IF v_owner_status = 'archived' THEN RAISE EXCEPTION 'BRANCH_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
    IF v_key = 'archived' THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  END IF;

  IF p_action = 'create' THEN
    -- Insert only supplied keys so PostgreSQL column defaults remain effective
    -- (e.g. purpose='general', is_primary=false, default flags=false).
    SELECT string_agg(format('%I', key), ',' ORDER BY key),
           string_agg(format('(jsonb_populate_record(NULL::public.%I,$3)).%I', v_table, key), ',' ORDER BY key)
      INTO v_columns, v_insert_values
      FROM jsonb_object_keys(p_data) AS supplied(key);
    IF v_columns IS NULL THEN
      RAISE EXCEPTION 'CONTACT_ADDRESS_DATA_EMPTY' USING ERRCODE = '22023';
    END IF;
    v_sql := format(
      'INSERT INTO public.%I AS t (%I,%s,created_by,updated_by) SELECT $1,%s,$2,$2 RETURNING to_jsonb(t)',
      v_table, v_owner_column, v_columns, v_insert_values
    );
    EXECUTE v_sql INTO v_after USING p_owner_id, p_actor_id, p_data;
    v_description := replace(p_entity, '_', ' ') || ' created';
  ELSE
    v_sql := format('SELECT to_jsonb(t) FROM public.%I t WHERE t.id=$1 AND t.%I=$2 FOR UPDATE', v_table, v_owner_column);
    EXECUTE v_sql INTO v_before USING p_record_id, p_owner_id;
    IF v_before IS NULL THEN RAISE EXCEPTION 'CONTACT_ADDRESS_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;

    IF p_action = 'delete' THEN
      IF v_before->>'deleted_at' IS NOT NULL THEN v_after := v_before;
      ELSE
        v_sql := format('UPDATE public.%I AS t SET deleted_at=now(), deleted_by=$1, updated_by=$1 WHERE id=$2 AND %I=$3 RETURNING to_jsonb(t)', v_table, v_owner_column);
        EXECUTE v_sql INTO v_after USING p_actor_id, p_record_id, p_owner_id;
      END IF;
      v_description := replace(p_entity, '_', ' ') || ' deleted';
    ELSIF p_action = 'restore' THEN
      IF v_before->>'deleted_at' IS NULL THEN v_after := v_before;
      ELSE
        v_sql := format('UPDATE public.%I AS t SET deleted_at=NULL, deleted_by=NULL, updated_by=$1 WHERE id=$2 AND %I=$3 RETURNING to_jsonb(t)', v_table, v_owner_column);
        EXECUTE v_sql INTO v_after USING p_actor_id, p_record_id, p_owner_id;
      END IF;
      v_description := replace(p_entity, '_', ' ') || ' restored';
    ELSE
      IF v_before->>'deleted_at' IS NOT NULL THEN RAISE EXCEPTION 'CONTACT_ADDRESS_DELETED_READ_ONLY' USING ERRCODE = '23514'; END IF;
      FOREACH v_key IN ARRAY v_allowed LOOP
        IF p_data ? v_key AND (v_before->v_key) IS DISTINCT FROM (p_data->v_key) THEN
          v_changed := array_append(v_changed, v_key);
        END IF;
      END LOOP;
      IF cardinality(v_changed) = 0 THEN RETURN v_before; END IF;
      SELECT string_agg(format('%I = (jsonb_populate_record(NULL::public.%I,$1)).%I', a, v_table, a), ',')
        INTO v_assignments FROM unnest(v_changed) a;
      v_sql := format('UPDATE public.%I AS t SET %s, updated_by=$2 WHERE id=$3 AND %I=$4 RETURNING to_jsonb(t)', v_table, v_assignments, v_owner_column);
      EXECUTE v_sql INTO v_after USING p_data, p_actor_id, p_record_id, p_owner_id;
      v_description := replace(p_entity, '_', ' ') || ' updated';
    END IF;
  END IF;

  -- Activity contains field names only; contact/address PII is never copied.
  IF p_action = 'update' THEN
    v_changed := COALESCE(v_changed, ARRAY[]::text[]);
  ELSIF p_action = 'create' THEN
    SELECT array_agg(k) INTO v_changed FROM jsonb_object_keys(p_data) k;
  ELSE
    v_changed := ARRAY[p_action];
  END IF;

  IF v_after IS DISTINCT FROM v_before OR p_action = 'create' THEN
    INSERT INTO public.customer_activity_log (
      customer_id, branch_id, activity_type, activity_action, entity_type,
      entity_id, description, metadata, actor_id, actor_type
    ) VALUES (
      v_customer_id, v_branch_id,
      CASE WHEN v_branch_id IS NULL THEN 'customer' ELSE 'branch' END,
      p_action, p_entity,
      (v_after->>'id')::uuid, v_description,
      jsonb_build_object('changed_fields', to_jsonb(v_changed)),
      p_actor_id, 'admin'::public.activity_actor_type
    );
  END IF;
  RETURN v_after;
END;
$function$;

ALTER FUNCTION public.mutate_customer_contact_address(text,text,uuid,uuid,jsonb,uuid) OWNER TO postgres;
COMMENT ON FUNCTION public.mutate_customer_contact_address(text,text,uuid,uuid,jsonb,uuid) IS
'Atomically creates, updates, soft-deletes and restores customer/branch contacts and addresses with permission, ownership and activity checks.';
REVOKE ALL ON FUNCTION public.mutate_customer_contact_address(text,text,uuid,uuid,jsonb,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.mutate_customer_contact_address(text,text,uuid,uuid,jsonb,uuid) TO service_role;

COMMIT;
