-- MARUT Admin V2 — Customer Management
-- Migration 0031: Internal notes mutation RPCs, technical note audit history,
--                 and transactional activity timeline events.
-- Dependencies: 0019_customer_internal_notes.sql, 0021_activity_timeline_lifecycle_history.sql,
--               0022_shared_admin_module_permission_helper.sql, 0023_lifecycle_transition_rpcs.sql
-- Execute only after migrations 0001–0030 have been applied.

BEGIN;

-- Technical audit is intentionally separate from the human-readable timeline.
-- Note contents are retained here as before/after values for privileged audit review;
-- they are never copied into customer_activity_log.metadata or descriptions.
CREATE TABLE IF NOT EXISTS public.customer_internal_note_audit_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  note_id uuid NOT NULL,
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  branch_id uuid NULL,
  operation text NOT NULL CHECK (operation IN ('created', 'updated', 'deleted')),
  previous_content text NULL,
  new_content text NULL,
  actor_id uuid NOT NULL REFERENCES public.admin_users(id) ON DELETE RESTRICT,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT customer_internal_note_audit_branch_customer_fkey
    FOREIGN KEY (branch_id, customer_id)
    REFERENCES public.customer_branches(id, customer_id) MATCH SIMPLE ON DELETE RESTRICT,
  CONSTRAINT customer_internal_note_audit_content_shape_chk CHECK (
    (operation = 'created' AND previous_content IS NULL AND new_content IS NOT NULL)
    OR (operation = 'updated' AND previous_content IS NOT NULL AND new_content IS NOT NULL)
    OR (operation = 'deleted' AND previous_content IS NOT NULL AND new_content IS NULL)
  )
);
CREATE INDEX IF NOT EXISTS customer_internal_note_audit_customer_time_idx
  ON public.customer_internal_note_audit_history(customer_id, occurred_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS customer_internal_note_audit_note_time_idx
  ON public.customer_internal_note_audit_history(note_id, occurred_at DESC, id DESC);

CREATE OR REPLACE FUNCTION public.customer_internal_note_audit_append_only()
RETURNS trigger LANGUAGE plpgsql SET search_path = pg_catalog, public AS $function$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'CUSTOMER_INTERNAL_NOTE_AUDIT_UPDATE_FORBIDDEN' USING ERRCODE = '23514';
  END IF;
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'CUSTOMER_INTERNAL_NOTE_AUDIT_DELETE_FORBIDDEN' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS trg_customer_internal_note_audit_append_only ON public.customer_internal_note_audit_history;
CREATE TRIGGER trg_customer_internal_note_audit_append_only
  BEFORE UPDATE OR DELETE ON public.customer_internal_note_audit_history
  FOR EACH ROW EXECUTE FUNCTION public.customer_internal_note_audit_append_only();

ALTER TABLE public.customer_internal_note_audit_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.customer_internal_note_audit_history FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, REFERENCES, TRIGGER ON TABLE public.customer_internal_note_audit_history TO service_role;

-- ---------------------------------------------------------------------------
-- Customer note RPCs
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_customer_internal_note(
  p_customer_id uuid, p_content text, p_actor_id uuid
) RETURNS public.customer_internal_notes
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $function$
DECLARE v_customer public.customers%ROWTYPE; v_note public.customer_internal_notes%ROWTYPE;
BEGIN
  IF p_customer_id IS NULL OR p_actor_id IS NULL OR NULLIF(btrim(p_content), '') IS NULL THEN
    RAISE EXCEPTION 'CUSTOMER_NOTE_ARGUMENT_REQUIRED' USING ERRCODE = '22023';
  END IF;
  IF length(btrim(p_content)) > 10000 THEN RAISE EXCEPTION 'CUSTOMER_NOTE_TOO_LONG' USING ERRCODE = '22023'; END IF;
  PERFORM public._admin_assert_module_permission(p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level);
  SELECT * INTO v_customer FROM public.customers WHERE id = p_customer_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_customer.status = 'archived'::public.customer_status THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  INSERT INTO public.customer_internal_notes(customer_id, content, created_by, updated_by)
  VALUES (p_customer_id, btrim(p_content), p_actor_id, p_actor_id) RETURNING * INTO v_note;
  INSERT INTO public.customer_internal_note_audit_history(note_id, customer_id, operation, new_content, actor_id)
  VALUES (v_note.id, p_customer_id, 'created', v_note.content, p_actor_id);
  INSERT INTO public.customer_activity_log(customer_id, activity_type, activity_action, entity_type, entity_id, description, metadata, actor_id, actor_type)
  VALUES (p_customer_id, 'notes', 'created', 'customer_note', v_note.id, 'Internal customer note added', jsonb_build_object('note_id', v_note.id), p_actor_id, 'admin'::public.activity_actor_type);
  RETURN v_note;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_customer_internal_note(
  p_note_id uuid, p_content text, p_actor_id uuid
) RETURNS public.customer_internal_notes
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $function$
DECLARE
  v_note public.customer_internal_notes%ROWTYPE;
  v_role public.admin_role;
  v_customer_id uuid;
  v_customer_status public.customer_status;
  v_updated public.customer_internal_notes%ROWTYPE;
BEGIN
  IF p_note_id IS NULL OR p_actor_id IS NULL OR NULLIF(btrim(p_content), '') IS NULL THEN RAISE EXCEPTION 'CUSTOMER_NOTE_ARGUMENT_REQUIRED' USING ERRCODE = '22023'; END IF;
  IF length(btrim(p_content)) > 10000 THEN RAISE EXCEPTION 'CUSTOMER_NOTE_TOO_LONG' USING ERRCODE = '22023'; END IF;
  PERFORM public._admin_assert_module_permission(p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level);
  SELECT customer_id INTO v_customer_id FROM public.customer_internal_notes WHERE id = p_note_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOTE_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  SELECT status INTO v_customer_status FROM public.customers WHERE id = v_customer_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_customer_status = 'archived'::public.customer_status THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  SELECT role INTO v_role FROM public.admin_users WHERE id = p_actor_id AND is_active FOR SHARE;
  SELECT * INTO v_note FROM public.customer_internal_notes WHERE id = p_note_id AND customer_id = v_customer_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOTE_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_role <> 'owner'::public.admin_role AND v_note.created_by <> p_actor_id THEN RAISE EXCEPTION 'CUSTOMER_NOTE_EDIT_FORBIDDEN' USING ERRCODE = '42501'; END IF;
  IF v_note.content IS DISTINCT FROM btrim(p_content) THEN
    UPDATE public.customer_internal_notes SET content = btrim(p_content), updated_by = p_actor_id WHERE id = p_note_id RETURNING * INTO v_updated;
    INSERT INTO public.customer_internal_note_audit_history(note_id, customer_id, operation, previous_content, new_content, actor_id)
    VALUES (v_note.id, v_note.customer_id, 'updated', v_note.content, v_updated.content, p_actor_id);
    INSERT INTO public.customer_activity_log(customer_id, activity_type, activity_action, entity_type, entity_id, description, metadata, actor_id, actor_type)
    VALUES (v_note.customer_id, 'notes', 'updated', 'customer_note', v_note.id, 'Internal customer note updated', jsonb_build_object('note_id', v_note.id), p_actor_id, 'admin'::public.activity_actor_type);
  ELSE v_updated := v_note;
  END IF;
  RETURN v_updated;
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_customer_internal_note(
  p_note_id uuid, p_actor_id uuid
) RETURNS public.customer_internal_notes
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $function$
DECLARE
  v_note public.customer_internal_notes%ROWTYPE;
  v_role public.admin_role;
  v_customer_id uuid;
  v_customer_status public.customer_status;
  v_deleted public.customer_internal_notes%ROWTYPE;
BEGIN
  IF p_note_id IS NULL OR p_actor_id IS NULL THEN RAISE EXCEPTION 'CUSTOMER_NOTE_ARGUMENT_REQUIRED' USING ERRCODE = '22023'; END IF;
  PERFORM public._admin_assert_module_permission(p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level);
  SELECT customer_id INTO v_customer_id FROM public.customer_internal_notes WHERE id = p_note_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOTE_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  SELECT status INTO v_customer_status FROM public.customers WHERE id = v_customer_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_customer_status = 'archived'::public.customer_status THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  SELECT role INTO v_role FROM public.admin_users WHERE id = p_actor_id AND is_active FOR SHARE;
  IF v_role <> 'owner'::public.admin_role THEN RAISE EXCEPTION 'CUSTOMER_NOTE_DELETE_OWNER_ONLY' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v_note FROM public.customer_internal_notes WHERE id = p_note_id AND customer_id = v_customer_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOTE_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  UPDATE public.customer_internal_notes SET deleted_at = now(), deleted_by = p_actor_id, updated_by = p_actor_id WHERE id = p_note_id RETURNING * INTO v_deleted;
  INSERT INTO public.customer_internal_note_audit_history(note_id, customer_id, operation, previous_content, actor_id)
  VALUES (v_note.id, v_note.customer_id, 'deleted', v_note.content, p_actor_id);
  INSERT INTO public.customer_activity_log(customer_id, activity_type, activity_action, entity_type, entity_id, description, metadata, actor_id, actor_type)
  VALUES (v_note.customer_id, 'notes', 'deleted', 'customer_note', v_note.id, 'Internal customer note deleted', jsonb_build_object('note_id', v_note.id), p_actor_id, 'admin'::public.activity_actor_type);
  RETURN v_deleted;
END;
$function$;

-- ---------------------------------------------------------------------------
-- Branch note RPCs
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_branch_internal_note(
  p_branch_id uuid, p_content text, p_actor_id uuid
) RETURNS public.branch_internal_notes
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $function$
DECLARE
  v_customer_id uuid;
  v_customer_status public.customer_status;
  v_branch public.customer_branches%ROWTYPE;
  v_note public.branch_internal_notes%ROWTYPE;
BEGIN
  IF p_branch_id IS NULL OR p_actor_id IS NULL OR NULLIF(btrim(p_content), '') IS NULL THEN RAISE EXCEPTION 'BRANCH_NOTE_ARGUMENT_REQUIRED' USING ERRCODE = '22023'; END IF;
  IF length(btrim(p_content)) > 10000 THEN RAISE EXCEPTION 'BRANCH_NOTE_TOO_LONG' USING ERRCODE = '22023'; END IF;
  PERFORM public._admin_assert_module_permission(p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level);
  SELECT customer_id INTO v_customer_id FROM public.customer_branches WHERE id = p_branch_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  SELECT status INTO v_customer_status FROM public.customers WHERE id = v_customer_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_customer_status = 'archived'::public.customer_status THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  SELECT * INTO v_branch FROM public.customer_branches WHERE id = p_branch_id AND customer_id = v_customer_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_branch.status = 'archived'::public.customer_status THEN RAISE EXCEPTION 'BRANCH_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  INSERT INTO public.branch_internal_notes(branch_id, content, created_by, updated_by)
  VALUES (p_branch_id, btrim(p_content), p_actor_id, p_actor_id) RETURNING * INTO v_note;
  INSERT INTO public.customer_internal_note_audit_history(note_id, customer_id, branch_id, operation, new_content, actor_id)
  VALUES (v_note.id, v_customer_id, p_branch_id, 'created', v_note.content, p_actor_id);
  INSERT INTO public.customer_activity_log(customer_id, branch_id, activity_type, activity_action, entity_type, entity_id, description, metadata, actor_id, actor_type)
  VALUES (v_customer_id, p_branch_id, 'notes', 'created', 'branch_note', v_note.id, 'Internal branch note added', jsonb_build_object('note_id', v_note.id), p_actor_id, 'admin'::public.activity_actor_type);
  RETURN v_note;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_branch_internal_note(
  p_note_id uuid, p_content text, p_actor_id uuid
) RETURNS public.branch_internal_notes
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $function$
DECLARE
  v_note public.branch_internal_notes%ROWTYPE;
  v_role public.admin_role;
  v_note_branch_id uuid;
  v_customer_id uuid;
  v_customer_status public.customer_status;
  v_branch_status public.customer_status;
  v_updated public.branch_internal_notes%ROWTYPE;
BEGIN
  IF p_note_id IS NULL OR p_actor_id IS NULL OR NULLIF(btrim(p_content), '') IS NULL THEN RAISE EXCEPTION 'BRANCH_NOTE_ARGUMENT_REQUIRED' USING ERRCODE = '22023'; END IF;
  IF length(btrim(p_content)) > 10000 THEN RAISE EXCEPTION 'BRANCH_NOTE_TOO_LONG' USING ERRCODE = '22023'; END IF;
  PERFORM public._admin_assert_module_permission(p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level);
  SELECT branch_id INTO v_note_branch_id FROM public.branch_internal_notes WHERE id = p_note_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOTE_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  SELECT customer_id INTO v_customer_id FROM public.customer_branches WHERE id = v_note_branch_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  SELECT status INTO v_customer_status FROM public.customers WHERE id = v_customer_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_customer_status = 'archived'::public.customer_status THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  SELECT status INTO v_branch_status FROM public.customer_branches WHERE id = v_note_branch_id AND customer_id = v_customer_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_branch_status = 'archived'::public.customer_status THEN RAISE EXCEPTION 'BRANCH_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  SELECT role INTO v_role FROM public.admin_users WHERE id = p_actor_id AND is_active FOR SHARE;
  SELECT * INTO v_note FROM public.branch_internal_notes WHERE id = p_note_id AND branch_id = v_note_branch_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOTE_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_role <> 'owner'::public.admin_role AND v_note.created_by <> p_actor_id THEN RAISE EXCEPTION 'BRANCH_NOTE_EDIT_FORBIDDEN' USING ERRCODE = '42501'; END IF;
  IF v_note.content IS DISTINCT FROM btrim(p_content) THEN
    UPDATE public.branch_internal_notes SET content = btrim(p_content), updated_by = p_actor_id WHERE id = p_note_id RETURNING * INTO v_updated;
    INSERT INTO public.customer_internal_note_audit_history(note_id, customer_id, branch_id, operation, previous_content, new_content, actor_id)
    VALUES (v_note.id, v_customer_id, v_note.branch_id, 'updated', v_note.content, v_updated.content, p_actor_id);
    INSERT INTO public.customer_activity_log(customer_id, branch_id, activity_type, activity_action, entity_type, entity_id, description, metadata, actor_id, actor_type)
    VALUES (v_customer_id, v_note.branch_id, 'notes', 'updated', 'branch_note', v_note.id, 'Internal branch note updated', jsonb_build_object('note_id', v_note.id), p_actor_id, 'admin'::public.activity_actor_type);
  ELSE v_updated := v_note;
  END IF;
  RETURN v_updated;
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_branch_internal_note(
  p_note_id uuid, p_actor_id uuid
) RETURNS public.branch_internal_notes
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $function$
DECLARE
  v_note public.branch_internal_notes%ROWTYPE;
  v_role public.admin_role;
  v_note_branch_id uuid;
  v_customer_id uuid;
  v_customer_status public.customer_status;
  v_branch_status public.customer_status;
  v_deleted public.branch_internal_notes%ROWTYPE;
BEGIN
  IF p_note_id IS NULL OR p_actor_id IS NULL THEN RAISE EXCEPTION 'BRANCH_NOTE_ARGUMENT_REQUIRED' USING ERRCODE = '22023'; END IF;
  PERFORM public._admin_assert_module_permission(p_actor_id, 'customers'::public.admin_module, 'manage'::public.admin_permission_level);
  SELECT branch_id INTO v_note_branch_id FROM public.branch_internal_notes WHERE id = p_note_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOTE_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  SELECT customer_id INTO v_customer_id FROM public.customer_branches WHERE id = v_note_branch_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  SELECT status INTO v_customer_status FROM public.customers WHERE id = v_customer_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUSTOMER_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_customer_status = 'archived'::public.customer_status THEN RAISE EXCEPTION 'CUSTOMER_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  SELECT status INTO v_branch_status FROM public.customer_branches WHERE id = v_note_branch_id AND customer_id = v_customer_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  IF v_branch_status = 'archived'::public.customer_status THEN RAISE EXCEPTION 'BRANCH_ARCHIVED_READ_ONLY' USING ERRCODE = '23514'; END IF;
  SELECT role INTO v_role FROM public.admin_users WHERE id = p_actor_id AND is_active FOR SHARE;
  IF v_role <> 'owner'::public.admin_role THEN RAISE EXCEPTION 'BRANCH_NOTE_DELETE_OWNER_ONLY' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v_note FROM public.branch_internal_notes WHERE id = p_note_id AND branch_id = v_note_branch_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'BRANCH_NOTE_NOT_FOUND' USING ERRCODE = 'P0002'; END IF;
  UPDATE public.branch_internal_notes SET deleted_at = now(), deleted_by = p_actor_id, updated_by = p_actor_id WHERE id = p_note_id RETURNING * INTO v_deleted;
  INSERT INTO public.customer_internal_note_audit_history(note_id, customer_id, branch_id, operation, previous_content, actor_id)
  VALUES (v_note.id, v_customer_id, v_note.branch_id, 'deleted', v_note.content, p_actor_id);
  INSERT INTO public.customer_activity_log(customer_id, branch_id, activity_type, activity_action, entity_type, entity_id, description, metadata, actor_id, actor_type)
  VALUES (v_customer_id, v_note.branch_id, 'notes', 'deleted', 'branch_note', v_note.id, 'Internal branch note deleted', jsonb_build_object('note_id', v_note.id), p_actor_id, 'admin'::public.activity_actor_type);
  RETURN v_deleted;
END;
$function$;

-- All mutation functions are trusted-backend-only. Permission checks execute inside each RPC.
ALTER FUNCTION public.create_customer_internal_note(uuid, text, uuid) OWNER TO postgres;
ALTER FUNCTION public.update_customer_internal_note(uuid, text, uuid) OWNER TO postgres;
ALTER FUNCTION public.delete_customer_internal_note(uuid, uuid) OWNER TO postgres;
ALTER FUNCTION public.create_branch_internal_note(uuid, text, uuid) OWNER TO postgres;
ALTER FUNCTION public.update_branch_internal_note(uuid, text, uuid) OWNER TO postgres;
ALTER FUNCTION public.delete_branch_internal_note(uuid, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.create_customer_internal_note(uuid, text, uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.update_customer_internal_note(uuid, text, uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.delete_customer_internal_note(uuid, uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.create_branch_internal_note(uuid, text, uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.update_branch_internal_note(uuid, text, uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.delete_branch_internal_note(uuid, uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_customer_internal_note(uuid, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_customer_internal_note(uuid, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_customer_internal_note(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.create_branch_internal_note(uuid, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_branch_internal_note(uuid, text, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_branch_internal_note(uuid, uuid) TO service_role;

COMMIT;
