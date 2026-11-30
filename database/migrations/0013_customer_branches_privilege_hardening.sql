-- MARUT Admin V2 — Customer Management
-- Migration 0013: Harden branch physical-deletion privileges.
--
-- The 0012 GRANT statement did not remove pre-existing DELETE/TRUNCATE
-- privileges inherited or previously granted to service_role.
-- Row-level BEFORE DELETE triggers do not fire for TRUNCATE.
--
-- This explicitly removes both privileges from service_role.

BEGIN;

REVOKE DELETE, TRUNCATE
  ON TABLE public.customer_branches
  FROM service_role;

COMMIT;
