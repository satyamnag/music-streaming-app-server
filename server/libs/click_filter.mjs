/**
 * Deciding whether a short-link hit is a person.
 *
 * Every fetch of /go/<slug> used to be stored as a "click", so link-preview
 * crawlers, Facebook's unfurler and scheduled scrapers inflated the dashboard:
 * 1,121 recorded clicks produced one real sign-up, and the hourly histogram
 * showed a flat 24-hour spread plus twin bursts at exactly 03:00 on consecutive
 * days - machines, not an audience.
 *
 * Kept as its own dependency-free module so the rules can be tested directly,
 * without standing up the Express app or a database.
 *
 * NOTHING here can block a redirect. The caller always sends the visitor on and
 * only asks whether to record; that order matters, because a false negative here
 * would silently stop counting real people, and an exception would break every
 * short link in production.
 */

const CRAWLER_UA = new RegExp([
  'bot', 'crawler', 'spider', 'preview', 'facebookexternalhit', 'embedly',
  'curl', 'wget', 'python', 'httpclient', 'headless', 'phantom', 'scrapy',
  'node-fetch', 'axios', 'okhttp', 'java/',
].join('|'), 'i')

/** Repeat hits from one source inside this window are collapsed into one. */
export const CLICK_WINDOW_MS = 60000

const recentClickKeys = new Map()

/** First hop of X-Forwarded-For, valid because `trust proxy` is set. */
export function clickClientIp(req) {
  const forwarded = String((req.headers && req.headers['x-forwarded-for']) || '').split(',')[0].trim()
  return forwarded || (req.socket && req.socket.remoteAddress) || ''
}

/**
 * True when the request looks like a person following the link.
 *
 * Browsers state `Sec-Fetch-Mode: navigate` outright, while preview fetchers and
 * scrapers almost never send it. When it is absent (older browsers) an HTML
 * Accept is required, because curl, Python and most bots send a bare wildcard.
 *
 * Deliberately does NOT match "whatsapp"/"telegram": a devotee tapping a shared
 * link opens an in-app browser whose user agent can carry that token, and
 * dropping those would lose the most common genuine share.
 */
export function looksLikeHumanNavigation(req) {
  const headers = (req && req.headers) || {}
  const userAgent = String(headers['user-agent'] || '')
  if (!userAgent || CRAWLER_UA.test(userAgent)) return false
  // Chrome's speculative prefetch is not a tap.
  if (String(headers['sec-purpose'] || '').toLowerCase().includes('prefetch')) return false
  const mode = String(headers['sec-fetch-mode'] || '').toLowerCase()
  if (mode) return mode === 'navigate'
  return /text\/html/i.test(String(headers.accept || ''))
}

/** Human navigation AND not the same source hitting one channel twice a minute. */
export function shouldCountClick(req, channel) {
  if (!looksLikeHumanNavigation(req)) return false
  const ip = clickClientIp(req)
  if (!ip) return true
  const key = channel + '|' + ip
  const now = Date.now()
  const last = recentClickKeys.get(key)
  if (last !== undefined && now - last < CLICK_WINDOW_MS) return false
  recentClickKeys.set(key, now)
  if (recentClickKeys.size > 10000) {
    for (const [entry, at] of recentClickKeys) {
      if (now - at > CLICK_WINDOW_MS) recentClickKeys.delete(entry)
    }
  }
  return true
}

/** Test hook: forget the per-IP window. */
export function resetClickWindows() {
  recentClickKeys.clear()
}
