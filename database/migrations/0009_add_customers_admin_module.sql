-- MARUT Admin V2 — Customer Management
-- Migration 0009: Add the Customer Management admin module.
--
-- IMPORTANT:
-- This migration is intentionally a single standalone ALTER TYPE statement.
-- Do not wrap it in BEGIN/COMMIT and do not use the new enum value in this
-- migration. PostgreSQL requires a newly added enum value to be committed
-- before it can be used by subsequent statements.
--
-- Baseline:
--   Existing migrations 0001–0008 are already applied and remain unchanged.
--

ALTER TYPE public.admin_module
  ADD VALUE IF NOT EXISTS 'customers';
