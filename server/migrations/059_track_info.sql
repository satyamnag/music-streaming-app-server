-- ============================================================
-- MIGRATION 059: per-track information shown by the app's (i) dialog
-- Run this in the Supabase SQL editor.
--
-- WHAT THIS ADDS
--   Four informational columns on the catalogue, all admin-editable and all
--   optional:
--
--     released_on    free text, e.g. "12 March 2025" or "2024".
--                    Deliberately TEXT, not DATE: the label the owner wants on
--                    the (i) dialog is a human one, and a DATE column would
--                    force a format decision the app would then have to undo.
--                    (The dialog already shows the track's created_at as
--                    "Released" when this column is empty.)
--     youtube_url    the track's own YouTube link.
--     channel_name   the channel that published it, e.g. "Soulful Bhakti Telugu".
--     writer         the lyricist/writer credit.
--     composer       the music/composer credit.
--
--   Title and Duration (seconds) already exist on `tracks` ('title',
--   'duration'); nothing is added for them.
--
-- WHAT IT DELIBERATELY DOES NOT DO
--   * Additive only: `add column if not exists`. No DROP, no DELETE, no UPDATE,
--     no change to any existing column or its default.
--   * No NOT NULL and no DEFAULT beyond NULL, so every existing row is valid the
--     moment this runs and nothing has to be back-filled.
--   * No index: these are read as part of a row the catalogue already fetches,
--     never filtered or sorted on.
--
-- ORDERING WITH THE APP
--   The Flutter app's catalogue query treats these columns as OPTIONAL: if they
--   are missing it retries the same query without them, and the (i) dialog simply
--   shows no row for an empty field. So the app can be released before or after
--   this migration runs — in either order nothing breaks, and the extra rows
--   appear as soon as the migration is applied and the admin fills them in.
-- ============================================================

alter table public.tracks add column if not exists released_on  text;
alter table public.tracks add column if not exists youtube_url  text;
alter table public.tracks add column if not exists channel_name text;
alter table public.tracks add column if not exists writer       text;
alter table public.tracks add column if not exists composer     text;

-- ------------------------------------------------------------------
-- CONFIRM (read-only)
-- ------------------------------------------------------------------
select column_name, data_type, is_nullable
from information_schema.columns
where table_schema = 'public'
  and table_name = 'tracks'
  and column_name in ('released_on', 'youtube_url', 'channel_name', 'writer', 'composer')
order by column_name;
