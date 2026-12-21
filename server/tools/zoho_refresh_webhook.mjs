// ============================================================================
//  zoho_refresh_webhook.mjs - refresh the Zoho CRM -> website notification
//  channel.
//
//  WHY THIS EXISTS
//    A Zoho notification channel lives for at most one day (this asks for ~23
//    hours). When it lapses, Zoho simply stops posting to our webhook:
//    nothing errors, the CRM still looks connected, and partner status changes
//    stop arriving. Only a daily refresh prevents that from happening
//    SILENTLY.
//
//  USAGE
//    node server/tools/zoho_refresh_webhook.mjs
//
//  CREDENTIALS
//    The four Zoho secrets are read from AWS Secrets Manager (ap-south-1):
//      zoho/client-id  zoho/client-secret  zoho/refresh-token
//      zoho/webhook-token
//    The AWS credentials come from the environment (AWS_ACCESS_KEY_ID /
//    AWS_SECRET_ACCESS_KEY), which is how CI provides them. No secret is ever
//    printed: only names, lengths and the outcome.
//
//  NO DEPENDENCIES
//    It shells out to the AWS CLI (present on the GitHub runner and on the
//    owner's machine) and uses the built-in fetch, so CI needs no npm install.
// ============================================================================

import { execFileSync } from 'node:child_process'

const REGION = process.env.AWS_REGION || 'ap-south-1'
const API_HOST = process.env.ZOHO_API_HOST || 'https://www.zohoapis.in'
const ACCOUNTS_HOST = process.env.ZOHO_ACCOUNTS_HOST || 'https://accounts.zoho.in'
const NOTIFY_BASE = process.env.ZOHO_WEBHOOK_BASE_URL || 'https://admin.soulfulbhakti.com'
const NOTIFY_URL = `${NOTIFY_BASE.replace(/\/+$/, '')}/api/zoho/webhook`
// Zoho REQUIRES channel_id to be a NUMBER ("expected_data_type: bigint").
const CHANNEL_ID = Number(process.env.ZOHO_WEBHOOK_CHANNEL_ID || 1000000068001)
const EVENTS = (process.env.ZOHO_WEBHOOK_EVENTS || 'Leads.create,Leads.edit').split(',')
const MAX_CHANNEL_HOURS = 23

function getSecret(name) {
  // The AWS CLI resolves credentials in this order: environment variables, then
  // the profile. CI provides AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY, so no
  // profile is passed there. On a developer machine the env vars are usually
  // absent, and the DEFAULT profile in this account holds an INVALID key
  // (every call fails with UnrecognizedClientException - see
  // docs/SECRETS-AWS.md), so the working profile is named explicitly.
  const args = [
    'secretsmanager', 'get-secret-value',
    '--secret-id', name,
    '--region', REGION,
    '--query', 'SecretString',
    '--output', 'text',
  ]
  if (!process.env.AWS_ACCESS_KEY_ID) {
    args.push('--profile', process.env.AWS_PROFILE || 'famerelay')
  }
  const out = execFileSync('aws', args, {
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'pipe'],
  })
  return out.trim()
}

/** Zoho wants a datetime WITH a timezone offset, e.g. 2026-12-22T16:04:50+05:30. */
function toZohoDateTime(date) {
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

function fail(message, detail) {
  console.error(`FAILED: ${message}`)
  if (detail) console.error(String(detail).slice(0, 600))
  process.exit(1)
}

console.log(`region     : ${REGION}`)
console.log(`notify url : ${NOTIFY_URL}`)
console.log(`channel    : ${CHANNEL_ID}`)
console.log(`events     : ${EVENTS.join(', ')}`)

let clientId
let clientSecret
let refreshToken
let webhookToken
try {
  clientId = getSecret('zoho/client-id')
  clientSecret = getSecret('zoho/client-secret')
  refreshToken = getSecret('zoho/refresh-token')
  webhookToken = getSecret('zoho/webhook-token')
} catch (err) {
  fail('could not read the Zoho secrets from AWS Secrets Manager', err.stderr || err.message)
}
if (!clientId || !clientSecret || !refreshToken || !webhookToken) {
  fail('one of the Zoho secrets is empty in Secrets Manager')
}
if (webhookToken.length > 50) fail(`the webhook token is ${webhookToken.length} chars; Zoho allows 50`)
if (!Number.isInteger(CHANNEL_ID) || CHANNEL_ID <= 0) fail('the channel id must be a positive integer')
console.log(`secrets    : all four present (webhook token len ${webhookToken.length})`)

// 1. access token
let accessToken
try {
  const res = await fetch(`${ACCOUNTS_HOST}/oauth/v2/token`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'refresh_token',
      client_id: clientId,
      client_secret: clientSecret,
      refresh_token: refreshToken,
    }).toString(),
  })
  const data = await res.json().catch(() => null)
  if (!res.ok || !data || data.error || !data.access_token) {
    fail('the token endpoint refused the refresh', JSON.stringify(data))
  }
  accessToken = data.access_token
  console.log('token      : refreshed')
} catch (err) {
  fail('the token endpoint could not be reached', err.message)
}

// 2. register (or refresh) the channel
const expiry = toZohoDateTime(new Date(Date.now() + MAX_CHANNEL_HOURS * 60 * 60 * 1000))
try {
  const res = await fetch(`${API_HOST}/crm/v8/actions/watch`, {
    method: 'POST',
    headers: {
      Authorization: `Zoho-oauthtoken ${accessToken}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      watch: [
        {
          channel_id: CHANNEL_ID,
          events: EVENTS,
          notify_url: NOTIFY_URL,
          token: webhookToken,
          channel_expiry: expiry,
        },
      ],
    }),
  })
  const body = await res.text()
  if (!res.ok) fail(`the channel registration was refused (HTTP ${res.status})`, body)
  console.log('channel    : registered')
  console.log(`expiry     : ${expiry}`)
} catch (err) {
  fail('the CRM API could not be reached', err.message)
}

console.log('OK - the Zoho notification channel is live for the next ~23 hours.')
