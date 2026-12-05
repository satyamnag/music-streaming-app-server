-- ============================================================
-- MIGRATION 060: per-track WALLPAPERS (phone home/lock screen)
-- Run this in the Supabase SQL editor.
--
-- WHAT THIS ADDS
--   track_wallpapers - one row per admin-uploaded wallpaper image for a track.
--   A track can have ANY number of rows; the app pages them.
--
--   Columns:
--     id           uuid, primary key
--     track_id     text, the catalogue id (tracks.id) - indexed
--     storage_path text, the R2 object key (images/...) the app resolves to a URL
--     width/height int, the uploaded pixel size, so the app can show the shape and
--                  sort/scale without downloading the image first
--     sort_order   int, the admin's order
--     created_at   timestamptz
--
-- WHY A SEPARATE TABLE AND NOT A COLUMN ON `tracks`
--   The owner asked for "as many as can be" per track. A JSONB column on the
--   catalogue would be read by the home screen on every fetch, inflating the
--   payload for a feature that is used only when the listener opens the wallpaper
--   sheet. This table is fetched ON DEMAND for one track, and the catalogue query
--   is untouched, so no existing screen changes shape or size.
--
-- ACCESS
--   RLS ON with a PUBLIC SELECT policy: the app reads this through the anon key,
--   the same way it reads `specials` and `featured_playlists` (migrations 027/029).
--   The policy is not optional - with RLS on and no policy, PostgREST answers a
--   SELECT with an empty set and the feature silently shows nothing.
--   Writes are service-role only: no insert/update/delete policy is granted to
--   anon or authenticated, and the admin server bypasses RLS.
--
-- SAFETY
--   Additive only: `create table if not exists` / `create index if not exists` /
--   `create policy` guarded by a catalogue check. No existing table, column, row
--   or policy is touched. Running it twice is a no-op.
-- ============================================================

create table if not exists public.track_wallpapers (
  id           uuid        primary key default gen_random_uuid(),
  track_id     text        not null,
  storage_path text        not null,
  width        integer     not null default 0,
  height       integer     not null default 0,
  sort_order   integer     not null default 0,
  created_at   timestamptz not null default now()
);

create index if not exists track_wallpapers_track_idx
  on public.track_wallpapers (track_id, sort_order, created_at);

comment on table public.track_wallpapers is
  'Admin-uploaded phone wallpapers per track. Portrait WebP, 0.42-0.58 w/h (9:21..9:16), >= 1080 px wide. Read by the app; written only by the admin server.';

alter table public.track_wallpapers enable row level security;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public'
      and tablename = 'track_wallpapers'
      and policyname = 'Track wallpapers are publicly readable'
  ) then
    create policy "Track wallpapers are publicly readable"
      on public.track_wallpapers for select
      using (true);
  end if;
end $$;

-- ------------------------------------------------------------------
-- CONFIRM (read-only)
-- ------------------------------------------------------------------
select table_name, column_name, data_type
from information_schema.columns
where table_schema = 'public' and table_name = 'track_wallpapers'
order by ordinal_position;

select policyname, cmd
from pg_policies
where schemaname = 'public' and tablename = 'track_wallpapers';
