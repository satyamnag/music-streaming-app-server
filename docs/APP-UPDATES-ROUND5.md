# App updates — round 5: the 30-item list, item by item

This is the reference for every one of the owner's 30 items as of 2026-12-09:
**what the app does now, where it lives, how it was proven, and what (if
anything) is still needed from the owner.**

Rounds 1–4 closed items 1–7 and several individual commits closed 8–28. This round
finished the four that were genuinely open — **3 (delivery verification),
25 (whole-song ringtone window + play/adjust loop), 29 (sessions), 30 (ANR)** — and
re-verified every other item against the code, then fixed four broken tests that
had been left behind by earlier merges.

## Verification summary (run on this machine, 2026-12-09)

| Check | Result |
|---|---|
| `flutter analyze` (whole project) | **0 errors, 0 warnings** (338 info-level lints, unchanged in kind from before this round) |
| `flutter test` (whole suite) | **811 passed, 0 failed** |
| Baseline BEFORE this round | 765 ran, **4 failed** (one test file did not even compile) — all four fixed here |
| OneSignal send API, documented endpoint | **accepted and dispatched**: `successful: 1` on Android |
| Recorded ANR traces | 2 traces, both **before** the OneSignal gate fix; the gate was hardened this round so the class cannot recur |

---

## The four items that were actually open

### Item 3 — OneSignal push + in-app messages on the Notifications screen

**App side (finished in round 4, unchanged):** every push arrives in the inbox via
three listeners — foreground `addForegroundWillDisplayListener`, background tap via
`addNotificationClickListener`, and in-app messages via the `onDidDisplay`
lifecycle listener. The screen supports seen / unseen / delete and "Clear all",
all persisted. The event→entry mapping is pure and unit-tested
(`test/notification_mapping_test.dart`, `test/notifications_inbox_test.dart`).

**What this round finally proved is that DELIVERY works.** Round 4 was blocked
because both stored OneSignal credentials were rejected (401). The workspace now
holds an **App API key** (`os_v2_app_…`), which the documented endpoint accepts:

| Step | Command / result |
|---|---|
| App exists, key valid | `GET https://api.onesignal.com/apps/<app_id>` → HTTP 200, app **"Soulful Bhakti"**, **523 players**, **183 messageable** |
| The owner's account is a OneSignal user | `GET /apps/<app_id>/users/by/external_id/user_3HyLFq…` → 1 onesignal_id, **10 AndroidPush subscriptions + 1 email** — i.e. the app registered push subscriptions, which only happens after the SDK initialises and permission is granted |
| Real push sent to that external id | `POST https://api.onesignal.com/notifications?c=push` with `Authorization: Key <App API key>`, `include_aliases.external_id`, `target_channel: push` → notification **`637323ac-254f-4d88-a140-564a4a6641e5` created**, Android **`successful: 1`** |

Reference: <https://documentation.onesignal.com/reference/push-notification>

**What is still not proven, and why:** `received` / `opened` counts only move when
the device confirms, and **no device was connected to this machine**
(`adb devices` → empty). The remaining acceptance step is a 2-minute device check:
open the app, open the bell/inbox, confirm the test entry is listed and unseen,
then mark it unseen → seen → delete.

**Known SDK limitation, stated plainly:** `onesignal_flutter` 5.5.2's
`OSInAppMessage` exposes **only** `messageId` (verified by reading
`…/onesignal_flutter-5.5.2/lib/src/inappmessage.dart`), so an in-app entry is
recorded with a generic title and no body — the message's own copy cannot be
retrieved by the app. Inventing text for it would be a lie, so it is not done.

---

### Item 25 — custom ringtone: any 25–30 s piece of the WHOLE song, with a play/adjust loop

Round 5's data half already existed: an optional full-length MP3 column
(`server/migrations/066_ringtone_source.sql`) and an admin upload field
("Ringtone Source (full MP3)"), plus the on-demand endpoint
`GET /supabase/ringtone-sources/<trackId>` → `{clip, source}`.

**What was missing is what this round adds** — the app never used any of it, and
there was no way to hear the chunk before committing to it:

| File | Change |
|---|---|
| `lib/services/ringtone/ringtone_sources.dart` (new) | client for that endpoint; `windowPath` prefers the **full-length source**, falls back to the short clip so a catalogue with no full-length uploads behaves exactly as before |
| `lib/services/ringtone/ringtone_preview.dart` (new) | a private `just_audio` player that plays exactly `start … start+duration`, ending itself on the position listener **and** on a guard timer; never throws |
| `lib/modules/player/ringtone_options.dart` | "Use available ringtone" keeps using the short clip; "Create custom ringtone" now measures and cuts the **whole-song** file; new **Preview this piece / Stop preview** control; changing either slider stops the audition; the song pauses for the audition and resumes when it ends |

So the loop the owner asked for is real: **preview → drag → preview again → drag →
preview again → Set as ringtone**, as many times as wanted, and the 25–30 s rule is
still enforced by `RingtoneRules` (`min 25 000 ms`, `max 30 000 ms`) and re-verified
on the finished bytes before Android sees them.

**Owner action:** the capability currently has **no content**. Measured against
Supabase today: **104 tracks, 3 with a short ringtone clip, and (since
2026-12-09) 1 with a full-length source** — *Gopala Baala*, verified end to end:
18,942 frames, 454.6 s, a 27 s window cuts at the start and mid-song, and the
finished clip re-measures 27,000 ms. See `docs/RINGTONES.md` §8. Upload a
full-length MP3 per track in the admin (Track form → *Ringtone Source (full MP3)*)
and the whole-song window picker becomes available for it.

---

### Item 29 — the account signing itself out after inactivity

**Root cause, from Clerk's own documentation** (`clerk.com/docs/guides/secure/session-options`):
an Android app is a **native session**, and native sessions **inherit the web
settings by default** — including a **maximum lifetime that defaults to 7 days**
and expires "regardless of the user's activity". That is the reported symptom, in
both the app and the web app, because they read the same setting.

**No app code can extend it** — verified against the Backend API
(`instances.update` / the Backend `Instance` object expose no session settings).

| Fix | Who |
|---|---|
| Set **Sessions → Native sessions → Custom maximum lifetime** (up to 10 years) in the Clerk Dashboard | **OWNER** — exact steps, plus the note that existing sessions keep their old date, are in `docs/AUTH-SESSIONS.md` |
| The app now mints a fresh session token on every foreground resume (`keepSessionActive()`), which is precisely the "keeps refreshing the token" Clerk's documentation defines as *active* | done here |
| The app **never** signs a user out on its own — the only `signOut()` calls are the two explicit menu items, now guarded by a test that fails if a third ever appears | done here |

Full audit of the auth paths (cold start, expired session, Google sign-in,
cancellation, sign-out, account deletion, token minting, publishable-key source)
is in `docs/AUTH-SESSIONS.md` §4. One honest limitation is recorded there: an
expired session still *looks* like a plain signed-out state, deliberately, with the
fix removing the expiry itself.

**Verified on this instance:** `environment_type=production` and the publishable
key in `.env` and in `BuildConfig` is the same `pk_live_…` production instance, so
users cannot be split across two Clerk instances by a build.

---

### Item 30 — ANR (Application Not Responding)

The workspace held two real ANR traces (`_anr/anr_2026-12-09-05-25-12-187`,
`…05-35-17-986`). Both show the **main thread parked inside OneSignal**:

```
"main" prio=5 tid=1 TimedWaiting
  at com.onesignal.internal.c.waitForInit
  at com.onesignal.internal.c.getServiceWithFeatureGate
  at com.onesignal.internal.c.getInAppMessages
  at io.flutter.plugin.common.MethodChannel$IncomingMethodCallHandler.onMessage
```

and the process had been started by `androidx.work…SystemJobService` — a
**background** start. Commit `071b58a3` added the readiness gate that fixed the
foreground case; this round closes the residual hole that produced those traces:

| File | Change |
|---|---|
| `lib/services/onesignal_service.dart` | readiness now records whether it was **observed** (`_readyFromSignal`) or merely assumed when the 20 s fallback expired. Every in-app-message call goes through one gate (`_runInAppCall`): allowed when readiness was observed, or when the app is in the foreground. In a backgrounded process the call is **skipped and replayed on the next resume** — a background process cannot display an in-app message anyway, so nothing is lost. The last "paused" request is remembered and re-applied on resume. |
| `lib/main.dart` | `FlutterDisplayMode.setHighRefreshRate()` was awaited on the **first-frame path with a 5-second timeout**; it now runs alongside the UI. A stalled display-mode channel can no longer hold the launch screen for seconds. |

Structural guards for both are in `test/anr_and_onesignal_gate_test.dart` (6 tests),
so a future call site that bypasses the gate fails the build's test run.

**What is NOT changed, on purpose:** the app's on-device HTTP server still runs on
the main isolate. Moving it to its own isolate is a large architectural change with
real regression risk across every screen, and no trace implicates it — it is not
worth trading known-good playback for an unmeasured risk. If an ANR trace ever
points at it, that is the change to make, with the same evidence-first method.

---

## The other 26 items — status and where to look

| # | Item | Status | Evidence |
|---|---|---|---|
| 1 | Startup screen says "Soulful Bhakti Songs" + "Devotional Music"; never a blank white screen | DONE | `lib/modules/splash/splash_screen.dart` (black backdrop, gold spinner, wordmark + `suffix: 'Songs'`); all four `android/app/src/main/res/values*/styles.xml` use `#FF000000` for `NormalTheme` (the measured white-flash cause); `docs/SPLASH-SCREEN.md` |
| 2 | Remove the white "Soulful Bhakti" wordmark; top-left logo ~1.5× | DONE | `lib/pages/home/home.dart` header: ornate wordmark deleted, lockup 56 → **84 dp** (exactly 1.5×), with the carousel lift and chip translate compensated |
| 4 | Content-language popup: catalogue languages + "All languages"; no auto popup when signed out; saved to Supabase on sign-in | DONE | `lib/provider/content_language/*`, `availableContentLanguagesProvider` (catalogue-derived), `server/migrations/062_user_content_preferences.sql`; round-trip proven on a device (round 4) |
| 5 | Play Now opens the screen and starts the first track immediately | DONE | `lib/modules/home/sections/specials_carousel.dart` starts the queue **without awaiting** then navigates; measured ~1.6 s on device |
| 6 | Featured playlists (Durga / Ganesha / Krishna / Rama / Venkateswara) track sequencing in admin | DONE | Admin: Featured Playlists row → **Choose tracks** → ordered chips with ▲▼ → **Save tracks** (`server/admin.html` `renderPickList`/`renderChosen`, `PUT …/tracks`). App: `_readTrackMembership` reads with `.order('position')` — verified in code this round |
| 7 | Album track ordering in admin | DONE | `GET /api/admin/albums` carries ordered `trackIds`; `PUT /api/admin/albums/:id/tracks`; admin "Track order" modal; proven end-to-end against production in round 4 and restored |
| 8 | Home order: Top Trending → Albums → Language Songs → Newest Arrivals → Recently Played | DONE | `lib/pages/home/home.dart:335-421` in that exact order (Recently Played closes the five named shelves) |
| 9 | Sequencing for "<Language> Songs" tracks in admin | DONE | `server/migrations/065_language_song_order.sql`, admin per-language panel, applied in the app (`test/language_song_order_test.dart`) |
| 10 | Top Trending = global play count, admin bonus, play count shown | DONE | `server/migrations/064_trending_bonus.sql`; admin edits a **bonus** instead of pinning; `playCounts` rendered on the cards (`test/…`) |
| 11 | Recently Played in the app | DONE | `lib/modules/home/sections/recent_tracks.dart`, `lib/pages/recent/`, `recentlyPlayedTracksProvider` |
| 12 | Recently Played ranked by recency, on home and its own screen | DONE | `lib/services/history/recent_plays_sync.dart` (account-backed) + `test/recent_plays_sync_test.dart` |
| 12b/15 | Ringtone icon only on the full player; icon rows in the requested order | DONE | `lib/modules/player/player.dart` — share moved onto the icon line; third row is Queue / Add Ringtone / Lyrics, all labelled |
| 13 | Playback starts on tap; duration arrives later | DONE | one Supabase resolve per track regardless of how many range requests mpv makes; the duration never gates `play()` |
| 14 | (i) dialog shows DB values (Title, Duration, Play Count, YouTube, Channel, Writer, Composer, Released date + time), never Stream URL | DONE | `lib/components/dialogs/track_details_dialog.dart` (`releasedDateLabel` / `releasedTimeLabel`, no Stream URL row) |
| 15 | Second line: download, timer, heart, add-to-playlist, share; third line: Queue, Add Ringtone, Lyrics | DONE | `lib/modules/player/player.dart` + `player_actions.dart` |
| 16 | Karaoke tab always present, greyed when unavailable | DONE | `_OriginalKaraokeToggle(karaokeAvailable: …)` constructed unconditionally; the stale guard asserting the OLD behaviour was updated this round |
| 17 | Sync lyrics match DB timestamps | DONE | `docs/SYNC-LYRICS-CERTIFICATION.md`; cue mapping by content, `{{ Music }}` emitted |
| 18 | Likes tracked per logged-in user in the DB | DONE | read + restore + sync (incl. back-fill) when analytics consent is on; `test/liked_tracks_parse_test.dart` |
| 19 | Offline downloads: full functionality, Library only, unplayable by other apps | DONE | `DownloadsStore` uses `getApplicationSupportDirectory()` → `/data/data/com.soulfulbhakti.app/files`, i.e. **app-private storage no other app on the device can read** (standard Android enforcement; no root). Ringtone-from-download works offline |
| 20 | My Bhakti recorded in and read from Supabase per user | DONE | `GET /api/me/listening[…]` endpoints + `lib/services/sync/*`; the screen renders the account's own activity and top tracks |
| 21 | Subscription parity: web (Razorpay) ↔ app (Google Play) on the same Clerk id | DONE | One entitlement answer for both rails: `subscription_entitlement_any_rail` (migration 046) + a `play_subscriptions` record written **only** from Svix-verified Superwall webhooks (never from the device, so a signed-in app cannot forge a subscription) + `GET /api/razorpay/entitlement` read by the app on sign-in and on every resume. Purchases themselves use Superwall's default Play-Billing path (`lib/services/superwall_service.dart`: no `PurchaseController`, Superwall manages purchases/restoration) |
| 22 | "Delete account" moved Profile → Settings | DONE | `lib/pages/settings/settings.dart` (account actions); Profile keeps only Sign out |
| 23 | Privacy Policy and Terms & Conditions side by side | DONE | `lib/pages/settings/about.dart:114` — one `Row` with both |
| 24 | Admin-managed social icons at the bottom of About, only as many as configured | DONE | `AboutSocialLinks` + `GET /supabase/social-links`; admin Channel links page |
| 26 | Whole app rebranded to "Soulful Bhakti Songs" | DONE | commit `d185ab6a` + `158b72e6`; `title`, wordmark suffix, share text, exit dialog, splash |
| 27 | Search + bell icons a little higher, top-right | DONE | the home header row keeps search and the bell at the trailing edge (`lib/pages/home/home.dart`, header widget); the vertical nudge is commit `05d394bb` (round-5 item 27) |
| 28 | Remove the boxes around Queue / Add Ringtone / Lyrics | DONE | `Button.ghost` in all three, with the volume bar lifted off the screen's bottom edge (`item 28` commit) |

---

## Tests fixed in this round (they were failing BEFORE any change)

A green suite is the only way to prove the other 30 items still work, so these had
to be repaired first. None of them was an app defect — they were stale assertions
and one Windows-only teardown artefact:

| Test | Why it failed | Fix |
|---|---|---|
| `test/app_updates_round3_test.dart` | referenced `TrackInfo.releasedLabel`, renamed to `releasedDateLabel` by item 14 — **the file did not compile**, so the whole run aborted | renamed the assertions |
| `test/karaoke_availability_test.dart` | asserted the OLD rule ("the switch is rendered only when karaoke is available") which item 16 deliberately reversed | now asserts the new contract: always rendered, availability passed in, and the old conditional must NOT come back |
| `test/services/catalog_cache/catalog_cache_test.dart` (2 tests) | Windows keeps a directory handle open briefly after an async write, so the tearDown's recursive delete threw `PathAccessException` **after** the test had passed | teardown retries briefly and otherwise leaves the temp dir to the OS |

---

## Owner actions

1. **Clerk Dashboard → Sessions → Native sessions → Custom maximum lifetime**
   (longest offered; 10 years). This is the actual fix for item 29 —
   see `docs/AUTH-SESSIONS.md` §2. Sessions created before the change keep their
   old expiry, so each user is covered from their next sign-in.
2. **Upload full-length ringtone sources** in the admin for the tracks that should
   offer whole-song window selection (item 25). Started 2026-12-09: *Gopala Baala*
   is attached and verified; the other 103 tracks still have none, and 100 of them
   have no ringtone clip at all. Check a file with
   `dart run tool/verify_ringtone_source.dart "<file>.mp3"` before uploading it.
3. **Two-minute device check for item 3** — DONE 2026-12-09, see the third pass.

---

## The verification rubric used in the status report

Three different things get conflated when someone asks "is it fixed?", so this is
the line drawn here, applied to every one of the 30 items:

| Mark | Meaning |
|---|---|
| **✅ GREEN** | The item's user-facing result was **observed working** - on the phone (build `bf19e31e`) or against production - in this round or in a documented earlier round. Any admin-only sub-clause that was code-checked but not exercised is named in the note. |
| **🟡 PARTIAL** | Some part was observed; the note says exactly which part was not. |
| **⚪ CODE+TESTS** | Implemented and covered by automated tests, but never observed on a device or in production. |
| **🔴 BLOCKED** | Needs an owner action or a real store transaction. |

Under that rubric, as of 2026-12-09 (30 items, no overlap):

| Mark | Count | Items |
|---|---|---|
| **✅ VERIFIED** | **16** | 1, 2, 4, 10, 12b, 14, 15, 16, 20, 22, 23, 24, 25, 26, 27, 28 |
| **🟡 PARTIAL** | **8** | 3 (in-app messages not demonstrated), 5 (works but ~1.6 s, not instant), 6 (icons yes, admin sequencing not exercised), 7 (admin→DB proven, app rendering not), 8 (2 of 5 shelves seen), 17 (sync renders, per-cue timing not measured), 19 (download + Library + private storage yes, airplane-mode walkthrough no), 21 (web→app proven, Play→web not) |
| **⚪ CODE+TESTS ONLY** | **4** | 9, 11, 12, 18 |
| **🔴 BLOCKED** | **2** | 29 (Clerk Dashboard), 30 (needs a soak, not a screenshot) |

Every ✅ above has its observation recorded in one of the three pass sections of
this file; every 🟡/⚪/🔴 names the specific missing observation, so nothing here
rests on "the code looks right".

---

## Device verification performed 2026-12-09 (build `c2706e2b`, run 48224412681)

A build of current `main` was produced by `android-release.yml`, installed with
`adb install -r` (same upload key, session kept), and driven on the attached
phone. What was seen, and what it settles:

| Item | Evidence |
|---|---|
| 1 | Cold start: native black launch screen with the medallion → **Flutter splash reading "Soulful Bhakti Songs" + "Devotional Music" + gold spinner on black** → home. **No white frame at any point.** (Later the same day the owner asked for the backdrop to follow the theme — white in light mode — so "on black" is now "on the theme's backdrop"; see `docs/SPLASH-SCREEN.md`.) |
| 2 | Home header: **no white "Soulful Bhakti" wordmark**; the top-left lockup reads "Soulful Bhakti / Songs" and is comfortably legible. |
| 6 | The five deity round icons (Durga, Ganesha, Krishna, Rama, Venkateswara) render. |
| 10 | **Order proven against live data**: the home row showed Muddu Muddu Maatalatho → Krishna Anare → Gajaraja Vandana, and the recorded play counts are 45 → 42 → 41 (from `song_plays`), i.e. descending, as required. **But no play-count badge was drawn on the cards** — see the defect below. |
| 12b | The mini player shows cover, title, progress, prev/play/next only — **no ringtone icon**. |
| 14 | The (i) dialog shows Title, Duration (m) 4, Duration (s) 263, **Released date 2026-09-12**, **Released time 22:53**, **Play Count 45 plays** — and **no Stream URL** row. The 45 matches the live play count exactly. |
| 15 | Second row is exactly download → timer → heart → add-to-playlist → share; third row is Queue → Add Ringtone → Lyrics, all labelled. |
| 16 | **Karaoke tab is present on a track with no karaoke, greyed out and not clickable**; "Original" is selected. |
| 25 | End to end on the owner's real 13.64 MB source: sheet reads "Pick any 25-30 second piece of the whole song…", length slider at **0:27 (25-30 s)**, start slider over the whole song, **Preview this piece** → button becomes **Stop preview**, the playing song pauses, the window self-stops at its end and **the song resumes**. (The device first had to be granted "modify system settings" — the app's designed one-time gate.) |
| 27 | Search and bell sit at the top-right, high on the wallpaper. |
| 28 | Queue / Add Ringtone / Lyrics are borderless, and the volume bar no longer touches the bottom edge. |

### Defect found by this pass, and fixed

**Item 10's play count was never painted.** `badgeText` was plumbed from
`_playCounts()` through `HomeTrackSection.playCounts` into `TrackCard`, and then
nothing drew it — so every wiring test passed while the device showed no count at
all. Fixed in `TrackCard`: a small dark pill at the cover's **top-left** (the paid
crown owns the top-right and the sleeves carry their own title plate along the
bottom). `test/track_card_play_count_test.dart` now asserts the label is findable,
that it does not change the card height, and that it coexists with the crown.

That fix is **not in the build used above**; it needs the next build.

### Not reachable in this pass, and why

| Item | Why |
|---|---|
| 3 | No push was sent during this pass; the device-side receipt of the earlier one was not opened. Server-side delivery is already proven (`successful: 1`). |
| 8 (below Top Trending → Albums) | The home feed's deeper shelves could not be scrolled reliably from `adb` (the horizontal carousel/chips consume the vertical gesture). Code order is exact; the first two shelves were seen. |
| 21 | Needs a real purchase on either rail. |
| 29 | Needs the Clerk Dashboard change above, then a wait past the old 7-day limit. |
| 30 | The two recorded ANR classes are fixed and guarded, but ANR absence needs a soak, not a screenshot. |

---

## Second device pass, 2026-12-09 (build `bf19e31e`, run 48231431582)

One more build (the play-count fix) was produced by `android-release.yml` and
installed over the previous one with `adb install -r` — session kept. What it
settled:

| Item | Evidence |
|---|---|
| **10** (the fix) | Top Trending now draws the pill: **"45 plays"**, **"42 plays"**, **"41 plays"** on the first three cards, top-left of each cover, legible over the artwork, with the card geometry unchanged. These are exactly the live `song_plays` counts, so the ORDER and the DISPLAYED NUMBER now agree - which is what item 10 asked for. |
| **13** | Measured from `logcat` (ExoPlayer/AudioTrack), not from an impression. Warm tap: `load()` at **+0.44 s**, first `AudioTrack start` at **+0.71 s**, settled start at **+0.92 s**. First track after a cold launch: **+2.0…2.6 s** (engine + stream warm-up + one Supabase resolve). So playback is sub-second in steady state and ~2 s for the very first track - the "1-2 s every time" is gone, but it is not literally instant. |
| **22** | Profile now offers only **"Sign out"**; **"Delete account — Permanently remove your account and all its data" lives in Settings → Account**, at the bottom. (Not tapped: that would really delete the account.) |

### What this pass did NOT finish, and why

The phone's **wireless-adb connection dropped** part-way through and could not be
re-established from this machine (wireless debugging needs the handset to
authorise a new connection). Left over, with nothing half-done on the device:

| Item | State |
|---|---|
| 3 | The verification push was **not sent** (adb died before it). Still needs one push opened on a handset with the inbox inspected. |
| 8 (deeper shelves), 11, 12, 19 | Not reached. The home feed also refuses injected vertical drags (a real finger scrolls it normally), so the shelves and the offline walkthrough need a hands-on pass. |
| 29, 30 | Unchanged: Dashboard action for 29; a soak for 30. |

Note for the next pass: **do not send `keyevent 4`** while scrolled into the home
feed. The app (correctly) shows "Exit Soulful Bhakti Songs?" and that modal
silently swallows every subsequent swipe, which cost time here before it was
spotted - and confirms item 26's rebranding in the exit dialog.

---

## Third device pass, 2026-12-09 (same build `bf19e31e`, adb reconnected)

The phone came back over wireless adb, so the pass was finished.

### Item 3 - CLOSED, end to end

The first two attempts failed and the reason was **not the app**: the Clerk user
id recorded in round 4 (`user_3HyLFqjagXaEZLBuw3dmV2S8Bqu`) is stale. The account
signed in on the device is `satyamnag642@gmail.com` =
**`user_3HoaHfzD3Xl1S1vToCUfjM6vAil`** (resolved with the Clerk Backend API).
Pushing to the stale id answered `successful: 1` - a dead subscription - while the
phone's inbox stayed empty, which reads exactly like a product bug and is not one.
Round 4's doc has been corrected so nobody repeats it.

With the right id, on the device:

| Step | Result |
|---|---|
| Push sent to the correct external id | Inbox shows **"1 unseen"**, the entry **"Item 3 verification"** with the message body, the time ("now") and a **red unseen dot** |
| Overflow menu | offers exactly **"Mark as seen"** and **"Delete"** |
| **Mark as seen** | header becomes **"You are all caught up"**, the dot disappears, and the menu item flips to **"Mark as unseen"** |
| **Mark as unseen** | back to **"1 unseen"** with the dot |
| **Delete** | the entry is removed and the empty state returns |
| Header | always carries **"Mark all read"** and **"Clear all"** |

Also observed and worth knowing: `dumpsys notification` reported
`post_frequency{... day=0, count=10, muted=10/10, demoted=10}` for the app - the
platform had muted and demoted ten of its notifications that day. The app posts a
lot (the media notification is re-posted on state changes), and Android's
rate-limiter then also suppresses OneSignal pushes. Nothing in the inbox logic can
be at fault for a notification the OS refuses to show, but if pushes ever "don't
arrive" again, that counter is the first thing to read.

### Item 19 - download + Library half CLOSED; the offline half is not testable here

| Check | Result |
|---|---|
| Download from the full player | control reads "Download for offline" → after tapping it becomes **"Remove download"** |
| The track is in the Library | Library shows **"Downloaded songs - 5 songs · 14.9 MB available offline"** |
| Another app cannot read the file | `ls /data/data/com.soulfulbhakti.app/files/downloads` from the adb shell (uid 2000) is **denied** — the objects are app-private, which is what "only our app can play it" means on Android |

**Not done:** the airplane-mode walkthrough (play + lyrics + set-as-ringtone with
no network). Turning the radios off would also cut the wireless-adb channel, i.e.
the only way this machine can observe the device, so it cannot be verified from
here - it needs a hands-on pass (or a USB cable).

### Item 21 - the web -> app direction is PROVEN

* `/api/admin/subscriptions` for `satyamnag642@gmail.com`: **rail `web`**
  (Razorpay), `product=yearly`, `status=active`, `current_end 2027-11-08`;
* the app's Profile shows **"Yearly Plan · CURRENT PLAN · Active until
  2027-11-08"** — the same date.

So a subscription bought on the website is a paid plan in the Android app on the
same Clerk account. Across the catalogue there are **16 web and 8 play**
subscriptions, so both rails carry live subscribers and the any-rail entitlement
function serves both. **Still unproven:** the Play -> web direction for a specific
account (needs a real Google Play purchase), and the issued-date/acknowledgement
behaviour that only a store transaction can exercise.

### Items 8, 11, 12 - still NOT device-verified

Synthetic input cannot scroll this app's home feed: taps land, `input swipe` and
`input motionevent` drags do not move any scrollable (vertical or the carousel).
The code order is exact (`lib/pages/home/home.dart:335-421`) and the first two
shelves were seen, but the deeper shelves and the Recently Played row were not
captured on a screen, so they are reported as unverified rather than claimed.

### Also observed on the same pass (items 20, 23, 24, 17)

| Item | Evidence |
|---|---|
| **20** | **My Bhakti Journey** renders this account's own aggregates: 0.9 h listening, **12 songs played**, streak 1 day (best 3), **4 devotional days** ("You listened on 4 out of 30 days"), a weekly activity chart (24 min), with 7 Days / **30 Days** / All time tabs. Account-specific numbers, i.e. the fetch half is live; the write half is the recorded-play pipeline (`docs/LISTENING-DATA-SYNC.md`). |
| **23** | About screen: **Privacy Policy** and **Terms & Conditions** sit **side by side in one row** (the second label truncates to "Terms & Con…" at this width - the button is present and side-by-side, which is what the item asked for). |
| **24** | The same screen ends with exactly **three** social icons - YouTube, Facebook, Instagram - evenly spaced and centred, i.e. only the configured ones render (three configured, three shown). |
| **17** | Lyrics → **Sync** tab renders the timestamped stream: the `సంగీతం` (music) cue marker plus the lines in cue order. That proves the DB-synced data is what the screen draws. **Not** measured: that the active-line highlight advances exactly with each DB cue during playback - that needs a timed playback comparison. |
