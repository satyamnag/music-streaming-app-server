# Per-track wallpapers: where they go, and what size they must be

Owner request: let a listener set **any track's artwork as their Android
wallpaper**, with the admin able to upload **as many wallpaper images per track as
they like**, and the app setting the device wallpaper directly.

This file records the analysis (where the feature belongs, what shape the images
must be) and the design, before the code. Sources of truth are the platform's own
API contract, quoted below.

---

## 1. Where the feature belongs in the app

**The full-screen player, as one more per-track action.** Not a home-screen
button, not a card overlay, not a settings page:

* the listener is already looking at *that* artwork, full screen, when the idea
  "I want this as my wallpaper" occurs;
* it is where every other per-track action already lives — download, like, add to
  playlist, sleep timer, ringtone — so it inherits the same row, the same glyph
  size (`PlayerGlyph`) and the same behaviour on every device;
* a **card** is the wrong surface: at 110dp a wallpaper control is a second
  competing affordance (the same reason the download control was removed from
  covers), and the artwork there is a crop, so the listener cannot judge what the
  wallpaper will look like.

Tapping it opens a sheet with **every wallpaper uploaded for that track**, as a
grid of thumbnails, plus a choice of *Home screen / Lock screen / Both*.

**It renders nothing at all when the track has no wallpapers** — the same
data-gated pattern as the ringtone button — so a catalogue nobody has uploaded
wallpapers for looks exactly as it does today.

## 2. Size and shape: what the platform actually accepts

Two facts from the platform source (`android/app/WallpaperManager.java`, SDK 36
sources), not from guesswork:

> `getDesiredMinimumWidth()` — "Returns the desired minimum width for the
> wallpaper. Callers of `setBitmap(… )` should check this value beforehand to make
> sure the supplied wallpaper respects the desired minimum width. **If the returned
> value is <= 0, the caller should use the width of the default display
> instead.**"

> `setBitmap(Bitmap fullImage, Rect visibleCropHint, boolean allowBackup, int which)`
> — "Passing `null` for [`visibleCropHint`] means that the full image should be
> displayed if possible given the image's and device's aspect ratios".

So the device tells us the target and we must honour it; and the "which" overload
is the documented way to set **home (`FLAG_SYSTEM`)**, **lock (`FLAG_LOCK`)** or
both. `setBitmap` requires `android.permission.SET_WALLPAPER` (declared in the
manifest; it is a normal, install-time permission — no runtime prompt), and throws
`IOException` / `IllegalArgumentException`, both of which the bridge swallows into
a `false` result.

### The numbers

| | Value | Why |
|---|---|---|
| Orientation | **portrait only** | a phone wallpaper is portrait; a landscape master would be cropped to a strip |
| Accepted ratio (w/h) | **0.42 – 0.58** | spans 9:21 (0.4286, a tall modern phone) through 9:16 (0.5625, a 16:9 screen) with 2% slack, and rejects anything square or landscape |
| Recommended master | **1440 × 3200** (9:20) | covers every 1080p and 1440p phone at ≥1:1 pixel density; 3200px tall covers 20:9 panels |
| Minimum width | **1080 px** | below this Android upscales on a 1080p screen and the wallpaper looks soft |
| Maximum | **2160 × 4800**, 8 MB | keeps one file sane for decoders and for R2 |
| Format | **WebP** | the same rule as every other image in this admin (thumbnails, banners, chip icons), and the best size for photographic art |
| Count per track | **unlimited** (paged in the UI) | the owner asked for "as many as can be"; the table has no cap and the app pages a grid |

If a phone's `getDesiredMinimumWidth()` is wider than the source (some launchers
ask for ~2× the screen width to scroll the wallpaper), the bridge **upscales to the
desired minimum before setting it**, which is exactly what the javadoc asks callers
to do. A source that already meets it is used unchanged.

## 3. Storage and data

* **R2** via the existing `/api/admin/upload` route, under a new `kind`:
  `track_wallpaper`. The same route already refuses a wrong format or ratio for
  thumbnails, chip icons, specials banners, deity banners and the home wallpaper,
  so the rule holds even when the API is called directly instead of through the
  admin panel.
* **Table `track_wallpapers`** (migration `060`), one row per image:

  | column | type | note |
  |---|---|---|
  | `id` | uuid pk | |
  | `track_id` | text | the catalogue id; indexed |
  | `storage_path` | text | R2 key (`images/…`) |
  | `width`, `height` | int | as uploaded, so the app can show the shape |
  | `sort_order` | int | admin-ordered |
  | `created_at` | timestamptz | |

  RLS is ON with a **public SELECT policy** (the app reads it through the anon
  key, exactly like `specials` and `featured_playlists`), and **no write policy** —
  writes go through the admin server, which uses the service role.

* **App endpoint** `GET /supabase/track-wallpapers/<trackId>` on the in-app server,
  fetched **on demand** when the sheet opens. The catalogue query is untouched:
  wallpapers never enter the home payload, so no existing screen changes shape or
  size.

## 4. What is deliberately NOT done

* No change to `tracks`, `app_settings` or the home-screen wallpaper band
  (`home_wallpaper.dart`) — that is a different feature (a landscape band on the
  home page), and merging them would break the band's aspect-ratio rule.
* No wallpaper control on cards, in the mini player, or in Settings.
* No automatic wallpaper rotation, no lock-screen-only variant, no GIF/live
  wallpaper (those need a `WallpaperService`, a much larger surface, and they are
  not what was asked for).

## 5. Safety

* The migration is **purely additive** (`create table if not exists` + a policy).
* The app's new screens are reachable only through a control that does not exist
  until a track has wallpapers.
* The bridge returns `false` on every failure and never throws into the UI; setting
  a wallpaper cannot affect playback, downloads or the session.
* Nothing about the existing ringtone, download, likes or sync paths changes.

Rollback: delete rows from `track_wallpapers` (or drop the table) and the app's
control disappears; no client update needed.
