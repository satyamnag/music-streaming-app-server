// Pure helpers for the Signed-up users login-history column.
//
// Source of truth: the Clerk Backend API session list
// (clerkClient.sessions.getSessionList({ userId, limit, offset })), whose
// Session objects carry createdAt / lastActiveAt / status / latestActivity
// (browserName, browserVersion, deviceType, isMobile). No extra tracking table
// is needed and no login data is invented.
//
// IMPORTANT LIMITATION (official Clerk getSessionList spec): the endpoint
// "does not return all sessions that have ever existed. Old and inactive
// sessions are periodically cleaned up and will not be included in the
// results." Therefore every count/time here is RETAINED sessions only; a user
// with a Clerk lastSignInAt can legitimately have zero retained sessions. The
// UI must label that state honestly instead of claiming zero lifetime logins.
//
// Platform evidence (measured and documented in server/app.js, commit
// 9b3330e6): the Android app's native Clerk SDK signs in over OkHttp, so
// latestActivity.browserName === "OkHttp" is Play; a browser name (Chrome,
// Safari, Firefox, ...) is Web. A session with no browserName cannot be
// honestly attributed to either surface and is counted as Unknown rather than
// guessed. No IP address, city or country is included in the admin summary.

export const LOGIN_PLATFORM = {
  WEB: 'web',
  PLAY: 'play',
  UNKNOWN: 'unknown',
}

const cleanText = (value) => {
  const text = value == null ? '' : String(value).trim()
  return text || null
}

const isoOrNull = (value) => {
  if (value == null) return null
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? null : date.toISOString()
}

/** Platform evidence for one Clerk session. */
export const classifyClerkSession = (session) => {
  const activity = session && typeof session === 'object' ? session.latestActivity : null
  const browser = String(activity && activity.browserName ? activity.browserName : '').trim().toLowerCase()
  if (browser === 'okhttp') return LOGIN_PLATFORM.PLAY
  if (browser) return LOGIN_PLATFORM.WEB
  return LOGIN_PLATFORM.UNKNOWN
}

/**
 * Summarize a fetched batch of Clerk sessions for the admin UI.
 *
 * - `total` is the full Clerk session count when totalCount is known, else the
 *   number fetched; `fetched` is the number represented in `sessions`.
 * - `truncated` is true only when the caller had to stop before Clerk's total
 *   (or before an unknown remainder), so the UI can label partial data.
 * - `sessions` is newest-first by Clerk `createdAt`, with platform evidence and
 *   the minimum fields the admin table/CSV needs.
 */
export const summarizeClerkSessions = (sessions, options = {}) => {
  const list = Array.isArray(sessions) ? sessions : []
  const items = list.map((session) => {
    const row = session && typeof session === 'object' ? session : {}
    const activity = row.latestActivity && typeof row.latestActivity === 'object' ? row.latestActivity : null
    return {
      at: isoOrNull(row.createdAt),
      last_active_at: isoOrNull(row.lastActiveAt),
      status: cleanText(row.status),
      platform: classifyClerkSession(row),
      browser: cleanText(activity && activity.browserName),
      device_type: cleanText(activity && activity.deviceType),
    }
  })
  items.sort((a, b) => {
    const aMs = a.at ? Date.parse(a.at) : 0
    const bMs = b.at ? Date.parse(b.at) : 0
    return bMs - aMs
  })

  const count = (platform) => items.filter((item) => item.platform === platform).length
  const fetched = items.length
  const suppliedTotal = Number(options.totalCount)
  const knownTotal = Number.isFinite(suppliedTotal) && suppliedTotal >= fetched ? Math.floor(suppliedTotal) : fetched

  return {
    retained_only: true,
    total: knownTotal,
    fetched,
    total_count: knownTotal,
    truncated: Boolean(options.truncated),
    web: count(LOGIN_PLATFORM.WEB),
    play: count(LOGIN_PLATFORM.PLAY),
    unknown: count(LOGIN_PLATFORM.UNKNOWN),
    sessions: items,
  }
}

/**
 * Fetch every page of Clerk sessions for one user and return the summary.
 *
 * `listSessions` is injected (in production:
 * `(params) => clerkClient.sessions.getSessionList(params)`) so pagination and
 * truncation are unit-testable without Clerk. Supports the Backend API's
 * `{ data, totalCount }` paginated shape and the older bare-array shape.
 * `pageSize` is capped by Clerk's server-side maximum; 100 is the documented
 * maximum/page. We stop only when Clerk has no more rows, the known total is
 * reached, or `maxPages` (default 20 = 2000 sessions) is hit; hitting the cap
 * marks the result truncated instead of pretending it is complete. Errors
 * propagate to the caller so a failed read can be rendered as "unavailable"
 * rather than as zero logins.
 */
export const fetchClerkSessionSummary = async (listSessions, userId, options = {}) => {
  const pageSize = Number.isInteger(options.pageSize) && options.pageSize > 0 ? options.pageSize : 100
  const maxPages = Number.isInteger(options.maxPages) && options.maxPages > 0 ? options.maxPages : 20
  const all = []
  let offset = 0
  let totalCount = null
  let page = 0
  let more = true

  while (more && page < maxPages) {
    const raw = await listSessions({ userId, limit: pageSize, offset })
    const batch = Array.isArray(raw) ? raw : raw && Array.isArray(raw.data) ? raw.data : []
    if (!Array.isArray(raw) && raw && raw.totalCount != null) {
      const parsed = Number(raw.totalCount)
      if (Number.isFinite(parsed)) totalCount = parsed
    }
    all.push(...batch)
    offset += batch.length
    page += 1
    if (batch.length < pageSize) more = false
    else if (totalCount != null && all.length >= totalCount) more = false
  }

  return summarizeClerkSessions(all, { totalCount, truncated: more })
}
