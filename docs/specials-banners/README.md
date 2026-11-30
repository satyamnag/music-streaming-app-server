# Eight curated "Specials" shelves — ready to apply

Status: **prepared and validated; one owner action remains** (paste one SQL file).
Nothing in the live database has been changed by this work.

---

## 1. What was decided, and why these eight

The home Specials carousel is data-driven (`specials` + `special_tracks`, see
`server/migrations/027_specials_banner.sql` and `029_dynamic_specials_and_playlists.sql`).
As of today it holds **four** shelves with thin membership (11 tracks total):

| Existing shelf | Tracks |
|---|---|
| Soulful Special | 2 |
| Ganesh Special | 3 |
| Krishna Special | 3 |
| Rama Special | 3 |

Two gaps stood out in an 86-track catalogue: the **Devi cluster is the largest
single body of songs (17) and had no shelf at all**, and **Venkateswara/Tirumala
(18) had none either**. The rest of the eight are mood shelves, which is what
"Best of / Festive / Melodies / Chanting" were asking for.

| # | ID | Title | Subtitle | Tracks |
|---|----|-------|----------|--------|
| 1 | `best-of-bhakti` | **Best of Soulful Bhakti** | The strongest ten, across every deity | 10 |
| 2 | `soulful-melodies` | **Soulful Melodies** | Slow, melodic bhakti for quieter listening | 8 |
| 3 | `soulful-chanting` | **Soulful Chanting** | Mantras, stotras and kavachas | 8 |
| 4 | `daiva-namalu` | **Daiva Namalu** | The Lord's names, sung and repeated | 8 |
| 5 | `festive-bhakti` | **Festive Bhakti** | Utsavam, kalyanam, festival days | 8 |
| 6 | `sharanagati` | **Sharanagati** | Songs of surrender and refuge | 8 |
| 7 | `devi-vaibhavam` | **Devi Vaibhavam** | Durga, Kanaka Durga and the Devi's glory | 9 |
| 8 | `venkatesa-vaibhavam` | **Venkatesa Vaibhavam** | Tirumala, Govinda and Srinivasa | 10 |

69 slots, **66 distinct tracks**, so 3 tracks intentionally appear twice. Every
list was chosen from the actual sahitya of each song, not from titles.

### Why each shelf holds what it holds

**Best of Soulful Bhakti** — one flagship per deity: `Ganapati Namo Namami`
(Ganesha), `Gajamukha Ganapati` (Ganesha), `Daiva Darshanam` (Tirumala),
`Andala Hamsapai` (Kanaka Durga), `Muddu Muddu Maatalatho` (Krishna),
`Ravamma Mahalakshmi` (Lakshmi), `Jayati Jayati` (Devi), `Bhadradri Ramayya
Nidra Levayya` (Rama), `Shiva Shankara Vinutha` (Rama), `Haaratulettare
Sreeraamuniki` (Rama harathi). Six deities, and it closes on a harathi.
`Soulful Special` keeps its own two tracks — the two do not overlap.

**Soulful Melodies** — measured slow pulse (≈74–81 BPM): `Radha Manohara`,
`Chintalu Maakela`, `Ramya Guna Dhama`, `Maa Inti Daivama`, `Shodasa Suguna
Nidhi`, `Intitho Raamuni Poolaata`, `Raama Raamaa Yanare`, `Kausalya Suta
Raama` (the one with a documented raga, Simhendra Madhyamam).

**Soulful Chanting** — mantra/stotra only: `Ganesh Gayatri Mantra`, `Om
Vigneshwaraya Namah`, `Sri Maha Ganapati`, `Gan Gan Ganapati`, `Gangadhara
Suta`, `Durgathi Nashini`, `Urvi Jana Posini`, `Swarna Kavacha`. All Sanskrit
or kavacha, no narrative songs. `Chintaamani Ganapathi` is **excluded on
purpose**: it carries the identical sahitya to `Om Vigneshwaraya Namah`.

**Daiva Namalu** — songs about the *Name* itself: `Madhava Mukundha` (a chain of
Vishnu names), `Veyi Naamaala` (sahasranama archana), `Ramuni Keerthi`,
`Garuda Vahana`, `Ramuniki Jai`, `Chakkanaina Demuda!` (repeats "Venkatesa"
every line), `Namo Sapthagiri`, `Krishna Anare` ("chant Krishna").

**Festive Bhakti** — utsavam and kalyanam: `Dasara Sambaramu`, `Srinivasa
Kalyana Sambaram`, `Nayanaa Nandamu` (Rama's return to Ayodhya), `Ramuni
Mandiram` (Raamadandulu — a stick-dance song), `Ramudu Vachadu Baala`, `Kanaka
Durga Teru` (chariot festival), `Mangala Manare` (harathi), `Kalyaanamu Loka
Kalyaanamu` (Sita–Rama kalyanam).

**Sharanagati** — explicit refuge lines: `Gopala Baala`, `Girija Thanaya`
("pranamanjali"), `Tolutha Pada Vandyudu`, `Balamante Needayya`, `Niluvadu
Manasu`, `Maya Kadali`, `Sukha Madhuvu Kadalilo` ("nee sharane"), `Sharanantini`.
`Kanaka Durga Teru` (Festive) and `Sharanantini` share a lyric — only one is
used per shelf, and they sit in different shelves.

**Devi Vaibhavam** — `Jayati Jayati`, `Andala Hamsapai`, `Raja Rajeshwari`,
`Ennenno Rupamula` (the many forms of the Devi), `Durgammaa!`, `Shankari
Yanare`, `Kanaka Swaroopini`, `Kanaka Durga Talli`, `Kavalini Eleti`.

**Venkatesa Vaibhavam** — `Daiva Darshanam`, `Srinivasaa!`, `Paada Poojalu`,
`Saati Neekevaru`, `Ye Paadamu Thaakaga`, `Sharanamayya Neeku`, `Narayana!`,
`Tirumala Narayanaa!`, `Tenela Tiyyani`, `Kaladu kalatalu Teerchu`.

### Deliberate exclusions

- **Seven tracks carry no sahitya in the export** — `Darshanamu Neeyara`, `Jaya
  Jaya Raam`, `Pattabhi Raamuni`, `Peru Teliyakunna`, `Raama Raamayani`, `Rama
  Naamamu Madhuramu`, `Mangalam Sia Raama Chandraa!`. Nothing was assigned from
  their titles alone; add them once their lyrics are reviewed.
- **Duplicate-sahitya pairs** — `Chintaamani Ganapathi`, `Madvacharya Nutha`,
  `Girija Priyanandana` (its lyrics are Gajamukha Ganapati's) are not used, so
  one shelf never shows the same words under two names.
- **Paid tracks**: 7 of the 69 slots are `status = paid` (`Bhadradri`, `Shiva
  Shankara`, `Haaratulettare`, `Intitho`, `Raama Raamaa Yanare`, `Kausalya`,
  `Kalyaanamu`). That is deliberate — it advertises the paid catalogue — but
  **every shelf's first track is free**, so the slide cover and "Play Now"
  never open on a paywall.

---

## 2. Apply it (one action)

1. Open Supabase → SQL Editor.
2. Paste the whole of `server/migrations/045_specials_curated_banners.sql` and run it.

That is the only step that needs a write. The file is INSERT-only, idempotent,
wrapped in `begin; … commit;`, and each shelf asserts its own row count and
aborts the whole script if it is not exactly right — so a mistyped title cannot
produce a half-filled shelf.

Then confirm:

```powershell
cd "Soulful Bhakti Android App & Admin"
python docs\specials-banners\verify_live.py     # expects ALL CHECKS PASSED, exit 0
```

The verifier is read-only (anon key), checks all eight shelves' exact membership
and order, asserts each banner is still in its placeholder state, and asserts the
four pre-existing shelves are untouched. It currently exits **1** with "shelf row
missing" ×8 — that is the correct pre-migration result, and proves the check is
real rather than vacuous.

### How the eight shelves are defined

`shelves.json` is the single source of truth (id, title, subtitle, `sort_order`,
and the ordered track titles). Everything else is derived from it:

| File | Role |
|---|---|
| `build_migration.py` | Re-reads the **live** `tracks` table read-only, refuses to emit anything if a title does not resolve to exactly one track, then writes the migration and `shelves.json` |
| `lint_migration.py` | Structural lint with no database: balanced `do $$` blocks, one insert per shelf, `want := N` matching the number of VALUES rows, SQL-vs-JSON title parity, and single-quote balance |
| `make_placeholders.py` | Regenerates the eight 8:3 WebP placeholders |
| `verify_live.py` | Post-apply proof against the live database |

To change a shelf's contents, edit `BANNERS` in `build_migration.py`, then:

```powershell
cd "Soulful Bhakti Android App & Admin\docs\specials-banners"
python build_migration.py && python lint_migration.py
```

The lint is not ceremony — during this build it caught two unescaped
apostrophes in shelf subtitles (`The Lord's names`, `the Devi's glory`) that
would have been a SQL syntax error on paste.

---

## 3. Placeholder banner artwork

Eight 1440×540 WebP placeholders are in this folder. They are not decorative
mock-ups: they were validated with the **server's own** validator
(`server/webp_size.js` → `readWebpSize` + `matchesAspectRatio`) and all eight
pass the strict 8:3 WebP rule the admin upload endpoint enforces.

They follow the live banners' language (deep maroon/plum ground, amber light,
gold beaded medallion anchored left) and **leave the right half empty**, because
`HomeSpecialsCarousel` draws its own title at `Alignment.centerRight`.

|Shelf|File|
|---|---|
|Best of Soulful Bhakti|`SB_BANNERS_BestOfSoulfulBhakti_V01.webp`|
|Soulful Melodies|`SB_BANNERS_SoulfulMelodies_V01.webp`|
|Soulful Chanting|`SB_BANNERS_SoulfulChanting_V01.webp`|
|Daiva Namalu|`SB_BANNERS_DaivaNamalu_V01.webp`|
|Festive Bhakti|`SB_BANNERS_FestiveBhakti_V01.webp`|
|Sharanagati|`SB_BANNERS_Sharanagati_V01.webp`|
|Devi Vaibhavam|`SB_BANNERS_DeviVaibhavam_V01.webp`|
|Venkatesa Vaibhavam|`SB_BANNERS_VenkatesaVaibhavam_V01.webp`|

Attach each one in the admin panel → Specials → the shelf → **Upload banner**.
Until then `banner_url` stays NULL and the slide renders its first track's cover
art — a complete slide, never an empty band (`_buildSpecials` in
`lib/modules/home/sections/specials.dart`). Re-run
`python make_placeholders.py` to regenerate them.

---

## 4. Ordering

`Best of Soulful Bhakti` is `sort_order 0`, so it becomes the first slide; the
other seven are `5…11`, i.e. after the existing `1…4`. Nothing that already
exists is renumbered. To put it after the existing four instead, change its
`sort_order` to `12` before running the file (or in the admin panel afterwards).

---

## 5. Rollback

`server/migrations/045_specials_curated_banners_rollback.sql` deletes exactly
the eight new ids (membership goes with them via `on delete cascade`) and leaves
the four original shelves alone. It is idempotent.

---

## 6. Why this was not applied from here

The live database is reachable read-only from this machine. Writing needs the
service role, which is deliberately absent: the app's `.env` holds publishable
keys only, `server/.env` does not exist locally, and AWS Secrets Manager has no
`supabase/service-key` (the 19 secrets are listed in `docs/SECRETS-AWS.md`).

That is the intended posture, and it was confirmed rather than assumed — an
INSERT probe with the public key returns
`401 {"code":"42501","message":"new row violates row-level security policy for
table \"specials\""}`. So RLS is doing its job, no probe row was created, and
the SQL Editor (service role) is the only sane path for the write.

If you would rather I apply it and upload the eight banners myself, give me
either an admin session for the panel or the service-role key in `server/.env`,
and both steps become executable end-to-end.
