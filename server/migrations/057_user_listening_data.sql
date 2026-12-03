-- ============================================================
-- MIGRATION 057: customer listening data in Supabase
-- Run this in the Supabase SQL editor.
--
-- WHAT THIS ADDS (all new tables, nothing existing is altered)
--   user_likes            one row per (user, track) the listener liked
--   track_plays           append-only log: who played what, when, how long
--   user_playlists        a listener's playlists
--   user_playlist_tracks  the tracks in each playlist, in order
--   user_preferences      settings / queue state, as opaque JSON
--
-- WHAT IT DELIBERATELY DOES NOT DO
--   * It does not copy text out of the app. Track ids only; titles and covers
--     keep coming from the catalogue, so there is no second copy to drift.
--   * It does not expose anything to anon/authenticated. Every table is
--     service-role only; the browser reaches it through the API, which is where
--     the Clerk identity and the consent check live.
--   * It stores no IP, device id or user agent. A play row is who/what/when.
--
-- CONSENT
--   Consent is enforced by the API before it writes anything; these tables hold
--   only rows the API chose to send. Account deletion removes a user's rows
--   through public.user_data_delete().
--
-- SAFETY
--   Additive only: no DROP, no DELETE, no UPDATE of existing data, no column
--   added to an existing table.
-- ============================================================

-- ------------------------------------------------------------------
-- 1) Likes
-- ------------------------------------------------------------------
create table if not exists public.user_likes (
  user_id   text        not null,
  track_id  text        not null,
  liked_at  timestamptz not null default now(),
  primary key (user_id, track_id)
);

create index if not exists user_likes_track_idx on public.user_likes (track_id);

-- ------------------------------------------------------------------
-- 2) Play log (append-only; the source of truth for counts and stats)
-- ------------------------------------------------------------------
create table if not exists public.track_plays (
  id         bigserial   primary key,
  user_id    text        not null,
  track_id   text        not null,
  played_at  timestamptz not null default now(),
  seconds    numeric     not null default 0,
  completed  boolean     not null default false,
  -- Client-generated id for this play. It exists only so a retried upload can be
  -- recognised and ignored: without it, a flaky connection would inflate the
  -- play count every time the app resends a queued event.
  client_play_id text
);

create unique index if not exists track_plays_client_id_idx
  on public.track_plays (user_id, client_play_id)
  where client_play_id is not null;

create index if not exists track_plays_user_time_idx
  on public.track_plays (user_id, played_at desc);
create index if not exists track_plays_track_idx
  on public.track_plays (track_id);

-- ------------------------------------------------------------------
-- 3) Playlists
-- ------------------------------------------------------------------
create table if not exists public.user_playlists (
  id         uuid        primary key default gen_random_uuid(),
  user_id    text        not null,
  name       text        not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, name)
);

create table if not exists public.user_playlist_tracks (
  playlist_id uuid   not null references public.user_playlists(id) on delete cascade,
  track_id    text   not null,
  position    integer not null default 0,
  added_at    timestamptz not null default now(),
  primary key (playlist_id, track_id)
);

create index if not exists user_playlist_tracks_order_idx
  on public.user_playlist_tracks (playlist_id, position);

-- ------------------------------------------------------------------
-- 4) Preferences / queue state (opaque JSON: the app owns the shape)
-- ------------------------------------------------------------------
create table if not exists public.user_preferences (
  user_id    text        primary key,
  data       jsonb       not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

-- ------------------------------------------------------------------
-- 5) Lock everything down: service role only, like the click logs.
-- ------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array[
    'user_likes', 'track_plays', 'user_playlists',
    'user_playlist_tracks', 'user_preferences'
  ]
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select, insert, update, delete on public.%I to service_role', t);
  end loop;
end $$;

grant usage, select on sequence public.track_plays_id_seq to service_role;

-- ------------------------------------------------------------------
-- 6) Write helpers. Each is idempotent and returns the resulting state,
--    so a retried upload can never double-count or duplicate.
-- ------------------------------------------------------------------

/** Records one play. Returns TRUE when it was written, FALSE when this exact
 *  play (same client_play_id) was already recorded - so a retried upload is a
 *  no-op instead of a second count. */
create or replace function public.user_record_play(
  p_user_id  text,
  p_play_id  text,
  p_track_id text,
  p_played_at timestamptz,
  p_seconds  numeric,
  p_completed boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rows integer;
begin
  if p_user_id is null or p_user_id = '' or p_track_id is null or p_track_id = '' then
    raise exception 'user_id and track_id are required';
  end if;

  insert into public.track_plays
    (user_id, track_id, played_at, seconds, completed, client_play_id)
  values
    (p_user_id, p_track_id, coalesce(p_played_at, now()),
     coalesce(p_seconds, 0), coalesce(p_completed, false),
     nullif(p_play_id, ''))
  on conflict (user_id, client_play_id) where client_play_id is not null
  do nothing;

  get diagnostics v_rows = row_count;
  return v_rows > 0;
end;
$$;

/** Likes are a set: setting true inserts, false deletes. Idempotent both ways. */
create or replace function public.user_set_like(
  p_user_id text,
  p_track_id text,
  p_liked boolean
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_liked then
    insert into public.user_likes (user_id, track_id)
    values (p_user_id, p_track_id)
    on conflict (user_id, track_id) do nothing;
  else
    delete from public.user_likes where user_id = p_user_id and track_id = p_track_id;
  end if;
  return coalesce(p_liked, false);
end;
$$;

/** Replaces a user's playlists in one transaction from a JSON document, so the
 *  app can upload its whole local set without merge conflicts. */
create or replace function public.user_replace_playlists(
  p_user_id text,
  p_playlists jsonb
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_playlist jsonb;
  v_track    jsonb;
  v_id       uuid;
  v_count    integer := 0;
begin
  delete from public.user_playlists where user_id = p_user_id;

  for v_playlist in select * from jsonb_array_elements(coalesce(p_playlists, '[]'::jsonb))
  loop
    insert into public.user_playlists (user_id, name)
    values (p_user_id, coalesce(v_playlist->>'name', 'Playlist'))
    returning id into v_id;

    for v_track in select * from jsonb_array_elements(coalesce(v_playlist->'trackIds', '[]'::jsonb))
    loop
      insert into public.user_playlist_tracks (playlist_id, track_id, position)
      values (v_id, trim(both '"' from v_track::text), v_count)
      on conflict (playlist_id, track_id) do nothing;
      v_count := v_count + 1;
    end loop;
  end loop;

  return v_count;
end;
$$;

/** How many times each of the requested tracks has been played, across the app. */
create or replace function public.track_play_totals(p_track_ids text[])
returns table (track_id text, plays bigint)
language sql
stable
security definer
set search_path = public
as $$
  select tp.track_id, count(*)::bigint as plays
  from public.track_plays tp
  where tp.track_id = any(coalesce(p_track_ids, array[]::text[]))
  group by tp.track_id;
$$;

/** Everything the My Bhakti screen needs for one user, in one round trip. */
create or replace function public.user_listening_stats(p_user_id text)
returns table (
  total_plays   bigint,
  total_seconds numeric,
  distinct_tracks bigint,
  active_days   bigint,
  current_streak integer,
  last_played_at timestamptz
)
language sql
stable
security definer
set search_path = public
as $$
  with days as (
    select distinct (played_at at time zone 'Asia/Kolkata')::date as day
    from public.track_plays where user_id = p_user_id
  ),
  streaks as (
    select day, day - (row_number() over (order by day))::int as grp from days
  ),
  latest as (
    select grp, count(*)::int as len, max(day) as last_day
    from streaks group by grp order by last_day desc limit 1
  )
  select
    (select count(*) from public.track_plays where user_id = p_user_id),
    coalesce((select sum(seconds) from public.track_plays where user_id = p_user_id), 0),
    (select count(distinct track_id) from public.track_plays where user_id = p_user_id),
    (select count(*) from days),
    coalesce((select len from latest), 0),
    (select max(played_at) from public.track_plays where user_id = p_user_id);
$$;

/** Account deletion: removes every trace this feature wrote for one user. */
create or replace function public.user_data_delete(p_user_id text)
returns void
language sql
security definer
set search_path = public
as $$
  delete from public.track_plays where user_id = p_user_id;
  delete from public.user_likes where user_id = p_user_id;
  delete from public.user_playlists where user_id = p_user_id;
  delete from public.user_preferences where user_id = p_user_id;
$$;

-- ------------------------------------------------------------------
-- 7) Execution rights: service role only.
-- ------------------------------------------------------------------
do $$
declare f text;
begin
  foreach f in array array[
    'public.user_record_play(text, text, text, timestamptz, numeric, boolean)',
    'public.user_set_like(text, text, boolean)',
    'public.user_replace_playlists(text, jsonb)',
    'public.track_play_totals(text[])',
    'public.user_listening_stats(text)',
    'public.user_data_delete(text)'
  ]
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;

-- ------------------------------------------------------------------
-- CONFIRM (read-only)
-- ------------------------------------------------------------------
select table_name from information_schema.tables
where table_schema = 'public' and table_name in (
  'user_likes', 'track_plays', 'user_playlists',
  'user_playlist_tracks', 'user_preferences'
)
order by table_name;
