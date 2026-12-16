-- ============================================================
-- MIGRATION 069: web-only single-use discount coupons
-- Run this in the Supabase SQL Editor (Dashboard > SQL Editor).
--
-- WHY THIS EXISTS
--   The owner wants the admin to hand out DISCOUNT coupons that can be redeemed
--   once, in the WEB APP ONLY (the Android app is untouched), with an admin-chosen
--   percentage (100% by default) and a visible Applied / Not applied status.
--
--   This is deliberately a NEW table, not `public.coupons`: that one is the
--   affiliate-attribution program (a code that credits a marketer, no discount).
--   Mixing the two would make one code mean two different things.
--
-- SHAPE
--   code         unique share code ("SB" + 10 uppercase hex, like referral codes)
--   percent      1..100, default 100 (the whole price)
--   status       'not_applied' until a successful web redemption, then 'applied'
--   applied_*    who/when/where it was redeemed, for the admin's audit trail
--   applied_rail constrained to 'web' - there is no Android redemption path
--
-- SAFETY
--   * Additive only: one new table + its index. Nothing existing is touched.
--   * The seed is guarded: it only inserts when the table is EMPTY, so re-running
--     this file never produces more than the 1000 codes the owner asked for.
--   * No RLS policies on purpose: anon/authenticated get nothing, so a coupon
--     can only ever be read or claimed through the admin server (service role).
--     The one-use claim is a conditional UPDATE, which is atomic in PostgreSQL.
-- ============================================================

create table if not exists public.discount_coupons (
  id            uuid primary key default gen_random_uuid(),
  code          text not null unique,
  percent       integer not null default 100 check (percent > 0 and percent <= 100),
  status        text not null default 'not_applied'
                  check (status in ('not_applied', 'applied')),
  applied_at    timestamptz,
  applied_user_id text,
  applied_rail  text check (applied_rail is null or applied_rail = 'web'),
  applied_ref   text,
  created_at    timestamptz not null default now()
);

create index if not exists discount_coupons_status_idx
  on public.discount_coupons (status);

create index if not exists discount_coupons_code_idx
  on public.discount_coupons (code);

alter table public.discount_coupons enable row level security;

-- Deliberately no policies: only the service role (the admin server) reads or
-- writes this table. A coupon is therefore impossible to enumerate or claim
-- straight from the anon key that ships in the web bundle and the APK.
revoke all on public.discount_coupons from anon, authenticated;
grant select, insert, update on public.discount_coupons to service_role;

-- ------------------------------------------------------------------
-- Seed exactly 1000 codes, ONLY if the table is empty (idempotent).
-- Codes use the same "SB" + 10 uppercase hex shape as referral codes.
-- ------------------------------------------------------------------
do $$
declare
  i int := 0;
begin
  if (select count(*) from public.discount_coupons) = 0 then
    while i < 1000 loop
      begin
        insert into public.discount_coupons (code)
        values ('SB' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10)));
        i := i + 1;
      exception when unique_violation then
        -- astronomically unlikely; retry this slot
        null;
      end;
    end loop;
  end if;
end $$;

-- ------------------------------------------------------------------
-- CONFIRM (read-only): expect exactly 1000 rows, all Not applied, all 100%.
-- ------------------------------------------------------------------
select count(*)                                 as total_coupons,
       count(*) filter (where status = 'applied') as applied,
       count(*) filter (where status = 'not_applied') as not_applied,
       min(percent)                              as min_percent,
       max(percent)                              as max_percent
  from public.discount_coupons;

-- ------------------------------------------------------------------
-- ROLLBACK (only if you ever need it)
--   drop table if exists public.discount_coupons;
-- ============================================================
