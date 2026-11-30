-- ============================================================
-- MIGRATION: eight curated "Specials" shelves (mood + deity coverage)
-- Run this in the Supabase SQL Editor (Dashboard > SQL Editor) once.
--
-- WHY THIS FILE EXISTS
--   The home Specials carousel is driven entirely by data since 027/029:
--   `specials` holds the shelf, `special_tracks` holds its ordered membership.
--   Today it holds four shelves (soulful-special, ganesh-special,
--   krishna-special, rama-special) with 2-3 tracks each. This adds eight
--   curated shelves whose membership is hand-picked, not keyword-derived.
--
-- WHAT IT TOUCHES
--   INSERT-only. It never updates or deletes an existing row:
--     * `specials`        -> 8 new ids, all absent today
--     * `special_tracks`  -> ordered membership for those 8 ids
--   Existing shelves, their titles, banners, sort_order and tracks are left
--   exactly as they are.
--
-- SAFETY PROPERTIES
--   1. Idempotent. `on conflict ... do nothing` everywhere, so re-running the
--      file changes nothing. It is safe to run twice.
--   2. Fail-closed. Track membership is resolved BY TITLE against `tracks`
--      rather than by pasted UUIDs, and each shelf then asserts its own row
--      count. If any title resolves to zero rows, or a shelf ends up short or
--      long, that shelf raises and the whole script rolls back -- so a typo can
--      never leave a shelf half-filled. Titles are unique in `tracks` today
--      (86 rows, 86 distinct titles, verified before writing this file).
--   3. No keyword leakage. Every shelf is created with match_keywords = false
--      and keywords = '', so its membership is exactly the list below. Nothing
--      arrives by keyword matching, and nothing can silently grow later.
--   4. Visibility. is_hidden = false, so the shelves appear on the next home
--      load. sort_order 0 puts "Best of Soulful Bhakti" first; 5..11 place the
--      rest after the four existing shelves (1..4) without moving them.
--   5. banner_url is deliberately left NULL. A shelf with no banner renders the
--      cover art of its first track (see _buildSpecials in
--      lib/modules/home/sections/specials.dart) -- a complete slide, not a
--      hole. Placeholder 8:3 WebP artwork for all eight ships in
--      docs/specials-banners/ and is attached through the admin panel's
--      "Upload banner" button, which is the only path allowed to write
--      banner_url.
--
-- ROLLBACK: server/migrations/045_specials_curated_banners_rollback.sql
-- ============================================================

begin;

-- ------------------------------------------------------------------
-- Best of Soulful Bhakti  (10 tracks)
-- ------------------------------------------------------------------
insert into public.specials (id, title, subtitle, keywords, match_keywords, sort_order, is_hidden)
values ('best-of-bhakti', 'Best of Soulful Bhakti', 'The strongest ten, across every deity', '', false, 0, false)
on conflict (id) do nothing;

do $$
declare
  sid  constant text := 'best-of-bhakti';
  want constant int  := 10;
  got  int;
begin
  insert into public.special_tracks (special_id, track_id, position)
  select sid, t.id, s.pos
  from (values
    ('Ganapati Namo Namami', 0),
    ('Gajamukha Ganapati', 1),
    ('Daiva Darshanam', 2),
    ('Andala Hamsapai', 3),
    ('Muddu Muddu Maatalatho', 4),
    ('Ravamma Mahalakshmi', 5),
    ('Jayati Jayati', 6),
    ('Bhadradri Ramayya Nidra Levayya', 7),
    ('Shiva Shankara Vinutha', 8),
    ('Haaratulettare Sreeraamuniki', 9)
  ) as s(title, pos)
  join public.tracks t on t.title = s.title
  on conflict (special_id, track_id) do nothing;

  select count(*) into got
  from public.special_tracks where special_id = sid;

  if got <> want then
    raise exception 'specials-banners: % expected % tracks, found % -- rolling back', sid, want, got;
  end if;
end $$;

-- ------------------------------------------------------------------
-- Soulful Melodies  (8 tracks)
-- ------------------------------------------------------------------
insert into public.specials (id, title, subtitle, keywords, match_keywords, sort_order, is_hidden)
values ('soulful-melodies', 'Soulful Melodies', 'Slow, melodic bhakti for quieter listening', '', false, 5, false)
on conflict (id) do nothing;

do $$
declare
  sid  constant text := 'soulful-melodies';
  want constant int  := 8;
  got  int;
begin
  insert into public.special_tracks (special_id, track_id, position)
  select sid, t.id, s.pos
  from (values
    ('Radha Manohara', 0),
    ('Chintalu Maakela', 1),
    ('Ramya Guna Dhama', 2),
    ('Maa Inti Daivama', 3),
    ('Shodasa Suguna Nidhi', 4),
    ('Intitho Raamuni Poolaata', 5),
    ('Raama Raamaa Yanare', 6),
    ('Kausalya Suta Raama', 7)
  ) as s(title, pos)
  join public.tracks t on t.title = s.title
  on conflict (special_id, track_id) do nothing;

  select count(*) into got
  from public.special_tracks where special_id = sid;

  if got <> want then
    raise exception 'specials-banners: % expected % tracks, found % -- rolling back', sid, want, got;
  end if;
end $$;

-- ------------------------------------------------------------------
-- Soulful Chanting  (8 tracks)
-- ------------------------------------------------------------------
insert into public.specials (id, title, subtitle, keywords, match_keywords, sort_order, is_hidden)
values ('soulful-chanting', 'Soulful Chanting', 'Mantras, stotras and kavachas', '', false, 6, false)
on conflict (id) do nothing;

do $$
declare
  sid  constant text := 'soulful-chanting';
  want constant int  := 8;
  got  int;
begin
  insert into public.special_tracks (special_id, track_id, position)
  select sid, t.id, s.pos
  from (values
    ('Ganesh Gayatri Mantra', 0),
    ('Om Vigneshwaraya Namah', 1),
    ('Sri Maha Ganapati', 2),
    ('Gan Gan Ganapati', 3),
    ('Gangadhara Suta', 4),
    ('Durgathi Nashini', 5),
    ('Urvi Jana Posini', 6),
    ('Swarna Kavacha', 7)
  ) as s(title, pos)
  join public.tracks t on t.title = s.title
  on conflict (special_id, track_id) do nothing;

  select count(*) into got
  from public.special_tracks where special_id = sid;

  if got <> want then
    raise exception 'specials-banners: % expected % tracks, found % -- rolling back', sid, want, got;
  end if;
end $$;

-- ------------------------------------------------------------------
-- Daiva Namalu  (8 tracks)
-- ------------------------------------------------------------------
insert into public.specials (id, title, subtitle, keywords, match_keywords, sort_order, is_hidden)
values ('daiva-namalu', 'Daiva Namalu', 'The Lord''s names, sung and repeated', '', false, 7, false)
on conflict (id) do nothing;

do $$
declare
  sid  constant text := 'daiva-namalu';
  want constant int  := 8;
  got  int;
begin
  insert into public.special_tracks (special_id, track_id, position)
  select sid, t.id, s.pos
  from (values
    ('Madhava Mukundha', 0),
    ('Veyi Naamaala', 1),
    ('Ramuni Keerthi', 2),
    ('Garuda Vahana', 3),
    ('Ramuniki Jai', 4),
    ('Chakkanaina Demuda!', 5),
    ('Namo Sapthagiri', 6),
    ('Krishna Anare', 7)
  ) as s(title, pos)
  join public.tracks t on t.title = s.title
  on conflict (special_id, track_id) do nothing;

  select count(*) into got
  from public.special_tracks where special_id = sid;

  if got <> want then
    raise exception 'specials-banners: % expected % tracks, found % -- rolling back', sid, want, got;
  end if;
end $$;

-- ------------------------------------------------------------------
-- Festive Bhakti  (8 tracks)
-- ------------------------------------------------------------------
insert into public.specials (id, title, subtitle, keywords, match_keywords, sort_order, is_hidden)
values ('festive-bhakti', 'Festive Bhakti', 'Utsavam, kalyanam, festival days', '', false, 8, false)
on conflict (id) do nothing;

do $$
declare
  sid  constant text := 'festive-bhakti';
  want constant int  := 8;
  got  int;
begin
  insert into public.special_tracks (special_id, track_id, position)
  select sid, t.id, s.pos
  from (values
    ('Dasara Sambaramu', 0),
    ('Srinivasa Kalyana Sambaram', 1),
    ('Nayanaa Nandamu', 2),
    ('Ramuni Mandiram', 3),
    ('Ramudu Vachadu Baala', 4),
    ('Kanaka Durga Teru', 5),
    ('Mangala Manare', 6),
    ('Kalyaanamu Loka Kalyaanamu', 7)
  ) as s(title, pos)
  join public.tracks t on t.title = s.title
  on conflict (special_id, track_id) do nothing;

  select count(*) into got
  from public.special_tracks where special_id = sid;

  if got <> want then
    raise exception 'specials-banners: % expected % tracks, found % -- rolling back', sid, want, got;
  end if;
end $$;

-- ------------------------------------------------------------------
-- Sharanagati  (8 tracks)
-- ------------------------------------------------------------------
insert into public.specials (id, title, subtitle, keywords, match_keywords, sort_order, is_hidden)
values ('sharanagati', 'Sharanagati', 'Songs of surrender and refuge', '', false, 9, false)
on conflict (id) do nothing;

do $$
declare
  sid  constant text := 'sharanagati';
  want constant int  := 8;
  got  int;
begin
  insert into public.special_tracks (special_id, track_id, position)
  select sid, t.id, s.pos
  from (values
    ('Gopala Baala', 0),
    ('Girija Thanaya', 1),
    ('Tolutha Pada Vandyudu', 2),
    ('Balamante Needayya', 3),
    ('Niluvadu Manasu', 4),
    ('Maya Kadali', 5),
    ('Sukha Madhuvu Kadalilo', 6),
    ('Sharanantini', 7)
  ) as s(title, pos)
  join public.tracks t on t.title = s.title
  on conflict (special_id, track_id) do nothing;

  select count(*) into got
  from public.special_tracks where special_id = sid;

  if got <> want then
    raise exception 'specials-banners: % expected % tracks, found % -- rolling back', sid, want, got;
  end if;
end $$;

-- ------------------------------------------------------------------
-- Devi Vaibhavam  (9 tracks)
-- ------------------------------------------------------------------
insert into public.specials (id, title, subtitle, keywords, match_keywords, sort_order, is_hidden)
values ('devi-vaibhavam', 'Devi Vaibhavam', 'Durga, Kanaka Durga and the Devi''s glory', '', false, 10, false)
on conflict (id) do nothing;

do $$
declare
  sid  constant text := 'devi-vaibhavam';
  want constant int  := 9;
  got  int;
begin
  insert into public.special_tracks (special_id, track_id, position)
  select sid, t.id, s.pos
  from (values
    ('Jayati Jayati', 0),
    ('Andala Hamsapai', 1),
    ('Raja Rajeshwari', 2),
    ('Ennenno Rupamula', 3),
    ('Durgammaa!', 4),
    ('Shankari Yanare', 5),
    ('Kanaka Swaroopini', 6),
    ('Kanaka Durga Talli', 7),
    ('Kavalini Eleti', 8)
  ) as s(title, pos)
  join public.tracks t on t.title = s.title
  on conflict (special_id, track_id) do nothing;

  select count(*) into got
  from public.special_tracks where special_id = sid;

  if got <> want then
    raise exception 'specials-banners: % expected % tracks, found % -- rolling back', sid, want, got;
  end if;
end $$;

-- ------------------------------------------------------------------
-- Venkatesa Vaibhavam  (10 tracks)
-- ------------------------------------------------------------------
insert into public.specials (id, title, subtitle, keywords, match_keywords, sort_order, is_hidden)
values ('venkatesa-vaibhavam', 'Venkatesa Vaibhavam', 'Tirumala, Govinda and Srinivasa', '', false, 11, false)
on conflict (id) do nothing;

do $$
declare
  sid  constant text := 'venkatesa-vaibhavam';
  want constant int  := 10;
  got  int;
begin
  insert into public.special_tracks (special_id, track_id, position)
  select sid, t.id, s.pos
  from (values
    ('Daiva Darshanam', 0),
    ('Srinivasaa!', 1),
    ('Paada Poojalu', 2),
    ('Saati Neekevaru', 3),
    ('Ye Paadamu Thaakaga', 4),
    ('Sharanamayya Neeku', 5),
    ('Narayana!', 6),
    ('Tirumala Narayanaa!', 7),
    ('Tenela Tiyyani', 8),
    ('Kaladu kalatalu Teerchu', 9)
  ) as s(title, pos)
  join public.tracks t on t.title = s.title
  on conflict (special_id, track_id) do nothing;

  select count(*) into got
  from public.special_tracks where special_id = sid;

  if got <> want then
    raise exception 'specials-banners: % expected % tracks, found % -- rolling back', sid, want, got;
  end if;
end $$;

commit;

-- ------------------------------------------------------------------
-- Verify. Expect 8 rows, one per new shelf, with the counts shown.
-- ------------------------------------------------------------------
select s.id,
       s.title,
       s.sort_order,
       s.is_hidden,
       (s.banner_url is null) as banner_is_placeholder,
       count(st.track_id)     as tracks
from public.specials s
left join public.special_tracks st on st.special_id = s.id
group by s.id, s.title, s.sort_order, s.is_hidden, s.banner_url
order by s.sort_order nulls last, s.id;
