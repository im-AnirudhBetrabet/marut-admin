-- MARUT Admin V2 — Customer Management
-- Migration 0028: controlled billing-profile and billing-configuration RPCs.
-- Uses the tables/enums from 0015 and the lock-order correction from 0016.
-- No tables, enums, or snapshot/order records are created by this migration.

BEGIN;

CREATE OR REPLACE FUNCTION public.mutate_billing_profile(
  p_owner_type text,
  p_owner_id uuid,
  p_action text,
  p_profile_id uuid,
  p_data jsonb,
  p_actor_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
  v_table text;
  v_owner_col text;
  v_customer_id uuid;
  v_branch_id uuid;
  v_status public.customer_status;
  v_profile jsonb;
  v_before jsonb;
  v_changed text[];
  v_sql text;
BEGIN
  IF p_owner_type NOT IN ('customer','branch') OR p_action NOT IN ('create','update','set_status')
     OR p_owner_id IS NULL OR p_actor_id IS NULL OR p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'BILLING_PROFILE_ARGUMENT_INVALID' USING ERRCODE='22023';
  END IF;
  PERFORM public._admin_assert_module_permission(p_actor_id, 'customers', 'manage');

  IF p_owner_type = 'customer' THEN
    SELECT id, status INTO v_customer_id, v_status FROM public.customers WHERE id=p_owner_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE='P0002'; END IF;
    IF v_status='archived' THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
    v_table := 'customer_billing_profiles'; v_owner_col := 'customer_id';
  ELSE
    -- Global lock order: parent customer first, then branch. This matches
    -- set_branch_billing_configuration and avoids branch/customer deadlocks.
    SELECT customer_id INTO v_customer_id
    FROM public.customer_branches WHERE id=p_owner_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE='P0002'; END IF;
    SELECT status INTO v_status FROM public.customers WHERE id=v_customer_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE='P0002'; END IF;
    IF v_status='archived' THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
    SELECT id, customer_id, status INTO v_branch_id, v_customer_id, v_status
    FROM public.customer_branches WHERE id=p_owner_id AND customer_id=v_customer_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE='P0002'; END IF;
    IF v_status='archived' THEN RAISE EXCEPTION 'BRANCH_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
    v_table := 'branch_billing_profiles'; v_owner_col := 'branch_id';
  END IF;

  IF p_action='create' THEN
    IF p_profile_id IS NOT NULL THEN RAISE EXCEPTION 'BILLING_PROFILE_ID_NOT_ALLOWED' USING ERRCODE='22023'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_data) k WHERE k NOT IN (
      'billing_name','legal_registered_name','gstin','pan','gst_registration_type','address_line_1','address_line_2','area_locality','city','state','pin_code','country','contact_name','contact_phone','contact_email')) THEN
      RAISE EXCEPTION 'BILLING_PROFILE_FIELDS_INVALID' USING ERRCODE='22023';
    END IF;
    v_sql := format('INSERT INTO public.%I AS t (%I,billing_name,legal_registered_name,gstin,pan,gst_registration_type,address_line_1,address_line_2,area_locality,city,state,pin_code,country,contact_name,contact_phone,contact_email,created_by,updated_by) '
      || 'SELECT $1,r.billing_name,r.legal_registered_name,r.gstin,r.pan,r.gst_registration_type,r.address_line_1,r.address_line_2,r.area_locality,r.city,r.state,r.pin_code,r.country,r.contact_name,r.contact_phone,r.contact_email,$3,$3 '
      || 'FROM jsonb_populate_record(NULL::public.%I,$2) r RETURNING to_jsonb(t)', v_table,v_owner_col,v_table);
    EXECUTE v_sql INTO v_profile USING p_owner_id,p_data,p_actor_id;
    v_changed := ARRAY['billing_name','legal_registered_name','gstin','pan','gst_registration_type','address_line_1','address_line_2','area_locality','city','state','pin_code','country','contact_name','contact_phone','contact_email'];
  ELSIF p_action='update' THEN
    IF p_profile_id IS NULL OR p_data='{}'::jsonb THEN RAISE EXCEPTION 'BILLING_PROFILE_ARGUMENT_INVALID' USING ERRCODE='22023'; END IF;
    IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_data) k WHERE k NOT IN (
      'billing_name','legal_registered_name','gstin','pan','gst_registration_type','address_line_1','address_line_2','area_locality','city','state','pin_code','country','contact_name','contact_phone','contact_email')) THEN
      RAISE EXCEPTION 'BILLING_PROFILE_FIELDS_INVALID' USING ERRCODE='22023';
    END IF;
    v_changed := ARRAY(SELECT jsonb_object_keys(p_data));
    v_sql := format('SELECT to_jsonb(t) FROM public.%I t WHERE t.id=$1 AND t.%I=$2 FOR UPDATE',v_table,v_owner_col);
    EXECUTE v_sql INTO v_before USING p_profile_id,p_owner_id;
    IF v_before IS NULL THEN RAISE EXCEPTION 'BILLING_PROFILE_NOT_FOUND' USING ERRCODE='P0002'; END IF;
    v_sql := format('UPDATE public.%I t SET billing_name=COALESCE(r.billing_name,t.billing_name), legal_registered_name=CASE WHEN $2 ? ''legal_registered_name'' THEN r.legal_registered_name ELSE t.legal_registered_name END, gstin=CASE WHEN $2 ? ''gstin'' THEN r.gstin ELSE t.gstin END, pan=CASE WHEN $2 ? ''pan'' THEN r.pan ELSE t.pan END, gst_registration_type=CASE WHEN $2 ? ''gst_registration_type'' THEN r.gst_registration_type ELSE t.gst_registration_type END, address_line_1=COALESCE(r.address_line_1,t.address_line_1), address_line_2=CASE WHEN $2 ? ''address_line_2'' THEN r.address_line_2 ELSE t.address_line_2 END, area_locality=CASE WHEN $2 ? ''area_locality'' THEN r.area_locality ELSE t.area_locality END, city=COALESCE(r.city,t.city), state=COALESCE(r.state,t.state), pin_code=COALESCE(r.pin_code,t.pin_code), country=COALESCE(r.country,t.country), contact_name=CASE WHEN $2 ? ''contact_name'' THEN r.contact_name ELSE t.contact_name END, contact_phone=CASE WHEN $2 ? ''contact_phone'' THEN r.contact_phone ELSE t.contact_phone END, contact_email=CASE WHEN $2 ? ''contact_email'' THEN r.contact_email ELSE t.contact_email END, updated_by=$4 FROM jsonb_populate_record(NULL::public.%I,$2) r WHERE t.id=$3 AND t.%I=$1 RETURNING to_jsonb(t)',v_table,v_table,v_owner_col);
    EXECUTE v_sql INTO v_profile USING p_owner_id,p_data,p_profile_id,p_actor_id;
    IF v_profile IS NULL THEN RAISE EXCEPTION 'BILLING_PROFILE_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  ELSE
    IF p_profile_id IS NULL OR (p_data->>'status') NOT IN ('active','inactive') OR (SELECT count(*) FROM jsonb_object_keys(p_data)) <> 1 THEN
      RAISE EXCEPTION 'BILLING_PROFILE_STATUS_INVALID' USING ERRCODE='22023';
    END IF;
    v_sql := format('SELECT to_jsonb(t) FROM public.%I t WHERE t.id=$1 AND t.%I=$2 FOR UPDATE',v_table,v_owner_col);
    EXECUTE v_sql INTO v_before USING p_profile_id,p_owner_id;
    IF v_before IS NULL THEN RAISE EXCEPTION 'BILLING_PROFILE_NOT_FOUND' USING ERRCODE='P0002'; END IF;
    v_sql := format('UPDATE public.%I AS t SET status=$3::public.billing_profile_status, updated_by=$4 WHERE t.id=$2 AND t.%I=$1 RETURNING to_jsonb(t)',v_table,v_owner_col);
    EXECUTE v_sql INTO v_profile USING p_owner_id,p_profile_id,p_data->>'status',p_actor_id;
    IF v_profile IS NULL THEN RAISE EXCEPTION 'BILLING_PROFILE_NOT_FOUND' USING ERRCODE='P0002'; END IF;
    v_changed := ARRAY['status'];
  END IF;

  IF p_action='create' OR (v_profile - 'updated_at' - 'updated_by') IS DISTINCT FROM (v_before - 'updated_at' - 'updated_by') THEN
    INSERT INTO public.customer_activity_log(customer_id,branch_id,activity_type,activity_action,entity_type,entity_id,description,metadata,actor_id,actor_type)
    VALUES(v_customer_id,v_branch_id,CASE WHEN p_owner_type='branch' THEN 'branch' ELSE 'customer' END,
      CASE p_action WHEN 'create' THEN 'billing_profile_created' WHEN 'update' THEN 'billing_profile_updated' ELSE 'billing_profile_status_changed' END,
      'billing_profile',(v_profile->>'id')::uuid,'Billing profile '||p_action,
      jsonb_build_object('changed_fields',to_jsonb(v_changed),'status',v_profile->>'status'),p_actor_id,'admin');
  END IF;
  RETURN v_profile;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_customer_billing_configuration(
  p_customer_id uuid, p_default_profile_id uuid, p_reason text, p_actor_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE v_old uuid; v_status public.customer_status; v_result jsonb;
BEGIN
  PERFORM public._admin_assert_module_permission(p_actor_id,'customers','manage');
  IF p_reason IS NULL OR length(btrim(p_reason))=0 THEN RAISE EXCEPTION 'BILLING_CONFIGURATION_REASON_REQUIRED' USING ERRCODE='22023'; END IF;
  SELECT status INTO v_status FROM public.customers WHERE id=p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  IF v_status='archived' THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
  IF p_default_profile_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.customer_billing_profiles WHERE id=p_default_profile_id AND customer_id=p_customer_id AND status='active' FOR UPDATE) THEN
    RAISE EXCEPTION 'CUSTOMER_BILLING_PROFILE_MUST_BE_ACTIVE' USING ERRCODE='23514';
  END IF;
  SELECT default_billing_profile_id INTO v_old FROM public.customer_billing_configuration WHERE customer_id=p_customer_id FOR UPDATE;
  IF v_old IS DISTINCT FROM p_default_profile_id THEN
    INSERT INTO public.customer_billing_configuration(customer_id,default_billing_profile_id,created_by,updated_by)
    VALUES(p_customer_id,p_default_profile_id,p_actor_id,p_actor_id)
    ON CONFLICT(customer_id) DO UPDATE SET default_billing_profile_id=EXCLUDED.default_billing_profile_id,updated_by=EXCLUDED.updated_by;
    INSERT INTO public.customer_activity_log(customer_id,activity_type,activity_action,entity_type,entity_id,description,metadata,actor_id,actor_type)
    VALUES(p_customer_id,'customer','billing_default_changed','billing_configuration',p_customer_id,'Customer default billing profile changed',jsonb_build_object('changed_fields',jsonb_build_array('default_billing_profile_id'),'reason',btrim(p_reason)),p_actor_id,'admin');
  END IF;
  SELECT jsonb_build_object('customer_id',customer_id,'default_billing_profile_id',default_billing_profile_id) INTO v_result FROM public.customer_billing_configuration WHERE customer_id=p_customer_id;
  RETURN COALESCE(v_result,jsonb_build_object('customer_id',p_customer_id,'default_billing_profile_id',NULL));
END; $$;

CREATE OR REPLACE FUNCTION public.set_branch_billing_configuration(
  p_customer_id uuid, p_branch_id uuid, p_billing_mode text, p_default_profile_id uuid, p_reason text, p_actor_id uuid
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE v_customer_status public.customer_status; v_branch_status public.customer_status; v_old_mode public.branch_billing_mode; v_old_profile uuid; v_result jsonb;
BEGIN
  PERFORM public._admin_assert_module_permission(p_actor_id,'customers','manage');
  IF p_reason IS NULL OR length(btrim(p_reason))=0 THEN RAISE EXCEPTION 'BILLING_CONFIGURATION_REASON_REQUIRED' USING ERRCODE='22023'; END IF;
  IF p_billing_mode NOT IN ('inherit_parent','independent') OR (p_billing_mode='inherit_parent' AND p_default_profile_id IS NOT NULL) OR (p_billing_mode='independent' AND p_default_profile_id IS NULL) THEN
    RAISE EXCEPTION 'BRANCH_BILLING_CONFIGURATION_INVALID' USING ERRCODE='22023';
  END IF;
  SELECT status INTO v_customer_status FROM public.customers WHERE id=p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  IF v_customer_status='archived' THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
  SELECT status INTO v_branch_status FROM public.customer_branches WHERE id=p_branch_id AND customer_id=p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  IF v_branch_status='archived' THEN RAISE EXCEPTION 'BRANCH_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
  IF p_billing_mode='independent' AND NOT EXISTS(SELECT 1 FROM public.branch_billing_profiles WHERE id=p_default_profile_id AND branch_id=p_branch_id AND status='active' FOR UPDATE) THEN
    RAISE EXCEPTION 'BRANCH_BILLING_PROFILE_MUST_BE_ACTIVE' USING ERRCODE='23514';
  END IF;
  SELECT billing_mode,default_billing_profile_id INTO v_old_mode,v_old_profile FROM public.branch_billing_configuration WHERE branch_id=p_branch_id FOR UPDATE;
  IF v_old_mode IS DISTINCT FROM p_billing_mode::public.branch_billing_mode OR v_old_profile IS DISTINCT FROM p_default_profile_id THEN
    INSERT INTO public.branch_billing_configuration(branch_id,billing_mode,default_billing_profile_id,created_by,updated_by)
    VALUES(p_branch_id,p_billing_mode::public.branch_billing_mode,p_default_profile_id,p_actor_id,p_actor_id)
    ON CONFLICT(branch_id) DO UPDATE SET billing_mode=EXCLUDED.billing_mode,default_billing_profile_id=EXCLUDED.default_billing_profile_id,updated_by=EXCLUDED.updated_by;
    INSERT INTO public.customer_activity_log(customer_id,branch_id,activity_type,activity_action,entity_type,entity_id,description,metadata,actor_id,actor_type)
    VALUES(p_customer_id,p_branch_id,'branch','billing_configuration_changed','billing_configuration',p_branch_id,'Branch billing configuration changed',jsonb_build_object('changed_fields',jsonb_build_array('billing_mode','default_billing_profile_id'),'reason',btrim(p_reason)),p_actor_id,'admin');
  END IF;
  SELECT jsonb_build_object('branch_id',branch_id,'billing_mode',billing_mode,'default_billing_profile_id',default_billing_profile_id) INTO v_result FROM public.branch_billing_configuration WHERE branch_id=p_branch_id;
  RETURN COALESCE(v_result,jsonb_build_object('branch_id',p_branch_id,'billing_mode','inherit_parent','default_billing_profile_id',NULL));
END; $$;

ALTER FUNCTION public.mutate_billing_profile(text,uuid,text,uuid,jsonb,uuid) OWNER TO postgres;
ALTER FUNCTION public.set_customer_billing_configuration(uuid,uuid,text,uuid) OWNER TO postgres;
ALTER FUNCTION public.set_branch_billing_configuration(uuid,uuid,text,uuid,text,uuid) OWNER TO postgres;

REVOKE ALL ON FUNCTION public.mutate_billing_profile(text,uuid,text,uuid,jsonb,uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.set_customer_billing_configuration(uuid,uuid,text,uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.set_branch_billing_configuration(uuid,uuid,text,uuid,text,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.mutate_billing_profile(text,uuid,text,uuid,jsonb,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.set_customer_billing_configuration(uuid,uuid,text,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.set_branch_billing_configuration(uuid,uuid,text,uuid,text,uuid) TO service_role;

COMMIT;
