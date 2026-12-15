-- MIGRATION 064: optional contact phone number for a listener
-- ------------------------------------------------------------------
-- The Profile screen lets a signed-in listener OPTIONALLY store a phone number
-- (country code + local number, default +91) so we can reach them about their
-- account. It is CONTACT data, not analytics: the number is only ever read back
-- by the same account, and it is deliberately NOT behind the analytics consent
-- gate that protects the listening tables.
--
-- One row per Clerk user id, like every other per-user table here.
create table if not exists public.user_phone (
  user_id      text primary key,
  country_code text not null default '+91',
  phone        text not null default '',
  updated_at   timestamptz not null default now()
);

-- Row level security: the app reaches this only through the server (service
-- role), exactly like track_plays / user_likes. No client ever talks to it
-- directly.
alter table public.user_phone enable row level security;
