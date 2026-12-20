-- ============================================================
-- MIGRATION 070: back-fill track info credits (composer, writer,
-- channel) and the release date for every track in the catalogue.
-- Run this in the Supabase SQL editor.
--
-- WHAT THIS DOES
--   For ALL tracks, sets three shared credits:
--     composer     = Shri Karthik Chandan Palepu
--     writer       = Dr. Sri Ramakantha Rao Chakalakonda
--     channel_name = Soulful Bhakti Telugu
--   and sets released_on to each track's OWN release date, taken
--   from the row's created_at date part (UTC, YYYY-MM-DD). This is
--   the exact value the app's (i) dialog already shows when the
--   admin has not typed a release date (TrackInfo.releasedDateLabel).
--
-- SAFETY
--   * Every UPDATE is keyed by the track's immutable id (not title),
--     so no row can be matched ambiguously.
--   * Additive/idempotent: re-running rewrites the same values.
--   * No DROP, no DELETE, no schema change; the columns already exist
--     (migration 059).
--   * The whole file runs as one transaction: if any statement fails,
--     nothing changes.
-- ============================================================

begin;

-- Andala Hamsapai
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-12'
  where id = '56e57058-671d-415c-b0b6-e48313f8459e';

-- Balamante Needayya
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-29'
  where id = 'cec6771f-3ed6-41e5-bad6-221272125346';

-- Bhadradri Ramayya Nidra Levayya
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = '46f72d20-a7b8-4b9f-be07-7bd2342baf5a';

-- Bramhandamuga
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '9273f7a6-497d-4d9d-960c-978e7dc60b07';

-- Chakkanaina Demuda!
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-03'
  where id = 'e464bdcd-5e62-4b8d-8537-5af2a4122c2c';

-- Chethulethi
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '27d0cb73-b915-4df7-80cc-c0b9a7ca07de';

-- Chintaamani Ganapathi
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = 'd7052764-f081-4afc-a44c-bf06f38fb0d9';

-- Chintalu Maakela
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = 'b6811a3e-2005-4fd9-bb49-89b4f51e3aed';

-- Dagagalada
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = 'bc846776-dbdc-45c5-b725-076c22e1ba45';

-- Daiva Darshanam
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-15'
  where id = '6623217b-e222-4a7a-ad34-562237e8cb30';

-- Darshanamu Neeyara
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-01'
  where id = '72029c9c-9ed0-43c5-a0c0-f0744a98c61d';

-- Dasara Sambaramu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-08'
  where id = '420a5957-06fc-4567-96a0-90ad313af856';

-- Durgammaa!
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-08'
  where id = '6f8de1d3-a5f7-47df-bee3-601cd362860b';

-- Durgathi Nashini
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-08'
  where id = 'dcd9bdfd-435f-4ea7-9897-81799fe0de6c';

-- Emi Jarigina
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = 'af0201e4-c551-458a-80a3-a756f66f2000';

-- Ennenno Rupamula
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-16'
  where id = '5043ce44-7e64-43a9-9b74-306500dae954';

-- Gajamukha Ganapati
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = 'e67b1a3e-47cb-460c-a8dc-f9675b6b0e24';

-- Gajaraja Vandana
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = '0ed33a4d-6073-4074-8059-5b3e4a533f0e';

-- Gam Gananatha!
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-26'
  where id = 'e8533a95-556c-4f2b-b1a5-9737e25abaa4';

-- Gan Gan Ganapati
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = '35650605-a949-45e2-b4ad-b89f04c12a46';

-- Ganapati Namo Namami
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-26'
  where id = '1df224f3-9217-458a-998a-b32c10fddf08';

-- Ganesh Gayatri Mantra
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-03'
  where id = 'f64c8a76-2b7e-4e85-8bc6-863b6daf9120';

-- Gangadhara Suta
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-03'
  where id = 'f1f79781-6e0f-4160-a50f-f5b0c16dd849';

-- Garuda Vahana
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-29'
  where id = '532be16a-d528-4c98-bbda-088b0b92c015';

-- Girija Priyanandana
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-26'
  where id = '870e506c-8c27-48fb-9283-5c93629277d5';

-- Girija Thanaya
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = '1d46aad9-4d75-4a9b-a714-e3f4cfc049e0';

-- Gopala Baala
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-07-28'
  where id = '9f2a7923-142f-49e5-bd3b-bff886b8d7a5';

-- Haaratulettare Sreeraamuniki
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = 'bce82f52-744d-4a97-b9eb-7588381b11c5';

-- Harisri
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = 'a2c39a44-2c46-4780-8276-5f46ffeef823';

-- Intitho Raamuni Poolaata
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = '511f75ae-4070-4ca8-aaec-9c2aaec78bfc';

-- Jalajakshi
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '5a1c55d4-58c8-415b-8718-879517c89f7d';

-- Jaya Jaya Raam
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-02'
  where id = '506dbeaa-383b-4bc2-8089-9c37d6689705';

-- Jayati Jayati
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-08'
  where id = '4bb8ff5e-8f42-4698-b9f9-ab40ca4edef1';

-- Kaladu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = 'd1928b07-9aa5-4cbe-826a-5c62a5d5b57e';

-- Kaladu kalatalu Teerchu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = '109953c7-c67a-422e-be3a-992e85aaabaf';

-- Kalyaanamu Loka Kalyaanamu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = 'de72c527-14cb-4eae-91ca-eaebd9774d4a';

-- Kanaka Durga Talli
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-08'
  where id = 'edd4d0e1-f4a2-41af-a8f3-07fbb65e42b0';

-- Kanaka Durga Teru
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-11'
  where id = '457d5c90-1697-4f00-aa6c-25cb59e6f5d9';

-- Kanaka Swaroopini
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-08'
  where id = '7b9e98c9-552f-4c6f-b6a2-2c4b1096be9e';

-- Kausalya Suta Raama
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = '7e5fc9fb-3906-4942-95f3-8c94f1de2d53';

-- Kavalini Eleti
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-16'
  where id = '72e585fd-7a6e-42ff-a8e6-d56a9a836f33';

-- Kondalanundi
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '28d85cca-c369-40a9-a0df-62c66faa153d';

-- Krishna Anare
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = '8dbf1773-834b-47e0-989b-3da9281651a7';

-- Maa Inti Daivama
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-02'
  where id = 'c2b66e01-51c2-4256-b7cd-ce5991c28085';

-- Madhava Mukundha
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-08'
  where id = '83a327df-e6c4-43f1-99a3-d89603ee0ea1';

-- Madvacharya Nutha
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = '096913eb-9543-4620-96c5-bddb8e734eea';

-- Malle Maalalu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = '307da6bf-bee1-41b2-94b0-bfafc2c86f2d';

-- Mangala Ganapati
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = '3ded1bf7-e52b-4e05-babf-a27b4959f6c3';

-- Mangala Manare
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-12'
  where id = '091900a4-5b93-404c-a4f3-88b5a054349d';

-- Mangalam Sia Raama Chandraa!
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-01'
  where id = 'c616509c-f19d-4fb9-beb4-b1ecb70bb73c';

-- Margasira Maasa Manchi Rojulu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-12-16'
  where id = '7eb8a7bb-3a45-4993-abc0-76b91a84bb56';

-- Maya Kadali
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-07-28'
  where id = '4de55cb8-d196-4ef1-883a-ac2397789e32';

-- Muddu Muddu Maatalatho
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = '7517c3b2-329d-449c-95d1-efb3f473bdf3';

-- Naadi Needenna
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '2147c9b7-70fc-4748-a615-a146de53902a';

-- Namo Sapthagiri
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-15'
  where id = 'd5fa9263-ffd2-4a91-a561-4ad19bd647e1';

-- Narayana!
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-27'
  where id = 'e7cbba39-2c2b-43ff-8ebd-c0a35f89fef0';

-- Nayanaa Nandamu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-29'
  where id = '99e3b943-c7da-4cd5-af0f-d43c14022799';

-- Niluvadu Manasu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-02'
  where id = 'b3859db5-847f-43f2-b148-196ebd823873';

-- Ninuganti
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '4c9a9111-7af4-44df-9791-e82445baee35';

-- Om Vigneshwaraya Namah
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = '5b3d7167-0ff8-4fb2-a4ac-cf7404c655f5';

-- Paada Poojalu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-27'
  where id = '975d963b-434d-49e8-9d03-00fe2bc36717';

-- Palamunchina
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '3533c3c1-c045-4645-ac39-ff657fce6927';

-- Para Apara
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '2e9c470f-6cdb-493b-973d-e8da931ddf56';

-- Pattabhi Raamuni
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-01'
  where id = '50320a38-84ed-4da5-afe2-95dab5ab2b61';

-- Peru Teliyakunna
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-01'
  where id = '6bae22b4-73e4-4216-8477-c3634d1911be';

-- Raama Raamaa Yanare
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = '48f91073-c68f-40f8-8e6b-dc4bafbdfe6a';

-- Raama Raamayani
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-17'
  where id = '4de79d9e-a614-469f-9013-ba28845484b6';

-- Raavayya Maa Intiki
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = '73550464-ec66-45d1-8ef5-1d14f06f7535';

-- Radha Manohara
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-08'
  where id = 'f6c029e0-1eac-4406-8c22-4df6108edf9a';

-- Raja Rajeshwari
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-12'
  where id = '5acc4cc9-1d1a-499e-8b27-21b3e0922e09';

-- Rama Naamamu Madhuramu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-01'
  where id = '2bdf7163-f40a-4c6e-83cb-d5da2c101d76';

-- Ramudu Vachadu Baala
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = '07f2934c-77f7-45d7-aa77-53ce15c7bbb3';

-- Ramuni Keerthi
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-29'
  where id = '09cfc133-78f6-4c24-8085-c3b3e29e9eff';

-- Ramuni Mandiram
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-29'
  where id = 'e9b49997-8835-4ca6-967e-38877540461b';

-- Ramuniki Jai
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-29'
  where id = '2fff9edc-611a-4d35-8cac-829f4ac5fb85';

-- Ramya Guna Dhama
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = 'c74a0c00-7fe8-4317-9d1b-4c0dff8da750';

-- Ravamma Mahalakshmi
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-15'
  where id = '7b8f8155-18f1-4aae-bc92-600d2686e0d6';

-- Ravi Vamsha Sudhaambhudi Soma
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = '48f53297-fe74-484a-9ead-d25dabaaee13';

-- Saati Neekevaru
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-07-28'
  where id = 'abfff122-865e-4da9-9b71-e098e07c3850';

-- Shankari Yanare
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-08'
  where id = 'af9b9dab-75c1-4357-ae6d-618739ac3d2d';

-- Sharanamayya Neeku
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-27'
  where id = '3b9f7769-9ab6-431c-9b9d-182c1db728ba';

-- Sharanantini
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-09'
  where id = 'ea788485-10ce-4988-a939-c3e46fcfae17';

-- Shiva Shankara Vinutha
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = 'f52eec91-6db7-4248-958d-108445ab245f';

-- Shodasa Suguna Nidhi
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-30'
  where id = 'c8e98873-3892-416d-be1c-bcfef9a8ff0c';

-- Sooryavamsha Ratna
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-29'
  where id = '016c7d6e-9654-4860-a3bf-1f1cd169e295';

-- Sri Maha Ganapati
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-12'
  where id = '2d5163f0-d89d-4407-8446-2a2d90f5c41d';

-- Srinivasa Kalyana Sambaram
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-29'
  where id = '9fda23a5-f49b-4d6d-8580-0e50da490321';

-- Srinivasaa!
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-27'
  where id = '765574b3-566f-4a72-b825-c078385c9425';

-- Sukha Madhuvu Kadalilo
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-08'
  where id = '592f01ec-6e19-4a10-a481-587e48e3c7da';

-- Swarna Kavacha
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-08'
  where id = 'bfe6e0c1-e482-4150-a6b0-7bc39ef0f04e';

-- Tenela Tiyyani
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-29'
  where id = '1267444f-c9bc-49bc-a563-b73e4640b5a4';

-- Thiruvenkata
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = 'fa8a78f7-af64-417a-8f89-2ec7807c27f4';

-- Tirumala Narayanaa!
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-27'
  where id = '62afd682-2c92-4a82-8ec0-21e49dbb4d82';

-- Tirumala Swami Darshanam
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '9c9f2b68-8b5b-4f12-93af-2da12cdbb69b';

-- Tolutha Pada Vandyudu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-26'
  where id = '977698bc-41f3-4641-ada6-4ef47c7fdaf5';

-- Urvi Jana Posini
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-10-16'
  where id = '84cbeb2f-53f3-4cbb-a8c6-945b6b0b63d7';

-- Vaade Veedu
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '0ca1dc04-a657-47f2-aede-20a25e0bcd2d';

-- Vandanam Sreeraama! Inakula Soma
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-25'
  where id = '10ce0c3d-2882-4329-91b3-5ea4b7e82339';

-- Varaaha Narasimha
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '72b4510e-e53a-4a0a-a443-506f71e5e681';

-- Vatapi Ganapatiki
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-09-26'
  where id = '8fef6cf3-c72c-408f-bbd8-70f4d50883a8';

-- Vedu Vaarike
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-04'
  where id = '418aac0d-a012-4f93-b4d8-8134c46bfac3';

-- Venkatapathiye
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '3ef529d1-1f5d-479b-a6f5-2497dc7b06a1';

-- Veyi Naamaala
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-29'
  where id = 'c917baa9-3272-41e8-bd59-c79457dea51a';

-- Vinaro
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-11-27'
  where id = '807d69b6-df31-454f-b130-ce0ee148c995';

-- Ye Paadamu Thaakaga
update public.tracks
  set composer     = 'Shri Karthik Chandan Palepu',
      writer       = 'Dr. Sri Ramakantha Rao Chakalakonda',
      channel_name = 'Soulful Bhakti Telugu',
      released_on  = '2026-08-30'
  where id = '7923f889-9d7a-4185-aed0-7408c17c9565';

-- ------------------------------------------------------------------
-- CONFIRM (read-only): counts per field, and any rows still empty.
-- ------------------------------------------------------------------
select
  count(*)                                        as total_tracks,
  count(*) filter (where composer is not null)     as composer_set,
  count(*) filter (where writer is not null)       as writer_set,
  count(*) filter (where channel_name is not null) as channel_set,
  count(*) filter (where released_on is not null)  as released_set
from public.tracks;

commit;
