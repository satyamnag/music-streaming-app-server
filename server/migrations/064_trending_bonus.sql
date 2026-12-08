-- ============================================================
-- MIGRATION 064: admin "trending bonus" per track
-- Run this in the Supabase SQL Editor (Dashboard > SQL Editor).
--
-- WHY THIS EXISTS
--   The owner's round-5 item 10 replaces PINNING as the way to influence Top
--   Trending. Instead of hand-pinning a track above the play-count ranking, the
--   admin can add extra play count to a track, and Top Trending is ordered by
--   (real plays + bonus), highest first, for the whole catalogue.
--
--   The number is stored on the catalogue row itself rather than in a separate
--   table, because it is a property of the track: one integer, read with the same
--   row the app already fetches. A separate table would add a join to a hot path
--   to store one number.
--
-- SHAPE
--   `trending_bonus` is a non-negative integer, default 0. Negative values are
--   refused by the admin API (a bonus that DEMOTES a track is a different feature
--   and was not asked for); the column itself is plain integer so an existing row
--   is valid immediately.
--
-- SAFETY
--   Additive only: one nullable-by-default column with a DEFAULT, so every existing
--   row gets 0 and nothing has to be back-filled. No DROP, no DELETE, no UPDATE of
--   existing data, no change to any other column, no index (the value is read with
--   the row, never filtered or sorted on in SQL - the ordering happens on the
--   client and in the app-server aggregate).
--
-- ORDERING WITH THE APP
--   The Flutter catalogue query treats unknown columns as OPTIONAL: if this column
--   is missing it retries the same query without it and the app simply ranks by
--   real play count alone. So the app can be released before or after this
--   migration runs, in either order, and nothing breaks.
-- ============================================================

alter table public.tracks
  add column if not exists trending_bonus integer not null default 0;

-- ------------------------------------------------------------------
-- CONFIRM (read-only): expect one row, integer, not nullable, default 0
-- ------------------------------------------------------------------
select column_name, data_type, is_nullable, column_default
from information_schema.columns
where table_schema = 'public'
  and table_name = 'tracks'
  and column_name = 'trending_bonus';
