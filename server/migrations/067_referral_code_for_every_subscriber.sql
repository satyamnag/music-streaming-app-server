-- ============================================================
-- MIGRATION 067: every active subscriber owns a referral code
-- Run this in the Supabase SQL Editor (Dashboard > SQL Editor).
--
-- WHY THIS EXISTS
--   A referral code was only ever minted when something ASKED for one, and the
--   only thing that asked was the website's /account page
--   (GET /api/razorpay/referral -> get_or_create_referral_code). A listener who
--   paid in the ANDROID app and never opened that page therefore had NO code at
--   all - which in the database looks identical to "not a subscriber" (owner
--   report, 2026-12-12: "if this user is a paid subscriber then why are we not
--   providing her referral code").
--
--   Being subscribed must BE the entitlement to a code, not a consequence of
--   which screen was visited. This migration makes that true at the database
--   level, so it holds for every writer: this server, the webhooks, a future
--   service, and a human in the SQL editor. The application-side mint
--   (server/app.js readEntitlement) is the fast path; this trigger is the
--   guarantee.
--
-- WHAT IT DOES
--   1) A trigger function that mints the code when a subscription row is (or
--      becomes) ENTITLED, using the same grace policy the entitlement function
--      already applies (migration 046):
--         active             -> entitled while current_end is null or in future
--         cancelled / paused -> entitled until current_end (they paid for it)
--         anything else      -> not entitled
--   2) AFTER INSERT OR UPDATE OF status, current_end triggers on BOTH rails, so
--      a Razorpay (web) subscriber and a Play (Android) subscriber are treated
--      identically.
--   3) A backfill that mints codes for every currently-entitled subscriber who
--      has none yet.
--
-- SAFETY
--   * Additive only: one function, four triggers (drop-if-exists then create),
--     and inserts into `referral_codes`. No DROP TABLE, no DELETE, no TRUNCATE,
--     no UPDATE or removal of any existing row.
--   * The mint is wrapped in an exception block that only RAISEs a WARNING, so a
--     referral problem can NEVER block or fail a subscription write.
--   * `get_or_create_referral_code` is already idempotent (SELECT first, INSERT
--     only when missing) and never touches channel codes (is_channel = true).
--   * Re-running this file is safe: `create or replace`, `drop trigger if
--     exists`, and the backfill's NOT EXISTS guard.
-- ============================================================

-- ------------------------------------------------------------------
-- 1) Trigger function: mint a code when a subscription row is entitled
-- ------------------------------------------------------------------
create or replace function public.subscription_active_referral_code()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user   text;
  v_active boolean;
begin
  v_user := coalesce(new.user_id, '');
  if v_user = '' then
    return new;
  end if;

  -- Same entitlement rule as public.subscription_entitlement_any_rail.
  v_active := case
    when new.status = 'active' then (new.current_end is null or new.current_end >= now())
    when new.status in ('cancelled', 'paused') then (coalesce(new.current_end, now()) >= now())
    else false
  end;

  if v_active then
    begin
      -- Idempotent: returns the existing code, inserts only when missing.
      perform public.get_or_create_referral_code(v_user);
    exception when others then
      -- A referral problem must never fail the subscription write that caused it.
      raise warning 'referral code not minted for %: %', v_user, sqlerrm;
    end;
  end if;

  return new;
end;
$$;

-- ------------------------------------------------------------------
-- 2) Attach it to BOTH rails
-- ------------------------------------------------------------------
drop trigger if exists trg_play_subscription_referral_code on public.play_subscriptions;
create trigger trg_play_subscription_referral_code
  after insert or update of status, current_end on public.play_subscriptions
  for each row execute function public.subscription_active_referral_code();

drop trigger if exists trg_razorpay_subscription_referral_code on public.razorpay_subscriptions;
create trigger trg_razorpay_subscription_referral_code
  after insert or update of status, current_end on public.razorpay_subscriptions
  for each row execute function public.subscription_active_referral_code();

-- ------------------------------------------------------------------
-- 3) BACKFILL: mint codes for every entitled subscriber who has none
--
--    Returns one row per subscriber that got a code, with the email when we know
--    it, so this doubles as the report of what was fixed.
-- ------------------------------------------------------------------
with entitled as (
  select ps.user_id
    from public.play_subscriptions ps
   where case
           when ps.status = 'active' then (ps.current_end is null or ps.current_end >= now())
           when ps.status in ('cancelled', 'paused') then (coalesce(ps.current_end, now()) >= now())
           else false
         end
  union
  select rs.user_id
    from public.razorpay_subscriptions rs
   where case
           when rs.status = 'active' then (rs.current_end is null or rs.current_end >= now())
           when rs.status in ('cancelled', 'paused') then (coalesce(rs.current_end, now()) >= now())
           else false
         end
)
select e.user_id,
       d.email,
       public.get_or_create_referral_code(e.user_id) as code
  from entitled e
  left join public.user_directory d on d.user_id = e.user_id
 where not exists (
   select 1
     from public.referral_codes rc
    where rc.user_id = e.user_id
      and rc.is_channel is not true
 )
 order by d.email nulls last;

-- ------------------------------------------------------------------
-- 4) CONFIRM (read-only): expect two rows, one trigger per rail
-- ------------------------------------------------------------------
select event_object_table as rail_table,
       trigger_name,
       event_manipulation,
       action_timing
  from information_schema.triggers
 where trigger_schema = 'public'
   and trigger_name in (
     'trg_play_subscription_referral_code',
     'trg_razorpay_subscription_referral_code'
   )
 order by event_object_table, event_manipulation;

-- ------------------------------------------------------------------
-- 5) CONFIRM (read-only): no entitled subscriber is left without a code
--    Expect 0.
-- ------------------------------------------------------------------
with entitled as (
  select ps.user_id from public.play_subscriptions ps
   where case
           when ps.status = 'active' then (ps.current_end is null or ps.current_end >= now())
           when ps.status in ('cancelled', 'paused') then (coalesce(ps.current_end, now()) >= now())
           else false end
  union
  select rs.user_id from public.razorpay_subscriptions rs
   where case
           when rs.status = 'active' then (rs.current_end is null or rs.current_end >= now())
           when rs.status in ('cancelled', 'paused') then (coalesce(rs.current_end, now()) >= now())
           else false end
)
select count(*) as entitled_subscribers_without_a_code
  from entitled e
 where not exists (
   select 1 from public.referral_codes rc
    where rc.user_id = e.user_id and rc.is_channel is not true
 );

-- ------------------------------------------------------------------
-- ROLLBACK (only if you ever need it; nothing else depends on these)
--   drop trigger if exists trg_play_subscription_referral_code on public.play_subscriptions;
--   drop trigger if exists trg_razorpay_subscription_referral_code on public.razorpay_subscriptions;
--   drop function if exists public.subscription_active_referral_code();
--
--   Codes already minted are NOT removed by the rollback: they are ordinary rows
--   in referral_codes and removing them would invalidate links people may have
--   shared. Delete specific rows only on purpose.
-- ============================================================
