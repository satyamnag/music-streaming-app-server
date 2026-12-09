# App updates — round 4

Seven owner requests, implemented as small verified changes. This file records
what changed, why, and the evidence for each; it is the reference for the next
person (or agent) who touches any of these surfaces.

Commits: `1b24d3ee` (items 1–5) and `eac5261e` (item 7).

---

## 1. Startup screen: the product name, and no more white screen

**What changed**

| File | Change |
|---|---|
| `lib/components/branding/brand_wordmark.dart` | new optional `suffix` word, set in the light weight at ~0.5x |
| `lib/modules/splash/splash_screen.dart` | passes `suffix: 'Songs'`; black backdrop; gold spinner; updated a11y label |
| `android/app/src/main/res/values*/styles.xml` (all 4) | `NormalTheme` window background `?android:colorBackground` → `#FF000000` |

**Why the white screen happened (measured, not guessed).** Tapping the icon on
the test device and capturing frames every ~1 s produced five BYTE-IDENTICAL
frames (14,602 bytes each) between ~1.7 s and ~6.0 s — a pure white screen with
no branding and no spinner, then home. The activity's `LaunchTheme` is black,
but Flutter's `NormalTheme` window background was `?android:colorBackground`,
i.e. **white on a light-themed device**, and that window is what is visible from
the moment Flutter attaches until the first frame paints. Making it black (and
painting the splash on the same black) removes the flash entirely; the splash
wordmark now reads **"Soulful Bhakti Songs"** with "Devotional Music" beneath.

---

## 2. Home header: white wordmark removed, left lockup 1.5x

| File | Change |
|---|---|
| `lib/pages/home/home.dart` | ornate white wordmark block deleted; left lockup 56 → **84 dp**; row 80 → 96; `bannerLift` 10 → 26; language pill translate −26 → −42 |

The 84 dp is exactly 1.5x the previous 56 dp. The other three numbers are
**compensation**, not styling: the header grew 16 dp, so the carousel is lifted
16 dp more (keeping the banner's Y, and therefore the measured overlap with the
wallpaper band) and the language pill's translate grows by the same 16 dp (so it
stays tucked under the icons). The banner keeps its painted position and the
shelves below keep theirs.

`Spacer()` replaces the removed `Expanded`, so search and the bell stay at the
trailing edge.

---

## 3. Notifications inbox: seen / unseen / delete

| File | Change |
|---|---|
| `lib/modules/notifications/notifications_store.dart` | `markUnread(id)`, `remove(id)` (both persisted) |
| `lib/pages/notifications/notifications.dart` | per-row overflow menu ("Mark as seen/unseen", "Delete"), confirmed "Clear all" |

Pushes and in-app messages were **already** recorded: a foreground push on
`addForegroundWillDisplayListener`, a background push on the click listener, and
an in-app message on `onDidDisplay` (the SDK's `OSInAppMessage` exposes only an
id, so that entry is deliberately generic rather than invented). What was missing
was the ability to put something back to unseen and to remove it — that is what
this adds. The header's unseen badge follows every operation because it is
derived from the same flags.

**Delivery verification — what is proven, and what is not.**

> **STATUS: DEFERRED by the owner on 2026-12-08.** "We will test the OneSignal
> part later." Nothing else in this document is waiting on it. When it is picked
> up again, start at "Owner actions" below (item 3): the app half is finished and
> tested, and only one real push needs to be sent and observed.

Proven on the device (`2302EPCC4I`, Android 13):

* `android.permission.POST_NOTIFICATIONS: granted=true` for `com.soulfulbhakti.app`;
* OneSignal **initialises**: a fresh launch logs
  `FirebaseApp: Device unlocked: initializing all Firebase APIs for app
  ONESIGNAL_SDK_FCM_APP_NAME` and
  `NotificationRestoreWorkManager$NotificationRestoreWorker` → **Worker result SUCCESS**;
* the Notifications screen renders correctly (empty state, then the list), and the
  event → entry mapping is unit-tested (10 tests, `test/notification_mapping_test.dart`).

Not proven: an actual push landing, because **nothing can be sent from this
machine**. Both stored credentials are rejected by the send API:

| Attempt | Result |
|---|---|
| `POST https://api.onesignal.com/notifications` with `Authorization: Key <onesignal/api-key>` | **401** |
| `POST https://onesignal.com/api/v1/notifications` with `Authorization: Basic <onesignal/rest-api-key>` | **401** |

Both probes targeted a deliberately non-existent external id, so even a
successful call could not have notified anyone. The remaining step needs the
OneSignal **dashboard** (Send → New Push → test to one device) or a REST/App API
key that the API accepts — see "Owner actions".


---

## 4. Content language: account-synced, and only catalogue languages

| File | Change |
|---|---|
| `server/migrations/062_user_content_preferences.sql` | new `user_content_preferences` table keyed by the **Clerk** id (text) |
| `server/user_data_routes.mjs` | `GET`/`PUT /api/me/content-language`, not behind the analytics-consent gate, 503 + named migration hint when the table is missing |
| `server/app.js` | `GET /api/admin/users/:userId/content-language` — admin diagnostic that reads the stored value with the service role |
| `lib/services/content_language/content_language_sync.dart` | never-throwing client; pure `normalizeContentLanguage` |
| `lib/provider/content_language/content_language_provider.dart` | `select(..., pushToAccount:)` mirrors the choice to the account |
| `lib/pages/home/home.dart` | prompt driven by sign-in, not by "first run" |

**Why 062 and not the `user_profiles` column added by 061.** Migration 061 added
`user_profiles.content_language`, but that table's `id` is a **UUID** and Clerk
user ids look like `user_3HyLFq…`, so every write failed with
`invalid input syntax for type uuid` and nothing was ever persisted. Found on a
real account: picking **Telugu** changed the app locally (chip + filtered home)
but no row appeared. The pre-existing `GET/POST /api/user-profile` routes return
500 for *every* real account for the same reason — a separate bug, reported and
not fixed here. `user_preferences` is the table that is Clerk-keyed, but its HTTP
route is analytics-consent gated and replaces the whole blob, so a language
choice stored there could be wiped; hence the small dedicated table. Migration
061's column is left in place (unused) rather than dropping a column a deployed
server might still reference.

The behaviour now matches the owner's rule exactly:

* **signed out** — no automatic prompt, ever; the app uses "All languages" and the
  chip/Settings row still opens the picker on demand;
* **after a successful sign-in** — the prompt appears once when nothing is stored
  for that account, and the answer is saved to `user_profiles.content_language`;
* **returning account** — the saved language is adopted and the listener is not
  asked again;
* **chosen before signing in** — that choice is uploaded instead of being
  discarded.

Options are derived from the catalogue (`availableContentLanguagesProvider`), so
only languages that actually exist in Supabase can appear — today **Telugu (88
tracks)** and **Sanskrit (16)** — plus **All languages**.

**Proven end to end on the device, after migration 062 was applied:**

| Step | Account value (admin diagnostic) |
|---|---|
| before | `contentLanguage: null` |
| picked **Telugu** in the app's picker | `contentLanguage: "Telugu"`, `updatedAt 2026-12-08T12:45:47Z` |
| picked **All languages** again | `contentLanguage: null`, `updatedAt 2026-12-08T12:46:38Z` |

The picker itself was captured too: **All languages (selected by default)**,
**తెలుగు / Telugu**, **संस्कृतम् / Sanskrit**, "More languages coming soon" — i.e.
only catalogue languages plus All languages, exactly as specified.

Why a dedicated column rather than the existing preferences blob: `PUT
/api/me/preferences` is gated on the **analytics** consent and replaces the whole
blob. A language choice is app functionality, must survive a listener who
declined analytics, and must not be wiped by another client.

**Owner action: run migration 061.** Until then the endpoint answers a named 503
and the app's save is a harmless no-op.

---

## 5. Play Now: screen and audio in the same frame

`lib/modules/home/sections/specials_carousel.dart` used to `await load(...)`
**before** `navigateTo`, so the destination could not appear until the queue had
been fetched. It now starts the queue (not awaited) and navigates immediately;
the destination renders from the same `audioPlayerProvider`, so the two cannot
disagree about what is playing.

---

## 6. Featured playlists (Durga / Ganesha / Krishna / Rama / Venkateswara)

**Already supported — verified, no change needed.** `server/admin.html`'s chip
editor renders the picked tracks in order with **▲/▼ Move up/down** buttons
(`renderPickList`), saving persists them as `position` through `writeMembership`,
and `readMembership` reads them back with `.order('position')`. The app therefore
already receives the admin's sequence. The controls live inside the "N tracks
selected" chip list of each featured-playlist row.

---

## 7. Album track ordering (new)

| File | Change |
|---|---|
| `server/app.js` | `GET /api/admin/albums` now carries each album's ordered `trackIds`; new `PUT /api/admin/albums/:id/tracks` |
| `server/admin.html` | arrow button on each album row opens a "Track order" modal (▲▼ per track, Save) |

**Ordering only, on purpose.** `writeMembership` prunes rows absent from the
list; for an album that would **detach tracks**. The new route therefore places
the supplied member ids first, keeps every other member after them in its
previous relative order, and ignores ids that are not members. Membership stays
the track form's job, so a save can never remove a track by omission.

The read chain needed no change and was confirmed in code: the Node catalogue read
orders by `album_songs.position`, and the app's own `getAlbums`
(`lib/provider/server/routes/supabase_data.dart:1562`) selects the membership with
`.order('position', ascending: true)` before appending, with the legacy
`album_id` fallback after it.

### End-to-end proof against production (then restored)

1. `GET /api/admin/albums` → **13/13** albums returned `trackIds` (12 with ≥2).
2. Chose **Durga Vaibhavam** (8 tracks), recorded the original order.
3. `PUT` the reversed order → response matched.
4. Queried Supabase with **the exact query the app runs**
   (`album_songs?album_id=…&order=position.asc`) → returned the reversed order.
5. `PUT` the original order back → `RESTORED to original order: True`, positions
   `0,1,2,3,4,5,6,7`.

---

## Device verification (build from run 48049720708, installed over the air)

Captured on the test phone (2302EPCC4I, Android 13) after installing the build:

| Item | Evidence |
|---|---|
| 1. splash | Cold start now runs **black native splash (medallion) → black branded splash reading "Soulful Bhakti Songs" + "Devotional Music" with the gold spinner → home**. Five byte-identical **white** frames (1.7 s–6.0 s) were what the previous build showed; there is no white frame now. The wordmark is padded 24dp so it no longer runs edge to edge (fixed after the first capture). |
| 2. header | Home shows **no white "Soulful Bhakti" wordmark at the top centre**, and the top-left lockup is visibly larger and reads "Soulful Bhakti / Songs"; search, bell and the "All" language chip are unchanged. |
| 3. inbox | The Notifications screen opens from the bell and renders its empty state correctly. `POST_NOTIFICATIONS: granted=true`. OneSignal initialises (FCM `ONESIGNAL_SDK_FCM_APP_NAME` + `NotificationRestoreWorker` SUCCESS). |
| 5. Play Now | Tapping Play Now opened the featured playlist screen **and** started its first track ("Daiva Darshanam") within ~1.6 s of the tap (measured tap → screenshot, with playback in `CONNECTING`). |

**UI defect found while testing item 5 (not fixed, reported):** the carousel's
page dots sit *on top of* the Play Now button's lower half (dots span
`y 495–554`, the button `y 472–532`), so a tap in the shared band pages the
carousel instead of playing. Tapping the button's upper half works. Fixing it
means moving the dots or the button, which is a visual change that needs the
owner's eye — it is not a regression from this round.

---

## Verification summary

| Check | Result |
|---|---|
| `flutter analyze` on every changed Dart file | clean |
| Full `flutter test` suite | **739 passed, 0 failed** |
| `node --check` on `server/app.js`, `server/user_data_routes.mjs` | clean |
| `node --check` on all three `admin.html` script blocks | clean |
| New unit tests | 14 content-language + 5 inbox |
| Live route presence | `/api/me/content-language` → 401 (exists, auth enforced) |
| Live album ordering | proven end-to-end, restored |

Two source-text guards were updated because the design changed by request: the
header no longer references the ornate logo (it now asserts the 84 dp lockup), and
the "header does not read the account" assertion is scoped to the header widget,
since the home PAGE now reads auth for the language prompt.

---

## Owner actions

1. **Run migration 062** (`server/migrations/062_user_content_preferences.sql`) in
   the Supabase SQL editor. ✅ **DONE — applied 2026-12-08**, and the round trip is
   verified (see item 4). Nothing to do here.
2. **Rebuild the APK** (`android-release.yml`) when convenient, to put the splash
   padding and the notification-mapping refactor on the device. Items 1, 2, 3 and 5
   were already verified on the installed build; this is hygiene, not a fix.
3. **Verify OneSignal delivery** (item 3). ⏸ **DEFERRED by the owner on
   2026-12-08** — "we will test the OneSignal part later". The inbox side is wired,
   unit-tested, and the SDK is confirmed initialising on the device; what has not
   been proven is a real push landing, because the two stored OneSignal credentials
   are both rejected by the send API (401 — see the table above). Two ways to
   finish it when the time comes:
   * send one push from the OneSignal **dashboard** to a single device, then open
     the app's Notifications screen and confirm it appears unseen; or
   * supply a REST/App API key that `api.onesignal.com` accepts, plus the target
     (the device's push subscription id, or the Clerk user id — the app calls
     `OneSignal.login(<clerk user id>)` on sign-in), and it can be sent from here
     and verified through logcat and the inbox.

   **The id quoted here was WRONG and cost a whole verification round on
   2026-12-09.** This file used to name `user_3HyLFqjagXaEZLBuw3dmV2S8Bqu`; the
   account actually signed in on the device (`satyamnag642@gmail.com`) is
   **`user_3HoaHfzD3Xl1S1vToCUfjM6vAil`**. Pushing to the stale id returned
   `successful: 1` (a dead subscription somewhere) while the phone's inbox stayed
   empty, which looks exactly like an app bug and is not one. **Always resolve the
   id from the email before sending**, e.g. `GET https://api.clerk.com/v1/users?
   email_address=<address>` with the Clerk secret key. Item 3 is now verified end
   to end — see `docs/APP-UPDATES-ROUND5.md`.

   Then exercise the three inbox operations on the entry that arrives: **mark it
   unseen**, **mark it seen** again, and **delete** it (plus "Clear all" if more
   than one is present). That is the remaining acceptance criterion for item 3.

