# Signed-up users → Logins (Web / Play) column

The admin **Signed-up users** table now has a **Logins (Web / Play)** column
between **Signed up** and **Last sign-in**.

Each row shows, from the same Clerk account that supplies the tab:

- **Total login sessions** (`3 logins`, or a truthful `0 logins`)
- **Platform split:** `Web N · Play N` (plus `Unknown N` only when a session has
  no client evidence)
- **Every login time**, newest first, as a scrollable list inside the cell:
  e.g. `02 Jan 2027, 15:45:30` with **Play** / **Web** on the right.
  Times are the Clerk session `createdAt` (the login/session start), displayed in
  the admin browser's local timezone to the second. Hovering a login line shows
  its browser/status/last-active detail.
- If the Clerk session list cannot be read for one user, the cell shows **—**
  with an explanatory title — never a false zero.
- If more than the safe cap is returned, the cell says `(showing N)` and
  `Counts are from loaded sessions` instead of pretending the partial list is
  complete.

The panel description and CSV export carry the same explanation/fields.

## Where the data comes from (source of truth)

Clerk Backend API session list:
`clerkClient.sessions.getSessionList({ userId, limit, offset })`
(official docs: <https://clerk.com/docs/reference/backend/sessions/get-session-list>;
`limit` must be > 0 and < 501, defaults to 10; the response is a
`PaginatedResourceResponse` with `data` and `totalCount`, newest first). Each
session's `createdAt`, `lastActiveAt`, `status`, `latestActivity.browserName`, and
`latestActivity.deviceType` are read. No custom login-event table, no migration,
no Android app change and no guessed data.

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
| `server/user_sessions.mjs` | New pure module: `classifyClerkSession`, `summarizeClerkSessions`, `fetchClerkSessionSummary` (limit 100 per page, pagination by offset up to 20 pages = 2000 sessions, honest `total`/`fetched`/`truncated`, newest-first ISO times, Web/Play/Unknown counts). |
| `server/app.js` | `loadClerkSessionSummaries` fetches/caches (60 s) all session pages for the requested users; `loadUserEnrichment(ids, { withLogins })` reuses the same summaries for the Store evidence rule; `GET /api/admin/users` accepts `logins=1` and returns each row's `logins` summary (or `null` when not requested/unavailable). Existing unauthenticated/API-contract behavior is unchanged. |
| `server/admin.html` | Requests `logins=1`; adds the **Logins (Web / Play)** column between Signed up and Last sign-in; renders totals/platform split/all local login times with safe `escAttr` attributes; adds login fields to the CSV; updates the panel explanation and Store tooltip (OkHttp). |
| `server/test/user-sessions.test.mjs` | 11 unit tests for classification, ordering, counts, truncation, malformed data and pagination/error behavior. |
| `server/test/admin-users-logins.e2e.cjs` | 9 real-browser checks against the actual `admin.html` + mocked API: column position, totals/split, times to the second, newest-first, zero vs unavailable, `logins=1` request, CSV fields. |
| `server/test/user-logins-test-register.mjs`, `user-logins-test-hooks.mjs`, `clerk-stub.mjs`, `admin-users-logins-api.test.mjs` | 12 HTTP integration checks booting the real server with Supabase/Clerk stubs: 105 sessions paginate across two limit-100 pages, 60 Web / 45 Play split, newest-first, truthful zero, unavailable = null, no IP/city/country leak, lighter response without `logins=1`, and 60 s cache. |

## Verification

- `node --test server/test/user-sessions.test.mjs` — 11 passed.
- `node test/user-logins-test-register.mjs test/admin-users-logins-api.test.mjs` —
  12 passed (server booted against Supabase/Clerk stubs).
- `node test/admin-users-logins.e2e.cjs` — 9 passed (real admin page in headless
  Edge, API mocked).
- `node test/admin-static-verify.cjs` — all inline script blocks parse; no new
  duplicate ids.
- `node test/admin-filters.test.cjs` — 25 passed.
- `node --test server/test/user-store.test.mjs` — existing Store-rule tests pass.
- `node --check server/app.js` and `node --check server/user_sessions.mjs` — OK.
- No production data, Supabase schema, Clerk settings, API auth or Android app
  files were changed by this feature.
