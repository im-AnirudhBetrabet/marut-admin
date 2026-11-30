-- MARUT Admin V2 — Customer Management
-- Migration 0021: Activity timeline and lifecycle history
--
-- Dependencies:
--   0010_customer_core.sql
--   0012_customer_branches.sql
--   0018_customer_relationships.sql
--   0019_customer_internal_notes.sql
--   0020_customer_communication_preferences.sql
--
-- Purpose:
--   Create the unified customer/branch activity timeline and append-only
--   customer/branch lifecycle history. Lifecycle transition RPCs will be
--   implemented in a subsequent backend/RPC step.
--
-- Execution:
--   Run once in Supabase SQL Editor after the dependency migrations.
--   This migration does not execute any lifecycle transitions or seed events.

begin;

-- ---------------------------------------------------------------------------
-- 1. Activity actor vocabulary
-- ---------------------------------------------------------------------------

do $$
begin
  create type public.activity_actor_type as enum (
    'admin',
    'system',
    'integration'
  );
exception
  when duplicate_object then null;
end
$$;

-- ---------------------------------------------------------------------------
-- 2. Unified activity timeline
-- ---------------------------------------------------------------------------

create table if not exists public.customer_activity_log (
  id uuid primary key default gen_random_uuid(),

  customer_id uuid not null
    references public.customers(id) on delete restrict,

  branch_id uuid null,

  activity_type text not null,
  activity_action text not null,
  entity_type text not null,
  entity_id uuid null,

  description text not null,
  metadata jsonb not null default '{}'::jsonb,

  actor_id uuid null
    references public.admin_users(id) on delete set null,
  actor_type public.activity_actor_type not null,

  occurred_at timestamptz not null default now(),
  created_at timestamptz not null default now(),

  constraint customer_activity_log_activity_type_nonempty_chk
    check (length(btrim(activity_type)) > 0),

  constraint customer_activity_log_activity_action_nonempty_chk
    check (length(btrim(activity_action)) > 0),

  constraint customer_activity_log_entity_type_nonempty_chk
    check (length(btrim(entity_type)) > 0),

  constraint customer_activity_log_description_nonempty_chk
    check (length(btrim(description)) > 0),

  constraint customer_activity_log_metadata_object_chk
    check (jsonb_typeof(metadata) = 'object'),

  constraint customer_activity_log_branch_customer_fkey
    foreign key (branch_id, customer_id)
    references public.customer_branches(id, customer_id)
    match simple
    on delete restrict
);

create index if not exists customer_activity_log_customer_occurred_idx
  on public.customer_activity_log(customer_id, occurred_at desc, id desc);

create index if not exists customer_activity_log_branch_occurred_idx
  on public.customer_activity_log(branch_id, occurred_at desc, id desc)
  where branch_id is not null;

create index if not exists customer_activity_log_entity_idx
  on public.customer_activity_log(entity_type, entity_id, occurred_at desc)
  where entity_id is not null;

create index if not exists customer_activity_log_actor_idx
  on public.customer_activity_log(actor_id, occurred_at desc)
  where actor_id is not null;

create or replace function public.customer_activity_log_append_only()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $function$
begin
  if tg_op = 'UPDATE' then
    raise exception 'CUSTOMER_ACTIVITY_LOG_UPDATE_FORBIDDEN'
      using errcode = '23514';
  end if;

  if tg_op = 'DELETE' then
    raise exception 'CUSTOMER_ACTIVITY_LOG_DELETE_FORBIDDEN'
      using errcode = '23514';
  end if;

  return new;
end;
$function$;

drop trigger if exists trg_customer_activity_log_append_only
  on public.customer_activity_log;

create trigger trg_customer_activity_log_append_only
before update or delete on public.customer_activity_log
for each row
execute function public.customer_activity_log_append_only();

-- ---------------------------------------------------------------------------
-- 3. Customer lifecycle history
-- ---------------------------------------------------------------------------

create table if not exists public.customer_lifecycle_history (
  id uuid primary key default gen_random_uuid(),

  customer_id uuid not null
    references public.customers(id) on delete restrict,

  previous_status public.customer_status null,
  new_status public.customer_status not null,
  reason text not null,

  changed_at timestamptz not null default now(),
  changed_by uuid not null
    references public.admin_users(id) on delete restrict,

  constraint customer_lifecycle_history_reason_nonempty_chk
    check (length(btrim(reason)) > 0),

  constraint customer_lifecycle_history_status_changed_chk
    check (previous_status is null or previous_status <> new_status)
);

create index if not exists customer_lifecycle_history_customer_changed_idx
  on public.customer_lifecycle_history(customer_id, changed_at desc, id desc);

create index if not exists customer_lifecycle_history_changed_by_idx
  on public.customer_lifecycle_history(changed_by, changed_at desc);

-- ---------------------------------------------------------------------------
-- 4. Branch lifecycle history
-- ---------------------------------------------------------------------------

create table if not exists public.branch_lifecycle_history (
  id uuid primary key default gen_random_uuid(),

  branch_id uuid not null,
  customer_id uuid not null,

  previous_status public.customer_status null,
  new_status public.customer_status not null,
  reason text not null,

  changed_at timestamptz not null default now(),
  changed_by uuid not null
    references public.admin_users(id) on delete restrict,

  constraint branch_lifecycle_history_reason_nonempty_chk
    check (length(btrim(reason)) > 0),

  constraint branch_lifecycle_history_status_changed_chk
    check (previous_status is null or previous_status <> new_status),

  constraint branch_lifecycle_history_branch_customer_fkey
    foreign key (branch_id, customer_id)
    references public.customer_branches(id, customer_id)
    match simple
    on delete restrict
);

create index if not exists branch_lifecycle_history_branch_changed_idx
  on public.branch_lifecycle_history(branch_id, changed_at desc, id desc);

create index if not exists branch_lifecycle_history_customer_changed_idx
  on public.branch_lifecycle_history(customer_id, changed_at desc, id desc);

create index if not exists branch_lifecycle_history_changed_by_idx
  on public.branch_lifecycle_history(changed_by, changed_at desc);

-- ---------------------------------------------------------------------------
-- 5. Append-only protection for lifecycle history
-- ---------------------------------------------------------------------------

create or replace function public.customer_lifecycle_history_append_only()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $function$
begin
  if tg_op = 'UPDATE' then
    raise exception 'CUSTOMER_LIFECYCLE_HISTORY_UPDATE_FORBIDDEN'
      using errcode = '23514';
  end if;

  if tg_op = 'DELETE' then
    raise exception 'CUSTOMER_LIFECYCLE_HISTORY_DELETE_FORBIDDEN'
      using errcode = '23514';
  end if;

  return new;
end;
$function$;

create or replace function public.branch_lifecycle_history_append_only()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $function$
begin
  if tg_op = 'UPDATE' then
    raise exception 'BRANCH_LIFECYCLE_HISTORY_UPDATE_FORBIDDEN'
      using errcode = '23514';
  end if;

  if tg_op = 'DELETE' then
    raise exception 'BRANCH_LIFECYCLE_HISTORY_DELETE_FORBIDDEN'
      using errcode = '23514';
  end if;

  return new;
end;
$function$;

drop trigger if exists trg_customer_lifecycle_history_append_only
  on public.customer_lifecycle_history;

create trigger trg_customer_lifecycle_history_append_only
before update or delete on public.customer_lifecycle_history
for each row
execute function public.customer_lifecycle_history_append_only();

drop trigger if exists trg_branch_lifecycle_history_append_only
  on public.branch_lifecycle_history;

create trigger trg_branch_lifecycle_history_append_only
before update or delete on public.branch_lifecycle_history
for each row
execute function public.branch_lifecycle_history_append_only();

-- ---------------------------------------------------------------------------
-- 6. RLS and least-privilege grants
-- ---------------------------------------------------------------------------

alter table public.customer_activity_log enable row level security;
alter table public.customer_lifecycle_history enable row level security;
alter table public.branch_lifecycle_history enable row level security;

revoke all on table
  public.customer_activity_log,
  public.customer_lifecycle_history,
  public.branch_lifecycle_history
from public, anon, authenticated, service_role;

grant select, insert, references, trigger
  on table public.customer_activity_log
  to service_role;

grant select, insert, references, trigger
  on table public.customer_lifecycle_history
  to service_role;

grant select, insert, references, trigger
  on table public.branch_lifecycle_history
  to service_role;

commit;

-- Post-migration contract:
--   * Activity timeline supports customer-level rows (branch_id NULL) and
--     branch-level rows whose branch/customer pair must match.
--   * entity_id intentionally has no FK so historical references survive.
--   * Activity and lifecycle history are append-only at trigger and grant level.
--   * Lifecycle status transitions, required reason capture, history insertion,
--     and activity insertion must be implemented atomically by the later RPC.
--   * No normal workflow physically deletes customers or branches.
--   * actor_type vocabulary is admin / system / integration.
