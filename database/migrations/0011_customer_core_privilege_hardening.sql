-- MARUT Admin V2 — Customer Management
-- Migration 0011: Harden direct physical-deletion privileges on customer core.
--
-- Reason:
-- Migration 0010 granted ALL table privileges to service_role. That includes
-- TRUNCATE, which does not fire row-level DELETE triggers. The customer
-- BEFORE DELETE trigger therefore does not protect against TRUNCATE.
--
-- This migration removes DELETE and TRUNCATE from service_role for the two
-- core tables. Normal lifecycle operations and classification deactivation
-- are performed through approved transactional RPCs. Table reads and
-- non-destructive writes remain available to the server-side service role.

BEGIN;

REVOKE DELETE, TRUNCATE
  ON TABLE public.customers
  FROM service_role;

REVOKE DELETE, TRUNCATE
  ON TABLE public.business_classifications
  FROM service_role;

COMMIT;
