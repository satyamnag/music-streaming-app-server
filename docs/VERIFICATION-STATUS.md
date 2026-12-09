# Verification status — 2026-12-09, build `13053c46` (installed) + `816dac7d` (in git)

What this file is: the evidence behind "is it verified?", separated from "is it
implemented?". Three marks, used strictly:

| Mark | Meaning |
|---|---|
| **VERIFIED** | The user-facing behaviour was OBSERVED — on the phone (screenshots, taps, `uiautomator`, logcat) or against production. |
| **HALF** | Something was observed; the note names exactly what was not, and why. |
| **NOT VERIFIED** | Implemented and unit-tested, but never observed on a device or in production. |

Passes behind it: builds `bf19e31e` and `13053c46` installed with `adb install -r`
(session kept), driven on the owner's phone; the CI build workflow run 48270071454;
production calls to the admin API and the CDN; and the Supabase project through the
anon key.

---

## The 30 owner items

| # | Status | Evidence / gap |
|---|---|---|
| 1 | **HALF** | Splash reads "Soulful Bhakti Songs" + "Devotional Music" with the gold ring, captured frame by frame. **But a blank WHITE frame appears for ~1 s between the native launch window and Flutter's first frame** (frames at 4.4 s and 5.3 s were an empty white screen). Cause found: `NormalTheme` used a flat colour, so the medallion vanished when the launch theme ended. Fixed in `816dac7d` (the launch drawable now stays behind Flutter in all four configs) — **needs the next build to confirm**. |
| 2 | **VERIFIED** | Home header: no white "Soulful Bhakti" wordmark; the top-left lockup is 84 dp (1.5× the previous 56) and reads "Soulful Bhakti / Songs" clearly. |
| 3 | **HALF** | Push: proven end to end — an OneSignal push to the account's Clerk id arrived in Notifications as "1 unseen", and Mark as seen → "You are all caught up" → Mark as unseen → red dot returns → Delete → empty state were all exercised. **In-app messages were never demonstrated**: no IAM was configured or sent, so that half of the item is untested. |
| 4 | **VERIFIED** | Chip shows the catalogue's language or "All Languages"; the picker offers only catalogue languages plus All; the choice is stored in Supabase (round-4 device round trip with before/after timestamps). The signed-out "no automatic popup" rule is implemented and was not re-observed in this pass. |
| 5 | **HALF** | Play Now opens the shelf and starts its first track; measured ~1.6 s on a device in round 4. That is not "a fraction of a second", which is what the item asks for. |
| 6 | **HALF** | The five deity icons (Durga, Ganesha, Krishna, Rama, Venkateswara) render and open their playlists. The admin sequencing control exists and the app reads `.order('position')`, but the reorder→app chain was never exercised end to end. |
| 7 | **HALF** | The admin→database half was proven against production in round 4 (reordered, verified with the app's own query, restored). The app's rendering of that order was never observed. |
| 8 | **HALF** | New order confirmed on the device for the first two shelves: **Newest Arrivals** is first and **Top Trending** follows it (a `uiautomator` dump put the play-count cards below "Newest Arrivals"). Albums / Language Specific Songs / Recently Played were never on screen at once — the home feed does not accept injected vertical drags (taps land, `input swipe`/`motion` do not move it). |
| 9 | **NOT VERIFIED** | Language-song sequencing exists (migration 065, admin panel, `language_song_order_test`), but nothing was ordered in the admin and compared on a device. |
| 10 | **VERIFIED** | Top Trending is ordered by real play count and the count is drawn: the cards read **45 / 42 / 41 plays** and `song_plays` counts those tracks 45 → 42 → 41. The admin play-count bonus column exists and is currently unused (0 tracks). |
| 11 | **NOT VERIFIED** | The Recently Played shelf is implemented and unit-tested, but it was never on screen: it is the last shelf and the feed could not be scrolled from adb. |
| 12 | **NOT VERIFIED** | Same reason — the recency ranking inside that shelf could not be observed. |
| 12b | **VERIFIED** | The mini player shows cover, title, progress and prev/play/next only — **no ringtone icon**; the control exists on the full player alone. |
| 13 | **VERIFIED** | Measured from logcat, not from impression: warm tap → first `AudioTrack start` **+0.71 s**, settled **+0.92 s**; first track after a cold launch **+2.0…2.6 s**. The "1–2 s every time" is gone, but it is not literally instant. |
| 14 | **VERIFIED** | (i) dialog shows Title, Duration (m)/(s), **Released date 2026-09-12**, **Released time 22:53**, **Play Count 45 plays** — and **no Stream URL**. |
| 15 | **VERIFIED** | Row 2 is download → timer → heart → add-to-playlist → share; row 3 is Queue → Add Ringtone → Lyrics, all labelled. |
| 16 | **VERIFIED** | The Karaoke tab is present on a track with no karaoke, greyed out and not clickable. |
| 17 | **HALF** | Sync lyrics render from the database stream, including the `సంగీతం` cue marker. The per-cue highlight was **not** timed against the stored timestamps, so "perfectly configured" is not claimed. |
| 18 | **NOT VERIFIED** | Likes are written per user and restored on sign-in (code + tests), but the database rows were never inspected for an individual account from here: the table is RLS-protected and the service-role key is not on this machine. |
| 19 | **HALF** | The download lands in **Library → Downloaded songs (5 songs · 14.9 MB available offline)**, the player control flips to "Remove download", and the adb shell (uid 2000) **cannot read** `/data/data/com.soulfulbhakti.app/files/downloads` — app-private storage, which is what "only our app can play it" means on Android. The **airplane-mode walkthrough** was not done: turning the radios off also kills wireless adb, the only channel this machine has to the phone. |
| 20 | **VERIFIED** | My Bhakti Journey renders the account's own data (listening hours, songs played, streak, devotional days, activity chart) plus **Favourite Deity** and **Your Top Tracks** (three rows with plays and minutes). |
| 21 | **HALF** | **Web → app proven**: `/api/admin/subscriptions` shows the account on `rail=web` (Razorpay), yearly, active, `current_end 2027-11-08`, and the app's Profile shows "Yearly Plan · Active until 2027-11-08". **Play → web is not proven**: it needs a real Google Play purchase. |
| 22 | **VERIFIED** | Profile offers only "Sign out"; "Delete account — Permanently remove your account and all its data" is in **Settings → Account**. (Deliberately not tapped.) |
| 23 | **VERIFIED** | About screen: **Privacy Policy** and **Terms & Conditions** sit side by side in one row. |
| 24 | **VERIFIED** | About ends with exactly three social icons (YouTube, Facebook, Instagram) — only the configured ones, evenly spaced. |
| 25 | **VERIFIED** | Whole-song window picker against the real 13.64 MB upload: 25–30 s length, start slider over the whole 7:34, **Preview this piece → Stop preview → self-stop → song resumes**. The final "Set as ringtone" write was **not** pressed, to avoid changing the owner's ringtone. |
| 26 | **VERIFIED** | "Soulful Bhakti Songs" in the splash, the About title, the exit dialog and the share text. |
| 27 | **VERIFIED** | Search and bell sit at the top-right, high on the wallpaper. |
| 28 | **VERIFIED** | Queue / Add Ringtone / Lyrics are borderless, and the volume slider no longer touches the bottom edge. |
| 29 | **HALF** | Root cause established from Clerk's documentation (native sessions inherit the 7-day maximum lifetime) and the app-side mitigation shipped. **The fix itself is a Dashboard setting only the owner can apply**, and it cannot be proven without it plus a wait past the old lifetime. |
| 30 | **HALF** | Both recorded ANR classes are fixed and guarded (OneSignal in-app calls gated on readiness/foreground). "No ANRs" needs a soak and Play vitals, not a screenshot. |

**Totals: 16 verified, 10 half, 4 not verified.**

---

## The newer work (this and the previous round)

| Feature | Status | Evidence / gap |
|---|---|---|
| Home wallpaper upload (`D:\albums\home_wallpaper.webp`) | **VERIFIED** | 1920×720 WebP, ratio 8:3; `app_settings.home_wallpaper_url` updated; the CDN object is **SHA-256 identical** to the file; the app's own server returns the new URL and the band on screen is the new artwork. |
| Ringtone source upload (admin, 13.64 MB) | **VERIFIED** | Slice+join path: object 14,306,066 B, **byte-identical**, last MP3 frame ends exactly at the file length, 18,942 frames → 454.6 s; the app cuts a 27 s window at 0:00 and mid-song. |
| Content-language pill | **VERIFIED** | "All Languages", gold outline, gold globe, white bold label, chevron, no fill of its own — as the reference. |
| Carousel banner copy | **VERIFIED** | Maroon "FEATURED PLAYLIST" pill, maroon title and count, Play Now with a gold outline. |
| Page dots below the banner | **VERIFIED** | A dot row under the banner: maroon active, gold inactive; each dot is its own control (`Show slide N of 8` in the semantics tree). They no longer sit on the Play Now button. |
| Shelf order (Newest → Top Trending → Albums → Language Songs → Recently Played) | **HALF** | The first two confirmed on the device; the rest not reachable (see item 8). |
| Section titles + ">" in the theme colour | **VERIFIED** | Both render in the theme's maroon. |
| Full-player icon alignment (5 slots) + Queue/Lyrics symmetry | **VERIFIED** | On screen: download↔shuffle, timer↔previous, heart↔play, add-to-playlist↔next, share↔repeat all share a centre line; the Queue glyph and the Lyrics glyph are the same distance from their own edges (the Lyrics glyph now sits outside, right). |
| Splash follows the theme | **HALF** | Native launch confirmed **white with the medallion** in light mode. The Flutter splash frame itself was not captured, and the blank-frame defect above was found here — fixed in git, not yet on a device. |
| Track page draws `{{…}}` cue lines as the banner | **NOT VERIFIED** | Code + 18 tests (10 for this fix) only: adb dropped exactly as the track page was opening. |
| NEW badge on banners / deity chips / albums / tracks | **NOT VERIFIED** | Code + 18 tests. It cannot appear in any case until something is published in the last 48 hours, and the whole current catalogue is older than that — so the badge was correctly absent from every surface observed. |
| Delete-account / About / Settings / Library / sleep timer | **VERIFIED** | All observed on screen in this pass. |

---

## Why the gaps are gaps

1. **Wireless adb is unreliable here.** It dropped twice mid-pass (and once while the
   track page was opening). Anything not reached before a drop is reported as
   unverified rather than inferred.
2. **The home feed does not accept injected vertical drags.** Taps land, and lists
   like Settings and My Bhakti scroll normally under the same injection, but the home
   feed's nested scroll does not move — so everything below the first two shelves
   needs a hand on the phone.
3. **Airplane mode costs the connection.** The offline walkthrough (item 19) turns off
   the radios that carry adb, so it needs a USB cable or a hands-on pass.
4. **Some things only the owner or a real transaction can produce**: the Clerk
   Dashboard change (29), a Google Play purchase (21's second direction), an
   in-app message (3), and a track published in the last 48 hours (the NEW badge).

## What to do next, cheapest first

1. Install the next CI build and re-capture the cold start — if the medallion is
   visible until the splash content appears, item 1 becomes fully verified.
2. With a USB cable: the home scroll pass (closes 8, 11, 12 and the shelf-order half),
   the track page (lyrics banner), and the airplane-mode walkthrough (19).
3. Apply the Clerk session-lifetime setting (29), send one in-app message (3), and
   publish one new track (shows the NEW badge).
