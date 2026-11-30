-- MARUT Admin V2 — Customer Management
-- Migration 0019: Internal notes.
--
-- Depends on:
--   0010_customer_core.sql
--   0012_customer_branches.sql
--
-- Creates:
--   customer_internal_notes
--   branch_internal_notes
--
-- Approved rules:
--   - Notes belong to a customer or a branch.
--   - Note content is required and cannot be blank.
--   - Notes are soft-deleted; physical deletion is prohibited.
--   - Author/Owner edit and Owner-only delete authorization is enforced
--     by the future transactional API/RPC layer.
--   - Note mutations are audited when customer_activity_log and its
--     transactional mutation RPCs are implemented.
--   - Notes are internal only and must never be exposed in customer-facing
--     invoices, proformas, or tracking responses.
--
-- This migration creates schema protections only. It does not create
-- mutation RPCs or grant frontend table access.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Customer internal notes
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_internal_notes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  customer_id UUID NOT NULL
    REFERENCES public.customers(id) ON DELETE RESTRICT,

  content TEXT NOT NULL,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NOT NULL
    REFERENCES public.admin_users(id) ON DELETE RESTRICT,

  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  deleted_at TIMESTAMPTZ NULL,
  deleted_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT customer_internal_notes_content_nonempty_chk
    CHECK (length(btrim(content)) > 0),

  CONSTRAINT customer_internal_notes_soft_delete_pair_chk
    CHECK (
      (deleted_at IS NULL AND deleted_by IS NULL)
      OR deleted_at IS NOT NULL
    )
);

CREATE INDEX IF NOT EXISTS customer_internal_notes_customer_created_idx
  ON public.customer_internal_notes (customer_id, created_at DESC)
  WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS customer_internal_notes_created_by_idx
  ON public.customer_internal_notes (created_by, created_at DESC);

-- ---------------------------------------------------------------------------
-- 2. Branch internal notes
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.branch_internal_notes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  branch_id UUID NOT NULL
    REFERENCES public.customer_branches(id) ON DELETE RESTRICT,

  content TEXT NOT NULL,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NOT NULL
    REFERENCES public.admin_users(id) ON DELETE RESTRICT,

  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  deleted_at TIMESTAMPTZ NULL,
  deleted_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,

  CONSTRAINT branch_internal_notes_content_nonempty_chk
    CHECK (length(btrim(content)) > 0),

  CONSTRAINT branch_internal_notes_soft_delete_pair_chk
    CHECK (
      (deleted_at IS NULL AND deleted_by IS NULL)
      OR deleted_at IS NOT NULL
    )
);

CREATE INDEX IF NOT EXISTS branch_internal_notes_branch_created_idx
  ON public.branch_internal_notes (branch_id, created_at DESC)
  WHERE deleted_at IS NULL;

CREATE INDEX IF NOT EXISTS branch_internal_notes_created_by_idx
  ON public.branch_internal_notes (created_by, created_at DESC);

-- ---------------------------------------------------------------------------
-- 3. Immutable ownership/author fields and physical-delete protection
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.customer_internal_note_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'CUSTOMER_INTERNAL_NOTE_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.customer_id IS DISTINCT FROM OLD.customer_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.created_by IS DISTINCT FROM OLD.created_by THEN
      RAISE EXCEPTION 'CUSTOMER_INTERNAL_NOTE_IDENTITY_IMMUTABLE'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.branch_internal_note_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'BRANCH_INTERNAL_NOTE_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.created_by IS DISTINCT FROM OLD.created_by THEN
      RAISE EXCEPTION 'BRANCH_INTERNAL_NOTE_IDENTITY_IMMUTABLE'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_customer_internal_notes_before_write
  ON public.customer_internal_notes;
CREATE TRIGGER trg_customer_internal_notes_before_write
BEFORE UPDATE OR DELETE ON public.customer_internal_notes
FOR EACH ROW
EXECUTE FUNCTION public.customer_internal_note_before_write();

DROP TRIGGER IF EXISTS trg_customer_internal_notes_set_updated_at
  ON public.customer_internal_notes;
CREATE TRIGGER trg_customer_internal_notes_set_updated_at
BEFORE UPDATE ON public.customer_internal_notes
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_branch_internal_notes_before_write
  ON public.branch_internal_notes;
CREATE TRIGGER trg_branch_internal_notes_before_write
BEFORE UPDATE OR DELETE ON public.branch_internal_notes
FOR EACH ROW
EXECUTE FUNCTION public.branch_internal_note_before_write();

DROP TRIGGER IF EXISTS trg_branch_internal_notes_set_updated_at
  ON public.branch_internal_notes;
CREATE TRIGGER trg_branch_internal_notes_set_updated_at
BEFORE UPDATE ON public.branch_internal_notes
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

-- ---------------------------------------------------------------------------
-- 4. RLS and least-privilege grants
-- ---------------------------------------------------------------------------

ALTER TABLE public.customer_internal_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branch_internal_notes ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
  public.customer_internal_notes,
  public.branch_internal_notes
FROM PUBLIC, anon, authenticated, service_role;

GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
ON TABLE public.customer_internal_notes
TO service_role;

GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
ON TABLE public.branch_internal_notes
TO service_role;

COMMIT;
