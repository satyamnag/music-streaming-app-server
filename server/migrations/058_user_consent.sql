-- ============================================================
-- MIGRATION 058: consent record for listening-data sync
-- Run this in the Supabase SQL editor.
--
-- WHY A SEPARATE TABLE
--   Migration 057 created the listening-data tables. Those must only be written
--   for a listener who has accepted the consent gate, and the API needs an
--   authoritative answer to "may I store this?" that does not depend on the
--   client claiming so in each request.
--
--   The app records the decision once (POST /api/me/consent); every data endpoint
--   then reads this table and answers 403 when the answer is no. A client that
--   skips the consent call simply cannot write anything.
--
-- SAFETY
--   Additive only: one new table, no change to any existing table, no data
--   touched. user_data_delete() is replaced with a superset that also removes the
--   consent row, so account deletion still leaves no trace.
-- ============================================================

create table if not exists public.user_consent (
  user_id      text        primary key,
  analytics    boolean     not null default false,
  decided_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

alter table public.user_consent enable row level security;
revoke all on public.user_consent from anon, authenticated;
grant select, insert, update, delete on public.user_consent to service_role;

-- ------------------------------------------------------------------
-- Reads the decision. Absent row = no consent (fail closed).
-- ------------------------------------------------------------------
create or replace function public.user_consent_get(p_user_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select analytics from public.user_consent where user_id = p_user_id),
    false
  );
$$;

-- ------------------------------------------------------------------
-- Records the decision. Also the single write the app makes before any data
-- endpoint will accept anything.
-- ------------------------------------------------------------------
create or replace function public.user_consent_set(p_user_id text, p_analytics boolean)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_user_id is null or p_user_id = '' then
    raise exception 'user_id is required';
  end if;

  insert into public.user_consent (user_id, analytics, decided_at, updated_at)
  values (p_user_id, coalesce(p_analytics, false), now(), now())
  on conflict (user_id) do update
    set analytics = excluded.analytics,
        updated_at = now();

  -- Withdrawing consent removes what was already stored, immediately: a
  -- listener who opts out must not keep their history on our side.
  if not coalesce(p_analytics, false) then
    perform public.user_data_delete(p_user_id);
  end if;

  return coalesce(p_analytics, false);
end;
$$;

-- ------------------------------------------------------------------
-- Account deletion now also removes the consent row itself.
-- ------------------------------------------------------------------
create or replace function public.user_data_delete(p_user_id text)
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.track_plays where user_id = p_user_id;
  delete from public.user_likes where user_id = p_user_id;
  delete from public.user_playlists where user_id = p_user_id;
  delete from public.user_preferences where user_id = p_user_id;
  delete from public.user_consent where user_id = p_user_id;
$$;

revoke execute on function public.user_consent_get(text) from public, anon, authenticated;
revoke execute on function public.user_consent_set(text, boolean) from public, anon, authenticated;
revoke execute on function public.user_data_delete(text) from public, anon, authenticated;
grant execute on function public.user_consent_get(text) to service_role;
grant execute on function public.user_consent_set(text, boolean) to service_role;
grant execute on function public.user_data_delete(text) to service_role;

-- ------------------------------------------------------------------
-- CONFIRM (read-only)
-- ------------------------------------------------------------------
select table_name from information_schema.tables
where table_schema = 'public' and table_name = 'user_consent';
