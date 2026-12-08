-- ============================================================
-- MIGRATION 065: admin sequencing for the "<Language> Songs" shelves
-- Run this in the Supabase SQL Editor (Dashboard > SQL Editor).
--
-- WHY THIS EXISTS
--   Owner's round-5 item 9: the Language Specific Songs rows (Telugu Songs,
--   Sanskrit Songs, ...) are auto-grouped from `tracks.language`, so their order is
--   whatever the catalogue happens to return. The admin must be able to sequence
--   the tracks in each language, exactly as they already can for an album
--   (`album_songs.position`, migration 015) and for a featured playlist.
--
--   This mirrors that pattern instead of inventing a new one: one row per
--   (language, track) with a position, and the order of the positions IS the order
--   the list plays.
--
-- SHAPE
--   `language` is the catalogue language NAME exactly as stored on
--   `tracks.language` ("Telugu", "Sanskrit", ...). Matching by name rather than by
--   id is deliberate: the language shelves are already grouped by that string, and
--   a renamed/new language in the admin needs no migration.
--
--   There is no foreign key to a languages table because none exists. The FK to
--   `tracks` is real, so a deleted track cannot leave an orphan row.
--
-- RLS
--   Publicly readable, exactly like `album_songs` (migration 015): the app's local
--   server reads it through the ANON key, which is how the ordering reaches the
--   listener. Writes stay admin-only - no insert/update/delete policy, so only the
--   service role can change the sequence.
--
-- SAFETY
--   Additive only: one new table, two indexes, one select policy. No existing
--   table, column, policy or row is touched. Every statement is idempotent, so
--   re-running is safe.
--
--   An EMPTY table means "no custom order", and the app keeps the catalogue order
--   it already shows - so the app can ship before or after this migration runs and
--   nothing changes visually until the admin saves a sequence.
-- ============================================================

create table if not exists public.language_song_order (
  language   text not null,
  track_id   uuid not null references public.tracks(id) on delete cascade,
  position   integer not null default 0,
  created_at timestamptz not null default now(),
  primary key (language, track_id)
);

alter table public.language_song_order enable row level security;

drop policy if exists "language_song_order is publicly readable" on public.language_song_order;
create policy "language_song_order is publicly readable"
  on public.language_song_order
  for select
  using (true);

create index if not exists language_song_order_language_idx
  on public.language_song_order (language, position);
create index if not exists language_song_order_track_idx
  on public.language_song_order (track_id);

-- ------------------------------------------------------------------
-- CONFIRM (read-only): expect the three columns
-- ------------------------------------------------------------------
select column_name, data_type, is_nullable
from information_schema.columns
where table_schema = 'public'
  and table_name = 'language_song_order'
order by column_name;
