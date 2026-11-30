-- ============================================================
-- ROLLBACK for 045_specials_curated_banners.sql
-- Run this in the Supabase SQL Editor only if you want the eight
-- curated shelves gone again.
--
-- It deletes EXACTLY the eight ids that 045 creates, and nothing else.
-- `special_tracks` rows disappear with them through
-- `on delete cascade` on the foreign key, so no orphan membership is left.
--
-- The four shelves that existed before 045 live on other ids
-- (soulful-special, ganesh-special, krishna-special, rama-special) and are
-- untouched by this statement.
--
-- Idempotent: running it twice deletes nothing the second time.
-- ============================================================

begin;

delete from public.special_tracks
where special_id in (
  'best-of-bhakti',
  'soulful-melodies',
  'soulful-chanting',
  'daiva-namalu',
  'festive-bhakti',
  'sharanagati',
  'devi-vaibhavam',
  'venkatesa-vaibhavam'
);

delete from public.specials
where id in (
  'best-of-bhakti',
  'soulful-melodies',
  'soulful-chanting',
  'daiva-namalu',
  'festive-bhakti',
  'sharanagati',
  'devi-vaibhavam',
  'venkatesa-vaibhavam'
);

commit;

-- Verify: expect the four original shelves and nothing else.
select s.id, s.title, s.sort_order
from public.specials s
order by s.sort_order nulls last, s.id;
