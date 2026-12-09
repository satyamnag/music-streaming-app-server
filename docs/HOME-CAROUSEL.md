# Home screen: carousel, chips and shelf order

Owner references applied on 2026-12-09. This file records what changed, what it
matches, and the one request that is **not** done yet (and why).

---

## 1. Content-language chip (`content_language_chip.dart`)

The reference shows a **stadium pill with a gold outline, a gold globe, a white bold
label and a white chevron**, with the maroon wallpaper showing through the middle.

| Element | Value |
|---|---|
| Fill | **none** (`Colors.transparent`) — the owner asked to leave the background alone, and the reference's interior is the artwork itself |
| Outline | `BrandWordmark.goldLight` (`#F2C14E`), 1.5 px, radius = height / 2 |
| Globe | `SangeetIcons.language`, 17 px, gold |
| Label | white, `w700`, "**All Languages**" when nothing is filtered (it used to read the bare "All"); the language's own script otherwise |
| Chevron | `SangeetIcons.angleDown`, 16 px, white |

A soft black shadow is kept so the outline still separates from a busy photograph.
`test/content_language_chip_test.dart` was updated for the new wording.

---

## 2. Carousel banner, right-hand copy (`specials_carousel.dart`)

| Element | Before | Now (reference) |
|---|---|---|
| Eyebrow "FEATURED PLAYLIST" | bare white text with a shadow | **maroon pill** (`colorScheme.primary`) with white uppercase letter-spaced text |
| Title | white bold on a dark shadow | **maroon** (`colorScheme.primary`), bold, two lines |
| Count | white 95 % | maroon at 85 % |
| Play Now | maroon pill, no outline | maroon pill with a **gold outline** (`#F2C14E`, 1.5 px) |

**Trade-off, recorded honestly:** the old white-plus-shadow treatment stayed legible
on *any* artwork, including a dark banner. Dark maroon wording is what the reference
shows, and the owner asked for an exact match, so it is used as-is. An admin banner
with a dark palette will read less well than a yellowish one; if that ever happens,
the fix is a per-banner luminance check, not a revert.

---

## 3. Page dots moved BELOW the banner

They used to be painted inside each slide's artwork at its bottom centre. On a real
phone that put them **on top of the Play Now button's lower half**, so a tap in the
shared band paged the carousel instead of playing (found in round 4 and reported
then). They now sit in their own band under the slide:

* `_SpecialSlide` returns `Column[Flexible(slide), dotsBand]`, so the band is inside
  the carousel's **existing** height — nothing below the carousel moves;
* styling matches the reference: the active dot is `colorScheme.primary` (deep
  maroon), the others are `colorScheme.accent` (gold) at 55 %, both 7 dp circles;
* the old white-on-artwork dots and their shadow are gone, because the band is no
  longer over artwork;
* each dot is still tappable (22 dp target) and still pages the carousel.

---

## 4. Shelf order — SUPERSEDES the round-5 order

```
Newest Arrivals -> Top Trending -> Albums -> Language Specific Songs -> Recently Played
```

It was `Top Trending -> Albums -> Language Specific Songs -> Newest Arrivals ->
Recently Played`. The new order is newer owner instruction and wins.

**All three branches of the home list moved together** — loaded, loading and the
empty fallback. Reordering only the loaded one made the skeleton shelves jump when
the catalogue arrived.

---

## 5. Section titles and the "more" chevron in the chosen theme colour

`Newest Arrivals`, `Top Trending`, `Albums`, `<Language> Songs` and `Recently Played`
titles, and the `>` beside each, now use `colorScheme.primary` — the maroon that the
listener's chosen accent resolves to — instead of the plain foreground colour. Four
files: `track_section.dart`, `albums.dart`, `language_songs.dart`,
`recent_tracks.dart`.

---

## 6. NOT DONE: the "NEW" badge (banners, deity icons, albums, tracks ≤ 48 h)

This one needs a data source the app does not carry, so it was **not** bolted on
blind:

* **Albums** — `SangeetSimpleAlbumObject.releaseDate` already exists (populated from
  the track row's `created_at`), so this half is cheap.
* **Tracks** — `SangeetTrackObject` has **no date field at all**. The catalogue query
  already selects `created_at`, but the value is dropped when the model is built, and
  the model is **freezed**: adding a field means regenerating `metadata.freezed.dart`
  and `metadata.g.dart`. That is a large generated diff on a model every screen
  depends on, and it must be done with `build_runner` verified against the pinned
  generator versions — not hand-edited.
* **Featured playlists (deity icons)** and **specials (carousel banners)** — their
  payloads are built in `supabase_data.dart` from rows that already carry
  `created_at`, so a boolean can be added to those two maps without touching a
  freezed model.

Recommended sequence, in this order, each verified on its own:

1. add `createdAt` to `SangeetTrackObject` + regenerate + populate it, then
2. add `isNew` to the featured-playlist and special payloads, then
3. one shared `NewBadge` widget, placed on: banner artwork (top-left), deity chip
   (top-right of the round icon), album card (bottom-left of the cover), track card
   (bottom-left of the cover) — all as `Positioned` children inside Stacks that
   already exist, so **no card changes size** and the layout tests stay untouched.

48 hours is measured from `created_at` (the same value the (i) dialog calls "Released
date"), inclusive.
