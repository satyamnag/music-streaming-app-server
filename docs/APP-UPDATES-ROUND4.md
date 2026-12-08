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

**Delivery verification is the one thing still open** — see "Owner actions".

---

## 4. Content language: account-synced, and only catalogue languages

| File | Change |
|---|---|
| `server/migrations/061_content_language.sql` | adds `user_profiles.content_language` (NULL = All languages) |
| `server/user_data_routes.mjs` | `GET`/`PUT /api/me/content-language`, not behind the analytics-consent gate, 503 + named migration hint when the column is missing |
| `lib/services/content_language/content_language_sync.dart` | never-throwing client; pure `normalizeContentLanguage` |
| `lib/provider/content_language/content_language_provider.dart` | `select(..., pushToAccount:)` mirrors the choice to the account |
| `lib/pages/home/home.dart` | prompt driven by sign-in, not by "first run" |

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

1. **Run migration 061** in the Supabase SQL editor (`server/migrations/061_content_language.sql`).
   Without it, saving the language is a no-op (the server answers 503 + the
   migration name; the app ignores it).
2. **Rebuild the APK** (`android-release.yml`) to see items 1–5 on a device.
3. **Verify OneSignal delivery** (item 3). The inbox side is wired and unit-tested;
   what has not been proven is a real push landing. The admin has an "Add Text
   Content" panel for this, but the app records a push on arrival (foreground) or
   on tap (background), so the quickest proof is: send a push from the OneSignal
   dashboard to one device, then open the app's Notifications screen and confirm
   it appears unseen. A one-off API send to the whole audience was deliberately
   not done, because it would notify every real user.
