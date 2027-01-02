# Signed-up users → Login sessions (Web / Play) column

The admin **Signed-up users** table has a **Login sessions (Web / Play)** column
between **Signed up** and **Last sign-in**.

Each row shows, from the same Clerk account that supplies the tab:

- **Retained login sessions** (`3 retained sessions`, or `0 retained sessions`)
- **Platform split of retained sessions:** `Web N · Play N` (plus `Unknown N`
  only when a session has no client evidence)
- **Every retained login time**, newest first, as a scrollable list inside the
  cell: e.g. `02 Jan 2027, 15:45:30` with **Play** / **Web** on the right.
  Times are the Clerk session `createdAt` (the login/session start), displayed in
  the admin browser's local timezone to the second. Hovering a login line shows
  its browser/status/last-active detail.
- If the Clerk session list cannot be read for one user, the cell shows **—**
  with an explanatory title — never a false zero.
- If more than the safe cap is returned, the cell says `(showing N)` and
  `Counts are from loaded sessions` instead of pretending the partial list is
  complete.

**Critically, Clerk does not keep every session forever.** The official
`getSessionList` specification says:

> "This endpoint does not return all sessions that have ever existed. Old and
> inactive sessions are periodically cleaned up and will not be included in the
> results."

Therefore a user can be a Clerk account, have signed up, and even have a
**Last sign-in** date from Clerk's user record, while `getSessionList` returns
zero sessions. That is exactly why the earlier "0 logins" wording was wrong: it
counted only retained sessions and implied no lifetime logins. The column now
shows **No retained sessions** / **Clerk cleaned up old/inactive sessions** /
**Last sign-in on record: <date>** / **Older login times/platforms are not
recoverable** in that case, and never prints `Web 0 · Play 0` for it. Only when
Clerk has no Last sign-in either does it show `0 retained sessions`.

Clerk accounts themselves are created by sign-up (Google sign-in on web or
Android), by Clerk Dashboard/Backend API, or by import; the admin tab reads the
Clerk user list. The Last sign-in field is Clerk's `User.lastSignInAt`; it is not
derived from the retained session list. Retained session counts/times are the
only login history available without an additional local event log; history
already cleaned by Clerk cannot be reconstructed.

The panel description and CSV export carry the same explanation/fields. CSV
columns are `login_retained_total`, `login_retained_web`,
`login_retained_play`, `login_retained_unknown`, `login_retained_truncated`,
`login_retained_sessions`, and `login_note`.

## Where the data comes from (source of truth)

Clerk Backend API session list:
`clerkClient.sessions.getSessionList({ userId, limit, offset })`
(official docs: <https://clerk.com/docs/reference/backend/sessions/get-session-list>;
official BAPI spec: <https://clerk.com/docs/reference/spec/bapi/2026-11-18.json>;
`limit` must be > 0 and < 501, defaults to 10; the response is a
`PaginatedResourceResponse` with `data` and `totalCount`, newest first). Each
session's `createdAt`, `lastActiveAt`, `status`, `latestActivity.browserName`, and
`latestActivity.deviceType` are read. No custom login-event table, no migration,
no Android app change and no guessed data. The API summary carries
`retained_only: true` so callers can never mistake its counts for lifetime
logins.

Platform classification (the same measured evidence used by the admin Store
column and `server/app.js` commit 9b3330e6):

- `latestActivity.browserName` is `OkHttp` → **Play** (the Android app's native
  Clerk SDK signs in over OkHttp).
- Any other browser name (Chrome, Safari, Firefox, Edge, …) → **Web**.
- No browser name/activity → **Unknown** (counted separately; no invention).

No IP address, city, country, session token or other sensitive client data is
included in the API payload or UI. This remains an admin-only read
(`requireAdmin`), and the login column only loads when the page explicitly asks
for `logins=1`.

## Implementation

| File | Change |
| --- | --- |
| `server/user_sessions.mjs` | New pure module: `classifyClerkSession`, `summarizeClerkSessions` (returns `retained_only: true`), `fetchClerkSessionSummary` (limit 100 per page, pagination by offset up to 20 pages = 2000 retained sessions, honest `total`/`fetched`/`truncated`, newest-first ISO times, Web/Play/Unknown counts). |
| `server/app.js` | `loadClerkSessionSummaries` fetches/caches (60 s) all retained session pages for the requested users; `loadUserEnrichment(ids, { withLogins })` reuses the same summaries for the Store evidence rule; `GET /api/admin/users` accepts `logins=1` and returns each row's `logins` summary (or `null` when not requested/unavailable). Existing unauthenticated/API-contract behavior is unchanged. |
| `server/admin.html` | Requests `logins=1`; adds the **Login sessions (Web / Play)** column between Signed up and Last sign-in; renders retained counts/platform split/times; distinguishes "No retained sessions" (Last sign-in exists) from true zero and unavailable; adds retained-login fields + `login_note` to CSV; updates the panel explanation and Store tooltip (OkHttp). |
| `server/test/user-sessions.test.mjs` | 11 unit tests for classification, ordering, counts, truncation, malformed data, `retained_only`, and pagination/error behavior. |
| `server/test/admin-users-logins.e2e.cjs` | 10 real-browser checks against the actual `admin.html` + mocked API: column position, retained count/split, times to the second, newest-first, differentiated never-signed-in vs cleaned-up sessions vs unavailable, `logins=1` request, CSV fields. |
| `server/test/user-logins-test-register.mjs`, `user-logins-test-hooks.mjs`, `clerk-stub.mjs`, `admin-users-logins-api.test.mjs` | 12 HTTP integration checks booting the real server with Supabase/Clerk stubs: 105 sessions paginate across two limit-100 pages, 60 Web / 45 Play split, newest-first, truthful zero, unavailable = null, no IP/city/country leak, lighter response without `logins=1`, and 60 s cache. |

## Verification

- `node --test server/test/user-sessions.test.mjs` — 11 passed.
- `node test/user-logins-test-register.mjs test/admin-users-logins-api.test.mjs` —
  12 passed (server booted against Supabase/Clerk stubs).
- `node test/admin-users-logins.e2e.cjs` — 10 passed (real admin page in headless
  Edge, API mocked).
- `node test/admin-static-verify.cjs` — all inline script blocks parse; no new
  duplicate ids.
- `node test/admin-filters.test.cjs` — 25 passed.
- `node --test server/test/user-store.test.mjs` — existing Store-rule tests pass.
- `node --check server/app.js` and `node --check server/user_sessions.mjs` — OK.
- No production data, Supabase schema, Clerk settings, API auth or Android app
  files were changed by this feature.
