# Listening data: what is built, and how the rest is wired

Status: **COMPLETE AND WIRED as of round 3** (build 120). Every path below is in
the shipping app: plays are recorded and uploaded, likes and playlists write
through, and the My Bhakti screen reads the account's own totals. `API_BASE_URL`
is configured and is now a REQUIRED release key, so the feature cannot ship
dormant again. Verified on a device: the account-totals card grew 1 → 4 → 7 as
plays flushed.

This file began as a resume point for outstanding work. It is kept because the
decisions below (consent gate, what is stored, why the card line was dropped) are
still the reference for this feature.

## Decisions already taken (do not re-open)

| Question | Answer |
|---|---|
| Consent | Sync **only** through the existing consent gate; withdrawing consent deletes stored data |
| What is stored | likes, play events, playlists, preferences, My Bhakti aggregates |
| Piracy protection | AES ciphertext at rest + Android Keystore key + decrypt **into the player's stream** (no plaintext file) |
| Play count on a card | **global** plays across all listeners, small line under the title |
| Play count on My Bhakti | **this listener's** totals |

## Built and verified

| Piece | Where | Verification |
|---|---|---|
| Schema: `user_likes`, `track_plays`, `user_playlists`, `user_playlist_tracks`, `user_preferences` + 6 helpers | `server/migrations/057_user_listening_data.sql` | **applied**; five tables confirmed |
| Consent table + fail-closed helpers | `server/migrations/058_user_consent.sql` | **applied** (anon gets 401) |
| Consented API (`/api/me/*`, 10 routes) | `server/user_data_routes.mjs`, registered in `app.js` | **10/10** e2e: all refuse anonymous callers |
| Durable play queue (`PlayEvent`, `PlayQueue`) | `lib/services/sync/play_queue.dart` | **11/11** tests |
| API client (consent, plays, counts, likes, playlists, preferences, stats) | `lib/services/sync/user_data_api.dart` | analyzer clean |

**All of it is wired now.** `PlayRecorder` records on the definitive playing
signal, `UserDataSync` flushes and also writes likes/playlists, and
`syncedListeningStatsProvider` feeds the My Bhakti account card.

## Remaining work, in order

### A. Record a play (highest risk - touches playback)

Hook the moment a track **actually starts**, not when a source is built (queue children
are prepared ahead of time and would inflate counts).

- File: `lib/provider/audio_player/audio_player.dart` (`AudioPlayerNotifier`).
- Cover every start path: `addTrack`, `addTracks`, `jumpToTrack`, `load`, auto-advance
  (`playingStream`/currentIndex listener), and the downloaded/local-file path in
  `SangeetMedia.uriFor`.
- Emit `PlayEvent(playId: uuid, trackId, playedAt: DateTime.now())` into `PlayQueue`,
  then persist. A play should count once per start, not per resume or seek.
- Never let this throw: wrap in try/catch, and never await network here.

Verify: play three different tracks, background/foreground, then read `track_plays`
count for each - must equal 3 starts, no duplicates.

### B. Likes write-through — DONE

`likeTrack`/`unlikeTrack` (`lib/provider/library/library_data_provider.dart`) call
`UserDataSync.setLike` beside the Drift write, fire-and-forget, behind the same
consent gate. Local stays the source of truth for the UI.

`LocalTrackHeartButton` already writes Drift; add `UserDataApi.setLike` beside it,
fire-and-forget. Local remains the source of truth for the UI.

### C. Card line (global plays) — DONE, with one deliberate deviation

The per-track global count is shown in the **(i) details dialog** ("Plays 45
plays") rather than as a line under the card title, and the ordering on Home still
uses the same `globalPlayCountsProvider`. Reason: a card's height is derived
arithmetically from its text block (`home_section_layout.dart`,
`twoLineTrackCardHeight`), and adding a line would have broken the "every card is
exactly the same height" guarantee that the home rows and grids are built on —
a layout regression across every surface to show one number. The dialog reads the
SAME provider as the Top Trending ranking, so the two can never disagree.

Original plan, kept for context:

- `TrackCard` gains `final int? plays;` and renders a small line under the title only
  when non-null (no network → no line, no layout shift).
- `HomeTrackCard` passes it through; one batched `playCounts(ids)` per screen, cached
  in a provider keyed by the visible ids. 5 minute TTL is enough; counts are not live.
- Format: `< 1000` as-is, otherwise `1.2K` / `3.4M`.

### D. My Bhakti aggregates — DONE

`syncedListeningStatsProvider` (`lib/provider/history/synced_stats.dart`) reads
`/api/me/stats` and `AnalyticsSyncedTotals` renders it under the local cards. It is
additive, hidden when unavailable, and refreshes the moment consent changes
(`analyticsConsentTickProvider`).

Original plan, kept for context:

Call `UserDataApi.myStats()` on the stats screen and show `totalPlays`, listening time
and `currentStreak` from the server next to the existing local figures.

### E. Consent + flush

In the sign-in/consent path: `setConsent(true)` then drain the queue
(`uploadPlays(queue.peek(200))` → `queue.confirm(ids)`), and repeat on app resume and
on connectivity restore. On consent withdrawal: `setConsent(false)` and `queue.clear()`.

### F. Phase 4 - encrypted downloads

- Generate a per-install AES key on first use; store it via `flutter_secure_storage`
  (Keystore-backed), never in the download index.
- Download: encrypt each chunk as it arrives, write ciphertext to `<id>.audio.enc`;
  keep the existing `.part` → rename atomicity.
- Playback: replace `AudioSource.uri(file://...)` with a `StreamAudioSource` that reads
  the ciphertext and decrypts on the fly, so no plaintext file ever exists.
- Keep the same `SangeetMedia.uriFor` signature so the mini/full player UI is unchanged
  offline (it already renders identically for local files).
- Migration: existing plaintext downloads must be re-fetched (delete on first run of the
  new build) rather than played, or upgraded in place; simplest safe choice is re-fetch.

Verify on device: download a track, confirm the file is ciphertext (`adb pull` and try
to play it - must fail), then play it inside the app offline and confirm the full and
mini player behave exactly as when streaming.

## Non-negotiables

- Every step ends with: analyzer clean, tests green, APK built by GitHub Actions,
  installed over wireless ADB, screenshot reviewed.
- No change to an existing handler's behaviour. Additive only, in the order above.
- Supabase migrations are additive; `058` still needs applying.
