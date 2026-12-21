// ============================================================================
//  contactIngest.mjs - the trust boundary for website contact submissions.
//
//  WHY THIS FILE EXISTS
//    A contact form on the public website writes into the CRM. Anything that
//    reaches that write is untrusted input from the internet, so this module
//    does the checking BEFORE a single CRM field is built:
//
//      1. validateContactPayload - shape, lengths, and an ALLOWLIST of fields.
//         Anything not named here is not read, not stored and not forwarded.
//      2. verifyTurnstileToken - Cloudflare's own proof that a human solved the
//         challenge. The token is SINGLE USE, so exactly ONE place may verify
//         it, and that place is here (the admin service), not the website.
//
//  WHY THE ADMIN SERVICE IS THE ONE THAT VERIFIES
//    The website forwards the raw token to this service. The website must NOT
//    verify it first: a Turnstile token is redeemed once, and a second
//    verification of the same token fails with "timeout-or-duplicate".
//    Verifying here also means the CRM write and the human check happen in the
//    same trust zone, with one credential (the site's Turnstile secret) rather
//    than two.
//
//  NO SECRET IS EVER LOGGED. Only names, lengths and short error codes.
// ============================================================================

// The topics the form offers. A closed list, so the value that reaches the CRM
// is always one the business recognises - and so a crafted payload cannot
// invent its own category.
export const CONTACT_TOPICS = [
  'general',
  'song_request',
  'privacy_request',
  'music_licensing',
  'technical_issue',
  'other',
]

// Field limits. The message is the only free-text field; everything else is a
// short label.
const LIMITS = {
  name: 120,
  email: 254,
  phone: 40,
  company: 120,
  topic: 40,
  message: 4000,
  pageUrl: 300,
}

// The ONLY fields this endpoint reads. A field that is not in this list is
// ignored even if the payload contains it.
const ALLOWED_FIELDS = ['name', 'email', 'phone', 'company', 'topic', 'message', 'pageUrl']

/** Strip control characters and collapse whitespace. */
function clean(value) {
  if (value === null || value === undefined) return ''
  return String(value)
    .replace(/[\u0000-\u001F\u007F]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
}

/** Keep line breaks in a message, but drop other control characters. */
function cleanMultiline(value) {
  if (value === null || value === undefined) return ''
  return String(value)
    .replace(/\r\n/g, '\n')
    .replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '')
    .trim()
}

/** A deliberately simple shape check - not a full RFC 5322 parser. */
function looksLikeEmail(value) {
  if (!value || value.length > LIMITS.email) return false
  if (/\s/.test(value)) return false
  const at = value.indexOf('@')
  if (at <= 0 || at !== value.lastIndexOf('@')) return false
  const domain = value.slice(at + 1)
  if (!domain || domain.length < 3) return false
  if (!domain.includes('.')) return false
  if (domain.startsWith('.') || domain.endsWith('.')) return false
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value)
}

/**
 * Validate an incoming contact submission.
 *
 * @param {object} payload the raw request body
 * @returns {{ok: boolean, contact?: object, error?: string, field?: string}}
 */
export function validateContactPayload(payload) {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    return { ok: false, error: 'Invalid request body.' }
  }

  // Only the allowlisted keys are read. Everything else in the body is ignored.
  const source = {}
  for (const key of ALLOWED_FIELDS) {
    if (Object.prototype.hasOwnProperty.call(payload, key)) source[key] = payload[key]
  }

  const name = clean(source.name)
  const email = clean(source.email)
  const phone = clean(source.phone)
  const company = clean(source.company)
  const topic = clean(source.topic).toLowerCase()
  const message = cleanMultiline(source.message)
  const pageUrl = clean(source.pageUrl)

  if (!name) return { ok: false, field: 'name', error: 'Please tell us your name.' }
  if (name.length > LIMITS.name) return { ok: false, field: 'name', error: 'That name is too long.' }

  if (!email) return { ok: false, field: 'email', error: 'Please enter your email address.' }
  if (!looksLikeEmail(email)) return { ok: false, field: 'email', error: 'That email address does not look right.' }
  if (email.length > LIMITS.email) return { ok: false, field: 'email', error: 'That email address is too long.' }

  if (!message) return { ok: false, field: 'message', error: 'Please write your message.' }
  if (message.length > LIMITS.message) {
    return { ok: false, field: 'message', error: `Please keep your message under ${LIMITS.message} characters.` }
  }

  if (phone && phone.length > LIMITS.phone) {
    return { ok: false, field: 'phone', error: 'That phone number is too long.' }
  }
  if (company && company.length > LIMITS.company) {
    return { ok: false, field: 'company', error: 'That company name is too long.' }
  }
  if (pageUrl && pageUrl.length > LIMITS.pageUrl) {
    return { ok: false, field: 'pageUrl', error: 'That page address is too long.' }
  }

  // An unknown topic is not an error: it is recorded as "other" rather than
  // rejected, so a form that gains a topic before the server knows about it
  // still works.
  const safeTopic = CONTACT_TOPICS.includes(topic) ? topic : 'other'

  // A page address is only useful if it is an absolute http(s) URL on our own
  // site. Anything else is dropped rather than forwarded.
  let safePageUrl = ''
  if (pageUrl) {
    try {
      const parsed = new URL(pageUrl)
      if ((parsed.protocol === 'https:' || parsed.protocol === 'http:') && parsed.hostname.endsWith('soulfulbhakti.com')) {
        safePageUrl = parsed.toString().slice(0, LIMITS.pageUrl)
      }
    } catch {
      safePageUrl = ''
    }
  }

  return {
    ok: true,
    contact: {
      name,
      email,
      phone,
      company,
      topic: safeTopic,
      message,
      pageUrl: safePageUrl,
    },
  }
}

/**
 * Verify a Turnstile token with Cloudflare's Siteverify API.
 *
 * Follows the documented request: POST form-encoded to
 * https://challenges.cloudflare.com/turnstile/v0/siteverify with `secret` and
 * `response`. `remoteip` is optional and is only sent when a real visitor IP
 * is known. `idempotency_key` makes a RETRY of the same validation safe,
 * which the docs call out explicitly.
 *
 * @returns {Promise<{ok: boolean, hostname?: string, action?: string, errorCodes?: string[]}>}
 */
export async function verifyTurnstileToken({
  token,
  secret,
  remoteIp,
  idempotencyKey,
  fetchImpl,
  timeoutMs = 8000,
} = {}) {
  const doFetch = fetchImpl || globalThis.fetch
  const clean = String(token || '').trim()
  if (!clean) return { ok: false, errorCodes: ['missing-token'] }
  if (!secret) return { ok: false, errorCodes: ['missing-secret'] }
  // Turnstile tokens are at most 2048 characters.
  if (clean.length > 2048) return { ok: false, errorCodes: ['invalid-token'] }

  const body = new URLSearchParams({ secret: String(secret), response: clean })
  if (remoteIp) body.append('remoteip', String(remoteIp).slice(0, 64))
  if (idempotencyKey) body.append('idempotency_key', String(idempotencyKey).slice(0, 64))

  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), timeoutMs)
  try {
    const res = await doFetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: body.toString(),
      signal: controller.signal,
    })
    const data = await res.json().catch(() => null)
    if (!res.ok) {
      // Cloudflare answers a non-2xx for a rejected request (for example a
      // secret that does not match the widget). That is a refusal, not an
      // outage, and the two are reported differently so the cause is
      // diagnosable from the log alone.
      const codes = data && Array.isArray(data['error-codes']) ? data['error-codes'] : []
      return { ok: false, errorCodes: codes.length ? codes : ['siteverify-rejected'] }
    }
    if (!data) return { ok: false, errorCodes: ['siteverify-unreachable'] }
    if (!data.success) {
      const codes = Array.isArray(data['error-codes']) ? data['error-codes'] : []
      return { ok: false, errorCodes: codes }
    }
    return { ok: true, hostname: data.hostname, action: data.action }
  } catch (err) {
    return { ok: false, errorCodes: [err && err.name === 'AbortError' ? 'timeout' : 'network-error'] }
  } finally {
    clearTimeout(timer)
  }
}

/**
 * The hostnames a Turnstile token may come from.
 *
 * The token's hostname is the page the widget was solved on. A site key that
 * is allowed on several domains would otherwise let a token minted elsewhere
 * through, so the allowlist is enforced here.
 */
export function isAllowedTurnstileHostname(hostname, allowed) {
  const host = String(hostname || '').toLowerCase().trim()
  if (!host) return false
  const list = (Array.isArray(allowed) ? allowed : [])
    .map((h) => String(h).toLowerCase().trim())
    .filter(Boolean)
  if (!list.length) return false
  return list.some((entry) => host === entry || host.endsWith(`.${entry}`))
}

export { LIMITS as CONTACT_FIELD_LIMITS, ALLOWED_FIELDS as CONTACT_ALLOWED_FIELDS }
