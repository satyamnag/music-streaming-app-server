// Tests for libs/zohoCrm.mjs.
//
// Run: node test/zoho-crm.test.mjs
//
// No network and no Zoho account: the transport is injected, which is exactly
// why createZohoCrm takes one.
//
// The properties under test are the SAFETY ones, in the order they matter:
//   1. DISABLED BY DEFAULT - without ZOHO_CRM_ENABLED=1 the client makes no
//      call at all and reports why.
//   2. NEVER THROWS - every public method resolves to { ok, ... } even when
//      the network, Zoho or the credentials fail, so a CRM outage can never
//      break a partner application, a payment or an admin decision.
//   3. ALLOWLIST - the mappers only ever produce the fields they name. A
//      partner row carrying a PAN number, a date of birth or a document name
//      must not leak into the CRM payload.
//   4. METADATA-VALIDATED - a field Zoho does not know, a value that is too
//      long, and a picklist value the org does not allow are DROPPED, not
//      sent, so a write is never rejected for a reason we could have seen.
//   5. IDEMPOTENT - a Lead is looked up by email (COQL) before it is written.
//   6. NO SECRET IN THE LOG - the logger must never receive a token.

import assert from 'node:assert/strict'
import { createZohoCrm, extractPartnerId, decideFromCrmLeadStatus, CRM_LEAD_STATUS_TO_DECISION, ZOHO_SCOPES } from '../libs/zohoCrm.mjs'

let passed = 0
let failed = 0
const tests = []
const test = (name, fn) => tests.push([name, fn])
const eq = (a, b, m) => assert.deepEqual(a, b, m)

const GOOD_SECRETS = {
  zoho_crm_enabled: '1',
  zoho_client_id: '1000.CLIENT',
  zoho_client_secret: 'CLIENTSECRET',
  zoho_refresh_token: 'REFRESHTOKEN',
  zoho_webhook_token: 'webhook-token-value',
  zoho_api_domain: 'https://www.zohoapis.in',
  zoho_accounts_domain: 'https://accounts.zoho.in',
  zoho_lead_source: 'Web Research',
}

/** Records every call and answers from a scripted table. */
function fakeFetch(handlers) {
  const calls = []
  const impl = async (url, init = {}) => {
    calls.push({ url: String(url), method: init.method || 'GET', body: init.body, headers: init.headers || {} })
    const key = Object.keys(handlers).find((k) => String(url).includes(k))
    const handler = key ? handlers[key] : null
    if (!handler) {
      return { ok: false, status: 404, text: async () => JSON.stringify({ code: 'NO_HANDLER', url: String(url) }) }
    }
    const out = typeof handler === 'function' ? await handler({ url: String(url), init, calls }) : handler
    const text = async () => (typeof out.body === 'string' ? out.body : JSON.stringify(out.body))
    return {
      ok: out.status === undefined ? true : out.status < 400,
      status: out.status === undefined ? 200 : out.status,
      text,
      json: async () => JSON.parse(await text()),
    }
  }
  impl.calls = calls
  return impl
}

/**
 * The metadata response the client expects for the Leads module.
 *
 * IMPORTANT: this mirrors the REAL CRM Plus response, which returns
 * `pick_list_values: []` for fields that are NOT picklists. An empty array is
 * truthy in JavaScript, so the client must normalise it to null - otherwise
 * every plain text field is treated as a picklist with no allowed values and
 * is silently dropped. This shape is what the live API actually returns, and
 * getting it wrong here cost a real record in production.
 */
function leadsFieldMeta() {
  return {
    status: 200,
    body: {
      fields: [
        { api_name: 'First_Name', data_type: 'text', length: 40, pick_list_values: [] },
        { api_name: 'Last_Name', data_type: 'text', length: 80, pick_list_values: [] },
        { api_name: 'Email', data_type: 'email', length: 100, pick_list_values: [] },
        { api_name: 'Phone', data_type: 'phone', length: 30, pick_list_values: [] },
        { api_name: 'City', data_type: 'text', length: 255, pick_list_values: [] },
        { api_name: 'Company', data_type: 'text', length: 200, pick_list_values: [] },
        { api_name: 'Description', data_type: 'textarea', length: 32000, pick_list_values: [] },
        { api_name: 'Lead_Status', data_type: 'picklist', pick_list_values: [{ display_value: 'Pre-Qualified' }, { display_value: 'Lost Lead' }] },
        { api_name: 'Lead_Source', data_type: 'picklist', pick_list_values: [{ display_value: 'Web Research' }, { display_value: 'Partner' }] },
        { api_name: 'Annual_Revenue', data_type: 'currency', length: 16, pick_list_values: [] },
      ],
    },
  }
}

/**
 * The REAL CRM Plus create response. The new record's id is under `details`,
 * not at the top level of the entry.
 */
const CREATE_OK = {
  status: 201,
  body: {
    data: [
      {
        code: 'SUCCESS',
        details: {
          id: '1507134000000606001',
          Created_Time: '2026-12-21T16:17:05+05:30',
        },
        message: 'record added',
        status: 'success',
      },
    ],
  },
}

const TOKEN_OK = { status: 200, body: { access_token: 'ACCESS', expires_in: 3600, scope: 'ZohoCRM.modules.leads.READ' } }

// ---------------------------------------------------------------------------

test('is disabled unless ZOHO_CRM_ENABLED=1', () => {
  const fetchImpl = fakeFetch({})
  const crm = createZohoCrm({ secrets: { ...GOOD_SECRETS, zoho_crm_enabled: '' }, fetchImpl })
  eq(crm.isEnabled(), false)
})

test('is disabled when the credentials are missing', () => {
  const fetchImpl = fakeFetch({})
  const crm = createZohoCrm({
    secrets: { zoho_crm_enabled: '1', zoho_client_id: 'x', zoho_client_secret: '', zoho_refresh_token: '' },
    fetchImpl,
  })
  eq(crm.isEnabled(), false)
})

test('a disabled client makes no network call and reports why', async () => {
  const fetchImpl = fakeFetch({})
  const crm = createZohoCrm({ secrets: { ...GOOD_SECRETS, zoho_crm_enabled: '' }, fetchImpl })
  const res = await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  eq(res.ok, false)
  eq(res.code, 'disabled')
  eq(fetchImpl.calls.length, 0)
})

test('a failing token endpoint never throws', async () => {
  const fetchImpl = fakeFetch({ '/oauth/v2/token': { status: 400, body: { error: 'invalid_client' } } })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  const res = await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  eq(res.ok, false)
  eq(res.code, 'invalid_client')
})

test('a network failure never throws', async () => {
  const fetchImpl = async () => { throw new Error('ECONNREFUSED') }
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  const res = await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  eq(res.ok, false)
  eq(res.ok === false, true)
})

test('the access token is fetched once and reused', async () => {
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [] } },
    '/Leads': CREATE_OK,
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  await crm.upsertLead({ Last_Name: 'Y', Email: 'd@e.f' })
  const tokenCalls = fetchImpl.calls.filter((c) => c.url.includes('/oauth/v2/token'))
  eq(tokenCalls.length, 1)
})

test('a 401 triggers exactly one token refresh and a retry', async () => {
  let attempts = 0
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [] } },
    '/Leads': () => {
      attempts += 1
      if (attempts === 1) return { status: 401, body: { code: 'INVALID_TOKEN' } }
      return { status: 201, body: { data: [{ id: 'L1' }] } }
    },
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  const res = await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  eq(res.ok, true)
  eq(attempts, 2)
})

test('the partner mapper only produces allowlisted fields', () => {
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl: fakeFetch({}) })
  const lead = crm.partnerToLead({
    id: '11111111-2222-3333-4444-555555555555',
    legal_name: 'Ravi Kumar',
    email: 'ravi@example.com',
    phone: '9876543210',
    city: 'Hyderabad',
    status: 'submitted',
    applicant_type: 'individual',
    entity_type: null,
    // EVERYTHING BELOW MUST BE IGNORED
    pan_number: 'ABCDE1234F',
    date_of_birth: '1990-01-01',
    gender: 'male',
    address_line1: 'House 1, Street 2',
    postal_code: '500001',
    email_verify_token_hash: 'secret-hash',
  })
  const keys = Object.keys(lead).sort()
  eq(keys, ['City', 'Company', 'Description', 'Email', 'First_Name', 'Last_Name', 'Lead_Source', 'Lead_Status', 'Phone'])
  eq(lead.First_Name, 'Ravi')
  eq(lead.Last_Name, 'Kumar')
  eq(lead.Lead_Status, 'Pre-Qualified')
  eq(lead.Lead_Source, 'Web Research')
  eq(JSON.stringify(lead).includes('ABCDE1234F'), false)
  eq(JSON.stringify(lead).includes('1990-01-01'), false)
  eq(JSON.stringify(lead).includes('House 1'), false)
  eq(JSON.stringify(lead).includes('secret-hash'), false)
})

test('the partner mapper writes the partner id marker into the description', () => {
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl: fakeFetch({}) })
  const id = '11111111-2222-3333-4444-555555555555'
  const lead = crm.partnerToLead({ id, legal_name: 'Asha Rao', email: 'a@b.c', status: 'approved' })
  eq(lead.Description.includes(`SB-PARTNER:${id}`), true)
  eq(extractPartnerId(lead.Description), id)
  eq(lead.Lead_Status, 'Contacted')
  eq(extractPartnerId('no marker here'), null)
})

test('a field Zoho does not know is dropped, not sent', async () => {
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [] } },
    '/Leads': CREATE_OK,
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c', Not_A_Real_Field: 'boom' })
  const post = fetchImpl.calls.find((c) => c.method === 'POST' && c.url.endsWith('/Leads'))
  const sent = JSON.parse(post.body).data[0]
  eq('Not_A_Real_Field' in sent, false)
})

test('a picklist value the org does not allow is dropped', async () => {
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [] } },
    '/Leads': CREATE_OK,
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c', Lead_Status: 'Totally Not A Value' })
  const post = fetchImpl.calls.find((c) => c.method === 'POST' && c.url.endsWith('/Leads'))
  const sent = JSON.parse(post.body).data[0]
  eq('Lead_Status' in sent, false)
})

test('a value longer than the field allows is truncated', async () => {
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [] } },
    '/Leads': CREATE_OK,
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c', First_Name: 'y'.repeat(200) })
  const post = fetchImpl.calls.find((c) => c.method === 'POST' && c.url.endsWith('/Leads'))
  const sent = JSON.parse(post.body).data[0]
  eq(sent.First_Name.length, 40)
})

test('an existing Lead is updated, not duplicated', async () => {
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [{ id: 'EXISTING', Email: 'a@b.c' }] } },
    '/Leads/EXISTING': { status: 200, body: { data: [{ code: 'SUCCESS', details: { id: 'EXISTING' } }] } },
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  const res = await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  eq(res.ok, true)
  eq(res.action, 'updated')
  eq(res.id, 'EXISTING')
  eq(fetchImpl.calls.some((c) => c.method === 'POST' && c.url.endsWith('/Leads')), false)
})

test('REGRESSION: the update uses the same {"data":[...]} envelope as the create', async () => {
  // A bare object on PUT is rejected by Zoho with MANDATORY_NOT_FOUND.
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [{ id: 'EXISTING', Email: 'a@b.c' }] } },
    '/Leads/EXISTING': { status: 200, body: { data: [{ code: 'SUCCESS', details: { id: 'EXISTING' } }] } },
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  const put = fetchImpl.calls.find((c) => c.method === 'PUT')
  const body = JSON.parse(put.body)
  eq(Array.isArray(body.data), true)
  eq(body.data.length, 1)
  eq(body.data[0].Last_Name, 'X')
})

test('the lookup uses COQL equality, because the ?email= filter is ignored by CRM Plus', async () => {
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [] } },
    '/Leads': CREATE_OK,
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  const coql = fetchImpl.calls.find((c) => c.url.includes('/coql'))
  eq(coql.method, 'POST')
  const body = JSON.parse(coql.body)
  eq(body.select_query.includes("where Email = 'a@b.c'"), true)
})

test('the create payload uses the documented {"data":[...]} envelope', async () => {
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [] } },
    '/Leads': CREATE_OK,
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  const post = fetchImpl.calls.find((c) => c.method === 'POST' && c.url.endsWith('/Leads'))
  const body = JSON.parse(post.body)
  eq(Array.isArray(body.data), true)
  eq(body.data.length, 1)
})

test('the subscription mapper only produces allowlisted fields', () => {
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl: fakeFetch({}) })
  const deal = crm.subscriptionToDeal({
    plan: 'yearly',
    email: 'buyer@example.com',
    customer_name: 'Buyer',
    user_id: 'user_123',
    subscription_id: 'sub_1',
    amount: 1200,
    // must be ignored
    card_last4: '4242',
    upi_id: 'someone@upi',
  })
  const keys = Object.keys(deal).sort()
  eq(keys, ['Amount', 'Deal_Name', 'Description'])
  eq(deal.Amount, 1200)
  eq(deal.Deal_Name.includes('buyer@example.com'), true)
  eq(JSON.stringify(deal).includes('4242'), false)
  eq(JSON.stringify(deal).includes('upi'), false)
})

test('the logger never receives a token', async () => {
  const seen = []
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [] } },
    '/Leads': CREATE_OK,
  })
  const crm = createZohoCrm({
    secrets: GOOD_SECRETS,
    fetchImpl,
    log: { info: (m) => seen.push(String(m)), warn: (m) => seen.push(String(m)), error: (m) => seen.push(String(m)) },
  })
  await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  const dump = seen.join('\n')
  eq(dump.includes('ACCESS'), false)
  eq(dump.includes('REFRESHTOKEN'), false)
  eq(dump.includes('CLIENTSECRET'), false)
})

test('the webhook registration sends the documented watch payload', async () => {
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/actions/watch': { status: 201, body: { watch: [{ code: 'SUCCESS' }] } },
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  const res = await crm.registerWebhook({
    notifyUrl: 'https://admin.soulfulbhakti.com/api/zoho/webhook',
    channelId: '1000000068001',
    events: ['Leads.edit'],
    token: 'a-shared-token',
  })
  eq(res.ok, true)
  const call = fetchImpl.calls.find((c) => c.url.includes('/actions/watch'))
  const body = JSON.parse(call.body)
  eq(Array.isArray(body.watch), true)
  eq(body.watch[0].notify_url, 'https://admin.soulfulbhakti.com/api/zoho/webhook')
  eq(body.watch[0].events, ['Leads.edit'])
  eq(body.watch[0].token, 'a-shared-token')
})

test('REGRESSION: channel_id must be a number, not text', async () => {
  // A text channel_id is rejected by Zoho with INVALID_DATA -
  // "expected_data_type: bigint". This cost one failed registration.
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/actions/watch': { status: 201, body: { watch: [{ code: 'SUCCESS' }] } },
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  const res = await crm.registerWebhook({
    notifyUrl: 'https://admin.soulfulbhakti.com/api/zoho/webhook',
    channelId: 'sb-partner-leads',
    events: ['Leads.edit'],
    token: 'a-shared-token',
  })
  eq(res.ok, false)
  eq(res.code, 'invalid_channel_id')
  eq(fetchImpl.calls.some((c) => c.url.includes('/actions/watch')), false)
})

test('REGRESSION: the channel asks for the longest expiry Zoho allows', async () => {
  // Zoho caps channel_expiry at one day and DEFAULTS TO ONE HOUR, so a
  // registration without an expiry would stop delivering after an hour.
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/actions/watch': { status: 201, body: { watch: [{ code: 'SUCCESS' }] } },
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  const res = await crm.registerWebhook({
    notifyUrl: 'https://admin.soulfulbhakti.com/api/zoho/webhook',
    channelId: 1000000068001,
    events: ['Leads.create', 'Leads.edit'],
    token: 'a-shared-token',
    nowMs: Date.parse('2026-12-21T10:00:00Z'),
  })
  eq(res.ok, true)
  const call = fetchImpl.calls.find((c) => c.url.includes('/actions/watch'))
  const body = JSON.parse(call.body)
  eq(typeof body.watch[0].channel_id, 'number')
  const expiry = Date.parse(body.watch[0].channel_expiry)
  const hours = (expiry - Date.parse('2026-12-21T10:00:00Z')) / 3600000
  eq(hours > 22 && hours <= 24, true)
})

test('REGRESSION: channel_expiry is a datetime WITH a timezone offset', async () => {
  // The ISO "Z" form is rejected by Zoho with INVALID_DATA -
  // "expected_data_type: datetime". It must look like 2026-12-22T16:04:50+05:30.
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/actions/watch': { status: 201, body: { watch: [{ code: 'SUCCESS' }] } },
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  await crm.registerWebhook({
    notifyUrl: 'https://admin.soulfulbhakti.com/api/zoho/webhook',
    channelId: 1000000068001,
    events: ['Leads.edit'],
    token: 'a-shared-token',
  })
  const call = fetchImpl.calls.find((c) => c.url.includes('/actions/watch'))
  const expiry = JSON.parse(call.body).watch[0].channel_expiry
  eq(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}$/.test(expiry), true)
  eq(expiry.endsWith('Z'), false)
})

test('a webhook token longer than Zoho allows is refused before the call', async () => {
  const fetchImpl = fakeFetch({})
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  const res = await crm.registerWebhook({ notifyUrl: 'https://x/y', token: 'z'.repeat(51) })
  eq(res.ok, false)
  eq(res.code, 'token_too_long')
  eq(fetchImpl.calls.length, 0)
})

test('the scope list is narrow and contains no modules.ALL', () => {
  eq(ZOHO_SCOPES.includes('ZohoCRM.modules.ALL'), false)
  eq(ZOHO_SCOPES.includes('ZohoCRM.settings.ALL'), false)
  eq(ZOHO_SCOPES.includes('ZohoCRM.modules.leads.CREATE'), true)
  eq(ZOHO_SCOPES.includes('ZohoCRM.notifications.CREATE'), false)
  eq(ZOHO_SCOPES.includes('ZohoCRM.notifications.ALL'), true)
  // The ONLY group scope allowed is the notification one: it manages THIS
  // org's webhook channels (register, list, refresh, remove) and cannot touch
  // a single record.
  const groupScopes = ZOHO_SCOPES.filter((s) => s.endsWith('.ALL'))
  eq(groupScopes, ['ZohoCRM.notifications.ALL'])
})

// --- regression tests for two bugs the LIVE API exposed --------------------

test('REGRESSION: a text field whose pick_list_values is an empty array survives', async () => {
  // CRM Plus returns pick_list_values: [] for non-picklist fields. An empty
  // array is truthy in JavaScript, so treating it as a picklist dropped every
  // text field and created a Lead with no name and no email.
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [] } },
    '/Leads': CREATE_OK,
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c', First_Name: 'Ravi', City: 'Hyderabad' })
  const post = fetchImpl.calls.find((c) => c.method === 'POST' && c.url.endsWith('/Leads'))
  const sent = JSON.parse(post.body).data[0]
  eq(sent.First_Name, 'Ravi')
  eq(sent.Email, 'a@b.c')
  eq(sent.Last_Name, 'X')
  eq(sent.City, 'Hyderabad')
})

test('REGRESSION: the created id is read from details.id, not from the top level', async () => {
  const fetchImpl = fakeFetch({
    '/oauth/v2/token': TOKEN_OK,
    '/settings/fields': leadsFieldMeta(),
    '/coql': { status: 200, body: { data: [] } },
    '/Leads': CREATE_OK,
  })
  const crm = createZohoCrm({ secrets: GOOD_SECRETS, fetchImpl })
  const res = await crm.upsertLead({ Last_Name: 'X', Email: 'a@b.c' })
  eq(res.ok, true)
  eq(res.action, 'created')
  eq(res.id, '1507134000000606001')
})

// --- the CRM -> website rules ----------------------------------------------

test('our own Lead_Status write echoing back does NOT move the application', () => {
  // This integration writes Pre-Qualified for a submitted application. Zoho
  // then fires the webhook for OUR write. Without the echo guard every
  // submitted application would immediately become under_review.
  eq(decideFromCrmLeadStatus({ websiteStatus: 'submitted', crmLeadStatus: 'Pre-Qualified' }), null)
  eq(decideFromCrmLeadStatus({ websiteStatus: 'under_review', crmLeadStatus: 'Not Contacted' }), null)
  eq(decideFromCrmLeadStatus({ websiteStatus: 'needs_info', crmLeadStatus: 'Not Contacted' }), null)
  eq(decideFromCrmLeadStatus({ websiteStatus: 'approved', crmLeadStatus: 'Contacted' }), null)
  eq(decideFromCrmLeadStatus({ websiteStatus: 'rejected', crmLeadStatus: 'Lost Lead' }), null)
})

test('a needs_info application keeps its meaning', () => {
  // needs_info means the applicant still has to send something. It must not
  // be silently downgraded to under_review by our own write echoing back.
  eq(decideFromCrmLeadStatus({ websiteStatus: 'needs_info', crmLeadStatus: 'Not Contacted' }), null)
})

test('a real CRM edit by a sales user IS applied', () => {
  eq(decideFromCrmLeadStatus({ websiteStatus: 'submitted', crmLeadStatus: 'Lost Lead' }), 'reject')
  eq(decideFromCrmLeadStatus({ websiteStatus: 'submitted', crmLeadStatus: 'Junk Lead' }), 'reject')
  eq(decideFromCrmLeadStatus({ websiteStatus: 'submitted', crmLeadStatus: 'Contacted' }), 'under_review')
  eq(decideFromCrmLeadStatus({ websiteStatus: 'under_review', crmLeadStatus: 'Attempted to Contact' }), 'under_review')
})

test('a closed application is never reopened or changed by the CRM', () => {
  for (const closed of ['approved', 'rejected', 'withdrawn']) {
    eq(decideFromCrmLeadStatus({ websiteStatus: closed, crmLeadStatus: 'Contacted' }), null)
    eq(decideFromCrmLeadStatus({ websiteStatus: closed, crmLeadStatus: 'Lost Lead' }), null)
  }
})

test('the CRM can never approve a partner', () => {
  const all = Object.keys(CRM_LEAD_STATUS_TO_DECISION)
  eq(all.includes('approved'), false)
  for (const status of all) {
    const decision = decideFromCrmLeadStatus({ websiteStatus: 'submitted', crmLeadStatus: status })
    if (decision !== null) eq(decision, decision === 'approve' ? null : decision)
  }
  eq(
    Object.values(CRM_LEAD_STATUS_TO_DECISION).includes('approve'),
    false,
  )
})

test('an unmapped or empty CRM status changes nothing', () => {
  eq(decideFromCrmLeadStatus({ websiteStatus: 'submitted', crmLeadStatus: 'Not Qualified' }), null)
  eq(decideFromCrmLeadStatus({ websiteStatus: 'submitted', crmLeadStatus: '' }), null)
  eq(decideFromCrmLeadStatus({ websiteStatus: 'submitted', crmLeadStatus: null }), null)
})

// ---------------------------------------------------------------------------

async function run() {
  for (const [name, fn] of tests) {
    try {
      await fn()
      passed += 1
      console.log(`  ok  ${name}`)
    } catch (err) {
      failed += 1
      console.error(`  FAIL ${name}`)
      console.error(`       ${err && err.message}`)
    }
  }
  console.log(`\n  ${passed} passed, ${failed} failed`)
  if (failed) process.exit(1)
}

run()
