-- MARUT Admin V2 — Customer Management
-- Migration 0016: Billing profile lock-order correction.
--
-- Depends on:
--   0015_customer_billing_profiles_configuration.sql
--
-- Purpose:
--   Remove the opposing row-lock order between billing profile deactivation
--   and billing configuration changes.
--
-- Concurrency model:
--   - Configuration guards lock the selected profile row FOR UPDATE before
--     accepting a profile selection.
--   - Profile deactivation already owns the profile row lock as part of its
--     UPDATE. It checks configuration references without locking config rows.
--   - This avoids the cycle:
--       deactivation: profile -> configuration
--       configuration: configuration -> profile
--
-- The non-locking EXISTS check remains concurrency-safe with the configuration
-- guards under PostgreSQL READ COMMITTED:
--   - If configuration selection obtains the profile lock first, deactivation
--     waits and subsequently observes the committed selection.
--   - If deactivation obtains the profile lock first, configuration selection
--     waits and subsequently observes the inactive profile, so it is rejected.
--
-- This migration changes no tables, data, RLS policies, grants, or API surface.

BEGIN;

CREATE OR REPLACE FUNCTION public.billing_profile_before_write()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'BILLING_PROFILE_PHYSICAL_DELETE_FORBIDDEN'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF TG_NARGS <> 1
       OR TG_ARGV[0] NOT IN ('customer_id', 'branch_id')
       OR NOT (to_jsonb(NEW) ? TG_ARGV[0])
       OR NOT (to_jsonb(OLD) ? TG_ARGV[0]) THEN
      RAISE EXCEPTION 'INVALID_BILLING_PROFILE_OWNER_GUARD_COLUMN'
        USING ERRCODE = '23514';
    END IF;

    IF (to_jsonb(NEW) ->> TG_ARGV[0])
       IS DISTINCT FROM (to_jsonb(OLD) ->> TG_ARGV[0]) THEN
      RAISE EXCEPTION 'BILLING_PROFILE_OWNER_IMMUTABLE'
        USING ERRCODE = '23514';
    END IF;

    IF OLD.status = 'active' AND NEW.status = 'inactive' THEN
      -- Do not lock configuration rows here.
      --
      -- The UPDATE already holds this profile row lock. Configuration guards
      -- acquire the same profile lock FOR UPDATE before selecting it. A
      -- non-locking reference check avoids a reverse lock dependency while
      -- still serializing the two competing operations through the profile.
      IF TG_ARGV[0] = 'customer_id' THEN
        IF EXISTS (
          SELECT 1
          FROM public.customer_billing_configuration AS cfg
          WHERE cfg.default_billing_profile_id = OLD.id
        ) THEN
          RAISE EXCEPTION 'BILLING_PROFILE_IS_CURRENTLY_SELECTED'
            USING ERRCODE = '23514';
        END IF;
      ELSE
        IF EXISTS (
          SELECT 1
          FROM public.branch_billing_configuration AS cfg
          WHERE cfg.default_billing_profile_id = OLD.id
        ) THEN
          RAISE EXCEPTION 'BILLING_PROFILE_IS_CURRENTLY_SELECTED'
            USING ERRCODE = '23514';
        END IF;
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

COMMIT;
