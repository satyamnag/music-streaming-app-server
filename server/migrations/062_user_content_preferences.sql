-- ============================================================
-- MIGRATION 062: Account-level content language (Clerk-keyed)
-- Run this in the Supabase SQL Editor (Dashboard > SQL Editor).
--
-- WHY THIS EXISTS AT ALL, AND WHY NOT `user_profiles`
--   Migration 061 added `user_profiles.content_language`, but that table is
--   keyed by `id uuid` (it was created for Supabase auth users). This app
--   authenticates with CLERK, whose user ids look like `user_3HyLFq...` - not
--   UUIDs - so an upsert with a Clerk id fails with
--   `invalid input syntax for type uuid`. That is also why the pre-existing
--   GET/POST /api/user-profile routes return 500 for every real account.
--
--   `user_preferences` is the table that IS keyed by Clerk id, but the HTTP
--   route in front of it is gated on the listener's ANALYTICS consent and
--   replaces the whole `data` blob, so a language choice stored there could be
--   wiped by either the consent gate or a client writing that blob.
--
--   Hence this small dedicated table: text key, one row per account, no consent
--   entanglement, nothing else touched.
--
-- SHAPE
--   `user_id` is the Clerk user id (text). `content_language` is the catalogue
--   language name ("Telugu", "Sanskrit", ...) or NULL for "All languages".
--   Free text on purpose: the admin can add a language tomorrow without DDL.
--
-- RLS
--   Enabled with NO policies: only the server's service role reads or writes it,
--   exactly like the other server-managed tables. A client can never read another
--   listener's preference.
--
-- Additive and safe: creates one new table and touches nothing that already
-- exists. Migration 061's column is left in place (dropping a column a deployed
-- server might still reference is not worth the risk); it is simply unused.
-- ============================================================

create table if not exists public.user_content_preferences (
  user_id text primary key,
  content_language text,
  updated_at timestamptz not null default now()
);

alter table public.user_content_preferences enable row level security;

-- ------------------------------------------------------------------
-- Verify (expect one row: user_content_preferences)
-- ------------------------------------------------------------------
select table_name
from information_schema.tables
where table_schema = 'public'
  and table_name = 'user_content_preferences';
