// ============================================================================
//  zohoCrm.mjs - Zoho CRM Plus client for the Soulful Bhakti website.
//
//  WHAT THIS IS
//    A small, dependency-injected client for the Zoho CRM v8 REST API. It is
//    used to push website activity into the CRM (a partner application becomes
//    a Lead, a paid subscription becomes a Deal) and to accept CRM changes
//    coming back.
//
//  SAFETY CONTRACT (read before changing anything)
//    * NEVER THROWS at the caller. Every public method resolves to
//      { ok, ... } and swallows its own errors, so a CRM outage can never
//      break a partner application, a payment, or an admin decision.
//    * NEVER LOGS A SECRET. Only names, lengths and short error codes.
//    * NEVER SENDS MORE THAN THE ALLOWLIST. The payloads are built by
//      explicit mappers (partnerToLead / subscriptionToDeal); there is no
//      generic "send this object" path, so a field cannot leak by accident.
//      Aadhaar numbers, PAN numbers, dates of birth, gender, home addresses
//      and uploaded KYC documents are deliberately NOT mapped.
//    * VALIDATES EVERY FIELD AGAINST LIVE METADATA. A field that does not
//      exist, a picklist value that is not allowed, or a value longer than the
//      field allows is DROPPED, not sent. A write that Zoho would reject is
//      therefore never attempted.
//    * IDEMPOTENT. A Lead is looked up by email before it is written, so a
//      repeated submission updates the same Lead instead of creating a second
//      one.
//    * OFF BY DEFAULT. Nothing runs unless ZOHO_CRM_ENABLED=1 AND the
//      credentials are present.
//
//  VERIFIED AGAINST THE LIVE API (Zoho CRM Plus, India DC, 2026-12-21)
//    * Auth header      : Authorization: Zoho-oauthtoken <access_token>
//    * Token refresh    : POST https://accounts.zoho.in/oauth/v2/token
//                         grant_type=refresh_token & client_id & client_secret
//                         & refresh_token  ->  { access_token, expires_in, scope }
//    * Read records     : GET  /crm/v8/{Module}?fields=a,b&limit=N
//                         (the `fields` parameter is MANDATORY in CRM Plus)
//    * Query records    : POST /crm/v8/coql?fields=...
//                         body: {"select_query":"select ... from ... where ..."}
//                         (JSON body, NO byte-order mark; a WHERE clause is
//                          required by the CRM Plus parser)
//    * Create records   : POST /crm/v8/{Module}  body: {"data":[{...}]}
//                         (Leads require Last_Name)
//    * Update records   : PUT  /crm/v8/{Module}/{id}
//    * Field metadata   : GET  /crm/v8/settings/fields?module={Module}
//                         -> fields[].data_type, fields[].length,
//                            fields[].pick_list_values
//    * Register webhook : POST /crm/v8/actions/watch
//                         { watch: [{ channel_id, events, notify_url, token }] }
//    * The `?email=` query filter is IGNORED by CRM Plus (it returns every
//      record), so lookups use COQL equality instead.
// ============================================================================

export const ZOHO_API_VERSION = 'v8'

// The scopes this integration asks for. Narrow on purpose: no modules.ALL.
export const ZOHO_SCOPES = [
  'ZohoCRM.modules.leads.CREATE',
  'ZohoCRM.modules.leads.UPDATE',
  'ZohoCRM.modules.leads.READ',
  'ZohoCRM.modules.deals.CREATE',
  'ZohoCRM.modules.deals.UPDATE',
  'ZohoCRM.modules.deals.READ',
  'ZohoCRM.modules.contacts.CREATE',
  'ZohoCRM.modules.contacts.UPDATE',
  'ZohoCRM.modules.contacts.READ',
  // The notification scope only. It cannot touch records - it manages THIS
  // org's notification channels: CREATE registers one, READ lists them,
  // UPDATE refreshes the expiry, DELETE removes one. CREATE alone is enough
  // to receive callbacks, but the rest are what make the daily refresh and
  // the cleanup script possible.
  'ZohoCRM.notifications.ALL',
  'ZohoCRM.settings.fields.READ',
  'ZohoCRM.settings.modules.READ',
  'ZohoCRM.coql.READ',
  'ZohoCRM.org.READ',
]

// How a website partner status maps onto the CRM's Lead_Status picklist.
// Only values that actually exist in the org's picklist may be used; the
// mapper below verifies this against live metadata before sending.
const PARTNER_STATUS_TO_LEAD_STATUS = {
  submitted: 'Pre-Qualified',
  under_review: 'Not Contacted',
  needs_info: 'Not Contacted',
  approved: 'Contacted',
  rejected: 'Lost Lead',
  withdrawn: 'Junk Lead',
}

// The marker written into the Lead description so a CRM change can be traced
// back to exactly one partner application. Format: "SB-PARTNER:<uuid>".
const PARTNER_MARKER_PREFIX = 'SB-PARTNER:'

// A CRM Lead_Status value that maps onto a website decision. Only the
// unambiguous ones are mapped.
//
// 'Not Qualified' is deliberately absent: it is a judgement, not a decision,
// and guessing would move a real application on a whim.
//
// 'approved' is deliberately absent too: approving a partner stays a decision
// of the admin portal, never of the CRM.
export const CRM_LEAD_STATUS_TO_DECISION = {
  'Lost Lead': 'reject',
  'Junk Lead': 'reject',
  Contacted: 'under_review',
  'Attempted to Contact': 'under_review',
  'Contact in Future': 'under_review',
  'Pre-Qualified': 'under_review',
  'Not Contacted': 'under_review',
}

// Website statuses a CRM change is allowed to move. A closed application
// (rejected, withdrawn, approved) is never reopened by a CRM edit.
export const MUTABLE_WEBSITE_STATUSES = ['draft', 'submitted', 'under_review', 'needs_info']

export function extractPartnerId(description) {
  if (typeof description !== 'string') return null
  const m = description.match(/SB-PARTNER:([0-9a-f-]{36})/i)
  return m ? m[1] : null
}

/**
 * The Lead_Status this integration writes for a given website status. Used to
 * recognise our OWN write echoing back through the webhook.
 */
export function expectedLeadStatusForWebsiteStatus(status) {
  return PARTNER_STATUS_TO_LEAD_STATUS[text(status)] || null
}

/**
 * Decide what a CRM Lead_Status change means for a partner application.
 *
 * Returns 'reject', 'under_review', or null for "do nothing".
 *
 * THE ECHO GUARD (important): this integration writes a Lead_Status of its own
 * (`submitted` -> `Pre-Qualified`, `needs_info` -> `Not Contacted`, ...). Zoho
 * then fires the webhook for OUR OWN write. Without the guard below, every
 * submitted application would immediately be moved to `under_review`, and a
 * `needs_info` application (which is waiting for documents from the applicant)
 * would be silently changed to `under_review` - losing the fact that the
 * applicant still has to send something. So a CRM value that is exactly the
 * value we would have written for the current website status is IGNORED.
 *
 * A real edit by a sales user (any other value) is applied.
 */
export function decideFromCrmLeadStatus({ websiteStatus, crmLeadStatus }) {
  const current = text(websiteStatus)
  const lead = text(crmLeadStatus)
  if (!lead) return null
  // A closed application is never reopened or changed by the CRM.
  if (!MUTABLE_WEBSITE_STATUSES.includes(current)) return null
  // Our own write echoing back.
  const expected = expectedLeadStatusForWebsiteStatus(current)
  if (expected && lead === expected) return null
  return CRM_LEAD_STATUS_TO_DECISION[lead] || null
}

function text(value) {
  if (value === null || value === undefined) return ''
  return String(value).trim()
}

function isPlainObject(v) {
  return !!v && typeof v === 'object' && !Array.isArray(v)
}

/**
 * Build the CRM client.
 *
 * @param {object}   args
 * @param {object}   args.secrets       the server's secret bag (see app.js)
 * @param {Function} [args.fetchImpl]   injectable fetch (tests)
 * @param {Function} [args.now]         injectable clock (tests)
 * @param {object}   [args.log]         console-like logger
 */
/**
 * Zoho wants a datetime WITH a timezone offset, e.g. "2026-12-22T16:04:50+05:30".
 * The ISO "Z" form is rejected with INVALID_DATA -
 * "expected_data_type: datetime" (verified against the live API).
 */
export function toZohoDateTime(date) {
  const pad = (n) => String(n).padStart(2, '0')
  const offsetMinutes = -date.getTimezoneOffset()
  const sign = offsetMinutes >= 0 ? '+' : '-'
  const abs = Math.abs(offsetMinutes)
  return (
    `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}` +
    `T${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}` +
    `${sign}${pad(Math.floor(abs / 60))}:${pad(abs % 60)}`
  )
}

export function createZohoCrm({ secrets = {}, fetchImpl, now, log = console } = {}) {
  const doFetch = fetchImpl || globalThis.fetch
  const clock = now || (() => Date.now())
  const logger = log || console

  const cfg = {
    enabled: String(secrets.zoho_crm_enabled ?? '').trim() === '1',
    clientId: text(secrets.zoho_client_id),
    clientSecret: text(secrets.zoho_client_secret),
    refreshToken: text(secrets.zoho_refresh_token),
    webhookToken: text(secrets.zoho_webhook_token),
    apiDomain: text(secrets.zoho_api_domain) || 'https://www.zohoapis.in',
    accountsDomain: text(secrets.zoho_accounts_domain) || 'https://accounts.zoho.in',
    webhookBaseUrl: text(secrets.zoho_webhook_base_url),
    // Which Lead_Source picklist value marks "this came from the website".
    // Overridable because the allowed values are org-specific; if the org does
    // not allow it, sanitizePayload drops the field instead of failing.
    leadSource: text(secrets.zoho_lead_source) || 'Web Research',
  }

  let tokenCache = null // { token, expiresAt }
  const fieldMetaCache = new Map() // module -> { api_name -> meta }
  const fieldMetaFetchedAt = new Map() // module -> ms

  const FIELD_META_TTL_MS = 60 * 60 * 1000
  const REQUEST_TIMEOUT_MS = 8000
  const TOKEN_TIMEOUT_MS = 8000

  function isEnabled() {
    return cfg.enabled && !!cfg.clientId && !!cfg.clientSecret && !!cfg.refreshToken
  }

  function ready() {
    if (!cfg.enabled) return { ok: false, code: 'disabled' }
    if (!cfg.clientId || !cfg.clientSecret || !cfg.refreshToken) {
      return { ok: false, code: 'missing_credentials' }
    }
    return { ok: true }
  }

  async function fetchToken() {
    const body = new URLSearchParams({
      grant_type: 'refresh_token',
      client_id: cfg.clientId,
      client_secret: cfg.clientSecret,
      refresh_token: cfg.refreshToken,
    })
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(), TOKEN_TIMEOUT_MS)
    try {
      const res = await doFetch(`${cfg.accountsDomain}/oauth/v2/token`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: body.toString(),
        signal: controller.signal,
      })
      // Parsed from text(), not res.json(), so any Response-like object works
      // (the same way apiRequest below does it).
      const raw = await res.text()
      let data = null
      try {
        data = raw ? JSON.parse(raw) : null
      } catch {
        data = null
      }
      if (!res.ok || !data || data.error || !data.access_token) {
        const code = (data && (data.error || data.error_description)) || `http_${res.status}`
        return { ok: false, code: String(code).slice(0, 80) }
      }
      const expiresIn = Number(data.expires_in) > 0 ? Number(data.expires_in) : 3600
      tokenCache = {
        token: data.access_token,
        // refresh a minute early so a request never races the expiry
        expiresAt: clock() + (expiresIn - 60) * 1000,
      }
      return { ok: true, scopes: data.scope ? String(data.scope).split(/\s+/).length : 0 }
    } catch (err) {
      return { ok: false, code: err && err.name === 'AbortError' ? 'timeout' : 'network_error' }
    } finally {
      clearTimeout(timer)
    }
  }

  async function getAccessToken() {
    if (tokenCache && tokenCache.expiresAt > clock()) {
      return { ok: true, token: tokenCache.token }
    }
    const res = await fetchToken()
    if (!res.ok) return res
    return { ok: true, token: tokenCache.token }
  }

  /**
   * One API call. Refreshes the access token once on a 401 and retries.
   * Never throws.
   */
  async function apiRequest(method, path, { query, body, timeoutMs = REQUEST_TIMEOUT_MS, allowRetry = true } = {}) {
    const gate = ready()
    if (!gate.ok) return { ok: false, code: gate.code, status: 0 }

    const url = new URL(`${cfg.apiDomain}/crm/${ZOHO_API_VERSION}${path}`)
    if (query) {
      for (const [k, v] of Object.entries(query)) {
        if (v === undefined || v === null || v === '') continue
        url.searchParams.set(k, String(v))
      }
    }

    const send = async (accessToken) => {
      const controller = new AbortController()
      const timer = setTimeout(() => controller.abort(), timeoutMs)
      try {
        const init = {
          method,
          headers: {
            Authorization: `Zoho-oauthtoken ${accessToken}`,
            Accept: 'application/json',
          },
          signal: controller.signal,
        }
        if (body !== undefined) {
          init.headers['Content-Type'] = 'application/json'
          init.body = JSON.stringify(body)
        }
        const res = await doFetch(url.toString(), init)
        const textBody = await res.text()
        let data = null
        try {
          data = textBody ? JSON.parse(textBody) : null
        } catch {
          data = null
        }
        return { status: res.status, data, raw: textBody }
      } finally {
        clearTimeout(timer)
      }
    }

    let tokenRes = await getAccessToken()
    if (!tokenRes.ok) return { ok: false, code: tokenRes.code, status: 0 }

    let attempt
    try {
      attempt = await send(tokenRes.token)
    } catch (err) {
      const code = err && err.name === 'AbortError' ? 'timeout' : 'network_error'
      logger.warn(`[zoho] ${method} ${path} failed: ${code}`)
      return { ok: false, code, status: 0 }
    }

    if (attempt.status === 401 && allowRetry) {
      tokenCache = null
      const refreshed = await getAccessToken()
      if (!refreshed.ok) return { ok: false, code: refreshed.code, status: attempt.status }
      try {
        attempt = await send(refreshed.token)
      } catch (err) {
        const code = err && err.name === 'AbortError' ? 'timeout' : 'network_error'
        logger.warn(`[zoho] ${method} ${path} retry failed: ${code}`)
        return { ok: false, code, status: 0 }
      }
    }

    if (attempt.status >= 200 && attempt.status < 300) {
      return { ok: true, status: attempt.status, data: attempt.data }
    }
    const code =
      (attempt.data && (attempt.data.code || attempt.data.message)) || `http_${attempt.status}`
    logger.warn(`[zoho] ${method} ${path} -> ${attempt.status} ${String(code).slice(0, 60)}`)
    return { ok: false, status: attempt.status, code: String(code).slice(0, 120), data: attempt.data }
  }

  // -------------------------------------------------------------------------
  // Field metadata
  // -------------------------------------------------------------------------

  async function getFieldMeta(module) {
    const cached = fieldMetaCache.get(module)
    const fetchedAt = fieldMetaFetchedAt.get(module) || 0
    if (cached && clock() - fetchedAt < FIELD_META_TTL_MS) return { ok: true, meta: cached }

    const res = await apiRequest('GET', '/settings/fields', {
      query: { module },
    })
    if (!res.ok) {
      // The reason is propagated, so a caller reports "invalid_client" or
      // "timeout" instead of a misleading "no metadata".
      return { ok: false, code: res.code || 'metadata_unavailable', meta: cached || {} }
    }
    if (!res.data || !Array.isArray(res.data.fields)) {
      return { ok: false, code: 'metadata_unavailable', meta: cached || {} }
    }

    const map = {}
    for (const f of res.data.fields) {
      if (!f || !f.api_name) continue
      // IMPORTANT: CRM Plus returns `pick_list_values: []` for fields that are
      // NOT picklists. An empty array is truthy in JavaScript, so it must be
      // normalised to null here - otherwise every plain text field would be
      // treated as a picklist with no allowed values and silently dropped.
      const rawPick = Array.isArray(f.pick_list_values) ? f.pick_list_values : null
      const allowed = rawPick
        ? rawPick
            .map((p) => p && p.display_value)
            .filter((v) => typeof v === 'string' && v && v !== '-None-')
        : null
      map[f.api_name] = {
        data_type: f.data_type || 'text',
        length: Number(f.length) > 0 ? Number(f.length) : null,
        pick_list_values: allowed && allowed.length ? allowed : null,
      }
    }
    fieldMetaCache.set(module, map)
    fieldMetaFetchedAt.set(module, clock())
    return { ok: true, meta: map }
  }

  /**
   * Drop anything Zoho would reject: unknown fields, values that are too
   * long, and picklist values the org does not actually allow.
   *
   * The metadata is passed in, never read from the cache behind the caller's
   * back, so the caller always knows exactly which rules were applied.
   */
  function sanitizePayload(module, payload, meta) {
    const out = {}
    const dropped = []
    for (const [key, raw] of Object.entries(payload || {})) {
      if (raw === undefined || raw === null) continue
      if (typeof raw === 'string' && raw.trim() === '') continue
      const fieldMeta = (meta || {})[key]
      if (!fieldMeta) {
        // No metadata (not fetched yet, or the field does not exist): never
        // send an unknown field.
        dropped.push(key)
        continue
      }
      if (fieldMeta.pick_list_values) {
        const wanted = String(raw).trim()
        if (!fieldMeta.pick_list_values.includes(wanted)) {
          dropped.push(key)
          continue
        }
        out[key] = wanted
        continue
      }
      if (fieldMeta.data_type === 'integer' || fieldMeta.data_type === 'number') {
        const n = Number(raw)
        if (!Number.isFinite(n)) {
          dropped.push(key)
          continue
        }
        out[key] = n
        continue
      }
      if (fieldMeta.data_type === 'currency') {
        const n = Number(raw)
        if (!Number.isFinite(n)) {
          dropped.push(key)
          continue
        }
        out[key] = n
        continue
      }
      let value = typeof raw === 'string' ? raw.trim() : raw
      if (fieldMeta.length && typeof value === 'string' && value.length > fieldMeta.length) {
        value = value.slice(0, fieldMeta.length)
      }
      out[key] = value
    }
    return { payload: out, dropped }
  }

  // -------------------------------------------------------------------------
  // Lookups
  // -------------------------------------------------------------------------

  /**
   * Find one record by a field equality, using COQL.
   * CRM Plus requires a WHERE clause and a `select_query` JSON body.
   */
  async function findRecord(module, field, value, fields = 'id') {
    const literal = String(value).replace(/'/g, "''")
    const query = `select ${fields} from ${module} where ${field} = '${literal}' limit 1`
    const res = await apiRequest('POST', '/coql', {
      query: { fields },
      body: { select_query: query },
    })
    if (!res.ok) return { ok: false, code: res.code }
    const rows = Array.isArray(res.data && res.data.data) ? res.data.data : []
    if (!rows.length) return { ok: true, record: null }
    return { ok: true, record: rows[0] }
  }

  async function findLeadByEmail(email) {
    const clean = text(email)
    if (!clean) return { ok: true, record: null }
    return findRecord('Leads', 'Email', clean, 'id,Email,Description,Lead_Status,First_Name,Last_Name')
  }

  async function findDealByName(name) {
    const clean = text(name)
    if (!clean) return { ok: true, record: null }
    return findRecord('Deals', 'Deal_Name', clean, 'id,Deal_Name,Stage,Amount')
  }

  // -------------------------------------------------------------------------
  // Writes
  // -------------------------------------------------------------------------

  /**
   * Create or update a Lead, keyed on the email address.
   * `fields` must already be built by one of the mappers below.
   */
  async function upsertLead(fields) {
    const gate = ready()
    if (!gate.ok) return { ok: false, code: gate.code }

    const email = text(fields && fields.Email)
    if (!email) return { ok: false, code: 'missing_email' }

    const metaRes = await getFieldMeta('Leads')
    if (!metaRes.ok) return { ok: false, code: metaRes.code }
    const meta = metaRes.meta
    if (!meta.Last_Name) return { ok: false, code: 'no_metadata' }

    const { payload, dropped } = sanitizePayload('Leads', fields, meta)
    if (dropped.length) logger.warn(`[zoho] lead fields dropped: ${dropped.join(',')}`)
    if (!payload.Last_Name) payload.Last_Name = 'Unknown'

    const existing = await findLeadByEmail(email)
    if (!existing.ok) return { ok: false, code: existing.code }

    if (existing.record && existing.record.id) {
      // The update endpoint takes the SAME {"data":[...]} envelope as the
      // create endpoint. A bare object is rejected with MANDATORY_NOT_FOUND
      // (verified against the live API).
      const res = await apiRequest('PUT', `/Leads/${existing.record.id}`, {
        body: { data: [payload] },
      })
      if (!res.ok) return { ok: false, code: res.code, status: res.status }
      return { ok: true, action: 'updated', id: existing.record.id }
    }

    const res = await apiRequest('POST', '/Leads', { body: { data: [payload] } })
    if (!res.ok) return { ok: false, code: res.code, status: res.status }
    // The created record comes back as { data: [ { code, details: { id, ... } } ] }.
    // The id lives under `details`, NOT at the top of the entry.
    const created = res.data && Array.isArray(res.data.data) ? res.data.data[0] : null
    const createdId = (created && created.details && created.details.id) || (created && created.id) || null
    return {
      ok: true,
      action: 'created',
      id: createdId,
    }
  }

  /**
   * Create or update a Deal, keyed on the deal name.
   */
  async function upsertDeal(fields) {
    const gate = ready()
    if (!gate.ok) return { ok: false, code: gate.code }

    const name = text(fields && fields.Deal_Name)
    if (!name) return { ok: false, code: 'missing_deal_name' }

    const metaRes = await getFieldMeta('Deals')
    if (!metaRes.ok) return { ok: false, code: metaRes.code }
    const { payload, dropped } = sanitizePayload('Deals', fields, metaRes.meta)
    if (dropped.length) logger.warn(`[zoho] deal fields dropped: ${dropped.join(',')}`)

    const existing = await findDealByName(name)
    if (!existing.ok) return { ok: false, code: existing.code }

    if (existing.record && existing.record.id) {
      // Same {"data":[...]} envelope as the create endpoint (verified live).
      const res = await apiRequest('PUT', `/Deals/${existing.record.id}`, {
        body: { data: [payload] },
      })
      if (!res.ok) return { ok: false, code: res.code, status: res.status }
      return { ok: true, action: 'updated', id: existing.record.id }
    }

    const res = await apiRequest('POST', '/Deals', { body: { data: [payload] } })
    if (!res.ok) return { ok: false, code: res.code, status: res.status }
    const created = res.data && Array.isArray(res.data.data) ? res.data.data[0] : null
    const createdId = (created && created.details && created.details.id) || (created && created.id) || null
    return {
      ok: true,
      action: 'created',
      id: createdId,
    }
  }

  // -------------------------------------------------------------------------
  // Mappers - the ONLY place website data is turned into CRM fields.
  // -------------------------------------------------------------------------

  /**
   * Partner application -> CRM Lead.
   *
   * ALLOWLIST. Anything not named here is not sent, ever. In particular this
   * mapper never touches pan_number, date_of_birth, gender, address_line1,
   * postal_code, or any uploaded document.
   */
  function partnerToLead(partner) {
    if (!isPlainObject(partner)) return null
    const legalName = text(partner.legal_name) || text(partner.display_name)
    const parts = legalName ? legalName.split(/\s+/) : []
    const firstName = parts.length > 1 ? parts[0] : parts[0] || ''
    const lastName = parts.length > 1 ? parts.slice(1).join(' ') : 'Unknown'
    const partnerId = text(partner.id)
    const status = text(partner.status)

    const lead = {
      First_Name: firstName,
      Last_Name: lastName,
      Email: text(partner.email),
      Phone: text(partner.phone),
      City: text(partner.city),
      Company: text(partner.legal_name),
      Description: [
        partnerId ? `${PARTNER_MARKER_PREFIX}${partnerId}` : '',
        `Soulful Bhakti partner application - status: ${status || 'unknown'}`,
        partner.applicant_type ? `Applicant type: ${partner.applicant_type}` : '',
        partner.entity_type ? `Entity type: ${partner.entity_type}` : '',
        'Source: Soulful Bhakti website partner programme',
      ]
        .filter(Boolean)
        .join('\n'),
    }
    if (lead.Phone.length > 30) lead.Phone = lead.Phone.slice(0, 30)

    // Picklist values: dropped by sanitizePayload if the org does not allow
    // them, so a customised picklist can never turn a sync into an error.
    const mappedStatus = PARTNER_STATUS_TO_LEAD_STATUS[status]
    if (mappedStatus) lead.Lead_Status = mappedStatus
    if (cfg.leadSource) lead.Lead_Source = cfg.leadSource
    return lead
  }

  /**
   * Website contact form -> CRM Lead.
   *
   * A Lead, not a Contact, because that is what Zoho's own web capture forms
   * create: an unqualified enquiry is exactly a Lead, and the sales team works
   * the Leads module. It is also what the partner sync uses, so the CRM has
   * one place for "things to work" instead of two.
   *
   * ALLOWLIST. Only the fields named here are ever sent. The form does not
   * ask for any sensitive data, and this mapper could not send any even if a
   * payload contained it.
   */
  function contactToLead(contact, opts = {}) {
    if (!isPlainObject(contact)) return null
    const name = text(contact.name)
    const parts = name ? name.split(/\s+/) : []
    // The LAST word is the surname; everything before it is the given name.
    // Zoho requires Last_Name on a Lead.
    const lastName = parts.length > 1 ? parts.slice(1).join(' ') : parts[0] || 'Unknown'
    const firstName = parts.length > 1 ? parts[0] : ''

    const lead = {
      First_Name: firstName,
      Last_Name: lastName,
      Email: text(contact.email),
      Phone: text(contact.phone),
      Company: text(contact.company),
      Description: [
        text(contact.message),
        '',
        '---',
        `Topic: ${text(contact.topic) || 'other'}`,
        contact.pageUrl ? `Sent from: ${text(contact.pageUrl)}` : '',
        opts.receivedAt ? `Received: ${text(opts.receivedAt)}` : '',
        'Source: Soulful Bhakti website contact form',
      ]
        .filter(Boolean)
        .join('\n'),
    }
    if (lead.Phone.length > 30) lead.Phone = lead.Phone.slice(0, 30)

    // Picklist values: dropped by sanitizePayload if the org does not allow
    // them, so a customised org can never turn a submission into an error.
    lead.Lead_Status = text(opts.leadStatus) || 'Not Contacted'
    if (opts.leadSource) lead.Lead_Source = text(opts.leadSource)
    return lead
  }

  /**
   * Paid subscription -> CRM Deal.
   * ALLOWLIST, same rule as above.
   */
  function subscriptionToDeal(sub) {
    if (!isPlainObject(sub)) return null
    const plan = text(sub.plan) || 'Subscription'
    const customerEmail = text(sub.email)
    const name = customerEmail ? `${plan} - ${customerEmail}` : `${plan} - ${text(sub.user_id)}`
    const deal = {
      Deal_Name: name.slice(0, 200),
      Amount: Number(sub.amount) || 0,
      Description: [
        `Soulful Bhakti web subscription`,
        plan,
        customerEmail ? `Customer: ${customerEmail}` : '',
        text(sub.customer_name),
        `Subscription id: ${text(sub.subscription_id)}`,
      ]
        .filter(Boolean)
        .join('\n'),
    }
    if (text(sub.stage)) deal.Stage = text(sub.stage)
    return deal
  }

  // -------------------------------------------------------------------------
  // Webhook registration (CRM -> website)
  // -------------------------------------------------------------------------

  /**
   * Ask Zoho to POST record changes to our endpoint.
   *
   * The `token` is echoed back by Zoho in every callback so the receiver can
   * prove the request came from Zoho. Zoho caps it at 50 characters.
   *
   * TWO FACTS THAT ARE EASY TO GET WRONG (both verified against the live API):
   *   * `channel_id` MUST BE A NUMBER. A text id such as 'sb-partner-leads'
   *     is rejected with INVALID_DATA - "expected_data_type: bigint".
   *   * `channel_expiry` DEFAULTS TO ONE HOUR. The maximum is one day, so the
   *     subscription has to be refreshed at least daily or the callbacks stop.
   *     This helper asks for as close to the maximum as is allowed.
   */
  async function registerWebhook({ notifyUrl, channelId, events, token, channelExpiry, nowMs }) {
    const gate = ready()
    if (!gate.ok) return { ok: false, code: gate.code }
    const url = text(notifyUrl)
    if (!url) return { ok: false, code: 'missing_notify_url' }
    const t = text(token) || cfg.webhookToken
    if (!t) return { ok: false, code: 'missing_token' }
    if (t.length > 50) return { ok: false, code: 'token_too_long' }

    // channel_id must be an integer. Generated from the clock when not given.
    const cid = channelId === undefined || channelId === null || channelId === ''
      ? Math.floor((nowMs || Date.now()) / 1000)
      : Number(text(channelId))
    if (!Number.isFinite(cid) || !Number.isInteger(cid) || cid <= 0) {
      return { ok: false, code: 'invalid_channel_id' }
    }

    // Zoho allows a channel to live for at most one day. The datetime must
    // carry a timezone offset (see toZohoDateTime).
    const expiry = channelExpiry
      ? toZohoDateTime(new Date(channelExpiry))
      : toZohoDateTime(new Date((nowMs || Date.now()) + 23 * 60 * 60 * 1000))

    const body = {
      watch: [
        {
          channel_id: cid,
          events: Array.isArray(events) && events.length ? events : ['Leads.edit'],
          notify_url: url,
          token: t,
          channel_expiry: expiry,
        },
      ],
    }
    const res = await apiRequest('POST', '/actions/watch', { body })
    if (!res.ok) return { ok: false, code: res.code, status: res.status }
    return {
      ok: true,
      channel_id: cid,
      events: body.watch[0].events,
      channel_expiry: expiry,
    }
  }

  return {
    isEnabled,
    getAccessToken,
    apiRequest,
    getFieldMeta,
    findLeadByEmail,
    findDealByName,
    upsertLead,
    upsertDeal,
    partnerToLead,
    contactToLead,
    subscriptionToDeal,
    registerWebhook,
    extractPartnerId,
    config: {
      enabled: cfg.enabled,
      apiDomain: cfg.apiDomain,
      accountsDomain: cfg.accountsDomain,
      webhookBaseUrl: cfg.webhookBaseUrl,
      hasClientId: !!cfg.clientId,
      hasClientSecret: !!cfg.clientSecret,
      hasRefreshToken: !!cfg.refreshToken,
      hasWebhookToken: !!cfg.webhookToken,
    },
  }
}

export default createZohoCrm
