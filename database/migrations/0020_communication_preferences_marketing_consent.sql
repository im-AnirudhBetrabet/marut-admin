-- MARUT Admin V2 — Customer Management
-- Migration 0020: Communication preferences and marketing consent history.
--
-- Depends on:
--   0010_customer_core.sql
--   0012_customer_branches.sql
--
-- Creates:
--   communication_channel enum
--   consent_source enum
--   customer_communication_preferences
--   branch_communication_preferences
--   customer_marketing_consent_history
--   branch_marketing_consent_history
--
-- Approved rules:
--   - One independent preferences row per customer / branch.
--   - Branch preferences do not inherit from the parent customer.
--   - Order-update preference changes do not create marketing-consent events.
--   - Every marketing-consent change is represented in append-only history.
--   - Initial consent history uses previous_consent = NULL.
--   - Preference update + consent-history insert must be atomic.
--
-- The atomic mutation RPCs and activity-log integration are deferred until
-- the customer_activity_log foundation and authorization layer are ready.
-- This migration creates the tables and append-only database protections.

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Enums
-- ---------------------------------------------------------------------------

DO $enum$
BEGIN
  CREATE TYPE public.communication_channel AS ENUM (
    'whatsapp',
    'phone',
    'email',
    'other'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END;
$enum$;

DO $enum$
BEGIN
  CREATE TYPE public.consent_source AS ENUM (
    'verbal',
    'whatsapp',
    'email',
    'written',
    'other'
  );
EXCEPTION
  WHEN duplicate_object THEN NULL;
END;
$enum$;

-- ---------------------------------------------------------------------------
-- 2. Current communication preferences
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_communication_preferences (
  customer_id UUID PRIMARY KEY
    REFERENCES public.customers(id) ON DELETE RESTRICT,

  preferred_channel public.communication_channel NULL,
  order_updates_enabled BOOLEAN NOT NULL DEFAULT TRUE,
  marketing_enabled BOOLEAN NOT NULL DEFAULT FALSE,
  instructions TEXT NULL,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL
);

CREATE TABLE IF NOT EXISTS public.branch_communication_preferences (
  branch_id UUID PRIMARY KEY
    REFERENCES public.customer_branches(id) ON DELETE RESTRICT,

  preferred_channel public.communication_channel NULL,
  order_updates_enabled BOOLEAN NOT NULL DEFAULT TRUE,
  marketing_enabled BOOLEAN NOT NULL DEFAULT FALSE,
  instructions TEXT NULL,

  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL,
  updated_by UUID NULL
    REFERENCES public.admin_users(id) ON DELETE SET NULL
);

-- ---------------------------------------------------------------------------
-- 3. Append-only marketing consent history
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.customer_marketing_consent_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  customer_id UUID NOT NULL
    REFERENCES public.customers(id) ON DELETE RESTRICT,

  previous_consent BOOLEAN NULL,
  new_consent BOOLEAN NOT NULL,
  consent_source public.consent_source NOT NULL,
  consent_reference TEXT NULL,

  changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  changed_by UUID NOT NULL
    REFERENCES public.admin_users(id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS customer_marketing_consent_history_customer_changed_idx
  ON public.customer_marketing_consent_history (customer_id, changed_at DESC);

CREATE INDEX IF NOT EXISTS customer_marketing_consent_history_changed_by_idx
  ON public.customer_marketing_consent_history (changed_by, changed_at DESC);

CREATE TABLE IF NOT EXISTS public.branch_marketing_consent_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

  branch_id UUID NOT NULL
    REFERENCES public.customer_branches(id) ON DELETE RESTRICT,

  previous_consent BOOLEAN NULL,
  new_consent BOOLEAN NOT NULL,
  consent_source public.consent_source NOT NULL,
  consent_reference TEXT NULL,

  changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  changed_by UUID NOT NULL
    REFERENCES public.admin_users(id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS branch_marketing_consent_history_branch_changed_idx
  ON public.branch_marketing_consent_history (branch_id, changed_at DESC);

CREATE INDEX IF NOT EXISTS branch_marketing_consent_history_changed_by_idx
  ON public.branch_marketing_consent_history (changed_by, changed_at DESC);

-- ---------------------------------------------------------------------------
-- 4. Append-only protection for consent history
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.marketing_consent_history_append_only()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $function$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'MARKETING_CONSENT_HISTORY_UPDATE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'MARKETING_CONSENT_HISTORY_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_customer_marketing_consent_history_append_only
  ON public.customer_marketing_consent_history;
CREATE TRIGGER trg_customer_marketing_consent_history_append_only
BEFORE UPDATE OR DELETE ON public.customer_marketing_consent_history
FOR EACH ROW
EXECUTE FUNCTION public.marketing_consent_history_append_only();

DROP TRIGGER IF EXISTS trg_branch_marketing_consent_history_append_only
  ON public.branch_marketing_consent_history;
CREATE TRIGGER trg_branch_marketing_consent_history_append_only
BEFORE UPDATE OR DELETE ON public.branch_marketing_consent_history
FOR EACH ROW
EXECUTE FUNCTION public.marketing_consent_history_append_only();

-- ---------------------------------------------------------------------------
-- 5. updated_at maintenance
-- ---------------------------------------------------------------------------

DROP TRIGGER IF EXISTS trg_customer_communication_preferences_set_updated_at
  ON public.customer_communication_preferences;
CREATE TRIGGER trg_customer_communication_preferences_set_updated_at
BEFORE UPDATE ON public.customer_communication_preferences
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_branch_communication_preferences_set_updated_at
  ON public.branch_communication_preferences;
CREATE TRIGGER trg_branch_communication_preferences_set_updated_at
BEFORE UPDATE ON public.branch_communication_preferences
FOR EACH ROW
EXECUTE FUNCTION public.set_updated_at();

-- ---------------------------------------------------------------------------
-- 6. RLS and least-privilege grants
-- ---------------------------------------------------------------------------

ALTER TABLE public.customer_communication_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branch_communication_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_marketing_consent_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branch_marketing_consent_history ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
  public.customer_communication_preferences,
  public.branch_communication_preferences,
  public.customer_marketing_consent_history,
  public.branch_marketing_consent_history
FROM PUBLIC, anon, authenticated, service_role;

GRANT SELECT, INSERT, UPDATE, REFERENCES, TRIGGER
ON TABLE
  public.customer_communication_preferences,
  public.branch_communication_preferences
TO service_role;

GRANT SELECT, INSERT, REFERENCES, TRIGGER
ON TABLE
  public.customer_marketing_consent_history,
  public.branch_marketing_consent_history
TO service_role;

COMMIT;
