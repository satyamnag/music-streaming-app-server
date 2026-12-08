-- ============================================================
-- MIGRATION 061: Content language on the account profile
-- Run this in the Supabase SQL Editor (Dashboard > SQL Editor).
--
-- WHAT
--   Adds `content_language` to `user_profiles`: the catalogue language that the
--   listener chose on their phone ("Telugu", "Sanskrit", ...), or NULL for
--   "All languages".
--
-- WHY ITS OWN COLUMN
--   The generic `/api/me/preferences` blob (`user_preferences.data`) is gated on
--   the listener's ANALYTICS consent. A language choice is app functionality,
--   not analytics, so it must survive a listener who declined analytics - and it
--   must not be wiped by another client replacing the whole blob.
--
-- SHAPE
--   Free text on purpose: the catalogue's languages are derived from
--   `tracks.language` (currently Telugu and Sanskrit), and the admin can add
--   Hindi or Tamil tomorrow without a schema change. The server and the app both
--   cap it at 40 characters and reject control characters.
--
-- Additive and safe - existing profiles are unaffected, and NULL keeps today's
-- behaviour exactly ("All languages").
-- ============================================================

alter table public.user_profiles
  add column if not exists content_language text;

-- ------------------------------------------------------------------
-- Verify (expect exactly one row: content_language)
-- ------------------------------------------------------------------
select column_name, data_type
from information_schema.columns
where table_schema = 'public'
  and table_name = 'user_profiles'
  and column_name = 'content_language';
