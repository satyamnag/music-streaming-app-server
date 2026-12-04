> **SUPERSEDED by `APP-UPDATES-ROUND3.md`.** This was the PLAN for round 2; it
> says "nothing in this file is implemented yet", which is no longer true. Every
> item below was implemented in round 3 and verified on a device (build 120).
> Its three blocking questions were answered by the owner: API base
> `https://admin.soulfulbhakti.com`, entity FAMERELAY PRIVATE LIMITED, contact
> support@soulfulbhakti.com, retention at the user's choice. Kept for history —
> do not treat it as the current state.

# App updates requested (round 2): plan, risk and test method

Owner's instruction for this round: **do not build a release APK yet**; implement, test and
verify each item first. Nothing in this file is implemented yet — this is the agreed plan
and the record of what each item actually requires.

Legend: **R** = risk to existing behaviour, **T** = how it will be verified.

---

## 1. Move the notifications toggle from Profile into Settings

- Current: the toggle lives on the Profile screen.
- Change: move the widget into Settings at a sensible position (under a "Notifications"
  group, above playback/privacy entries). Keep the same provider and persistence, so the
  switch keeps working exactly as it does today; only its location changes.
- R: low (pure relocation). **T**: toggle in Settings → value survives restart; Profile no
  longer shows it; no duplicate writes.

## 2. Database integration: My Bhakti, global play counts, per-user likes, playlists

Already built and verified in previous rounds:

- Schema `057` + consent `058` (**applied**), endpoints `/api/me/*` (**10/10 closed**),
  durable play queue, `PlayRecorder`, `UserDataApi`, `UserDataSync.flush` (**CI green**).
- **Blocked on configuration, not code**: the release `.env` has no `API_BASE_URL`, so
  `UserDataSync` exits silently. Evidence: `track_plays` is empty after a real play.
- Still to wire: likes write-through, playlist upload, My Bhakti reading server figures,
  and the per-track **global count** label under the card title.
- R: medium (touches likes and the stats screen). **T**: play a song → `track_plays` grows
  by exactly 1; like/unlike → `user_likes` row appears/vanishes; My Bhakti figures match
  `/api/me/stats`; card label matches `track_play_totals`.

## 3. Track information (i) from the admin interface

- Fields requested: Title, Duration (s), Released, YouTube, Channel, Writer, etc.
- Needs: columns on the catalogue (admin editable) → API → the (i) dialog renders them,
  hiding any that are empty. Admin gains the inputs next to the existing track fields.
- R: low for the app (dialog only), but the **admin + schema** side is real work.
- **T**: set each field in admin → dialog shows it verbatim; empty field → row absent;
  existing tracks with no values render exactly as today.

## 4. Shared track link opens the full player after install

- Needs: a stable link (`https://soulfulbhakti.com/t/<trackId>` on the web app, which
  redirects to the Play listing with the track id in the referrer for a fresh install),
  plus first-launch handling that opens the full-screen player for that track.
- The app already has `lib/services/app_deep_link_router.dart`; this extends it rather than
  adding a second mechanism.
- Interactions to respect: the referral code already uses the Play `referrer`; a share link
  must not clobber a referral. Design: carry both, e.g.
  `utm_source=<CODE>&utm_term=<trackId>`, and parse `utm_term` for the track.
- R: **medium-high** (referrer parsing is shared with the affiliate feature) — must be
  proven not to break referral attribution. **T**: fresh install from a share link opens
  the player on that track; a referral link still credits the referrer; both in one link
  credits AND opens.

## 5. Enable ringtone functionality

- The pieces exist: `RingtoneActionButton`, `ringtone_storage_path`, admin upload, and the
  Android `WRITE_SETTINGS` path. "Enable" means making it visible/usable in the current
  build (it renders only when the platform can set ringtones and the track has a file).
- R: low-medium (writes a device setting; needs the permission prompt).
- **T**: track with a ringtone file → set as ringtone → verify in the system settings;
  track without one → no button, no crash; permission denied → clear message, no crash.

## 6. Enable wallpaper functionality

- Pieces exist: admin wallpaper uploads and `lib/modules/home/sections/home_wallpaper.dart`.
- R: low (read-only display). **T**: with a wallpaper configured it shows and fits both
  aspect ratios; without one the previous behaviour is unchanged.

## 7. My Bhakti: minutes → hours in decimal

- Change: listening time shown as decimal hours (e.g. `1.8 h`) instead of minutes, with the
  same rounding rules and no change to the underlying totals. **T**: 0 → `0.0 h`;
  60 min → `1.0 h`; 90 min → `1.5 h`; seconds still excluded/rounded consistently.

## 8. Privacy Policy and Terms for app + web

- Must describe **what is actually collected**: Clerk identity, Supabase listening data
  (likes, plays with timestamps, playlists, preferences), consent gating and withdrawal,
  account deletion, Play/Razorpay purchases, referral commissions, plus analytics (PostHog,
  Firebase) and crash reporting. The web app has `/privacy` and `/terms` pages; the app links
  to them.
- **This requires the owner's review** before publication: Play requires the policy to be
  accurate and publicly reachable. I will draft the text and the data table; the owner
  approves wording, entity name, contact address and retention period.
- R: none to runtime behaviour. **T**: every claim in the text traceable to code; both
  surfaces reachable; app links open the right pages.

## 9. Full-screen player: every icon exactly equal in size

- Icons were unified to one constant (`kPlayerIconSize = 22`) in builds 114–118, and the
  discs were removed at the owner's request, so **this may already be fixed** in the
  installed build. Needs a fresh screenshot to confirm what still looks unequal — the only
  intentional difference is the primary play button, which is larger by design.
- R: low. **T**: screenshot comparison; if any glyph still differs, set its size from the
  same constant.

## 10. (found this round) About screen shows a stale build number

- Installed package is `versionCode=120`, but About prints `118 (1.0.0)`: it renders a
  build-time constant instead of the installed package. Fix by reading
  `PackageInfo.fromPlatform()`. R: low. **T**: About matches `dumpsys` versionCode.

## Order I recommend

1. Item 10 + 9 (trivial, verified by screenshot)
2. Item 1 (relocation) and 7 (decimal hours) — small, isolated
3. Item 2 configuration (`API_BASE_URL`) then the remaining wiring
4. Items 5 and 6 (ringtone, wallpaper) — device-verifiable
5. Item 3 (admin fields + dialog)
6. Item 4 (share deeplink) — highest risk, needs the referral regression test
7. Item 8 (policies) last, because the text must describe everything above

## Blocking questions for the owner

1. **API_BASE_URL**: add `API_BASE_URL=https://admin.soulfulbhakti.com` to the release
   environment (GitHub `DOTENV_RELEASE` today, Appcircle env vars later). Without it, item 2
   cannot upload anything.
2. **Policies**: confirm the legal entity name, contact email and data-retention period to
   publish; everything else I can draft from the code.
3. **Item 9**: one screenshot of the player as it looks now, so I fix what is actually
   unequal rather than guessing.
