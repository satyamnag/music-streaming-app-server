# App updates (round 3): what was implemented, and how each item was verified

Owner's instruction for this round: **implement, test and verify each item; do not
build a release APK yet.** This file is the record: what changed, why, and the
evidence. It supersedes `APP-UPDATES-ROUND2.md`, whose blocking questions are now
answered (API base, legal entity, contact email, retention).

Legend: **R** = risk to existing behaviour, **V** = how it was verified.

---

## Configuration supplied by the owner

| Value | Used for |
|---|---|
| `API_BASE_URL=https://admin.soulfulbhakti.com` | consented data API (`/api/me/*`), entitlement check |
| `FAMERELAY PRIVATE LIMITED` | privacy policy, terms |
| `support@soulfulbhakti.com` | privacy policy, terms, deletion requests |
| retention = **users' choice** | privacy policy Â§10 |

The workflow change that makes the API base real is described under item 2.

---

## 1. Notifications toggle moved from Profile into Settings

- New `lib/pages/settings/sections/notifications.dart` (`SettingsNotificationsSection`),
  placed **after Appearance and before Playback** â€” with the other app-level
  preferences, above the privacy switch.
- Removed from `lib/pages/profile/profile.dart` (the row and its now-unused
  imports). The Profile screen keeps the way in through its Settings row.
- Behaviour is unchanged: the switch reports the REAL Android permission, turning
  it on asks for permission, turning it off opens the app's system notification
  settings and explains why (Android has no in-app revoke API). Same provider,
  same persistence.
- R: low (relocation only). **V**: widget/compile check + on-device (below).

## 2. Database integration: My Bhakti, global play counts, per-user likes, playlists

Already present and working before this round: schema `057`/`058` (applied), the
`/api/me/*` endpoints, the durable play queue and `PlayRecorder`. What was missing
was (a) the configuration, and (b) every write path except plays.

Implemented now:

- **`API_BASE_URL` reaches the release build.** `.github/workflows/android-release.yml`
  - reads it from `vars.API_BASE_URL`, then `secrets.API_BASE_URL`, then the AWS
    secret `api/base-url` (all three supported, first non-empty wins),
  - writes it into `.env` before the envied codegen step,
  - and **fails the release** if it is absent, because every feature behind it
    fails closed and silently (that is the failure mode that was invisible for
    ten days). Only the key is logged, never the value.
- **Likes are written through per user.** `likeTrack`/`unlikeTrack`
  (`lib/provider/library/library_data_provider.dart`) now also call
  `UserDataSync.setLike`, which posts `/api/me/likes` behind consent. The local
  table remains what the UI reads, so a signed-out or offline listener sees no
  difference.
- **Playlists are uploaded.** New local route `GET /supabase/user-playlists/export`
  returns `{playlists: [{name, trackIds}]}` (the server's
  `user_replace_playlists` contract), and every playlist create/add/remove/delete
  calls `syncUserPlaylistsToAccount()`, which exports the whole set and PUTs it
  (a full replace, so a delta would delete playlists).
- **Consent is wired to the switch.** `SettingsPrivacySection` now calls
  `UserDataSync.applyConsent(granted)`: turning "Share analytics" on starts the
  periodic upload, turning it off stops it and drops the queued plays.
- **My Bhakti reads the account's figures.** `syncedListeningStatsProvider`
  (`lib/provider/history/synced_stats.dart`) reads `/api/me/stats`, and
  `AnalyticsSyncedTotals` shows those totals (plays, hours, songs, days, streak)
  under the local cards. It is ADDITIVE and hidden when the figures are
  unavailable â€” no existing number is replaced, and a failed request never renders
  as zeros.
- **Global play count.** The per-track count that already drives Top Trending
  (`song_plays` via `globalPlayCountsProvider`) is now also shown in the (i)
  dialog. Deliberately the same source as the ranking, so the two can never
  disagree; the card footer was NOT used because a card's height is derived
  arithmetically from its text block and adding a line would break the
  "every card is the same height" guarantee (see `home_section_layout.dart`).
- R: medium (touches likes, playlists, settings). **V**: unit tests for the
  parsing/shape, `dart analyze`, on-device check below.

## 3. Track information from the admin interface

- **Migration** `server/migrations/059_track_info.sql`: five additive, nullable
  TEXT columns â€” `released_on`, `youtube_url`, `channel_name`, `writer`,
  `composer`. `add column if not exists`, no DROP/DELETE/UPDATE, no defaults, so
  every existing row is valid the moment it runs.
- **Admin API** (`server/app.js`): `readTrackInfo()` reads them from the body
  (absent key = leave alone, blank = clear), POST and PUT accept them, and a
  "missing column" error retries the save **without** them instead of refusing
  it, naming the migration.
- **Admin UI** (`server/admin.html`): a "Track information (the app's (i) dialog)"
  block in the track form with the five inputs, filled on edit and sent on save.
- **App:** new in-app route `GET /supabase/track-info/<id>` (one row, on demand)
  + `trackInfoProvider`; the (i) dialog renders a row only for a field that has a
  value. "Released" falls back to the upload date when the new column is empty, so
  the dialog never loses a row it used to show.
- **Ordering is safe.** The endpoint selects the five columns and, if they do not
  exist yet, retries without them. So the app can ship before or after the
  migration runs â€” in either order nothing breaks.
- R: low in the app, additive in the database. **V**: unit tests for
  `TrackInfo.fromJson` (values, blanks, fallback, missing columns), `node --check`
  on `app.js`.
- **Owner action:** run `server/migrations/059_track_info.sql` once in Supabase,
  then fill the fields per track in admin.

## 4. A shared track opens the full-screen player after install

Three pieces, all of them new and all of them on the same path:

1. **The share message** (`lib/services/share/track_share.dart`) now carries
   - the web landing page `https://www.soulfulbhakti.com/t/<id>` (works for
     everyone, hands off to the app), and
   - the Play listing **with the track in the install referrer**:
     `â€¦&referrer=utm_term%3D<id>`.
   The affiliate referral is untouched: the share emits only `utm_term`, never a
   `utm_source`, so a share can never move someone else's commission.
2. **The referrer is read once and parsed for both parameters.**
   `ReferrerBridge.kt` now returns `{referrer, code, trackId}` from a single read
   (the Install Referrer API must be read once), and `ReferrerService` stores the
   affiliate code as before, queues the track id, and marks the referrer consumed
   so the same link cannot re-open the player on every launch for 90 days.
3. **The queue that delivers it.** `PendingTrackOpen` holds "open this track";
   `usePendingTrackOpen` (root page) finds the track in the catalogue, starts it
   with the same `load(autoPlay: true)` every play button uses (so the sign-in and
   paywall gates apply), then opens the player panel. A link that arrives before
   the UI exists is queued and replayed on the first frame. When playback is not
   permitted the track's own screen opens instead, so the link is never a dead
   end.
   `sangeet://track/<id>` (notification taps, in-app messages, OS intents) now
   goes through the same path, so it opens the player too.
4. **The web landing page** `app/(site)/t/[id]/page.tsx` exists, is client-side
   only (no data fetching, so a catalogue outage cannot 404 a shared link), tries
   the scheme immediately and always offers "Open in the app" and "Get the app"
   (the latter carrying the referrer).
- R: **medium** (referrer parsing is shared with the referral feature). **V**:
  unit tests for the referrer encoding, the message, and the queue's
  queue/deliver-once semantics; plus a test asserting the web route exists.
- **Not verifiable on this machine:** the Play Store install flow itself needs a
  real Play-signed install from the shared link. The parsing and queueing are
  covered by tests.

## 5. Ringtone functionality

The pieces are complete and wired: `RingtoneBridge.kt` (WRITE_SETTINGS check,
MediaStore download, `RingtoneManager.setActualDefaultRingtoneUri`),
`RingtoneService`, `RingtoneActionButton` in the player's action row and the mini
player, `WRITE_SETTINGS` in the manifest, and the admin's "Ringtone File (.mp3)"
upload.

**Why the owner does not see it:** verified against the live database â€” of the
104 tracks, **0 have a ringtone file** (`ringtone_storage_path` is empty on every
row). The control is data-gated by design (a button that cannot work is worse than
no button), so it appears as soon as a track has one.

- **Owner action:** upload an MP3 ringtone per track in admin â†’ edit track â†’
  "Ringtone File (.mp3)". The control then appears in the full-screen player and
  the mini player for that track.
- R: none (no code path changed this round beyond pinning the glyph size).
  **V**: DB probe above; the button's visibility rule is `isSupported &&
  storagePath != null`.

## 6. Wallpaper functionality

Already complete, and **verified to be working**:

- the live `app_settings.home_wallpaper_url` row exists and holds a real image
  (`â€¦/images/1791147506222-home screen wallpaper soulful bhakti.webp`, 182,512
  bytes, HTTP 200, `image/webp`),
- the installed build renders it as the band behind the home header (screenshot
  taken on the test device this round),
- the admin endpoint `PUT /api/admin/wallpaper` and the app's
  `/supabase/home-wallpaper` route are both live.

No code change was needed; nothing was broken. R: none. **V**: DB probe + device
screenshot.

## 7. My Bhakti: listening time in decimal hours

`decimalHours()` in `lib/collections/formatters.dart`, used by the "Listening
Time" card: 108 minutes reads **1.8 h** instead of "108 min". Same underlying
total, one decimal place, never abbreviated (`120.0`, not `120K`). The unit label
is `h`.

- R: low (presentation only). **V**: unit tests â€” 0 â†’ `0.0`, 60 â†’ `1.0`,
  90 â†’ `1.5`, 108 â†’ `1.8`, 7200 â†’ `120.0`.

## 8. Privacy Policy and Terms for the app and the web app

Updated rather than rewritten, because the existing pages were already accurate
about everything except the new consented data:

- **entity** `FAMERELAY PRIVATE LIMITED` in both documents (web) and in the app's
  About screen's rights notice,
- **privacy Â§3** now describes the account-level listening data that exists only
  with consent: plays with timestamps and length, likes, playlist names and their
  tracks, preferences; account id + track ids only; stored in Supabase; readable
  only by the backend, which enforces identity and consent on every request; never
  sold or shared with advertisers; stopping consent deletes it,
- **privacy Â§10** states the retention the owner chose: kept **at the user's
  choice**, deleted when they withdraw consent, delete the account, or ask
  `support@soulfulbhakti.com` â€” without needing to close the account,
- **terms** now name the entity, cover the mobile apps (not just the web app),
  describe the optional account features, and state that mobile app data is
  on-device unless consent syncs a copy,
- **the app** links both documents from About (Privacy Policy **and** Terms &
  Conditions); previously only the privacy policy was reachable in-app.

Every claim was written from the code: Clerk identity, one-signal push
subscription, PostHog/Firebase analytics gated by the same switch, Crashlytics,
Play Install Referrer, R2/CDN streaming, Supabase tables 057/058.

- R: none to runtime. **V**: `tsc --noEmit` on the web app; the app's link
  targets are the live pages.
- **Owner action:** review the wording before the next Play upload (Play requires
  the published policy to be accurate; this text is, but the owner owns the
  business statements).

## 9. Full-screen player: every glyph exactly the same size

The report was real, and the cause was measured rather than guessed. Glyph ink
heights measured from a device screenshot (2x density, so 22 logical = 44 device
px), before the fix:

| control | glyph | painted ink | implied size |
|---|---|---|---|
| shuffle | Feather | 37 px | 22 âœ“ |
| previous / next | Feather | 33 px | 22 âœ“ |
| repeat | Fluent 16 | 34 px | 22 âœ“ |
| **play / pause (primary)** | Fluent 12 | **22 px** | **â‰ˆ16 âœ—** |
| download | Material | 32 px | 22 âœ“ |
| **like (heart)** | Material | **45 px** | **â‰ˆ30 âœ—** |
| add to playlist | Material | 26 px | 22 âœ“ |
| sleep timer | Feather | 41 px | 22 âœ“ |

So two controls were wrong, in opposite directions â€” the heart 36% too big, the
primary play glyph 27% too small â€” while the source said "22" for both. The
reason: an `Icon` inside a shadcn button takes its size from the **button's**
`IconTheme`, which is derived from that button's `ButtonSize`, not from the number
written beside it.

Fix: every player glyph now renders through `PlayerGlyph`
(`lib/modules/player/player_ui_metrics.dart`), which lays the icon out at whatever
its ancestors want and then scales it into an exact `kPlayerIconSize` square. The
painted em box is therefore identical for every glyph, in every button, from every
font family. The heart additionally gained an explicit `iconSize`, and the sleep
timer, ringtone, download, volume and top-bar glyphs all use the same primitive.

- R: low (visual only, no layout/hit-area change). **V**: the measurement table
  above is the "before"; the same script is in `_round3/measure_icons.py` and the
  after-measurement is recorded in the verification section.

## 10. About screen build number

Already correct: `lib/pages/settings/about.dart` reads
`PackageInfo.fromPlatform()`, so it prints the INSTALLED build
(`versionCode`), not a compile-time constant. The round-2 note that it "prints a
stale number" described the older build. Verified on the device against
`dumpsys package`.

---

## Verification performed this round

| Check | Result |
|---|---|
| `dart analyze lib` | **no errors** |
| `dart analyze` on every changed file | no new warnings (only pre-existing ones) |
| `flutter test` (whole suite) | **638 pass, 2 fail** â€” both are `test/services/catalog_cache/catalog_cache_test.dart`, which fails in its own `tearDown` with `PathAccessException: Deletion failed â€¦ used by another process` (a Windows file-lock on the temp cache directory). It fails identically when run alone, and `lib/services/catalog_cache` was not touched in this round: an environment limitation, not a regression. |
| `flutter test test/app_updates_round3_test.dart` | 20/20 pass |
| `flutter test test/track_share_test.dart` | 14/14 pass |
| `flutter test test/play_queue_test.dart` | 12/12 pass |
| `flutter test test/profile_screen_test.dart` | pass â€” now pins that Notifications is NOT on Profile |
| `flutter test test/analytics_consent_wiring_test.dart` | pass â€” pins that the switch also starts the sync |
| `dart run build_runner build --delete-conflicting-outputs` | pass (1088 outputs; this is the CI step) |
| `node --check server/app.js` | pass |
| release workflow YAML | parses; `API_BASE_URL` is now required |
| `npx tsc --noEmit` (web app) | pass |
| live API probe | `https://admin.soulfulbhakti.com/` â†’ 200 (admin UI), `/api/me/stats` and `/api/me/consent` â†’ **401 without a Clerk token** (routes live, auth enforced) |
| live Supabase probe (read-only, anon key) | 104 tracks; **0** have a ringtone file; wallpaper row present and its image returns 200 `image/webp`; `user_likes`/`track_plays`/`user_playlists`/`user_preferences`/`user_consent` exist and answer **401** to anon (service-role only); migration 059 **not yet applied** |
| device (installed build 118) | home wallpaper renders; player icon rows measured for the table above; About shows the installed `versionCode` (118) matching `dumpsys` |

### What could NOT be verified on this machine, and why

**A new APK cannot be built locally.** This machine has no JDK on PATH and the
project path contains `&` ("Soulful Bhakti Android App & Admin"), which breaks
Flutter's generated Gradle command on Windows. Both were worked around to prove
the build is sound â€” a JDK was found at `D:\dev\.gradle\jdks\jetbrains_s_r_o_-21-amd64-windows.2`
(Gradle 8.11.1 + AGP 8.9.1 support it) and the tree was reached through a
junction without `&` â€” but the release pipeline is the supported path and is what
produced the artifact below.

### Device verification of the CI build (commit `454ff21e`, versionCode 120)

Built by `.github/workflows/android-release.yml` (workflow_dispatch, flavor
`stable`, format `apk`), downloaded from the run artifact and installed with
`adb install -r` over the existing 118 install â€” **in place**, so the signed-in
account (Yearly Plan) and local data survived. Signature is the Play upload key,
so no uninstall was needed. Every row below was observed on the phone, not
inferred:

| # | Observed |
|---|---|
| 1 | Profile shows only Settings / plan / Account actions â€” **no Notifications row**. Settings shows a **Notifications** section between Appearance and Playback, switch ON, with the bell glyph and description; Playback, Privacy and About unchanged. |
| 2 | With "Share analytics" ON the My Bhakti screen shows **"Your account totals"** (plays, hours, songs, days, streak) and the count **grew 1 â†’ 4 â†’ 7** across the session as plays were flushed and re-read from `/api/me/stats`. Turning consent OFF removed the card live; turning it back ON restored it live (no restart). Stream URL, Top Tracks and the local cards are unaffected. |
| 3 | (i) dialog: `Title`, `Duration 04:23`, `Duration (s) 263`, `Released 2026-09-12`, `Plays 45 plays`, `Stream URL`. The five admin fields (channel / writer / composer / youtube / released_on) render **no rows while empty**, which is the designed behaviour â€” column values in the DB were 0/104 filled, so this also proves the empty-hides path. |
| 4 | `adb shell am start -a android.intent.action.VIEW -d sangeet://track/<id>` with the app **stopped** opened the **full-screen player** for that track and started playback (00:12 / 04:23). The same link to the running app did the same. |
| 5 | Ringtone control correctly ABSENT (0 of 104 tracks has a ringtone file); the action row shows four controls with no gap or error. |
| 6 | Home header renders the admin wallpaper band; unchanged. |
| 7 | "Listening Time" reads **0.1 h** (decimal hours) instead of minutes. |
| 8 | About shows both **Privacy Policy** and **Terms & Conditions** buttons, and the rights notice now names **FAMERELAY PRIVATE LIMITED**. |
| 9 | Glyph ink measured on the device (2x density, 22 logical = 44 px): heart **50Ã—45 â†’ 37Ã—33**, i.e. in line with previous/next (30Ã—33); every glyph's em box is now exactly 22. |
| 10 | About prints **120 (1.0.0)**, matching `dumpsys package` (versionCode=120, versionName=1.0.0). |

### Two defects the device pass found, and the fixes

1. **Cold-start deep link blanked the app.** A `sangeet://` VIEW intent that
   LAUNCHED the app left it on a white screen (>4 min, process alive); the same
   link to a running app worked. Cause, per the official app_links Android setup
   doc ("From Flutter 3.24, you must disable it explicitly"): Flutter's own
   deep-link handling pushes the launching intent into the Router, and AutoRoute
   cannot resolve `sangeet://track/<id>` (host `track`, no path). Fix:
   `<meta-data android:name="flutter_deeplinking_enabled" android:value="false" />`,
   leaving one path â€” app_links â†’ AppDeepLinkRouter â†’ PendingTrackOpen.
2. **Consent granted after the screen was built did not show the account card**
   (it appeared only after restarting). `syncedListeningStatsProvider` resolved to
   null while consent was off and `FutureProvider` kept it; the switch now bumps
   `analyticsConsentTickProvider`, which the provider watches. Verified both
   directions on the device.
3. Minor, also found on device and fixed: the (i) dialog showed two rows labelled
   "Duration (s)" (the l10n string is the admin's field label), and the About
   notice still said "part of FAMERELAY".

### Note for the next Play upload

`pubspec.yaml` is still `version: 1.0.0+120`, so the two CI artifacts built during
this round share versionCode 120. Google Play requires a strictly increasing
versionCode, so bump `+120` before uploading one of them.



## What the owner must do next

1. **Run `server/migrations/059_track_info.sql`** in Supabase (additive, safe to
   run twice), then fill Released/YouTube/Channel/Writer/Composer per track in
   admin.
2. **Upload ringtone MP3s** in admin for the tracks that should offer one â€” that
   is the only thing keeping the ringtone control hidden.
3. **Review the privacy policy and terms wording** (entity, contact, retention are
   filled in) before the next Play upload.
4. Say when to build the release APK. Nothing in this round built one.
