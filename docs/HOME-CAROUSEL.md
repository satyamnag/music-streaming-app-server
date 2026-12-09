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

---

## 7. Owner follow-ups, 2026-12-09 (same day)

### The dots-to-chips gap
Measured on the phone before the change: the dots' tap band ended at **y=600** and the
chip circles began at **y=668** - about **34 dp** of empty channel, which is what read
as "extra gap". Removed, in order of effect:

* the carousel's own **bottom** padding (the carousel now ends at the dots);
* the `SliverGap` that used to sit between the carousel and the chips;
* the chips row's **top** padding;
* 4 dp off the chips row's fixed height (`chipDiameter + 30` -> `+ 26`), which had been
  splitting ~8 dp of dead space above and below each circle.

Nothing about the chips' own layout, labels or tap targets changed.

### The language pill now matches Play Now
Same solid maroon (`colorScheme.primary`), same gold outline
(`BrandWordmark.goldLight`, 1.5 dp), label and chevron in `primaryForeground`. The gold
globe is kept - it was in the owner's own reference. Because the fill is now opaque, the
pill no longer needs the adaptive text colour that existed while it was transparent, so
`ContentLanguageChip` takes no colour and `home.dart` builds it `const` again.

### Admin: push Newest Arrivals tracks to the END
Newest Arrivals is chronological, newest first; `tracks.featured_order` already lifts a
track to the FRONT. This is its mirror.

| Layer | What it does |
|---|---|
| storage | one JSON array under `app_settings['newest_arrivals_pushed_last']` - the same key/value table as the wallpaper and the social icons, so **no migration** was needed and no freezed model changed |
| admin API | `GET /api/admin/newest-last` (ids + titles in stored order, ghost ids dropped), `PUT /api/admin/newest-last` (validated ids, deduped, max 200, one atomic write) |
| admin UI | a "Newest Arrivals - push tracks to the end" card: catalogue picker, **Push selected to end** (appends in selection order), the current list numbered with a per-row **Restore**, and **Refresh** |
| app server | `GET /supabase/newest-order`, reading the same key with the anon key; every failure resolves to an empty list |
| app | `orderNewestArrivals(tracks, pushedLast)` - pure, extracted so it can be tested - sorts the pushed tracks AFTER every other track in the admin's order, and leaves featured-then-chronological behaviour untouched for the rest |

The pushed list **wins over** `featured_order`: a track the admin moved to the end must
not be dragged back to the front by an old position. The id -> index map is built once
rather than calling `indexOf` inside the comparator.

`test/newest_push_last_test.dart` (14 tests) pins all of it, including the owner's exact
case, several pushed tracks keeping the admin's order, unknown ids being ignored, the
featured-vs-pushed precedence, the parser, and the wiring across all five files.

### The AAB, versionCode 95 (owner instruction)
Built by GitHub Actions run **48284226338** from `789b5ed3`, and the workflow's own
verification step read the manifest back out of the artifact:

```
Expected versionCode: 95
Actual   versionCode: 95
```

`app-stable-release.aab`, 70.27 MB, SHA-256 `44F5B2F67F0DD50A08AA8419D466B70978F11814498561517F12BA2ABF7A71B0`.

**One thing to check before uploading:** Play requires each upload to a track to carry a
versionCode HIGHER than any previously uploaded one, and the builds installed on the
phone so far reported `1.0.0 (120)`. If 120 already reached a Play track, this AAB (95)
will be rejected at upload and the number has to go above 120. Nothing in the app depends
on the number; it is a one-line change in `pubspec.yaml` and one more build.

Play's other hard gate is the target API level: this build uses `compileSdkVersion 36`,
`targetSdkVersion 36`, `minSdkVersion 26` (`android/app/build.gradle.kts`), which meets
the current requirement for updates.
