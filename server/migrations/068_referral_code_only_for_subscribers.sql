-- ============================================================
-- MIGRATION 068: a referral code is never handed out to a non-subscriber
-- Run this in the Supabase SQL Editor (Dashboard > SQL Editor).
--
-- WHY THIS EXISTS
--   Owner rule (2026-12-12): the web app provides a referral code, a website
--   invite link and an Android invite link ONLY to someone who is a paid
--   subscriber right now - on the Razorpay (web) rail OR the Play (Android) rail.
--   Anyone who is not paid on either rail gets none of the three, strictly.
--
--   The web surface obeys that already: ReferralCard renders only when
--   useEntitlement() says active, and GET /api/razorpay/referral now nulls the
--   code unless subscription_entitlement_any_rail says active (both links are
--   BUILT from the code, so withholding the code withholds the links).
--
--   But `get_referral_summary` is granted to `anon`, and the anon key ships
--   inside the website bundle and the Android APK. Anyone holding it could read
--   any Clerk user id's code straight from the database, bypassing the server
--   rule. This migration closes that door: the function returns the code only
--   while the user is entitled on either rail.
--
-- WHAT IT DOES
--   Replaces `get_referral_summary(p_user_id)` so `code` is
--     - the user's code  when subscription_entitlement_any_rail() says active
--     - NULL             otherwise
--   The counts and money columns are unchanged, so support can still see a
--   lapsed affiliate's earnings history.
--
--   The stored row in `referral_codes` is NOT touched. A lapsed subscriber keeps
--   their code in the database, so links they already shared still resolve for
--   the friends who use them - this function simply stops handing the value back.
--
--   `get_or_create_referral_code` is deliberately NOT changed here. It is called
--   from the AFTER INSERT/UPDATE trigger added by migration 067, i.e. in the same
--   transaction as the subscription write, and it must never be able to refuse a
--   code at that moment. The rule is enforced where it matters: on every read.
--
-- SAFETY
--   * One `create or replace function`; no DROP TABLE, DELETE, TRUNCATE or UPDATE.
--   * `revoke/grant execute` are restated exactly as migration 003 set them
--     (anon + authenticated), so no caller loses access.
--   * Idempotent: re-running the file is a no-op.
-- ============================================================

create or replace function public.get_referral_summary(p_user_id text)
returns table (
  code text,
  referral_count bigint,
  pending_amount numeric,
  credited_amount numeric,
  total_amount numeric
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_entitled boolean;
begin
  if p_user_id is null or p_user_id = '' then
    return;
  end if;

  -- Paid on EITHER rail (Razorpay web or Play Android). Migration 046.
  select se.active into v_entitled
    from public.subscription_entitlement_any_rail(p_user_id) se
   limit 1;
  v_entitled := coalesce(v_entitled, false);

  return query
  select
    -- THE RULE: no code - and therefore no invite links - for a non-subscriber.
    case when v_entitled then rc.code else null end,
    (select count(*) from public.referral_attributions ra
       where ra.referrer_user_id = p_user_id)::bigint,
    coalesce((select sum(c.commission_amount) from public.commissions c
              where c.referrer_user_id = p_user_id and c.status = 'pending'), 0),
    coalesce((select sum(c.commission_amount) from public.commissions c
              where c.referrer_user_id = p_user_id
                and c.status in ('credited', 'paid')), 0),
    coalesce((select sum(c.commission_amount) from public.commissions c
              where c.referrer_user_id = p_user_id), 0)
  from public.referral_codes rc
  where rc.user_id = p_user_id;
end;
$$;

-- Restate the grants migration 003 set, so this replacement keeps the same
-- callers. The rule above is what protects the value now, not the grant.
--
-- `service_role` MUST be named explicitly. Migration 003 only granted anon and
-- authenticated, and the server's own call (server/app.js, supabase.rpc ->
-- service_role) worked solely because PostgreSQL lets PUBLIC execute new
-- functions. The `revoke ... from public` below removes that implicit grant, so
-- without the third entry that call would start failing with
-- "permission denied for function get_referral_summary".
revoke all on function public.get_referral_summary(text) from public;
grant execute on function public.get_referral_summary(text) to anon, authenticated, service_role;

-- ------------------------------------------------------------------
-- CONFIRM (read-only): a PAID user still sees their code.
-- Replace the user id with a known active subscriber.
-- ------------------------------------------------------------------
-- select public.get_or_create_referral_code('user_3N8GVc6hUUAV3PVYUJvK5ImhczF') as minted,
--        * from public.get_referral_summary('user_3N8GVc6hUUAV3PVYUJvK5ImhczF');

-- ------------------------------------------------------------------
-- CONFIRM (read-only): an UNPAID user gets NULL back, even though a code row
-- may exist. Expect code = null.
-- ------------------------------------------------------------------
-- select * from public.get_referral_summary('user_REPLACE_WITH_A_NON_SUBSCRIBER');

-- ------------------------------------------------------------------
-- ROLLBACK (restores migration 003 behaviour: code returned unconditionally)
--   Re-run migrations/003_referrals.sql's get_referral_summary definition.
-- ============================================================
