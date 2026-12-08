-- ============================================================
-- MIGRATION 066: full-length MP3 source for custom ringtones
-- Run this in the Supabase SQL Editor (Dashboard > SQL Editor).
--
-- WHY THIS EXISTS
--   The owner's round-5 item 25 asks for the custom-ringtone picker to work over the
--   WHOLE song ("any piece of the track between 25-30 seconds", with a play/adjust
--   loop), instead of only over the short admin-supplied ringtone clip.
--
--   The app cuts clips by walking MPEG frame headers (`mp3_frames.dart`), and the
--   streamed original is `.opus`. Walking MP3 frames cannot cut opus, so "choose any
--   window of the whole song" needs a full-length MP3 on the catalogue. That is what
--   this column holds: an R2 object key for an optional, full-length MP3 **source**
--   per track.
--
--   The existing `ringtone_storage_path` is unchanged and still holds the short
--   ready-made clip. This adds a SECOND, optional file, so:
--     * a track with only the short clip behaves exactly as it does today;
--     * a track with a full source additionally offers window selection;
--     * a track with neither shows no ringtone action, as before.
--
-- SAFETY
--   Additive only: one nullable column, no default needed, no NOT NULL, no back-fill.
--   Every existing row stays valid the moment this runs, and nothing is dropped or
--   rewritten. The app and the admin both treat the column as OPTIONAL: if it is
--   missing they behave exactly as they did before this feature (the catalogue read
--   retries without unknown columns).
-- ============================================================

alter table public.tracks
  add column if not exists ringtone_source_storage_path text;

-- ------------------------------------------------------------------
-- CONFIRM (read-only): expect one row, text, nullable
-- ------------------------------------------------------------------
select column_name, data_type, is_nullable
from information_schema.columns
where table_schema = 'public'
  and table_name = 'tracks'
  and column_name = 'ringtone_source_storage_path';
