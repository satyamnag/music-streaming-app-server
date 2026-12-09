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

## 6. The "NEW" badge (banners, deity icons, albums, tracks ≤ 48 h) — DONE

The owner supplied the reference icon on 2026-12-09 and it is implemented as
`lib/components/badges/new_badge.dart`, a CustomPainter (no bitmap, so it is sharp at
every size and adds no asset weight).

### The shape, measured from the 128x128 reference PNG

The drawn bounds are x 2..125, y 25..103, scanned pixel by pixel:

| Element | Reference | Used |
|---|---|---|
| Body | x 28..125, y 43..103 | band with a **left chevron**: notch base at **26/123** of the width, apex at the body's vertical centre (**48/78**) |
| Fold | apex (108, 25), vertical edge to (108, 43), hypotenuse to (125, 43) | drawn at **106/123** across, above the body's top edge (**18/78**) |
| Body colour | `#F91F3E` | same, constant |
| Fold colour | `#A61C1C` | same, constant |
| Label | white bold "NEW" | real `Text` (scales with the platform text scale, announced as "NEW" to screen readers), `FittedBox` so it shrinks inside a 22 dp badge |

The result was rendered through the real painter and compared with the reference
before this was committed: same silhouette, same corner treatment, same lettering
proportions. `test/new_badge_test.dart` asserts every fraction and both colours, so a
future tidy-up cannot quietly redraw a different shape.

### Where it appears

| Surface | Placement | Why there |
|---|---|---|
| Carousel banner | top-left of the artwork | the copy block owns the right side |
| Deity / featured chip | bottom-right **inside** the 52 dp circle | overlay inside the Stack, so the row's fixed height and the name below are unchanged and nothing can overflow onto the neighbour |
| Album card | cover bottom-left | the crown is top-right, the play-count pill top-left |
| Track card | cover bottom-left | same |

### Where the 48-hour data comes from

`SangeetTrackObject` is a freezed model with **no date field**, so instead of
regenerating `metadata.freezed.dart` and `metadata.g.dart` for a value only these
badges read, the app's own server answers the question once:

```
GET /supabase/new-arrivals
  -> { trackIds: [...], albumIds: [...], featuredIds: [...], specialIds: [...] }
```

* `supabase_data.dart` runs one `select('id').gte('created_at', since)` per table
  (`tracks`, `albums`, `featured_playlists`, `specials`), cached under the catalogue
  TTL, with every failure resolving to an empty set — which reads as "nothing is new"
  and renders exactly as an older catalogue would;
* `provider/new_arrivals/new_arrivals.dart` parses it and exposes
  `isNewTrack/isNewAlbum/isNewFeatured/isNewSpecial`;
* **the cards read the provider themselves** (`HomeTrackCard`, `HomeAlbumCard`), so
  every shelf that shows a card gets the badge and no call site can forget it;
* `NewArrivals.newWindow` is the single 48-hour constant, and
  `NewArrivals.isWithinWindow` is the pure rule (a timestamp in the future counts as
  new — clock skew must not drop a badge).

Measuring from `created_at` is deliberate: it is the publication date, the same value
the (i) dialog shows as "Released date".
