-- MARUT Admin V2 — Increment 5B: Payment Terms & Credit Limits
-- Depends on migrations 0001–0028. Does not recreate or rewrite migration 0017.
-- Adds retained branch payment-term values, append-only commercial history,
-- granular permission storage/checking, and transactional write RPCs.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Granular permission storage (approved registry; independent of module grants)
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.admin_user_granular_permissions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_user_id UUID NOT NULL REFERENCES public.admin_users(id) ON DELETE CASCADE,
  permission_key TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL REFERENCES public.admin_users(id) ON DELETE SET NULL,
  CONSTRAINT admin_user_granular_permissions_key_chk CHECK (
    permission_key IN (
      'customers.credit_limits.manage',
      'customers.classifications.manage',
      'customers.relationships.manage'
    )
  ),
  CONSTRAINT admin_user_granular_permissions_owner_key UNIQUE (admin_user_id, permission_key)
);

CREATE TABLE IF NOT EXISTS public.admin_invitation_granular_permissions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invitation_id UUID NOT NULL REFERENCES public.admin_invitations(id) ON DELETE CASCADE,
  permission_key TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL REFERENCES public.admin_users(id) ON DELETE SET NULL,
  CONSTRAINT admin_invitation_granular_permissions_key_chk CHECK (
    permission_key IN (
      'customers.credit_limits.manage',
      'customers.classifications.manage',
      'customers.relationships.manage'
    )
  ),
  CONSTRAINT admin_invitation_granular_permissions_owner_key UNIQUE (invitation_id, permission_key)
);

ALTER TABLE public.admin_user_granular_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.admin_invitation_granular_permissions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.admin_user_granular_permissions,
  public.admin_invitation_granular_permissions FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, DELETE, REFERENCES, TRIGGER ON TABLE
  public.admin_user_granular_permissions,
  public.admin_invitation_granular_permissions TO service_role;

CREATE OR REPLACE FUNCTION public._admin_assert_granular_permission(
  p_actor_id UUID,
  p_permission_key TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_role public.admin_role;
  v_active BOOLEAN;
BEGIN
  IF p_actor_id IS NULL OR p_permission_key IS NULL THEN
    RAISE EXCEPTION 'GRANULAR_PERMISSION_ARGUMENT_REQUIRED' USING ERRCODE = '22004';
  END IF;
  IF p_permission_key NOT IN (
    'customers.credit_limits.manage',
    'customers.classifications.manage',
    'customers.relationships.manage'
  ) THEN
    RAISE EXCEPTION 'GRANULAR_PERMISSION_KEY_INVALID' USING ERRCODE = '22023';
  END IF;
  SELECT role, is_active INTO v_role, v_active
  FROM public.admin_users WHERE id = p_actor_id FOR SHARE;
  IF NOT FOUND OR v_active IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'ADMIN_PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;
  IF v_role = 'owner' THEN RETURN; END IF;
  IF v_role <> 'staff' OR NOT EXISTS (
    SELECT 1 FROM public.admin_user_granular_permissions p
    WHERE p.admin_user_id = p_actor_id AND p.permission_key = p_permission_key
    FOR SHARE
  ) THEN
    RAISE EXCEPTION 'ADMIN_GRANULAR_PERMISSION_DENIED' USING ERRCODE = '42501';
  END IF;
END;
$function$;
ALTER FUNCTION public._admin_assert_granular_permission(uuid, text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public._admin_assert_granular_permission(uuid, text)
  FROM PUBLIC, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Retention for independently configured branch terms while inheriting
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.branch_commercial_configuration_retained (
  branch_id UUID PRIMARY KEY REFERENCES public.customer_branches(id) ON DELETE RESTRICT,
  payment_term_option_id UUID NULL REFERENCES public.payment_term_options(id) ON DELETE RESTRICT,
  custom_payment_terms TEXT NULL,
  retained_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  retained_by UUID NULL REFERENCES public.admin_users(id) ON DELETE SET NULL,
  CONSTRAINT branch_commercial_retained_custom_nonempty_chk CHECK (
    custom_payment_terms IS NULL OR length(btrim(custom_payment_terms)) > 0
  )
);

CREATE TABLE IF NOT EXISTS public.branch_commercial_configuration_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  branch_id UUID NOT NULL,
  previous_payment_terms_mode public.payment_terms_mode NULL,
  previous_payment_term_option_id UUID NULL,
  previous_custom_payment_terms TEXT NULL,
  payment_terms_mode public.payment_terms_mode NOT NULL,
  payment_term_option_id UUID NULL,
  custom_payment_terms TEXT NULL,
  previous_credit_limit_mode public.credit_limit_mode NULL,
  previous_credit_limit_amount NUMERIC(12,2) NULL,
  credit_limit_mode public.credit_limit_mode NOT NULL,
  credit_limit_amount NUMERIC(12,2) NULL,
  reason TEXT NOT NULL,
  changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  changed_by UUID NOT NULL REFERENCES public.admin_users(id) ON DELETE RESTRICT,
  CONSTRAINT branch_commercial_configuration_history_reason_chk CHECK (length(btrim(reason)) > 0),
  CONSTRAINT branch_commercial_configuration_history_customer_branch_fk
    FOREIGN KEY (branch_id, customer_id)
    REFERENCES public.customer_branches(id, customer_id) MATCH SIMPLE ON DELETE RESTRICT,
  CONSTRAINT branch_commercial_configuration_history_credit_nonnegative_chk
    CHECK (credit_limit_amount IS NULL OR credit_limit_amount >= 0)
);
CREATE INDEX IF NOT EXISTS branch_commercial_configuration_history_branch_changed_idx
  ON public.branch_commercial_configuration_history(branch_id, changed_at DESC, id DESC);

CREATE OR REPLACE FUNCTION public.branch_commercial_configuration_history_append_only()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = pg_catalog, public AS $function$
BEGIN
  RAISE EXCEPTION 'BRANCH_COMMERCIAL_CONFIGURATION_HISTORY_APPEND_ONLY' USING ERRCODE = '23514';
END;
$function$;
DROP TRIGGER IF EXISTS trg_branch_commercial_configuration_history_append_only
  ON public.branch_commercial_configuration_history;
CREATE TRIGGER trg_branch_commercial_configuration_history_append_only
BEFORE UPDATE OR DELETE ON public.branch_commercial_configuration_history
FOR EACH ROW EXECUTE FUNCTION public.branch_commercial_configuration_history_append_only();

ALTER TABLE public.branch_commercial_configuration_retained ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branch_commercial_configuration_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.branch_commercial_configuration_retained,
  public.branch_commercial_configuration_history FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER ON TABLE public.branch_commercial_configuration_retained TO service_role;
GRANT SELECT, INSERT, REFERENCES, TRIGGER ON TABLE public.branch_commercial_configuration_history TO service_role;

-- ---------------------------------------------------------------------------
-- 3. Customer and branch payment-term configuration RPCs
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_customer_payment_terms(
  p_customer_id UUID,
  p_payment_term_option_id UUID,
  p_custom_payment_terms TEXT,
  p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_customer public.customers%ROWTYPE;
  v_before public.customer_commercial_configuration%ROWTYPE;
  v_after public.customer_commercial_configuration%ROWTYPE;
  v_option_active BOOLEAN;
BEGIN
  PERFORM public._admin_assert_module_permission(p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level);
  SELECT * INTO v_customer FROM public.customers WHERE id = p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_customer.status = 'archived' THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  IF p_custom_payment_terms IS NOT NULL AND length(btrim(p_custom_payment_terms)) = 0 THEN
    RAISE EXCEPTION 'CUSTOM_PAYMENT_TERMS_INVALID' USING ERRCODE = '22023';
  END IF;
  IF p_payment_term_option_id IS NOT NULL THEN
    SELECT is_active INTO v_option_active FROM public.payment_term_options WHERE id = p_payment_term_option_id FOR SHARE;
    IF v_option_active IS DISTINCT FROM TRUE THEN RAISE EXCEPTION 'PAYMENT_TERM_OPTION_MUST_BE_ACTIVE_FOR_NEW_ASSIGNMENT' USING ERRCODE = '23514'; END IF;
  END IF;
  SELECT * INTO v_before FROM public.customer_commercial_configuration WHERE customer_id = p_customer_id;
  INSERT INTO public.customer_commercial_configuration(customer_id,payment_term_option_id,custom_payment_terms,created_by,updated_by)
  VALUES(p_customer_id,p_payment_term_option_id,NULLIF(btrim(p_custom_payment_terms),''),p_actor_id,p_actor_id)
  ON CONFLICT(customer_id) DO UPDATE SET payment_term_option_id=EXCLUDED.payment_term_option_id,
    custom_payment_terms=EXCLUDED.custom_payment_terms,updated_by=p_actor_id
  RETURNING * INTO v_after;
  IF v_before.customer_id IS NULL OR
     v_before.payment_term_option_id IS DISTINCT FROM v_after.payment_term_option_id OR
     v_before.custom_payment_terms IS DISTINCT FROM v_after.custom_payment_terms THEN
    INSERT INTO public.customer_activity_log(customer_id,activity_type,activity_action,entity_type,entity_id,description,metadata,actor_id,actor_type)
    VALUES(p_customer_id,'commercial_terms','updated','customer_commercial_configuration',p_customer_id,
      'Customer payment terms updated.',jsonb_build_object('changed_fields',jsonb_build_array('payment_term_option_id','custom_payment_terms')),
      p_actor_id,'admin');
  END IF;
  RETURN to_jsonb(v_after);
END;
$function$;
ALTER FUNCTION public.set_customer_payment_terms(uuid,uuid,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.set_customer_payment_terms(uuid,uuid,text,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_customer_payment_terms(uuid,uuid,text,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.set_branch_payment_terms(
  p_customer_id UUID,
  p_branch_id UUID,
  p_mode public.payment_terms_mode,
  p_payment_term_option_id UUID,
  p_custom_payment_terms TEXT,
  p_reason TEXT,
  p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_customer public.customers%ROWTYPE;
  v_branch public.customer_branches%ROWTYPE;
  v_before public.branch_commercial_configuration%ROWTYPE;
  v_after public.branch_commercial_configuration%ROWTYPE;
  v_option_active BOOLEAN;
  v_changed BOOLEAN := FALSE;
  v_reason TEXT := NULLIF(btrim(p_reason),'');
BEGIN
  PERFORM public._admin_assert_module_permission(p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level);
  SELECT * INTO v_customer FROM public.customers WHERE id=p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  IF v_customer.customer_type <> 'business' THEN RAISE EXCEPTION 'CUSTOMER_BRANCH_NOT_ALLOWED' USING ERRCODE='23514'; END IF;
  IF v_customer.status='archived' THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
  SELECT * INTO v_branch FROM public.customer_branches WHERE id=p_branch_id AND customer_id=p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  IF v_branch.status='archived' THEN RAISE EXCEPTION 'BRANCH_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
  IF p_mode IS NULL THEN RAISE EXCEPTION 'PAYMENT_TERMS_MODE_REQUIRED' USING ERRCODE='22004'; END IF;
  IF v_reason IS NULL THEN RAISE EXCEPTION 'PAYMENT_TERMS_REASON_REQUIRED' USING ERRCODE='22023'; END IF;
  IF p_custom_payment_terms IS NOT NULL AND length(btrim(p_custom_payment_terms))=0 THEN RAISE EXCEPTION 'CUSTOM_PAYMENT_TERMS_INVALID' USING ERRCODE='22023'; END IF;
  IF p_mode='inherit_parent' AND (p_payment_term_option_id IS NOT NULL OR p_custom_payment_terms IS NOT NULL) THEN
    RAISE EXCEPTION 'INHERITED_PAYMENT_TERMS_MUST_NOT_STORE_OVERRIDE' USING ERRCODE='23514';
  END IF;
  IF p_mode='independent' AND p_payment_term_option_id IS NULL AND p_custom_payment_terms IS NULL THEN
    RAISE EXCEPTION 'INDEPENDENT_PAYMENT_TERMS_REQUIRED' USING ERRCODE='23514';
  END IF;
  IF p_mode='independent' AND p_payment_term_option_id IS NOT NULL THEN
    SELECT is_active INTO v_option_active FROM public.payment_term_options WHERE id=p_payment_term_option_id FOR SHARE;
    IF v_option_active IS DISTINCT FROM TRUE THEN RAISE EXCEPTION 'PAYMENT_TERM_OPTION_MUST_BE_ACTIVE_FOR_NEW_ASSIGNMENT' USING ERRCODE='23514'; END IF;
  END IF;
  SELECT * INTO v_before FROM public.branch_commercial_configuration WHERE branch_id=p_branch_id;
  -- Retain the last independent branch terms separately before switching to inheritance.
  IF p_mode='inherit_parent' AND v_before.payment_terms_mode='independent' THEN
    INSERT INTO public.branch_commercial_configuration_retained(branch_id,payment_term_option_id,custom_payment_terms,retained_by)
    VALUES(p_branch_id,v_before.payment_term_option_id,v_before.custom_payment_terms,p_actor_id)
    ON CONFLICT(branch_id) DO UPDATE SET payment_term_option_id=EXCLUDED.payment_term_option_id,
      custom_payment_terms=EXCLUDED.custom_payment_terms,retained_at=NOW(),retained_by=p_actor_id;
  END IF;
  INSERT INTO public.branch_commercial_configuration(branch_id,payment_terms_mode,payment_term_option_id,custom_payment_terms,created_by,updated_by)
  VALUES(p_branch_id,p_mode,p_payment_term_option_id,NULLIF(btrim(p_custom_payment_terms),''),p_actor_id,p_actor_id)
  ON CONFLICT(branch_id) DO UPDATE SET payment_terms_mode=EXCLUDED.payment_terms_mode,
    payment_term_option_id=EXCLUDED.payment_term_option_id,custom_payment_terms=EXCLUDED.custom_payment_terms,updated_by=p_actor_id
  RETURNING * INTO v_after;
  IF v_before.branch_id IS NULL OR v_before.payment_terms_mode IS DISTINCT FROM v_after.payment_terms_mode OR
     v_before.payment_term_option_id IS DISTINCT FROM v_after.payment_term_option_id OR
     v_before.custom_payment_terms IS DISTINCT FROM v_after.custom_payment_terms THEN
    v_changed := TRUE;
    INSERT INTO public.branch_commercial_configuration_history(
      customer_id,branch_id,previous_payment_terms_mode,previous_payment_term_option_id,previous_custom_payment_terms,
      payment_terms_mode,payment_term_option_id,custom_payment_terms,previous_credit_limit_mode,previous_credit_limit_amount,
      credit_limit_mode,credit_limit_amount,reason,changed_by
    ) VALUES(
      p_customer_id,p_branch_id,v_before.payment_terms_mode,v_before.payment_term_option_id,v_before.custom_payment_terms,
      v_after.payment_terms_mode,v_after.payment_term_option_id,v_after.custom_payment_terms,
      v_before.credit_limit_mode,v_before.credit_limit_amount,COALESCE(v_after.credit_limit_mode,'inherit_parent'),v_after.credit_limit_amount,
      v_reason,p_actor_id
    );
    INSERT INTO public.customer_activity_log(customer_id,branch_id,activity_type,activity_action,entity_type,entity_id,description,metadata,actor_id,actor_type)
    VALUES(p_customer_id,p_branch_id,'commercial_terms','updated','branch_commercial_configuration',p_branch_id,
      'Branch payment terms updated.',jsonb_build_object('changed_fields',jsonb_build_array('payment_terms_mode','payment_term_option_id','custom_payment_terms')),
      p_actor_id,'admin');
  END IF;
  RETURN to_jsonb(v_after) || jsonb_build_object('changed',v_changed,'retained_independent_terms',
    (SELECT jsonb_build_object('payment_term_option_id',r.payment_term_option_id,'custom_payment_terms',r.custom_payment_terms)
     FROM public.branch_commercial_configuration_retained r WHERE r.branch_id=p_branch_id));
END;
$function$;
ALTER FUNCTION public.set_branch_payment_terms(uuid,uuid,public.payment_terms_mode,uuid,text,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.set_branch_payment_terms(uuid,uuid,public.payment_terms_mode,uuid,text,text,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_branch_payment_terms(uuid,uuid,public.payment_terms_mode,uuid,text,text,uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- 4. Credit-limit RPCs: granular permission, required reason, history + activity
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_customer_credit_limit(
  p_customer_id UUID, p_credit_limit_amount NUMERIC(12,2), p_reason TEXT, p_actor_id UUID
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $function$
DECLARE v_customer public.customers%ROWTYPE; v_before NUMERIC(12,2); v_reason TEXT:=NULLIF(btrim(p_reason),'');
BEGIN
  PERFORM public._admin_assert_granular_permission(p_actor_id,'customers.credit_limits.manage');
  SELECT * INTO v_customer FROM public.customers WHERE id=p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  IF v_customer.status='archived' THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
  IF p_credit_limit_amount IS NOT NULL AND p_credit_limit_amount<0 THEN RAISE EXCEPTION 'CREDIT_LIMIT_INVALID' USING ERRCODE='22023'; END IF;
  IF v_reason IS NULL THEN RAISE EXCEPTION 'CREDIT_LIMIT_REASON_REQUIRED' USING ERRCODE='22023'; END IF;
  SELECT credit_limit_amount INTO v_before FROM public.customer_commercial_configuration WHERE customer_id=p_customer_id;
  IF v_before IS NOT DISTINCT FROM p_credit_limit_amount AND EXISTS(SELECT 1 FROM public.customer_commercial_configuration WHERE customer_id=p_customer_id) THEN
    RETURN jsonb_build_object('customer_id',p_customer_id,'credit_limit_amount',v_before,'changed',false);
  END IF;
  INSERT INTO public.customer_commercial_configuration(customer_id,credit_limit_amount,created_by,updated_by)
  VALUES(p_customer_id,p_credit_limit_amount,p_actor_id,p_actor_id)
  ON CONFLICT(customer_id) DO UPDATE SET credit_limit_amount=EXCLUDED.credit_limit_amount,updated_by=p_actor_id;
  INSERT INTO public.customer_credit_limit_history(customer_id,previous_limit,new_limit,previous_mode,new_mode,reason,changed_by)
  VALUES(p_customer_id,v_before,p_credit_limit_amount,NULL,NULL,v_reason,p_actor_id);
  INSERT INTO public.customer_activity_log(customer_id,activity_type,activity_action,entity_type,entity_id,description,metadata,actor_id,actor_type)
  VALUES(p_customer_id,'credit_limit','updated','customer_commercial_configuration',p_customer_id,'Customer credit limit updated.',
    jsonb_build_object('history_recorded',true,'reason',v_reason),p_actor_id,'admin');
  RETURN jsonb_build_object('customer_id',p_customer_id,'credit_limit_amount',p_credit_limit_amount,'changed',true);
END;
$function$;
ALTER FUNCTION public.set_customer_credit_limit(uuid,numeric,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.set_customer_credit_limit(uuid,numeric,text,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_customer_credit_limit(uuid,numeric,text,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.set_branch_credit_limit(
  p_customer_id UUID, p_branch_id UUID, p_mode public.credit_limit_mode,
  p_credit_limit_amount NUMERIC(12,2), p_reason TEXT, p_actor_id UUID
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_customer public.customers%ROWTYPE; v_branch public.customer_branches%ROWTYPE;
  v_before public.branch_commercial_configuration%ROWTYPE; v_after public.branch_commercial_configuration%ROWTYPE;
  v_changed BOOLEAN := FALSE;
  v_reason TEXT:=NULLIF(btrim(p_reason),'');
BEGIN
  PERFORM public._admin_assert_granular_permission(p_actor_id,'customers.credit_limits.manage');
  SELECT * INTO v_customer FROM public.customers WHERE id=p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  IF v_customer.customer_type<>'business' THEN RAISE EXCEPTION 'CUSTOMER_BRANCH_NOT_ALLOWED' USING ERRCODE='23514'; END IF;
  IF v_customer.status='archived' THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
  SELECT * INTO v_branch FROM public.customer_branches WHERE id=p_branch_id AND customer_id=p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  IF v_branch.status='archived' THEN RAISE EXCEPTION 'BRANCH_ARCHIVED_READ_ONLY' USING ERRCODE='23514'; END IF;
  IF p_mode IS NULL OR v_reason IS NULL THEN RAISE EXCEPTION 'CREDIT_LIMIT_CONFIGURATION_REQUIRED' USING ERRCODE='22023'; END IF;
  IF p_mode='inherit_parent' AND p_credit_limit_amount IS NOT NULL THEN RAISE EXCEPTION 'INHERITED_CREDIT_LIMIT_MUST_BE_NULL' USING ERRCODE='23514'; END IF;
  IF p_mode='independent' AND p_credit_limit_amount IS NULL THEN RAISE EXCEPTION 'INDEPENDENT_CREDIT_LIMIT_REQUIRED' USING ERRCODE='23514'; END IF;
  IF p_credit_limit_amount IS NOT NULL AND p_credit_limit_amount<0 THEN RAISE EXCEPTION 'CREDIT_LIMIT_INVALID' USING ERRCODE='22023'; END IF;
  SELECT * INTO v_before FROM public.branch_commercial_configuration WHERE branch_id=p_branch_id;
  INSERT INTO public.branch_commercial_configuration(branch_id,credit_limit_mode,credit_limit_amount,created_by,updated_by)
  VALUES(p_branch_id,p_mode,p_credit_limit_amount,p_actor_id,p_actor_id)
  ON CONFLICT(branch_id) DO UPDATE SET credit_limit_mode=EXCLUDED.credit_limit_mode,
    credit_limit_amount=EXCLUDED.credit_limit_amount,updated_by=p_actor_id
  RETURNING * INTO v_after;
  IF v_before.branch_id IS NULL OR v_before.credit_limit_mode IS DISTINCT FROM v_after.credit_limit_mode OR
     v_before.credit_limit_amount IS DISTINCT FROM v_after.credit_limit_amount THEN
    v_changed := TRUE;
    INSERT INTO public.customer_credit_limit_history(customer_id,branch_id,previous_limit,new_limit,previous_mode,new_mode,reason,changed_by)
    VALUES(p_customer_id,p_branch_id,v_before.credit_limit_amount,v_after.credit_limit_amount,
      v_before.credit_limit_mode,v_after.credit_limit_mode,v_reason,p_actor_id);
    INSERT INTO public.branch_commercial_configuration_history(
      customer_id,branch_id,previous_payment_terms_mode,previous_payment_term_option_id,previous_custom_payment_terms,
      payment_terms_mode,payment_term_option_id,custom_payment_terms,previous_credit_limit_mode,previous_credit_limit_amount,
      credit_limit_mode,credit_limit_amount,reason,changed_by
    ) VALUES(p_customer_id,p_branch_id,v_before.payment_terms_mode,v_before.payment_term_option_id,v_before.custom_payment_terms,
      COALESCE(v_after.payment_terms_mode,'inherit_parent'),v_after.payment_term_option_id,v_after.custom_payment_terms,
      v_before.credit_limit_mode,v_before.credit_limit_amount,v_after.credit_limit_mode,v_after.credit_limit_amount,v_reason,p_actor_id);
    INSERT INTO public.customer_activity_log(customer_id,branch_id,activity_type,activity_action,entity_type,entity_id,description,metadata,actor_id,actor_type)
    VALUES(p_customer_id,p_branch_id,'credit_limit','updated','branch_commercial_configuration',p_branch_id,
      'Branch credit limit updated.',jsonb_build_object('history_recorded',true,'reason',v_reason),p_actor_id,'admin');
  END IF;
  RETURN jsonb_build_object('branch_id',p_branch_id,'credit_limit_mode',v_after.credit_limit_mode,
    'credit_limit_amount',v_after.credit_limit_amount,'changed',v_changed);
END;
$function$;
ALTER FUNCTION public.set_branch_credit_limit(uuid,uuid,public.credit_limit_mode,numeric,text,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.set_branch_credit_limit(uuid,uuid,public.credit_limit_mode,numeric,text,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_branch_credit_limit(uuid,uuid,public.credit_limit_mode,numeric,text,uuid) TO service_role;


-- ---------------------------------------------------------------------------
-- 3A. Payment-term option catalogue mutation RPC
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.mutate_payment_term_option(
  p_action TEXT, p_option_id UUID, p_data JSONB, p_actor_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_before public.payment_term_options%ROWTYPE;
  v_candidate public.payment_term_options%ROWTYPE;
  v_after public.payment_term_options%ROWTYPE;
  v_role public.admin_role;
BEGIN
  PERFORM public._admin_assert_module_permission(p_actor_id,'customers'::public.admin_module,'manage'::public.admin_permission_level);
  IF jsonb_typeof(p_data) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'PAYMENT_TERM_OPTION_DATA_INVALID' USING ERRCODE='22023'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_data) AS keys(key) WHERE key NOT IN ('name','term_type','net_days','monthly_due_day','last_day_of_month','due_month_offset','custom_description','is_active')) THEN
    RAISE EXCEPTION 'PAYMENT_TERM_OPTION_DATA_INVALID' USING ERRCODE='22023';
  END IF;
  IF p_action='create' THEN
    IF p_option_id IS NOT NULL THEN RAISE EXCEPTION 'PAYMENT_TERM_OPTION_ID_NOT_ALLOWED' USING ERRCODE='22023'; END IF;
    v_candidate := jsonb_populate_record(NULL::public.payment_term_options,p_data);
    IF v_candidate.name IS NULL OR v_candidate.term_type IS NULL THEN RAISE EXCEPTION 'PAYMENT_TERM_OPTION_REQUIRED_FIELDS_MISSING' USING ERRCODE='22023'; END IF;
    INSERT INTO public.payment_term_options(name,term_type,net_days,monthly_due_day,last_day_of_month,due_month_offset,custom_description,is_active,created_by,updated_by)
    VALUES(v_candidate.name,v_candidate.term_type,v_candidate.net_days,v_candidate.monthly_due_day,
      COALESCE(v_candidate.last_day_of_month,FALSE),v_candidate.due_month_offset,v_candidate.custom_description,
      COALESCE(v_candidate.is_active,TRUE),p_actor_id,p_actor_id) RETURNING * INTO v_after;
  ELSIF p_action IN ('update','set_status') THEN
    IF p_option_id IS NULL THEN RAISE EXCEPTION 'PAYMENT_TERM_OPTION_ID_REQUIRED' USING ERRCODE='22023'; END IF;
    SELECT * INTO v_before FROM public.payment_term_options WHERE id=p_option_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'PAYMENT_TERM_OPTION_NOT_FOUND' USING ERRCODE='P0002'; END IF;
    IF p_action='set_status' AND (p_data ? 'is_active') IS DISTINCT FROM TRUE THEN RAISE EXCEPTION 'PAYMENT_TERM_OPTION_STATUS_REQUIRED' USING ERRCODE='22023'; END IF;
    IF p_action='update' AND p_data ? 'is_active' THEN RAISE EXCEPTION 'PAYMENT_TERM_OPTION_STATUS_USE_STATUS_ACTION' USING ERRCODE='22023'; END IF;
    v_candidate := jsonb_populate_record(v_before,p_data);
    UPDATE public.payment_term_options SET
      name=v_candidate.name, term_type=v_candidate.term_type, net_days=v_candidate.net_days,
      monthly_due_day=v_candidate.monthly_due_day, last_day_of_month=v_candidate.last_day_of_month,
      due_month_offset=v_candidate.due_month_offset, custom_description=v_candidate.custom_description,
      is_active=CASE WHEN p_action='set_status' THEN (p_data->>'is_active')::boolean ELSE v_before.is_active END,
      updated_by=p_actor_id
    WHERE id=p_option_id RETURNING * INTO v_after;
  ELSE
    RAISE EXCEPTION 'PAYMENT_TERM_OPTION_ACTION_INVALID' USING ERRCODE='22023';
  END IF;
  RETURN to_jsonb(v_after);
END;
$function$;
ALTER FUNCTION public.mutate_payment_term_option(text,uuid,jsonb,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.mutate_payment_term_option(text,uuid,jsonb,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.mutate_payment_term_option(text,uuid,jsonb,uuid) TO service_role;

-- ---------------------------------------------------------------------------
-- 3B. Granular permission replacement + invitation acceptance compatibility
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.replace_admin_user_permission_sets(
  p_admin_user_id UUID, p_permissions JSONB, p_granular_permissions JSONB, p_actor_id UUID
)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $function$
DECLARE v_role public.admin_role; v_item JSONB; v_key TEXT;
BEGIN
  PERFORM public._admin_assert_module_permission(p_actor_id,'users'::public.admin_module,'manage'::public.admin_permission_level);
  SELECT role INTO v_role FROM public.admin_users WHERE id=p_admin_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'USER_NOT_FOUND' USING ERRCODE='P0002'; END IF;
  IF v_role='owner' THEN RAISE EXCEPTION 'OWNER_PERMISSIONS_IMPLICIT' USING ERRCODE='23514'; END IF;
  IF jsonb_typeof(p_permissions) IS DISTINCT FROM 'array' OR (p_granular_permissions IS NOT NULL AND jsonb_typeof(p_granular_permissions) IS DISTINCT FROM 'array') THEN
    RAISE EXCEPTION 'INVALID_PERMISSION_VALUE' USING ERRCODE='22023';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_permissions) AS items(value) WHERE COALESCE(value->>'module_key','')='' OR COALESCE(value->>'level','') NOT IN ('view','manage')) OR
     (SELECT count(*) FROM jsonb_array_elements(p_permissions)) <> (SELECT count(DISTINCT value->>'module_key') FROM jsonb_array_elements(p_permissions) AS items(value)) THEN
    RAISE EXCEPTION 'INVALID_PERMISSION_VALUE' USING ERRCODE='22023';
  END IF;
  IF p_granular_permissions IS NOT NULL AND (
     EXISTS (SELECT 1 FROM jsonb_array_elements(p_granular_permissions) AS items(value) WHERE jsonb_typeof(value)<>'string' OR value #>> '{}' NOT IN ('customers.credit_limits.manage','customers.classifications.manage','customers.relationships.manage')) OR
     (SELECT count(*) FROM jsonb_array_elements(p_granular_permissions)) <> (SELECT count(DISTINCT value #>> '{}') FROM jsonb_array_elements(p_granular_permissions) AS items(value))
  ) THEN RAISE EXCEPTION 'INVALID_GRANULAR_PERMISSION_VALUE' USING ERRCODE='22023'; END IF;
  IF (SELECT role FROM public.admin_users WHERE id=p_actor_id) <> 'owner' THEN
    FOR v_item IN SELECT value FROM jsonb_array_elements(p_permissions) AS items(value) LOOP
      IF NOT EXISTS (SELECT 1 FROM public.admin_user_permissions u WHERE u.admin_user_id=p_actor_id AND u.module_key=(v_item->>'module_key')::public.admin_module AND (u.level='manage' OR v_item->>'level'='view')) THEN
        RAISE EXCEPTION 'CANNOT_GRANT_PERMISSION' USING ERRCODE='42501';
      END IF;
    END LOOP;
    IF p_granular_permissions IS NOT NULL THEN
      FOR v_key IN SELECT value #>> '{}' FROM jsonb_array_elements(p_granular_permissions) AS items(value) LOOP
        IF NOT EXISTS (SELECT 1 FROM public.admin_user_granular_permissions target_grant WHERE target_grant.admin_user_id=p_admin_user_id AND target_grant.permission_key=v_key)
           AND NOT EXISTS (SELECT 1 FROM public.admin_user_granular_permissions actor_grant WHERE actor_grant.admin_user_id=p_actor_id AND actor_grant.permission_key=v_key) THEN
          RAISE EXCEPTION 'CANNOT_GRANT_GRANULAR_PERMISSION' USING ERRCODE='42501';
        END IF;
      END LOOP;
    END IF;
  END IF;
  DELETE FROM public.admin_user_permissions WHERE admin_user_id=p_admin_user_id;
  INSERT INTO public.admin_user_permissions(admin_user_id,module_key,level)
  SELECT p_admin_user_id,(value->>'module_key')::public.admin_module,(value->>'level')::public.admin_permission_level
  FROM jsonb_array_elements(p_permissions) AS items(value);
  IF p_granular_permissions IS NOT NULL THEN
    DELETE FROM public.admin_user_granular_permissions WHERE admin_user_id=p_admin_user_id;
    INSERT INTO public.admin_user_granular_permissions(admin_user_id,permission_key,created_by)
    SELECT p_admin_user_id,value #>> '{}',p_actor_id FROM jsonb_array_elements(p_granular_permissions) AS items(value);
  END IF;
END;
$function$;
ALTER FUNCTION public.replace_admin_user_permission_sets(uuid,jsonb,jsonb,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.replace_admin_user_permission_sets(uuid,jsonb,jsonb,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.replace_admin_user_permission_sets(uuid,jsonb,jsonb,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.accept_admin_invitation(
  p_invitation_id UUID, p_auth_user_id UUID, p_email TEXT, p_display_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $function$
DECLARE inv public.admin_invitations%ROWTYPE; created_admin public.admin_users%ROWTYPE; v_display_name TEXT;
BEGIN
  SELECT * INTO inv FROM public.admin_invitations WHERE id=p_invitation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'INVITATION_NOT_FOUND'; END IF;
  IF inv.status<>'pending' THEN RAISE EXCEPTION 'INVITATION_NOT_PENDING'; END IF;
  IF inv.expires_at<=NOW() THEN
    UPDATE public.admin_invitations SET status='expired' WHERE id=inv.id;
    RETURN jsonb_build_object('error','INVITATION_EXPIRED');
  END IF;
  IF inv.auth_user_id IS DISTINCT FROM p_auth_user_id OR lower(inv.email)<>lower(p_email) THEN RAISE EXCEPTION 'INVITATION_IDENTITY_MISMATCH'; END IF;
  v_display_name:=COALESCE(NULLIF(btrim(p_display_name),''),inv.display_name);
  IF v_display_name IS NULL THEN RAISE EXCEPTION 'DISPLAY_NAME_REQUIRED'; END IF;
  INSERT INTO public.admin_users(auth_user_id,email,display_name,role,is_active)
  VALUES(p_auth_user_id,lower(inv.email),v_display_name,inv.role,true) RETURNING * INTO created_admin;
  IF inv.role='staff' THEN
    INSERT INTO public.admin_user_permissions(admin_user_id,module_key,level)
    SELECT created_admin.id,module_key,level FROM public.admin_invitation_permissions WHERE invitation_id=inv.id;
    INSERT INTO public.admin_user_granular_permissions(admin_user_id,permission_key,created_by)
    SELECT created_admin.id,permission_key,inv.invited_by FROM public.admin_invitation_granular_permissions WHERE invitation_id=inv.id;
  END IF;
  UPDATE public.admin_invitations SET status='accepted',accepted_at=NOW() WHERE id=inv.id;
  RETURN jsonb_build_object('id',created_admin.id,'email',created_admin.email,'display_name',created_admin.display_name,'role',created_admin.role,'is_active',created_admin.is_active);
END;
$function$;
ALTER FUNCTION public.accept_admin_invitation(uuid,uuid,text,text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.accept_admin_invitation(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.accept_admin_invitation(uuid,uuid,text,text) TO service_role;

COMMIT;
