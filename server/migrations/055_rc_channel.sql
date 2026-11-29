-- ============================================================
-- MIGRATION 055: the "RC" channel link
-- Run this in the Supabase SQL editor.
--
-- WHAT THIS IS
--   A ninth brand-owned invite link, named RC, sitting beside Facebook,
--   Instagram, YouTube, WhatsApp, Pinterest, LinkedIn, TikTok and Email
--   Marketing. Same behaviour, same guarantees:
--     * https://soulfulbhakti.com/go/rc counts the click and 302s to the Play
--       Store with `utm_source=SBRCORG`, so a fresh install binds the RC code;
--     * RC is NOT an affiliate: its code belongs to the `channel_rc` identity,
--       which can never be an active subscriber, so the existing credit rule
--       refuses to pay ₹51 on it by construction. No new money rule exists and
--       nothing has to be switched off;
--     * RC never appears in the affiliate directory.
--
-- WHAT IT CHANGES
--   1. The click log's channel CHECK is widened to include 'rc'. Postgres cannot
--      alter a CHECK, so the old rule is replaced with an equivalent wider one.
--      No row, table, column or index is touched, and the file runs as one
--      transaction: if any statement fails, nothing changes.
--      (Supabase may warn about `drop constraint`. The dropped object is a
--       validation rule that is immediately re-created wider - it is not data.)
--   2. The RC code is seeded, idempotently.
--
-- SAFETY
--   * Idempotent: re-running changes nothing.
--   * No PII: the click log still stores channel, code, path and time only.
-- ============================================================

-- ------------------------------------------------------------------
-- 1) Widen the channel CHECK to include 'rc'.
--    Only check constraints that mention `channel` are touched.
-- ------------------------------------------------------------------
do $$
declare
  c record;
begin
  for c in
    select conname
    from pg_constraint
    where conrelid = 'public.referral_channel_clicks'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%channel%'
  loop
    execute format('alter table public.referral_channel_clicks drop constraint %I', c.conname);
  end loop;
end $$;

alter table public.referral_channel_clicks
  add constraint referral_channel_clicks_channel_check
  check (channel in (
    'facebook', 'instagram', 'youtube',
    'whatsapp', 'pinterest', 'linkedin', 'tiktok', 'email',
    'rc'
  ));

-- ------------------------------------------------------------------
-- 2) Seed the RC code. `channel_rc` is not a Clerk user, so it can never
--    satisfy "referrer must be an active subscriber".
-- ------------------------------------------------------------------
insert into public.referral_codes (user_id, code, channel, is_channel) values
  ('channel_rc', 'SBRCORG', 'rc', true)
on conflict (code) do update
  set channel = excluded.channel,
      is_channel = true;

-- ------------------------------------------------------------------
-- CONFIRM (read-only)
-- ------------------------------------------------------------------
select code, channel, is_channel
from public.referral_codes
where is_channel
order by channel;

select conname as channel_check, pg_get_constraintdef(oid) as definition
from pg_constraint
where conrelid = 'public.referral_channel_clicks'::regclass and contype = 'c';
