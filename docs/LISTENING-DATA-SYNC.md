# Listening data: what is built, and how the rest is wired

Status: **phases 1 and 2 complete and verified; phase 3 foundations complete; wiring and
phase 4 outstanding.** This file exists so the remaining work resumes from a known
point instead of from memory.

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
| Consent table + fail-closed helpers | `server/migrations/058_user_consent.sql` | **to apply** |
| Consented API (`/api/me/*`, 10 routes) | `server/user_data_routes.mjs`, registered in `app.js` | **10/10** e2e: all refuse anonymous callers |
| Durable play queue (`PlayEvent`, `PlayQueue`) | `lib/services/sync/play_queue.dart` | **11/11** tests |
| API client (consent, plays, counts, likes, playlists, preferences, stats) | `lib/services/sync/user_data_api.dart` | analyzer clean |

Both app files are **not wired**; application behaviour is unchanged.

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

### B. Likes write-through

`LocalTrackHeartButton` already writes Drift; add `UserDataApi.setLike` beside it,
fire-and-forget. Local remains the source of truth for the UI.

### C. Card line (global plays)

- `TrackCard` gains `final int? plays;` and renders a small line under the title only
  when non-null (no network → no line, no layout shift).
- `HomeTrackCard` passes it through; one batched `playCounts(ids)` per screen, cached
  in a provider keyed by the visible ids. 5 minute TTL is enough; counts are not live.
- Format: `< 1000` as-is, otherwise `1.2K` / `3.4M`.

### D. My Bhakti aggregates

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
