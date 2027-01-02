import { createClient } from '@supabase/supabase-js'
import express from 'express'
import cors from 'cors'
import path from 'path'
import { fileURLToPath } from 'url'
import fs from 'fs'
import crypto from 'crypto'
import dotenv from 'dotenv'
import { S3Client, PutObjectCommand, GetObjectCommand, DeleteObjectCommand, HeadObjectCommand } from '@aws-sdk/client-s3'
import QRCode from 'qrcode'
import { rateLimit } from 'express-rate-limit'
import { createClerkClient, verifyToken } from '@clerk/backend'
import { readWebpSize, matchesAspectRatio, matchesAspectRatioRange } from './webp_size.js'
import {
  UPLOAD_MAX_PARTS,
  UPLOAD_MAX_TOTAL_BYTES,
  UPLOAD_PART_MAX_BYTES,
  audioUploadType,
  hostUploadCapBytes,
  sanitizeUploadFilename,
  uploadPartKey,
  validatePartKeys,
} from './upload_limits.mjs'
import { registerPartnerRoutes } from './partner_routes.mjs'
import { registerUserDataRoutes } from './user_data_routes.mjs'
import { registerHomeBannerRoutes } from './home_banners.mjs'
import { createZohoCrm, extractPartnerId, decideFromCrmLeadStatus } from './libs/zohoCrm.mjs'
import {
  validateContactPayload,
  verifyTurnstileToken,
  isAllowedTurnstileHostname,
} from './libs/contactIngest.mjs'
import { shouldCountClick } from './libs/click_filter.mjs'
import { resolveUserStore } from './user_store.mjs'
import { fetchClerkSessionSummary } from './user_sessions.mjs'
import {
  createRazorpayClient,
  createWebhookHandler,
  normalisePlanSlug,
  planSlugForPlanId,
  totalCountForPlan,
} from './razorpay.mjs'
import {
  COUNTRY_PRICING,
  DEFAULT_VISITOR_COUNTRY,
  BASE_COUNTRY,
  normaliseCountryCode,
  planSlugForPrice,
  priceForCountry,
} from './country_pricing.mjs'
import {
  alignLyrics,
  buildSrtForVariant,
  buildSyncCues,
  fillUnsungTimings,
  parseTimedLyrics,
  renderCuesForVariant,
  rescueUnplacedLines,
  interpolateUnplacedLines,
  parseSrtTimeline,
  deriveVariantSrt,
  splitLyricLines,
  classifyLine,
  DEFAULT_CONFIDENCE_FLOOR,
  buildKeyterms,
  MAX_KEYTERMS,
} from './libs/autoSyncLyrics.mjs'
import {
  applySecondOpinion,
  secondOpinionPicks,
  mapTranslationLines,
  segmentTranscript,
} from './libs/openaiLyricSecondOpinion.mjs'

dotenv.config()

const __dirname = path.dirname(fileURLToPath(import.meta.url))

function trackToJson(t, req) {
  const artists = (t.artist_names || []).map((name) => ({
    id: name.toLowerCase().replace(/\s+/g, '-'),
    name,
    externalUri: '',
    images: null,
  }))
  return {
    id: t.id,
    name: t.title,
    externalUri: `${req.protocol}://${req.get('host')}/stream/${t.id}`,
    artists,
    status: t.status || 'free',
    language: t.language || null,
    lyrics: t.lyrics || null,
    synced_lyrics: t.synced_lyrics || null,
    album: {
      id: `album-${t.id}`,
      name: t.title,
      externalUri: '',
      artists,
      images: t.thumbnail ? [{ url: t.thumbnail, width: 300, height: 300 }] : [],
      albumType: 'single',
      releaseDate: null,
    },
    durationMs: (t.duration || 0) * 1000,
    isrc: '',
    explicit: false,
  }
}

const DEFAULT_USER = { id: 'supabase', name: 'Supabase', images: [], externalUri: '' }

const PLAYLIST_ID = 'supabase-all-tracks'

// ------------------------------------------------------------------
// Multi-album helpers
//
// A song may belong to many admin-created albums. `album_songs` is the
// many-to-many join; `tracks.album_id` stays as the nullable "primary"
// album so the legacy single-album UI and home grouping keep working.
// ------------------------------------------------------------------

// Resolve the list of album ids a request wants, from EITHER the new
// multi-value `album_ids` array OR the legacy single `album_id` string.
function albumIdsFrom(body) {
  if (Array.isArray(body && body.album_ids)) {
    const ids = body.album_ids.filter((v) => typeof v === 'string' && v.trim())
    return ids
  }
  if (typeof (body && body.album_id) === 'string' && body.album_id.trim()) {
    return [body.album_id.trim()]
  }
  return []
}

// Replace a track's album membership with `ids` (in display order), keeping
// `tracks.album_id` in sync with the first (primary) album. Errors if the
// album_songs table is unavailable; callers handle that to stay compatible
// with deployments that have not applied migration 015 yet.
async function setTrackAlbums(client, trackId, ids) {
  const { error: delErr } = await client.from('album_songs').delete().eq('track_id', trackId)
  if (delErr) throw new Error(delErr.message)

  if (ids.length > 0) {
    const rows = ids.map((albumId, i) => ({
      album_id: albumId,
      track_id: trackId,
      position: i,
    }))
    const { error: insErr } = await client.from('album_songs').insert(rows)
    if (insErr) throw new Error(insErr.message)
  }

  const primary = ids[0] || null
  const { error: updErr } = await client.from('tracks').update({ album_id: primary }).eq('id', trackId)
  if (updErr) throw new Error(updErr.message)
}

const supabase = createClient(
  process.env.SUPABASE_URL,
  process.env.SUPABASE_SERVICE_KEY,
  {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
    },
    global: {
      headers: { 'X-Client-Info': 'sangeet-supabase-server@1.0.0' },
    },
  }
)

// ------------------------------------------------------------------
// Secrets from Supabase Vault (encrypted at rest).
//
// SUPABASE_URL and SUPABASE_SERVICE_KEY are the BOOTSTRAP credentials and
// must stay in the deployment env (they are what connects to the vault).
// Every other risky credential (R2 keys, ADMIN_TOKEN, webhook secrets) is
// loaded from vault.secrets via the public.get_secret RPC (service_role
// only — the anon/app key cannot decrypt them).
//
// Each value falls back to process.env so local dev without a vault entry
// keeps working, and a vault value always wins once present.
// ------------------------------------------------------------------
// The admin token is compared byte-for-byte against a single-line browser
// input that is trimmed client-side. If the value is pasted into the Vault
// (or set as an env var) with a trailing newline or space, a *correct* token
// would be impossible to enter — the browser strips it, the server does not,
// and every attempt returns 401. Normalize the value once at load so that
// signing, verifying and comparing all use exactly the same bytes.
function normalizeAdminToken(value) {
  return typeof value === 'string' ? value.trim() : ''
}

const secrets = {
  admin_token: normalizeAdminToken(process.env.ADMIN_TOKEN),
  clerk_secret_key: process.env.CLERK_SECRET_KEY || '',
  clerk_publishable_key: process.env.CLERK_PUBLISHABLE_KEY || '',
  r2_account_id: process.env.R2_ACCOUNT_ID || '',
  r2_access_key_id: process.env.R2_ACCESS_KEY_ID || '',
  r2_secret_access_key: process.env.R2_SECRET_ACCESS_KEY || '',
  superwall_webhook_secret: process.env.SUPERWALL_WEBHOOK_SECRET || '',
  // Superwall ORGANIZATION API key (scope users:read) + the Superwall
  // application id. Together they let the server read a user's Play
  // subscription state straight from Superwall (migration 046, the API-sync
  // self-heal) instead of waiting for the next webhook. The key is
  // vault-preferred like every other credential; the application id is not a
  // secret.
  superwall_api_key: process.env.SUPERWALL_API_KEY || '',
  superwall_application_id: process.env.SUPERWALL_APPLICATION_ID || '',
  google_translate_api_key: process.env.GOOGLE_TRANSLATE_API_KEY || '',
  // Deepgram API key for the admin "Auto-Sync Lyrics" feature. Stored in Vault
  // like every other secret; the env value is only a fallback. When unset the
  // auto-sync endpoint fails closed with a clear message rather than doing
  // anything partial.
  deepgram_api_key: process.env.DEEPGRAM_API_KEY || '',
  // GitHub Actions token for "Build sync lyrics from an uploaded SRT". The heavy
  // work (WhisperX forced alignment + Whisper ASR cross-check) runs in GitHub
  // Actions, never in this process, so the admin needs a token to dispatch it.
  // Fine-grained PAT with Actions: read & write on the repo. Absent means the
  // endpoint answers 503 with an explicit message instead of doing anything
  // partial — the same fail-closed rule as the Deepgram key above.
  github_actions_token: process.env.GITHUB_ACTIONS_TOKEN || '',
  // OpenAI key for the OPTIONAL lyric "second opinion" (see
  // libs/openaiLyricSecondOpinion.mjs). Off unless OPENAI_SECOND_OPINION=1, and
  // absent means the feature simply never runs. Vault-preferred, same as
  // Deepgram, so a leaked Render env is not a billable credential.
  openai_api_key: process.env.OPENAI_API_KEY || '',
  // --- Partner Program ---------------------------------------------------
  // NO EMAIL CONFIGURATION. The portal sends no automatic email: every send
  // path was removed (see the "NO AUTOMATIC EMAIL" note in partner_routes.mjs).
  // The provider keys that used to live here — resend_api_key, postmark_token,
  // mailgun_*, smtp_*, mail_from — are deliberately GONE rather than left as
  // unused fields, because a half-configured transport is exactly what invites
  // someone to re-wire a send path without noticing it was removed on purpose.
  // If email is ever wanted again, it is a deliberate rebuild.
  //
  // Key Encryption Key for KYC document envelope encryption. 32 bytes as 64
  // hex chars. REQUIRED for document upload: without it, uploads are
  // refused rather than stored in the clear (fail-closed).
  // NOTE: this is NOT email-related and is still very much required.
  partner_kek: process.env.PARTNER_KEK || '',
  // Optional: salt for hashing IPs in the audit log, so raw addresses are
  // never persisted. Falls back to the admin token when unset.
  partner_ip_salt: process.env.PARTNER_IP_SALT || '',
  // No longer used to announce applications (that email is removed), but
  // retained as a stored value because the admin UI may display it.
  partner_admin_alert_email: process.env.PARTNER_ADMIN_ALERT_EMAIL || '',
  // Non-secret presentation config.
  partner_brand_name: process.env.PARTNER_BRAND_NAME || 'Soulful Bhakti',
  partner_consent_version: process.env.PARTNER_CONSENT_VERSION || '2026-01',
  // Public base URL used to build the emailed verification link. When unset
  // it is derived from the request (trust proxy is set, so this is correct
  // behind Render's load balancer).
  partner_public_base_url: process.env.PARTNER_PUBLIC_BASE_URL || '',
  // --- Razorpay subscriptions (web rail) --------------------------------
  // See docs/RAZORPAY-SUBSCRIPTIONS.md. The key ID and plan IDs are not
  // secrets (the key ID is public by design and appears in Checkout), so
  // they live in the deployment env. The key SECRET signs both API calls
  // and payment verifications, and the webhook secret signs webhook
  // deliveries; those two are vault-preferred like every other credential.
  razorpay_key_id: process.env.RAZORPAY_KEY_ID || '',
  razorpay_key_secret: process.env.RAZORPAY_KEY_SECRET || '',
  razorpay_webhook_secret: process.env.RAZORPAY_WEBHOOK_SECRET || '',
  razorpay_plan_monthly: process.env.RAZORPAY_PLAN_MONTHLY || '',
  razorpay_plan_yearly: process.env.RAZORPAY_PLAN_YEARLY || '',
  // Yearly plan priced in US dollars, used for US customers. Optional: when it
  // is empty the server provisions it once through the API and caches the id in
  // app_settings, so the US price works without a dashboard round trip.
  razorpay_plan_yearly_usd: process.env.RAZORPAY_PLAN_YEARLY_USD || '',
  // TEST-mode counterparts, selected by RAZORPAY_MODE=test. Switching mode is an
  // env change, never a code change, so a test key can never meet a live plan id.
  razorpay_key_id_test: process.env.RAZORPAY_KEY_ID_TEST || '',
  razorpay_key_secret_test: process.env.RAZORPAY_KEY_SECRET_TEST || '',
  razorpay_webhook_secret_test: process.env.RAZORPAY_WEBHOOK_SECRET_TEST || '',
  razorpay_plan_yearly_test: process.env.RAZORPAY_PLAN_YEARLY_TEST || '',
  razorpay_plan_yearly_usd_test: process.env.RAZORPAY_PLAN_YEARLY_USD_TEST || '',
  // --- Zoho CRM Plus (website integration) --------------------------------
  // See docs/ZOHO-CRM-INTEGRATION.md.
  //
  // OFF unless ZOHO_CRM_ENABLED=1. A deployment that has not been prepared
  // for this feature therefore behaves EXACTLY as before: no CRM call is
  // made, no route does anything, and no existing behaviour changes.
  //
  // The client id, the client secret and the refresh token are credentials:
  // the secret signs the token exchange and the refresh token IS a long-lived
  // credential, so all three are vault/AWS-preferred like every other secret
  // here. The webhook token is a shared secret that Zoho echoes back on
  // every callback so the receiver can prove the request came from Zoho.
  // The API domains and the webhook URL are not secret.
  zoho_crm_enabled: process.env.ZOHO_CRM_ENABLED || '',
  zoho_client_id: process.env.ZOHO_CLIENT_ID || '',
  zoho_client_secret: process.env.ZOHO_CLIENT_SECRET || '',
  zoho_refresh_token: process.env.ZOHO_REFRESH_TOKEN || '',
  zoho_webhook_token: process.env.ZOHO_WEBHOOK_TOKEN || '',
  zoho_api_domain: process.env.ZOHO_API_DOMAIN || 'https://www.zohoapis.in',
  zoho_accounts_domain: process.env.ZOHO_ACCOUNTS_DOMAIN || 'https://accounts.zoho.in',
  zoho_webhook_base_url: process.env.ZOHO_WEBHOOK_BASE_URL || '',
  // The website contact form. The Turnstile secret is the WEBSITE's secret
  // (the same value the site already holds): this service is where the
  // human check happens, because a Turnstile token is redeemed exactly once
  // and the admin service is the trust boundary for the CRM write.
  turnstile_secret_key: process.env.TURNSTILE_SECRET_KEY || '',
  // Which hostnames a Turnstile token may come from. A site key allowed on
  // several domains would otherwise let a token minted elsewhere through.
  contact_allowed_hostnames:
    process.env.CONTACT_ALLOWED_HOSTNAMES || 'soulfulbhakti.com,www.soulfulbhakti.com',
  // The Lead_Source picklist value that marks a website enquiry.
  zoho_contact_lead_source: process.env.ZOHO_CONTACT_LEAD_SOURCE || 'Web Research',
}

const VAULT_SECRET_KEYS = [
  'admin_token',
  'clerk_secret_key',
  'clerk_publishable_key',
  'r2_account_id',
  'r2_access_key_id',
  'r2_secret_access_key',
  'superwall_webhook_secret',
  'superwall_api_key',
  'google_translate_api_key',
  // Auto-Sync Lyrics (Deepgram). Vault-preferred so a leaked Render env does
  // not hand over a billable third-party credential.
  'deepgram_api_key',
  'openai_api_key',
  // Partner Program secrets. Stored in Vault rather than the deployment env
  // wherever possible, so a leaked Render env is not a leaked KEK.
  //
  // The email keys that used to be listed here are removed with the transport.
  // Keeping them would make /api/partner/config's story harder to trust and
  // would suggest a send path still exists. partner_kek is NOT email-related
  // and remains essential for document upload.
  'partner_kek',
  'partner_ip_salt',
  'partner_admin_alert_email',
  // Razorpay credentials. Vault-preferred so a leaked Render env does not
  // hand over the key that can create charges and verify payments.
  'razorpay_key_secret',
  'razorpay_webhook_secret',
  'razorpay_key_secret_test',
  'razorpay_webhook_secret_test',
  // Zoho CRM Plus credentials for the website integration. Vault-preferred so a
  // leaked deployment env is not a leaked long-lived CRM credential.
  // (The AWS names are mapped in libs/awsSecrets.mjs.)
  'zoho_client_id',
  'zoho_client_secret',
  'zoho_refresh_token',
  'zoho_webhook_token',
]

// Loads each secret from the vault (overriding the env fallback when a
// vault value exists). Runs once at startup before the server listens.
async function loadSecretsFromVault() {
  for (const key of VAULT_SECRET_KEYS) {
    try {
      const { data, error } = await supabase.rpc('get_secret', { p_name: key })
      if (error) {
        console.warn(`[secrets] vault read failed for ${key}: ${error.message}`)
        continue
      }
      if (data) {
        // admin_token is normalized (trimmed) so a stray newline/space in the
        // stored secret cannot lock the admin out. Other secrets are opaque.
        secrets[key] = key === 'admin_token' ? normalizeAdminToken(data) : data
        console.log(`[secrets] ${key} loaded from vault`)
      }
    } catch (err) {
      console.warn(`[secrets] vault error for ${key}: ${err.message}`)
    }
  }
}

// Optional AWS Secrets Manager source. ENABLED ONLY BY AWS_SECRETS_ENABLED=1.
//
// When it is on, AWS values are applied AFTER the vault, so AWS is the
// authoritative store and the vault stays as the fallback for anything AWS
// cannot supply. When it is off, this returns immediately and the module is
// never even imported, so behaviour is byte-identical to before.
//
// Fail-closed and never fatal: a missing SDK, a timeout, AccessDenied or a
// deleted secret all leave the vault/env values in place. Secret VALUES are
// never logged - only names and short error codes.
async function loadSecretsFromAws() {
  if (process.env.AWS_SECRETS_ENABLED !== '1') return
  try {
    const { loadAwsSecrets, createAwsSecretsClient, resolveAwsNames, resolveAwsRegion } =
      await import('./libs/awsSecrets.mjs')
    const region = resolveAwsRegion()
    const built = await createAwsSecretsClient({ region })
    if (!built) {
      console.warn('[secrets] aws disabled: @aws-sdk/client-secrets-manager is not installed')
      return
    }
    // AWS names follow the account's `service/api-key` convention; the internal
    // keys keep their existing names, so only the lookup name is translated.
    const mapping = resolveAwsNames(VAULT_SECRET_KEYS)
    const res = await loadAwsSecrets({
      names: mapping.map((m) => m.aws),
      client: built.client,
      GetSecretValueCommand: built.GetSecretValueCommand,
    })
    for (const m of mapping) {
      const value = res.values[m.aws]
      if (value === undefined) continue
      secrets[m.internal] = m.internal === 'admin_token' ? normalizeAdminToken(value) : value
      console.log(`[secrets] ${m.internal} loaded from aws (${region}, ${m.aws})`)
    }
    for (const f of res.failed) {
      console.warn(`[secrets] aws read failed for ${f.name}: ${f.reason}`)
    }
  } catch (err) {
    console.warn(`[secrets] aws error (continuing with vault/env): ${err.message}`)
  }
}

const app = express()
app.set('trust proxy', 1)
app.use(cors())

// ------------------------------------------------------------------
// Referral / Affiliate program
// ------------------------------------------------------------------
//
// Trust model (see migrations/003_referrals.sql):
//  - Referral codes and attribution are created by the app via the local
//    Dart server calling SECURITY DEFINER RPCs (get_or_create_referral_code,
//    record_referral_attribution, get_referral_summary). Those RPCs only
//    allow a user to create/read their OWN code and to record the
//    "new user signed up with this code" attribution once.
//  - Commission is credited EXCLUSIVELY here, from Superwall webhooks that
//    have passed Svix HMAC verification. The app can never self-credit.
//
// Commission percentages are read from the `commission_rates` table so the
// business model can change without a release. Payouts are tracked as
// `status = 'pending'` (track-first); no money moves in this server.

// --- Superwall webhook (raw body required for Svix verification) ---
// Must be parsed as raw BEFORE the global express.json() so the HMAC
// signature is computed over the exact bytes Superwall sent.
app.post('/api/superwall/webhook', express.raw({ type: 'application/json' }), async (req, res) => {
  const payload = req.body
  const headers = {
    'svix-id': req.headers['svix-id'],
    'svix-timestamp': req.headers['svix-timestamp'],
    'svix-signature': req.headers['svix-signature'],
  }
  const secret = secrets.superwall_webhook_secret

  try {
    if (!secret) {
      console.error('[webhook] SUPERWALL_WEBHOOK_SECRET not configured')
      return res.status(503).json({ error: 'webhook not configured' })
    }
    if (!payload || !headers['svix-id'] || !headers['svix-timestamp'] || !headers['svix-signature']) {
      return res.status(400).json({ error: 'missing webhook headers or body' })
    }
    if (!verifySvixWebhook(payload, headers, secret)) {
      return res.status(400).json({ error: 'webhook verification failed' })
    }

    const event = JSON.parse(payload.toString())
    await handleSuperwallEvent(event)
    res.json({ status: 'ok' })
  } catch (err) {
    console.error('[webhook] error:', err)
    res.status(400).json({ error: 'webhook processing failed' })
  }
})

// --- Referral code + summary (for the admin/referrer view) ---
//
// These three routes are the ORIGINAL migration-003 surface, kept for older
// clients. They are unauthenticated, so they must not be a way around the rule
// the rest of the app follows: a referral code belongs to a PAID subscriber
// (owner instruction, 2026-12-12).
//
// The code route used to call get_or_create_referral_code() for ANY user id,
// which both minted a code for a non-subscriber and handed it to an anonymous
// caller - the exact thing migration 068 closes on the read side. It now returns
// the code only when the user is entitled on either rail, and answers
// `{code: null}` (HTTP 200) rather than an error, so an older client degrades to
// "no referral card" instead of showing a failure.
app.get('/api/referrals/:userId/code', async (req, res, next) => {
  try {
    const userId = String(req.params.userId || '').trim()
    if (!userId) return res.status(400).json({ error: 'userId required' })

    const entitlement = await readEntitlement(userId)
    if (!entitlement.active) return res.json({ code: null })

    const { data, error } = await supabase.rpc('get_or_create_referral_code', { p_user_id: userId })
    if (error) return res.status(500).json({ error: error.message })
    res.json({ code: data })
  } catch (err) { next(err) }
})

app.get('/api/referrals/:userId/summary', async (req, res, next) => {
  try {
    const { data, error } = await supabase.rpc('get_referral_summary', { p_user_id: req.params.userId })
    if (error) return res.status(500).json({ error: error.message })
    res.json(Array.isArray(data) && data.length ? data[0] : { code: null, referral_count: 0, pending_amount: 0, credited_amount: 0, total_amount: 0 })
  } catch (err) { next(err) }
})

// The app's local server uses the RPC endpoints directly; expose a small
// HTTP alias so non-Dart clients can attribute too (optional).
app.post('/api/referrals/attribute', async (req, res, next) => {
  try {
    const { code, referredUserId } = req.body || {}
    if (!code || !referredUserId) return res.status(400).json({ error: 'code and referredUserId required' })
    const { data, error } = await supabase.rpc('record_referral_attribution', {
      p_code: code,
      p_referred_user_id: referredUserId,
    })
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: data })
  } catch (err) { next(err) }
})

// Verifies a Superwall (Svix-delivered) webhook using the signing secret.
// Implements the official manual verification algorithm (Superwall docs:
// "Verify Webhook Requests"): HMAC-SHA256 over `${svix-id}.${timestamp}.${body}`.
function verifySvixWebhook(payload, headers, secret) {
  const msgId = headers['svix-id']
  const msgTimestamp = headers['svix-timestamp']
  const msgSignature = headers['svix-signature']

  const timestamp = parseInt(msgTimestamp, 10)
  const now = Math.floor(Date.now() / 1000)
  if (Number.isNaN(timestamp) || now - timestamp > 300) {
    return false // reject replay / stale events (>5 min)
  }

  const signedContent = `${msgId}.${msgTimestamp}.${payload.toString()}`
  const secretBytes = Buffer.from(secret.split('_')[1] || secret, 'base64')
  const signature = crypto
    .createHmac('sha256', secretBytes)
    .update(signedContent)
    .digest('base64')

  const expected = `v1,${signature}`
  const passed = (msgSignature || '').split(' ')
  return passed.some((sig) => {
    try {
      return crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(expected))
    } catch {
      return false
    }
  })
}

// ------------------------------------------------------------------
// Superwall webhook payloads: legacy AND V2
// ------------------------------------------------------------------
// Legacy: { timestamp, data: { id, name, store, productId, price, ... } }
// V2:     { id, api_version, type, occurred_at, app_user_id, event_data,
//           subscription, previous, subscriber, transfer }
// Official docs: https://superwall.com/docs/integrations/webhooks/v2
//
// BOTH shapes reach this one route (the dashboard can run a legacy webhook
// alongside a V2 one), so every field read goes through one normaliser and the
// handlers never care which format arrived. V2 also carries a `subscription`
// snapshot, which is the CURRENT state and therefore a better source for the
// stored row than the event that triggered it - the docs say to grant or
// revoke access from that snapshot, whatever the event type.

/** True when the payload is a Superwall Webhooks V2 event. */
function isSuperwallV2Payload(event) {
  if (!event || typeof event !== 'object') return false
  return Boolean(event.event_data || event.api_version || event.subscriber || event.subscription)
}

/** `soulful_yearly:soulful-yearly` -> `soulful_yearly` (the Play product id). */
function baseProductId(value) {
  const s = String(value || '')
  const i = s.indexOf(':')
  return i > 0 ? s.slice(0, i) : s
}

function msToIso(ms) {
  const n = Number(ms)
  return Number.isFinite(n) && n > 0 ? new Date(n).toISOString() : null
}

/**
 * Normalises legacy and V2 payloads into the shape the handlers use:
 * { v2, data, subscription, transfer }.
 */
function normalizeSuperwallEvent(event) {
  if (!isSuperwallV2Payload(event)) {
    return { v2: false, data: event?.data || null, subscription: null, transfer: null }
  }
  const ed = event.event_data || {}
  const sub = event.subscription || null
  return {
    v2: true,
    data: {
      id: event.id || ed.id || null,
      name: event.type || ed.name || null,
      store: ed.store || (sub?.store === 'play-store' ? 'PLAY_STORE' : null),
      environment: ed.environment || (sub?.environment === 'live' ? 'PRODUCTION' : null),
      productId: baseProductId(ed.product_id || sub?.product_id),
      price: ed.price ?? null,
      priceInPurchasedCurrency: ed.price_in_purchased_currency ?? null,
      periodType: ed.period_type ?? null,
      newProductId: ed.new_product_id ? baseProductId(ed.new_product_id) : null,
      // CASE MATTERS. Observed in production: V2 lowercases every identity
      // field (app_user_id, subscriber.app_user_id, aliases) while
      // `event_data.original_app_user_id` keeps the true Clerk casing. Clerk
      // ids are case-sensitive, so the mixed-case value is the only one that
      // matches our rows: prefer it, then the subscriber block, then the
      // envelope id.
      originalAppUserId:
        ed.original_app_user_id ||
        event.subscriber?.original_app_user_id ||
        event.app_user_id ||
        null,
      appUserId:
        ed.original_app_user_id ||
        event.subscriber?.original_app_user_id ||
        event.app_user_id ||
        null,
      purchasedAt: ed.purchased_at ?? null,
      expirationAt: ed.expiration_at ?? null,
      isRefund: ed.is_refund === true || event.type === 'refund',
      ts: ed.ts || event.occurred_at || null,
      // The store subscription id (V2) / original transaction id (legacy).
      // Used for the one-owner rule: a Play subscription belongs to ONE account.
      subscriptionId: sub?.subscription_id || ed.original_transaction_id || ed.transaction_id || null,
    },
    subscription: sub,
    transfer: event.transfer || null,
  }
}

/**
 * Maps a Superwall event to the stored Play subscription state, mirroring the
 * Razorpay grace table (docs/RAZORPAY-SUBSCRIPTIONS.md §6.4).
 * Returns null when the event carries no state change for this rail.
 */
function playStateForEvent(data) {
  const name = String(data?.name || '')
  const price = Number(data?.price)
  // A refund arrives as a negative-price event or an explicit is_refund flag:
  // never keep it active.
  if (data?.isRefund === true) return 'refunded'
  if (Number.isFinite(price) && price < 0) return 'refunded'
  switch (name) {
    case 'initial_purchase':
    case 'renewal':
    case 'uncancellation':
    case 'billing_issue':
    case 'non_renewing_purchase':
    case 'subscription_extended':
      return 'active'
    // The OLD plan retires at the moment of a product change; the new plan
    // gets its own active row below.
    case 'product_change':
    case 'cancellation':
      return 'cancelled'
    case 'subscription_paused':
      return 'paused'
    case 'expiration':
      return 'expired'
    case 'refund':
      return 'refunded'
    default:
      return null
  }
}

/**
 * State from the V2 `subscription` snapshot when it is present (the current
 * truth), otherwise from the event itself (legacy, or V2 without a snapshot).
 */
function playStateFromEventOrSnapshot(data, subscription) {
  if (subscription && subscription.state) {
    if (subscription.is_active === true) return 'active'
    if (subscription.state === 'revoked') return 'refunded'
    if (subscription.state === 'expired') return 'expired'
    if (subscription.state === 'inGracePeriod' || subscription.state === 'inBillingRetryPeriod') {
      return 'active'
    }
    if (subscription.state === 'active') return 'active'
    return playStateForEvent(data)
  }
  return playStateForEvent(data)
}

/** One guarded upsert, shared by every path below. Returns true on success. */
async function upsertPlayRow({
  userId,
  productId,
  status,
  currentStart,
  currentEnd,
  eventId,
  eventName,
  eventTs,
  store,
  environment,
  subscriptionId = null,
  raw = {},
}) {
  const { error } = await supabase.rpc('play_subscription_upsert', {
    p_user_id: userId,
    p_product_id: productId,
    p_status: status,
    p_current_start: currentStart,
    p_current_end: currentEnd,
    p_store: store,
    p_environment: environment,
    p_last_event_id: String(eventId || ''),
    p_last_event_name: String(eventName || ''),
    p_event_ts: eventTs,
    // The store subscription id drives the one-owner rule (migration 049): a
    // subscription already entitled for another account is not granted again.
    p_subscription_id: subscriptionId ? String(subscriptionId) : null,
    // Ids and amounts only - no PII (same rule as the webhook log).
    p_raw: raw,
  })
  if (error) {
    console.error('[webhook] play_subscription_upsert failed:', error.message)
    return false
  }
  console.log(
    `[webhook] play state ${eventName} -> ${status} for ${userId.slice(0, 12)}… (${productId})`,
  )

  // The purchase moment itself: an Android buyer owns their referral code
  // immediately, without having to open any other screen. readEntitlement() would
  // also mint it on the next entitlement check, so this is the faster half of the
  // same guarantee; `get_or_create_referral_code` is idempotent and this helper
  // never throws, so a referral problem cannot fail the webhook.
  if (status === 'active') await ensureReferralAffiliate(userId)

  return true
}

/**
 * Persists one Play subscription state change (legacy or V2).
 * Never throws: a state write must not break the commission path or the
 * webhook acknowledgement.
 */
async function persistPlaySubscriptionEvent(normalized) {
  if (!normalized) return
  const { data, subscription, transfer } = normalized
  if (!data) return
  try {
    const store = String(
      data.store || (subscription?.store === 'play-store' ? 'PLAY_STORE' : ''),
    )
    if (store !== 'PLAY_STORE') return
    const environment = String(
      data.environment ||
        (subscription?.environment === 'live' ? 'PRODUCTION' : subscription?.environment || 'PRODUCTION'),
    )
    if (environment === 'SANDBOX' && process.env.SUPERWALL_ALLOW_SANDBOX !== '1') {
      return
    }

    const name = String(data.name || '')
    const eventTs = msToIso(data.ts || data.purchasedAt) || new Date().toISOString()

    // A transferred subscription changes owner: revoke the old row and grant
    // the new one (docs: remove access from transfer.from_app_user_id and
    // grant it to transfer.to_app_user_id).
    if (name === 'transferred' && transfer) {
      const productId = baseProductId(subscription?.product_id || data.productId)
      const fromId = String(transfer.from_app_user_id || '')
      const toId = String(transfer.to_app_user_id || '')
      if (!productId) return
      if (fromId.startsWith('user_')) {
        await upsertPlayRow({
          userId: fromId,
          productId,
          status: 'cancelled',
          currentStart: null,
          currentEnd: eventTs,
          eventId: data.id,
          eventName: 'transferred',
          eventTs,
          store,
          environment,
          subscriptionId: subscription?.subscription_id || data.subscriptionId || null,
          raw: { source: 'transfer_out', productId, store, environment },
        })
      }
      if (toId.startsWith('user_')) {
        await upsertPlayRow({
          userId: toId,
          productId,
          status: 'active',
          currentStart: msToIso(subscription?.starts_at),
          currentEnd: subscription?.is_lifetime ? null : msToIso(subscription?.expires_at),
          eventId: data.id,
          eventName: 'transferred',
          eventTs,
          store,
          environment,
          subscriptionId: subscription?.subscription_id || data.subscriptionId || null,
          raw: { source: 'transfer_in', productId, store, environment },
        })
      }
      return
    }

    // Only Clerk accounts can be entitled server-side. Superwall also reports
    // the ANONYMOUS device user (an alias id) - persist nothing for it, or an
    // anonymous row could later be mistaken for an account's entitlement.
    const userId = String(data.originalAppUserId || data.appUserId || '')
    if (!userId.startsWith('user_')) {
      console.log('[webhook] play state skipped: not a Clerk user id')
      return
    }

    const status = playStateFromEventOrSnapshot(data, subscription)
    if (!status) return

    const productId = baseProductId(subscription?.product_id || data.productId)
    if (!productId) return

    // Prefer the V2 snapshot for dates when it is present: it is the CURRENT
    // period, not the period the triggering event described.
    const currentStart = subscription
      ? msToIso(subscription.starts_at)
      : msToIso(data.purchasedAt)
    const endMs = subscription ? subscription.expires_at : data.expirationAt
    const currentEnd =
      subscription?.is_lifetime === true
        ? null
        : msToIso(endMs) || (subscription ? null : msToIso(data.expirationAt))
    // On a product change the OLD plan retires at the switch moment (its own
    // expiry would otherwise keep it "cancelled but still in period").
    const isProductChange = name === 'product_change'

    await upsertPlayRow({
      userId,
      productId,
      status,
      currentStart,
      currentEnd: isProductChange ? eventTs : currentEnd,
      eventId: data.id,
      eventName: name,
      eventTs,
      store,
      environment,
      subscriptionId: subscription?.subscription_id || data.subscriptionId || null,
      raw: {
        name,
        productId,
        store,
        environment,
        periodType: data.periodType ?? null,
        price: data.price ?? null,
        expirationAt: data.expirationAt ?? null,
        snapshotState: subscription?.state ?? null,
      },
    })

    // A product change retires the previous product's row (the upsert above
    // already wrote it as 'cancelled') and gives the new plan its own active
    // row, so the old plan can never stay "active" forever.
    if (isProductChange) {
      const newProductId = String(data.newProductId || '')
      if (newProductId && newProductId !== productId) {
        await upsertPlayRow({
          userId,
          productId: newProductId,
          status: 'active',
          currentStart: currentStart || eventTs,
          currentEnd: subscription ? currentEnd : msToIso(data.expirationAt),
          eventId: data.id,
          eventName: name,
          eventTs,
          store,
          environment,
          subscriptionId: subscription?.subscription_id || data.subscriptionId || null,
          raw: { name, productId: newProductId, store, environment, source: 'product_change_in' },
        })
      }
    }
  } catch (err) {
    console.error('[webhook] play state persistence failed:', err.message)
  }
}
// ------------------------------------------------------------------
// Superwall API sync (migration 046, self-heal)
// ------------------------------------------------------------------
// The webhook is the durable stream, but it only starts writing rows the day
// it is deployed: every Play subscriber from before that day has no
// play_subscriptions row until their next renewal. Instead of waiting, the
// server asks Superwall's official API (GET /v3/users/{app_user_id}/subscriptions,
// organization API key with the users:read scope) for the requesting user's
// Play state and writes it through the SAME guarded upsert the webhook uses.
//
// Triggers (never on every request):
//   * the user has no Play row at all (new sign-in, pre-migration subscriber);
//   * the newest row was written by hand (last_event_name is null, e.g. the
//     Option A manual insert) - the API's truth corrects it;
//   * the newest row is older than PLAY_SYNC_STALE_MS (drift repair).
// A sync happens at most once per 24 h per user per server instance; failures
// retry after 2 minutes. It is fail-open: a Superwall outage or a missing key
// never blocks an entitlement answer, and it never deletes rows.
const SUPERWALL_API_BASE_URL = (
  process.env.SUPERWALL_API_BASE_URL || 'https://api.superwall.com'
).replace(/\/+$/, '')
const SUPERWALL_API_TIMEOUT_MS =
  Number(process.env.SUPERWALL_API_TIMEOUT_MS) > 0
    ? Number(process.env.SUPERWALL_API_TIMEOUT_MS)
    : 3000
const PLAY_SYNC_OK_TTL_MS = 24 * 60 * 60 * 1000
const PLAY_SYNC_FAIL_TTL_MS = 2 * 60 * 1000
const PLAY_SYNC_STALE_MS = 30 * 24 * 60 * 60 * 1000
const playSyncNextCheck = new Map()
const playSyncInFlight = new Set()
let syncMisconfigWarned = false

function superwallSyncConfigured() {
  return Boolean(secrets.superwall_api_key) && Boolean(secrets.superwall_application_id)
}

function playSyncDueFor(userId, rows) {
  if (!Array.isArray(rows) || rows.length === 0) return true
  const newest = rows[0]
  // A row written by hand (no webhook/API event name) is exactly what the API
  // sync must verify and, when Superwall disagrees, correct.
  if (!newest?.last_event_name) return true
  const ts = newest?.event_ts ? Date.parse(newest.event_ts) : NaN
  if (!Number.isFinite(ts)) return true
  return Date.now() - ts > PLAY_SYNC_STALE_MS
}

/** Superwall subscription state -> the play_subscriptions status. */
function playStatusFromSuperwall(sub) {
  if (sub?.state === 'revoked') return 'refunded'
  if (sub?.is_active === true) return 'active'
  return 'expired'
}

/**
 * Writes the flat referral credit for a Play subscription the API sync just
 * discovered. The webhook is the primary path, but it can be lost (secret
 * rotation, an outage, or a payload-format mismatch on the receiving side),
 * and an entitlement that self-heals without its credit would silently rob
 * the referrer. Idempotent by construction: the database allows ONE credit
 * per referred user for the Play products and answers false on any repeat.
 */
async function creditReferralForSyncedPlay(userId, productId, planPrice) {
  try {
    const { data, error } = await supabase.rpc('credit_referral_commission', {
      p_referred_user_id: userId,
      p_product_id: productId,
      p_plan_price: Number.isFinite(Number(planPrice)) ? Number(planPrice) : 0,
      p_rate_percent: 0,
      // Stable id: the database's one-per-referred-user guard decides, so a
      // repeat call can never create a second row.
      p_source_event_id: `api_sync:${userId}:${productId}`,
    })
    if (error) {
      console.error('[superwall-sync] referral credit failed:', error.message)
    } else if (data === true) {
      console.log(
        `[superwall-sync] referral credited for ${userId.slice(0, 12)}… (${productId})`,
      )
    }
  } catch (err) {
    console.error('[superwall-sync] referral credit failed:', err.message)
  }
}

/**
 * Reads the user's Play subscriptions from Superwall and upserts them.
 * Never throws; bounded by SUPERWALL_API_TIMEOUT_MS; throttled per user.
 */
async function syncPlayStateForUser(userId, { force = false } = {}) {
  if (!userId || !userId.startsWith('user_')) return
  if (!superwallSyncConfigured()) return
  if (playSyncInFlight.has(userId)) return

  // The v3 endpoint takes the NUMERIC application id (52776), not the bundle
  // id (com.soulfulbhakti.app); a bundle id is rejected with HTTP 400 and the
  // sync would silently produce nothing. Say so loudly, once per process, so
  // a wrong deployment value is never mistaken for "user has no subscription".
  const appIdRaw = String(secrets.superwall_application_id || '')
  if (!/^\d+$/.test(appIdRaw)) {
    if (!syncMisconfigWarned) {
      syncMisconfigWarned = true
      console.warn(
        `[superwall-sync] SUPERWALL_APPLICATION_ID must be the NUMERIC application id (e.g. 52776), got "${appIdRaw.slice(0, 40)}" - sync disabled until fixed`,
      )
    }
    return
  }

  const due = playSyncNextCheck.get(userId)
  if (!force && due && Date.now() < due) return

  if (!force) {
    const { data, error } = await supabase
      .from('play_subscriptions')
      .select('product_id, status, current_start, current_end, last_event_id, last_event_name, event_ts')
      .eq('user_id', userId)
      .order('updated_at', { ascending: false })
    // Only a SUCCESSFUL read may prove "not due". A read error must fall
    // through to the fetch: the sync is throttled, and skipping it silently
    // would leave the user without a backfill for the whole TTL window.
    if (!error && !playSyncDueFor(userId, Array.isArray(data) ? data : [])) {
      playSyncNextCheck.set(userId, Date.now() + PLAY_SYNC_OK_TTL_MS)
      return
    }
  }

  playSyncInFlight.add(userId)
  try {
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(), SUPERWALL_API_TIMEOUT_MS)
    let res
    try {
      res = await fetch(
        `${SUPERWALL_API_BASE_URL}/v3/users/${encodeURIComponent(userId)}/subscriptions?application_id=${encodeURIComponent(
          secrets.superwall_application_id,
        )}`,
        {
          headers: { Authorization: `Bearer ${secrets.superwall_api_key}` },
          signal: controller.signal,
        },
      )
    } finally {
      clearTimeout(timer)
    }

    if (!res.ok) {
      // 404 = Superwall has never seen this user: nothing to write. 401/403 =
      // key/scope misconfigured, 429 = rate limited, 5xx = outage. Never block
      // the caller; retry after the short failure TTL.
      if (res.status !== 404) {
        console.warn(`[superwall-sync] HTTP ${res.status} for ${userId.slice(0, 12)}…`)
      }
      playSyncNextCheck.set(userId, Date.now() + PLAY_SYNC_FAIL_TTL_MS)
      return
    }

    const payload = await res.json().catch(() => null)
    const list = Array.isArray(payload?.data) ? payload.data : []
    const nowIso = new Date().toISOString()
    let wrote = 0
    const activePlay = []
    for (const sub of list) {
      if (String(sub?.store) !== 'PLAY_STORE') continue
      // Superwall's API returns `soulful_yearly:soulful-yearly`; the database
      // and the referral program key off the Play product id itself.
      const productId = baseProductId(sub.product_id)
      if (!productId) continue
      const status = playStatusFromSuperwall(sub)
      const { error } = await supabase.rpc('play_subscription_upsert', {
        p_user_id: userId,
        p_product_id: productId,
        p_status: status,
        p_current_start: sub.starts_at || sub.original_purchase_date || null,
        p_current_end: sub.is_lifetime ? null : sub.expires_at || null,
        p_store: 'PLAY_STORE',
        p_environment: 'PRODUCTION',
        p_last_event_id: `api_sync_${sub.subscription_id || ''}`,
        p_last_event_name: 'api_sync',
        p_event_ts: nowIso,
        // One-owner rule (migration 049): the sync must never hand a second
        // account a subscription that another account already holds.
        p_subscription_id: sub.subscription_id || null,
        p_raw: { source: 'api_sync', state: sub.state ?? null, productId, store: sub.store },
      })
      if (!error) wrote++
      // The credit decision follows SUPERWALL's state, not the success of the
      // local state write: a transient upsert failure must not also lose the
      // reward, and the credit itself is idempotent.
      if (status === 'active') activePlay.push({ productId, amount: sub.amount })
    }
    playSyncNextCheck.set(userId, Date.now() + PLAY_SYNC_OK_TTL_MS)
    if (wrote > 0) {
      console.log(`[superwall-sync] ${userId.slice(0, 12)}… -> ${wrote} Play row(s) from Superwall`)
    }
    // The entitlement now agrees with Superwall; make sure its referral credit
    // exists too, in case the webhook for this purchase never landed.
    for (const row of activePlay) {
      await creditReferralForSyncedPlay(userId, row.productId, row.amount)
    }
  } catch (err) {
    // Timeout/abort, DNS, TLS: fail open, retry soon.
    console.warn(
      `[superwall-sync] failed for ${userId.slice(0, 12)}…: ${err?.name || err?.message || err}`,
    )
    playSyncNextCheck.set(userId, Date.now() + PLAY_SYNC_FAIL_TTL_MS)
  } finally {
    playSyncInFlight.delete(userId)
  }
}

// Handles a verified Superwall subscription event: persists the Play
// subscription STATE (migration 046) and credits a commission when a referred
// user (coupon affiliate first, then in-app referral) makes a qualifying
// purchase.
async function handleSuperwallEvent(event) {
  // ONE normaliser for both payload shapes (legacy `data` and V2
  // `event_data` + `subscription`), so everything below reads one contract.
  const normalized = normalizeSuperwallEvent(event)
  const data = normalized.data
  if (!data) return

  const name = data.name
  const store = data.store
  const environment = data.environment
  const referredUserId = data.originalAppUserId || data.appUserId
  const productId = data.productId
  const sourceEventId = data.id

  // Log EVERY event before any filter runs. Without this, a purchase that is
  // dropped (sandbox, trial, wrong store, unusable price, missing ids) leaves
  // no trace at all, which makes "the commission never appeared" impossible to
  // diagnose. Ids and amounts only - no PII.
  console.log(
    '[webhook] event name=%s store=%s env=%s product=%s price=%s period=%s user=%s',
    name,
    store,
    environment,
    productId ?? '-',
    data.price ?? '-',
    data.periodType ?? '-',
    referredUserId ?? '-',
  )

  // Persist the Play subscription STATE first, before any commission filter:
  // a cancellation, expiration or refund must reach the entitlement tables
  // even though those events never earn commission. No-op for non-Play
  // events and for anonymous users.
  await persistPlaySubscriptionEvent(normalized)

  // Admin bookkeeping (migration 047), also unfiltered: the email a subscriber
  // signed up with, and the store order id of every purchase, so the admin
  // directory can answer "which affiliate brought which paying customer".
  // V2 carries the attributes under `subscriber`; legacy under userAttributes.
  {
    const raw = normalized.v2 ? null : event?.data
    const attrs = (normalized.v2 ? event?.subscriber?.attributes : raw?.userAttributes) || {}
    const pick = (v) => (v && typeof v === 'object' && 'value' in v ? v.value : v)
    const email = pick(attrs.email)
    const displayName = pick(attrs.name) || pick(attrs.username)
    if (email || displayName) {
      await upsertUserDirectory(
        String(data.originalAppUserId || data.appUserId || ''),
        { email, name: displayName, source: 'superwall-webhook' },
      )
    }
    const orderId =
      normalized.v2
        ? (event?.event_data?.original_transaction_id || event?.subscription?.subscription_id || null)
        : (data.originalTransactionId || data.transactionId || null)
    if (orderId && data.productId) {
      await recordReferralPurchase({
        userId: String(data.originalAppUserId || data.appUserId || ''),
        orderId,
        productId: String(data.productId),
        rail: String(data.store) === 'PLAY_STORE' ? 'play' : 'web',
        amount: Number(data.priceInPurchasedCurrency ?? data.price),
        occurredAt: msToIso(data.ts || data.purchasedAt) || new Date().toISOString(),
        status: 'processed',
        sourceEventId: `evt:${String(data.id || orderId)}`,
      })
    }
  }

  // Only production Google Play purchases count. Never credit trials, intro
  // offers, cancellations, refunds (negative price) or billing issues.
  //
  // Sandbox is refused by default. SUPERWALL_ALLOW_SANDBOX=1 exists ONLY so a
  // licence-tester purchase can be credited while testing the referral rail;
  // leave it unset in normal operation.
  if (environment === 'SANDBOX' && process.env.SUPERWALL_ALLOW_SANDBOX !== '1') {
    console.log('[webhook] skipped: sandbox purchase (SUPERWALL_ALLOW_SANDBOX is not 1)')
    return
  }
  if (store !== 'PLAY_STORE' && store !== 'STRIPE') {
    console.log('[webhook] skipped: store=%s', store)
    return
  }
  if (name !== 'initial_purchase' && name !== 'renewal' && name !== 'non_renewing_purchase') {
    console.log('[webhook] skipped: event name=%s', name)
    return
  }
  // NaN must not pass the `<= 0` guard (`NaN <= 0` is false) — reject any
  // non-finite price, then any non-positive price.
  const price = Number(data.price)
  if (!Number.isFinite(price) || price <= 0) {
    console.log('[webhook] skipped: unusable price=%s', data.price)
    return
  }
  if (data.periodType === 'TRIAL' || data.periodType === 'INTRO') {
    console.log('[webhook] skipped: periodType=%s', data.periodType)
    return
  }
  if (!referredUserId || !productId || !sourceEventId) {
    console.log('[webhook] skipped: missing ids (user/product/event)')
    return
  }

  // Look up the commission rate for this plan (server-side, authoritative).
  // Only the coupon-affiliate rail uses the percentage. The user referral rail
  // credits the FLAT referral_program_config amount (migration 042), so a
  // missing rate row must never silently kill a referral credit - it only
  // skips the affiliate branch.
  let ratePercent = null
  const { data: rateRows, error: rateError } = await supabase
    .from('commission_rates')
    .select('rate_percent')
    .eq('product_id', productId)
    .maybeSingle()
  if (rateError) {
    console.log(`[webhook] commission_rates lookup failed for ${productId}: ${rateError.message}`)
  } else if (rateRows) {
    ratePercent = Number(rateRows.rate_percent)
  } else {
    console.log(
      `[webhook] no commission rate for product ${productId} — affiliate rail skipped, referral rail still runs`,
    )
  }

  // Amount in INR as billed. Webhook `price` is USD-normalized; the store
  // price in the user's currency is the source of truth for a ₹-priced app.
  const planPrice = Number(data.priceInPurchasedCurrency ?? data.price)

  // Before judging the REFERRER, self-heal their Play state from Superwall:
  // a pre-migration Play subscriber has no local row yet, and the credit rule
  // requires an active referrer. Fail-open and bounded (see syncPlayStateForUser).
  const { data: attribution } = await supabase
    .from('referral_attributions')
    .select('referrer_user_id')
    .eq('referred_user_id', referredUserId)
    .maybeSingle()
  const referrerId = attribution?.referrer_user_id
  if (referrerId) {
    await syncPlayStateForUser(String(referrerId))
  }

  // 1) Try the coupon affiliate program first. If the purchaser redeemed an
  //    affiliate coupon code in-app, the affiliate earns the commission.
  //    `credit_affiliate_commission` returns false when there is no coupon
  //    attribution for this user, in which case we fall back to the in-app
  //    referral program below.
  if (ratePercent != null) {
    const { data: affiliateOk, error: affiliateError } = await supabase.rpc(
      'credit_affiliate_commission',
      {
        p_purchaser_user_id: referredUserId,
        p_product_id: productId,
        p_plan_price: planPrice,
        p_rate_percent: ratePercent,
        p_source_event_id: sourceEventId,
      }
    )
    if (affiliateError) {
      console.error('[webhook] credit_affiliate_commission failed:', affiliateError.message)
    } else if (affiliateOk) {
      console.log(`[webhook] affiliate commission credited for ${referredUserId} (${productId}): ok=${affiliateOk}`)
      return
    }
  }

  // 2) Fall back to the in-app referral program (flat Rs.51, once per
  //    referred user, referrer must be active on either rail - migrations
  //    042 + 046). The rate is passed for signature compatibility only.
  const { data: ok, error } = await supabase.rpc('credit_referral_commission', {
    p_referred_user_id: referredUserId,
    p_product_id: productId,
    p_plan_price: planPrice,
    p_rate_percent: ratePercent ?? 0,
    p_source_event_id: sourceEventId,
  })
  if (error) {
    console.error('[webhook] credit_referral_commission failed:', error.message)
  } else {
    console.log(`[webhook] commission credited for ${referredUserId} (${productId}): ok=${ok}`)
  }
}

// ------------------------------------------------------------------
// Razorpay subscriptions (the web rail)
// ------------------------------------------------------------------
//
// SCOPE / POLICY. The Play-distributed app may not sell its digital
// subscription through anything but Google Play Billing (or Play's India
// alternative-billing programme). These routes therefore serve purchases
// made OUTSIDE the app — a web funnel, or a payment link an admin sends to
// a user. The app consumes only GET /api/razorpay/entitlement, which reads
// a row written here. See docs/RAZORPAY-SUBSCRIPTIONS.md §2.
//
// TRUST. Every write is derived from a Razorpay-signed payload or an
// authenticated Razorpay API call:
//   * webhook  -> verified HMAC over the raw body, then row upsert
//   * verify   -> verified payment signature, then re-read from the API
//   * create   -> authenticated Clerk user, never a client-supplied user id
// The client response is never trusted on its own, and entitlement is
// never granted from the app.

let razorpay = null
let razorpayPlans = { monthly: '', yearly: '', yearly_usd: '' }
let razorpayMode = 'live'

function initRazorpay() {
  // RAZORPAY_MODE selects the credential pair: "test" uses the *_TEST variables
  // (and razorpay/key-secret-test), anything else uses the live pair.
  const mode = String(process.env.RAZORPAY_MODE || 'live').toLowerCase() === 'test' ? 'test' : 'live'
  razorpayMode = mode
  const keyId = mode === 'test' ? secrets.razorpay_key_id_test : secrets.razorpay_key_id
  const keySecret = mode === 'test' ? secrets.razorpay_key_secret_test : secrets.razorpay_key_secret
  const webhookSecret =
    mode === 'test' ? secrets.razorpay_webhook_secret_test : secrets.razorpay_webhook_secret
  const planYearly = mode === 'test' ? secrets.razorpay_plan_yearly_test : secrets.razorpay_plan_yearly
  const planYearlyUsd =
    mode === 'test' ? secrets.razorpay_plan_yearly_usd_test : secrets.razorpay_plan_yearly_usd
  razorpayPlans = {
    monthly: mode === 'test' ? '' : secrets.razorpay_plan_monthly || '',
    yearly: planYearly || '',
    yearly_usd: planYearlyUsd || '',
  }
  console.log('[razorpay] mode=' + mode)
  if (!keyId || !keySecret) {
    razorpay = null
    console.warn('[razorpay] disabled: RAZORPAY_KEY_ID / RAZORPAY_KEY_SECRET not configured')
    return
  }
  try {
    razorpay = createRazorpayClient({
      keyId,
      keySecret,
      webhookSecret: webhookSecret || '',
      plans: razorpayPlans,
    })
    const configuredPlans = Object.entries(razorpayPlans)
      .filter(([, id]) => id)
      .map(([slug]) => slug)
    console.log(`[razorpay] configured plans=${configuredPlans.join(',') || 'none'}`)
    if (!secrets.razorpay_webhook_secret) {
      console.warn('[razorpay] RAZORPAY_WEBHOOK_SECRET is missing — the webhook will reject every event')
    }
    if (configuredPlans.length === 0) {
      console.warn('[razorpay] no plan ids configured (RAZORPAY_PLAN_MONTHLY / _YEARLY) — creation will fail')
    }
  } catch (err) {
    razorpay = null
    console.warn(`[razorpay] init failed: ${err.message}`)
  }
}

// Country pricing: each (currency, amount) pair sold yearly is its own Razorpay
// plan. Plan ids are created once through the API, then cached in `app_settings`
// under `razorpay_plan_<slug>` (and in memory), so a price becomes active the
// first time a customer in that country reaches checkout and no dashboard step or
// redeploy is needed. The US $10.00 plan keeps the established 'yearly_usd' slug.
const yearlyPlanPromises = new Map()

async function ensureYearlyPlan(entry) {
  const slug = planSlugForPrice(entry)
  if (razorpayPlans[slug]) return slug
  if (!razorpay) throw new Error('razorpay not configured')
  if (yearlyPlanPromises.has(slug)) {
    await yearlyPlanPromises.get(slug)
    return slug
  }

  const attempt = (async () => {
    const settingKey = `razorpay_plan_${slug}` + (razorpayMode === 'test' ? '_test' : '')
    try {
      const { data } = await supabase.from('app_settings').select('value').eq('key', settingKey).maybeSingle()
      const cached = String(data?.value || '').trim()
      if (cached.startsWith('plan_')) {
        razorpayPlans[slug] = cached
        return
      }
    } catch {
      /* unreadable setting: fall through to creating the plan */
    }

    const plan = await razorpay.createPlan({
      name: `Soulful Bhakti Yearly (${entry.currency})`,
      description: `Yearly premium membership - ${entry.currency.toUpperCase()} ${entry.units}`,
      amount: Number(entry.subunits),
      currency: entry.currency.toUpperCase(),
      period: 'yearly',
      interval: 1,
    })
    const id = String(plan?.id || '')
    if (!id.startsWith('plan_')) throw new Error('razorpay did not return a plan id')

    razorpayPlans[slug] = id
    try {
      await supabase
        .from('app_settings')
        .upsert({ key: settingKey, value: id, updated_at: new Date().toISOString() }, { onConflict: 'key' })
    } catch {
      /* the id is still usable for this instance */
    }
    console.log(`[razorpay] provisioned yearly plan ${slug}`)
  })()

  yearlyPlanPromises.set(slug, attempt)
  try {
    await attempt
  } catch (err) {
    yearlyPlanPromises.delete(slug)
    throw err
  }
  return slug
}

/** The US $10.00 plan, used by the admin link channel's legacy 'yearly_usd' slug. */
async function ensureYearlyUsdPlan() {
  return ensureYearlyPlan(priceForCountry('US'))
}

// Every Razorpay subscription event we act on. Anything else (payments,
// refunds, disputes) is acknowledged and ignored: subscription state is
// already carried by these events.
const RAZORPAY_SUBSCRIPTION_EVENTS = new Set([
  'subscription.authenticated',
  'subscription.activated',
  'subscription.charged',
  'subscription.pending',
  'subscription.halted',
  'subscription.cancelled',
  'subscription.paused',
  'subscription.resumed',
  'subscription.completed',
  'subscription.updated',
])

function epochToIso(seconds) {
  const n = Number(seconds)
  if (!Number.isFinite(n) || n <= 0) return null
  return new Date(n * 1000).toISOString()
}

function razorpayStatusOf(entity) {
  return String(entity?.status || 'unknown').trim().toLowerCase()
}

// Upserts the subscription row from a Razorpay subscription entity. Works for
// both the webhook and the API-read path, so the two converge on one shape.
//
// Webhook payloads do not always repeat `notes`, so the owner falls back to
// the row already stored: an update must never be dropped (or misattributed)
// because a later event omitted the notes block.
async function persistRazorpaySubscription(entity, planSlugHint = null, eventId = null, referralCode = null) {
  if (!entity?.id) return false

  let userId = entity.notes?.user_id || null
  if (!userId) {
    const { data: existing } = await supabase
      .from('razorpay_subscriptions')
      .select('user_id')
      .eq('subscription_id', entity.id)
      .maybeSingle()
    userId = existing?.user_id || null
  }
  if (!userId) {
    // An unattributable row would grant nobody access and would poison the
    // entitlement function's "newest row wins" ordering. Skip it loudly.
    console.warn(`[razorpay] subscription ${entity.id} has no owning user id — not stored`)
    return false
  }

  // Reverse-lookup the plan id. Country plans may have been provisioned by another
  // instance (their ids live in app_settings under razorpay_plan_<slug>), so a
  // miss here is resolved by matching the plan id against those settings before
  // falling back to the hint or 'unknown'.
  let planSlug = planSlugForPlanId(razorpayPlans, entity.plan_id) || planSlugHint
  if (!planSlug) {
    try {
      const { data: planSettings } = await supabase
        .from('app_settings')
        .select('key, value')
        .like('key', 'razorpay_plan_%')
      for (const row of Array.isArray(planSettings) ? planSettings : []) {
        if (String(row?.value || '').trim() !== String(entity.plan_id || '')) continue
        // razorpay_plan_<slug>[_test] -> <slug>
        planSlug = String(row.key || '').slice('razorpay_plan_'.length).replace(/_test$/, '') || null
        if (planSlug) break
      }
    } catch {
      /* fall through to 'unknown' */
    }
  }

  const row = {
    subscription_id: entity.id,
    user_id: userId,
    plan_id: entity.plan_id || '',
    plan_slug: planSlug || 'unknown',
    status: razorpayStatusOf(entity),
    quantity: Number.isFinite(Number(entity.quantity)) ? Number(entity.quantity) : 1,
    total_count: Number.isFinite(Number(entity.total_count)) ? Number(entity.total_count) : null,
    paid_count: Number.isFinite(Number(entity.paid_count)) ? Number(entity.paid_count) : 0,
    current_start: epochToIso(entity.current_start),
    current_end: epochToIso(entity.current_end),
    short_url: entity.short_url || null,
    // Written only when this call actually knows the code. A webhook update
    // must never erase the code stored when the subscription was created.
    ...(referralCode ? { referral_code: referralCode } : {}),
    last_event_id: eventId,
    raw: entity,
    updated_at: new Date().toISOString(),
  }

  const { error } = await supabase
    .from('razorpay_subscriptions')
    .upsert(row, { onConflict: 'subscription_id' })
  if (error) throw new Error(error.message)
  return true
}

// ------------------------------------------------------------------
// Referral program (migration 039)
// ------------------------------------------------------------------
//
// A paid Razorpay subscriber is an affiliate: they hold a code in
// `referral_codes`, anyone may buy with it, and the referrer earns a FLAT
// amount (default Rs.51, from `referral_program_config`) on the referred
// user's FIRST successful payment only. Single level. The referrer must
// still be an active subscriber when the credit is written.
//
// Every decision is made by a SECURITY DEFINER function that only the
// service role may execute, so a browser can neither choose the amount nor
// credit itself. This module only decides WHEN to ask.

/** Codes are stored uppercase; trim whatever a human pasted. */
function normaliseReferralCode(value) {
  const code = String(value ?? '').trim().toUpperCase()
  return code === '' ? null : code
}

/** Human-readable reason for each rejection the database can return. */
const REFERRAL_ERROR_MESSAGES = {
  unknown: 'That referral code was not found.',
  self: 'You cannot use your own referral code.',
  already_attributed: 'A referral code has already been used for this account.',
  inactive_referrer: 'That referral code is not active right now.',
  invalid: 'That referral code cannot be used.',
}

/**
 * Asks Postgres whether a code may be used by this user.
 * Returns 'valid' | 'unknown' | 'self' | 'already_attributed'
 *         | 'inactive_referrer' | 'invalid'.
 */
async function validateReferralCodeForUser(code, userId) {
  const { data, error } = await supabase.rpc('validate_referral_code', {
    p_code: code,
    p_user_id: userId,
  })
  if (error) throw new Error(error.message)
  return String(data || 'invalid')
}

/** Gives a paying subscriber their referral code. Idempotent. */
async function ensureReferralAffiliate(userId) {
  if (!userId) return null
  try {
    const { data, error } = await supabase.rpc('get_or_create_referral_code', {
      p_user_id: userId,
    })
    if (error) {
      console.error('[referral] could not create code:', error.message)
      return null
    }
    return data || null
  } catch (err) {
    console.error('[referral] could not create code:', err.message)
    return null
  }
}

/** The owner and the code stored when the subscription was created. */
async function readReferralContextForSubscription(subscriptionId) {
  try {
    const { data, error } = await supabase
      .from('razorpay_subscriptions')
      .select('user_id, referral_code')
      .eq('subscription_id', subscriptionId)
      .maybeSingle()
    if (error) {
      console.error('[referral] could not read subscription context:', error.message)
      return null
    }
    return data || null
  } catch (err) {
    console.error('[referral] could not read subscription context:', err.message)
    return null
  }
}

/**
 * Credits the referrer for a verified payment.
 *
 * Safe to call repeatedly: Postgres enforces one credit per referred user
 * for this program, so a renewal, a replayed webhook, and a verify after a
 * webhook all resolve to the same single row.
 */
async function creditRazorpayReferral({ userId, referralCode, paymentId, planPrice }) {
  if (!userId || !paymentId) return 'invalid'
  try {
    const { data, error } = await supabase.rpc('credit_razorpay_referral_commission', {
      p_referred_user_id: userId,
      p_referral_code: referralCode || null,
      p_source_event_id: paymentId,
      p_plan_price: Number.isFinite(Number(planPrice)) ? Number(planPrice) : 0,
    })
    if (error) {
      console.error('[referral] credit failed:', error.message)
      return 'error'
    }
    return String(data || 'invalid')
  } catch (err) {
    console.error('[referral] credit failed:', err.message)
    return 'error'
  }
}

async function applyRazorpayEvent(event, eventId) {
  const name = String(event?.event || '')
  if (!RAZORPAY_SUBSCRIPTION_EVENTS.has(name)) return
  const entity = event?.payload?.subscription?.entity
  if (!entity?.id) return
  await persistRazorpaySubscription(entity, null, eventId)

  // The first successful charge / authorisation of a coupon-discounted
  // subscription schedules the move back to the full price for the second year.
  if (name === 'subscription.authenticated' || name === 'subscription.activated' || name === 'subscription.charged') {
    await scheduleCouponFullPrice(entity.id)
  }

  // The webhook is the only path that carries the payment amount, so the
  // referral credit is written here as well as in /verify. Postgres keeps
  // the two idempotent.
  const payment = event?.payload?.payment?.entity || null
  if (!payment?.id) return

  const context = await readReferralContextForSubscription(entity.id)
  if (!context?.user_id) return

  // A web subscriber has no Superwall record, so Clerk is the only source of
  // their email for the admin lists. Fire-and-forget: it must never delay or
  // break the credit path.
  void lookupClerkEmail(context.user_id).then((found) => {
    if (found?.email) {
      void upsertUserDirectory(context.user_id, { email: found.email, name: found.name, source: 'clerk' })
    }
  })

  await ensureReferralAffiliate(context.user_id)
  const result = await creditRazorpayReferral({
    userId: context.user_id,
    referralCode: context.referral_code || null,
    paymentId: String(payment.id),
    planPrice: Number(payment.amount) / 100,
  })
  console.log(`[referral] webhook ${name} payment=${payment.id} -> ${result}`)
}

/**
 * Maps a Play Console product id to the plan slug the UI understands.
 * Exact ids first, keyword fallback after (the same heuristic the app's plan
 * card uses), so plan names never depend on product naming drift.
 */
function playPlanSlug(productId) {
  if (!productId) return null
  const p = String(productId).toLowerCase()
  if (p === 'soulful_yearly' || p.includes('year')) return 'yearly'
  if (p === 'soulful_monthly' || p.includes('month')) return 'monthly'
  return String(productId)
}

async function readEntitlement(userId) {
  // Self-heal the Play rail from Superwall first (bounded, throttled): this is
  // what backfills pre-migration subscribers the first time they are asked.
  await syncPlayStateForUser(userId)

  // Any rail: Razorpay (web) OR Play (Android). Migration 046. A Play-paid
  // user is now recognised by the web /account page and by the app's web-rail
  // check, exactly as a Razorpay-paid user always was.
  const { data, error } = await supabase.rpc('subscription_entitlement_any_rail', {
    p_user_id: userId,
  })
  if (error) throw new Error(error.message)
  const row = Array.isArray(data) ? data[0] : data
  const source = row?.source === 'play' ? 'play' : 'razorpay'
  const entitlement = {
    active: Boolean(row?.active),
    plan: source === 'play' ? playPlanSlug(row?.plan) : row?.plan || null,
    current_end: row?.current_end || null,
    status: row?.status || 'none',
    source,
  }

  // EVERY active subscriber is an affiliate - on the web rail AND the Play rail -
  // and their code is minted HERE, in the one function every client goes through
  // (`/api/razorpay/entitlement`, `/api/razorpay/subscription`,
  // `/api/razorpay/referral`, and the app's web-rail check).
  //
  // WHY HERE: the code used to be created only when the website's /account page
  // happened to request the referral card. A listener who paid in the ANDROID app
  // and never opened that page therefore had no code at all - indistinguishable,
  // in the database, from a listener who was not entitled (owner report,
  // 2026-12-12: "if this user is a paid subscriber then why are we not providing
  // her referral code"). Minting on the entitlement read makes the code a
  // property of being subscribed, not of which screen was visited.
  //
  // Awaited so the caller can never report "active" before the code exists, but
  // never fatal: `ensureReferralAffiliate` swallows and logs its own errors, and
  // `get_or_create_referral_code` is idempotent, so a referral hiccup can turn
  // neither the entitlement answer nor a page load into a failure.
  if (entitlement.active) await ensureReferralAffiliate(userId)

  return entitlement
}

// Creates (or reuses) a subscription for a user. Shared by the signed-in
// route and the admin link route so both obey the same "one live
// subscription per user" rule.
async function createSubscriptionForUser({ userId, planSlug, referralCode = null, extraNotes = null, startAt = null }) {
  const planId = razorpay.planIdFor(planSlug)
  if (!planId) {
    const err = new Error(`no Razorpay plan id configured for "${planSlug}"`)
    err.status = 400
    throw err
  }

  const { data: rows, error } = await supabase
    .from('razorpay_subscriptions')
    .select('subscription_id, status, plan_slug, short_url')
    .eq('user_id', userId)
    .in('status', ['created', 'authenticated', 'active', 'pending'])
    .order('created_at', { ascending: false })
    .limit(1)
  if (error) throw new Error(error.message)

  const existing = rows?.[0]
  if (existing && existing.status !== 'created') {
    const err = new Error('already subscribed')
    err.status = 409
    throw err
  }

  // Validate the code BEFORE any subscription exists, so an unusable code is
  // a clear 400 rather than a purchase that silently credits nobody.
  let code = normaliseReferralCode(referralCode)
  if (code) {
    const status = await validateReferralCodeForUser(code, userId)
    if (status === 'already_attributed') {
      // Not an error. This account already has a referrer from sign-up (the
      // Android app records it there), and that immutable attribution is the
      // one that earns. Blocking the purchase over it would punish the
      // customer for a code they were given; carry on without a second code.
      code = null
    } else if (status !== 'valid') {
      const err = new Error(REFERRAL_ERROR_MESSAGES[status] || 'That referral code cannot be used.')
      err.status = 400
      throw err
    }
  }

  // An abandoned `created` subscription for the same plan is reusable: the
  // customer can still authorise it, and Razorpay caps subscriptions per
  // plan anyway.
  if (existing && existing.plan_slug === planSlug) {
    // A reused checkout must still honour the code typed on this attempt.
    if (code) {
      const { error: updateError } = await supabase
        .from('razorpay_subscriptions')
        .update({ referral_code: code })
        .eq('subscription_id', existing.subscription_id)
      if (updateError) {
        console.error('[referral] could not store code on reused subscription:', updateError.message)
      }
    }
    return {
      subscription_id: existing.subscription_id,
      short_url: existing.short_url || null,
      reused: true,
    }
  }

  const entity = await razorpay.createSubscription({
    planId,
    userId,
    totalCount: totalCountForPlan(planSlug),
    referralCode: code,
    extraNotes,
    startAt,
  })
  // `notes` on the create response is not guaranteed; write the owner
  // explicitly so the very first webhook can attribute the event.
  const withOwner = {
    ...entity,
    notes: {
      ...(entity.notes || {}),
      user_id: userId,
      ...(code ? { referral_code: code } : {}),
    },
  }
  await persistRazorpaySubscription(
    { ...withOwner, status: entity.status || 'created' },
    planSlug,
    null,
    code,
  )
  return {
    subscription_id: entity.id,
    short_url: entity.short_url || null,
    reused: false,
  }
}

// Clerk-authenticated middleware for the app/web-app facing routes.
// `verifyClerkRequest` already swallows token errors and returns null.
async function requireClerkUser(req, res, next) {
  // Distinguish "this deployment has no Clerk secret key" from "the caller's
  // token is invalid". Both used to answer 401 {"error":"unauthorized"}, which
  // is impossible to diagnose from the client: one is a server configuration
  // fault, the other a session fault, and the fix is completely different.
  if (!clerkEnabled()) {
    return res.status(503).json({ error: 'auth not configured' })
  }
  const claims = await verifyClerkRequest(req)
  if (!claims?.sub) {
    console.warn(
      '[auth] rejected',
      req.method,
      req.path,
      '| authorization header:',
      Boolean(req.headers.authorization),
      '| session cookie:',
      Boolean(req.headers.cookie),
      '| clerk enabled:',
      clerkEnabled(),
    )
    const hasHeader = Boolean(req.headers.authorization || req.headers.cookie)
    return res.status(401).json({ error: hasHeader ? 'unauthorized' : 'missing token' })
  }
  req.clerkUserId = String(claims.sub)
  return next()
}

// --- Razorpay webhook (raw body BEFORE express.json()) ---
// Same ordering rule as the Superwall webhook above: the HMAC is over the
// exact bytes Razorpay sent, so this must be registered before the global
// JSON parser and must never re-serialise the body.
// Handler lives in razorpay.mjs so its logic (raw-body requirement, HMAC,
// idempotency, retry semantics) is unit-tested without booting this server.
const handleRazorpayWebhook = createWebhookHandler({
  getClient: () => razorpay,
  recordEvent: async (eventId, eventType) => {
    const { error } = await supabase
      .from('razorpay_webhook_events')
      .insert({ event_id: eventId, event_type: eventType })
    if (!error) return 'recorded'
    if (error.code === '23505') return 'duplicate'
    return 'error'
  },
  deleteEvent: async (eventId) => {
    await supabase.from('razorpay_webhook_events').delete().eq('event_id', eventId)
  },
  applyEvent: applyRazorpayEvent,
})

app.post(
  '/api/razorpay/webhook',
  express.raw({ type: 'application/json' }),
  handleRazorpayWebhook,
)

app.use(express.json())

// ------------------------------------------------------------------
// /health/auth - which integrations this deployment actually has.
//
// Booleans ONLY: no key ids, no plan ids, no secret material, nothing that helps
// an attacker. It exists because "clerkEnabled=false" and "invalid token" both
// used to surface as 401 at the client, which is undiagnosable from a browser
// and cost hours of guesswork.
// ------------------------------------------------------------------
app.get('/health/auth', (req, res) => {
  res.set('Cache-Control', 'no-store')
  res.json({
    clerkEnabled: clerkEnabled(),
    clerkPublishableKey: Boolean(secrets.clerk_publishable_key),
    razorpayMode: razorpay ? (String(process.env.RAZORPAY_MODE || 'live').toLowerCase() === 'test' ? 'test' : 'live') : 'disabled',
    razorpayConfigured: Boolean(razorpay),
    razorpayPlans: {
      yearly: Boolean(razorpayPlans.yearly),
      monthly: Boolean(razorpayPlans.monthly),
    },
    awsSecretsEnabled: process.env.AWS_SECRETS_ENABLED === '1',
    // Play-rail diagnostics (migration 046). Non-secret: whether the sync can
    // run, and the application id it will use. A bundle id here is the one
    // deployment mistake that silently disables the backfill, so it is
    // reported as invalid instead of hiding in the logs.
    superwallSync: {
      apiKeyPresent: Boolean(secrets.superwall_api_key),
      applicationId: /^\d+$/.test(String(secrets.superwall_application_id || ''))
        ? String(secrets.superwall_application_id)
        : null,
      applicationIdValid: /^\d+$/.test(String(secrets.superwall_application_id || '')),
      configured: superwallSyncConfigured(),
    },
  })
})

// Limit subscription creation per IP: each call hits Razorpay's API and can
// leave an abandoned subscription behind, so a loop must not be free.
const razorpayCreateLimiter = rateLimit({
  windowMs: 60 * 60 * 1000, // 1 hour
  limit: 10,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: { error: 'Too many subscription attempts. Try again later.' },
})

// Creates a subscription for the SIGNED-IN user and returns what Checkout
// needs. The user id comes from the verified Clerk session, never the body.
app.post(
  '/api/razorpay/subscription',
  razorpayCreateLimiter,
  requireClerkUser,
  async (req, res) => {
    if (!razorpay) return res.status(503).json({ error: 'razorpay not configured' })
    const requestedPlan = normalisePlanSlug(req.body?.plan)
    if (!requestedPlan) return res.status(400).json({ error: 'unknown plan' })

    // Country-wise pricing (the 15 Dec 2026 workbook): the yearly price is the
    // visitor's country's local price, billed in that local currency on a plan for
    // the (currency, amount) pair. `country` comes from the web app, which reads
    // the same country from the request's geo country. Olders clients send
    // `currency` only, and no country at all means India (the home market).
    // Monthly is unchanged: one INR plan.
    let planSlug = requestedPlan
    let currency = 'INR'
    let countryUsed = DEFAULT_VISITOR_COUNTRY
    if (requestedPlan === 'yearly' || requestedPlan === 'yearly_usd') {
      // `yearly_usd` is the legacy explicit "US $10" slug; keep honouring it.
      const explicitCountry = requestedPlan === 'yearly_usd' ? 'US' : normaliseCountryCode(req.body?.country)
      const legacyCurrency = String(req.body?.currency || '').trim().toUpperCase()
      const country =
        explicitCountry ||
        (legacyCurrency === 'USD' ? 'US' : legacyCurrency === 'INR' ? 'IN' : DEFAULT_VISITOR_COUNTRY)
      countryUsed = country
      const entry = priceForCountry(country)
      currency = String(entry.currency || 'INR').toUpperCase()
      try {
        planSlug = await ensureYearlyPlan(entry)
      } catch (err) {
        // The local plan could not be provisioned: fall back to the base USD
        // price, then to the long-standing INR plan, so checkout still works and
        // the response states the currency that was actually used (Checkout shows
        // the plan's real amount).
        console.warn(`[razorpay] plan for ${country} (${entry.currency}) unavailable:`, err.message)
        try {
          const base = priceForCountry(BASE_COUNTRY)
          planSlug = await ensureYearlyPlan(base)
          currency = 'USD'
        } catch (baseErr) {
          console.warn('[razorpay] base USD plan unavailable too, falling back to INR:', baseErr.message)
          planSlug = 'yearly'
          currency = 'INR'
        }
      }
    } else {
      // monthly
      const explicitCountry = normaliseCountryCode(req.body?.country)
      if (explicitCountry) countryUsed = explicitCountry
    }

    // ----- discount coupon (web only, migration 069) -----
    // The code is validated and CLAIMED here, atomically, so two customers can
    // never redeem the same code. Any failure releases it again.
    //
    // The discount is for the FIRST year only (owner instruction, 2026-12-12):
    //   * <100%: year one is a plan priced at the reduced amount; the full-price
    //     plan id is recorded on the subscription so the next cycle (year two) is
    //     moved back to it - the autopay then charges 0% discount.
    //   * 100%: the year is a Razorpay TRIAL (a future `start_at`). The customer
    //     authorises autopay now, pays nothing for a year, and the first charge
    //     is the full price - again 0% discount from year two.
    const couponCode = normaliseDiscountCode(req.body?.couponCode ?? req.body?.coupon_code)
    let coupon = null
    let couponExtraNotes = null
    let couponStartAt = null
    if (couponCode) {
      if (requestedPlan !== 'yearly' && requestedPlan !== 'yearly_usd') {
        return res.status(400).json({ error: 'discount coupons apply to the yearly plan only' })
      }
      try {
        const ent = await readEntitlement(req.clerkUserId)
        if (ent.active) return res.status(409).json({ error: 'already subscribed' })
        coupon = await claimDiscountCoupon(couponCode, req.clerkUserId)
      } catch (err) {
        return res.status(err.status || 500).json({ error: err.message || 'could not apply the coupon' })
      }
      try {
        const percent = Number(coupon.percent)
        if (percent >= 100) {
          // 100%: a one-year free TRIAL on the full-price plan. Razorpay's
          // documented trial is a future `start_at`: the authentication (mandate)
          // happens now and the first charge happens on that date, at the full
          // plan price - so from year two the customer pays with 0% discount.
          couponStartAt = Math.floor(Date.now() / 1000) + 365 * 24 * 60 * 60
          couponExtraNotes = {
            coupon_code: coupon.code,
            coupon_percent: '100',
            coupon_trial: '1',
          }
        } else {
          // <100%: year one is a discounted plan; remember the FULL-price plan so
          // the subscription can be moved to it at the end of the first cycle.
          const fullEntry = priceForCountry(countryUsed)
          const fullSlug = await ensureYearlyPlan(fullEntry)
          const fullPlanId = String(razorpayPlans[fullSlug] || '')
          if (!fullPlanId) throw new Error('the full-price plan is not available')
          const discounted = discountedYearlyEntry(fullEntry, percent)
          if (discounted.subunits < 100) {
            throw new Error('this discount leaves an amount too small to bill')
          }
          planSlug = await ensureYearlyPlan(discounted)
          couponExtraNotes = {
            coupon_code: coupon.code,
            coupon_percent: String(percent),
            coupon_full_plan_id: fullPlanId,
          }
        }
      } catch (err) {
        await releaseDiscountCoupon(coupon.id)
        return res.status(400).json({ error: err.message || 'could not apply the coupon' })
      }
    }

    try {
      const result = await createSubscriptionForUser({
        userId: req.clerkUserId,
        planSlug,
        // Optional. Accepts either casing so the web app and any older client
        // can both send it. Validated server-side before a subscription exists.
        referralCode: req.body?.referralCode ?? req.body?.referral_code ?? null,
        extraNotes: couponExtraNotes,
        startAt: couponStartAt,
      })
      if (coupon) await recordDiscountCouponRef(coupon.id, result?.subscription_id || null)
      res.set('Cache-Control', 'no-store')
      res.json({
        ...result,
        key_id: razorpay.keyId,
        plan: planSlug,
        currency,
        country: countryUsed,
        ...(coupon ? { coupon: { code: coupon.code, percent: coupon.percent } } : {}),
        ...(couponStartAt
          ? { free: true, trial: true, trial_start: new Date(couponStartAt * 1000).toISOString() }
          : {}),
      })
    } catch (err) {
      if (coupon) await releaseDiscountCoupon(coupon.id)
      const status = err?.status === 409 ? 409 : err?.status === 400 ? 400 : 502
      console.error('[razorpay] create failed:', err.message)
      res.status(status).json({
        error: status === 409 ? 'already subscribed' : status === 400 ? err.message : 'could not start subscription',
      })
    }
  },
)

// Verifies Checkout's success response, then re-reads the subscription from
// the API so the stored state is Razorpay's, not the client's.
app.post('/api/razorpay/verify', requireClerkUser, async (req, res) => {
  if (!razorpay) return res.status(503).json({ error: 'razorpay not configured' })

  const paymentId = req.body?.razorpay_payment_id
  const clientSubscriptionId = req.body?.razorpay_subscription_id
  const signature = req.body?.razorpay_signature
  if (!paymentId || !clientSubscriptionId || !signature) {
    return res.status(400).json({ error: 'missing fields' })
  }

  try {
    // Ownership is checked against the stored row FIRST, and the signature is
    // computed with that stored id — a client cannot choose the pair to sign.
    const { data: row, error } = await supabase
      .from('razorpay_subscriptions')
      .select('subscription_id, user_id')
      .eq('subscription_id', String(clientSubscriptionId))
      .maybeSingle()
    if (error) throw new Error(error.message)
    if (!row || row.user_id !== req.clerkUserId) {
      return res.status(404).json({ error: 'subscription not found' })
    }

    const valid = razorpay.verifyPaymentSignature({
      paymentId: String(paymentId),
      subscriptionId: row.subscription_id,
      signature: String(signature),
    })
    if (!valid) return res.status(400).json({ error: 'invalid signature' })

    const entity = await razorpay.getSubscription(row.subscription_id)
    if (entity?.notes?.user_id && entity.notes.user_id !== req.clerkUserId) {
      // Belt and braces: the row said this user, the API says another.
      return res.status(409).json({ error: 'subscription owner mismatch' })
    }
    await persistRazorpaySubscription(entity, null, null)

    // A coupon-discounted subscription goes back to the full-price plan for its
    // second year (no-op for any subscription without a coupon).
    await scheduleCouponFullPrice(row.subscription_id)

    // Referral: credited here as well as in the webhook, so a webhook that
    // was never registered for the current mode cannot lose a referrer their
    // commission. Postgres makes the two paths idempotent.
    const context = await readReferralContextForSubscription(row.subscription_id)
    let planPrice = 0
    try {
      const payment = await razorpay.getPayment(String(paymentId))
      if (payment?.subscription_id && payment.subscription_id !== row.subscription_id) {
        // The signature proved this payment is genuine; it must also belong
        // to this subscription, or the pair has been swapped.
        return res.status(409).json({ error: 'payment does not belong to this subscription' })
      }
      planPrice = Number(payment?.amount) / 100
    } catch (err) {
      // A failed read must not block a verified purchase. The amount is
      // informational; the flat credit is not derived from it.
      console.warn('[referral] could not read payment:', err.message)
    }
    await ensureReferralAffiliate(req.clerkUserId)
    // Capture the buyer's email from Clerk (the only source for web subscribers).
    // Fire-and-forget: never delays the verification answer.
    void lookupClerkEmail(req.clerkUserId).then((found) => {
      if (found?.email) {
        void upsertUserDirectory(req.clerkUserId, {
          email: found.email,
          name: found.name,
          source: 'clerk',
        })
      }
    })
    const referralResult = await creditRazorpayReferral({
      userId: req.clerkUserId,
      referralCode: context?.referral_code || null,
      paymentId: String(paymentId),
      planPrice,
    })

    const entitlement = await readEntitlement(req.clerkUserId)
    res.set('Cache-Control', 'no-store')
    res.json({
      verified: true,
      status: razorpayStatusOf(entity),
      entitlement,
      referral: referralResult,
    })

    // Zoho CRM: the paid subscription becomes a Deal. Fire-and-forget AFTER
    // the response, so a buyer who has just paid is never delayed by the CRM.
    void pushSubscriptionToCrm({
      userId: req.clerkUserId,
      subscriptionId: row.subscription_id,
      planId: entity?.plan_id || '',
      amount: planPrice,
    })
  } catch (err) {
    console.error('[razorpay] verify failed:', err.message)
    res.status(502).json({ error: 'verification failed' })
  }
})

// What the app actually consumes: a server-computed yes/no. No secrets, no
// Razorpay ids, nothing the client could replay elsewhere.
app.get('/api/razorpay/entitlement', requireClerkUser, async (req, res) => {
  // One line per check, with the resolved subject. This is what settles "I paid
  // on the web but the app says free": either the app is asking (and with which
  // user id) or it is not asking at all. The token is never logged.
  console.log(
    '[entitlement] check user=' + String(req.clerkUserId).slice(0, 12) + '…',
  )
  try {
    const entitlement = await readEntitlement(req.clerkUserId)
    res.set('Cache-Control', 'no-store')
    res.json(entitlement)
  } catch (err) {
    console.error('[razorpay] entitlement lookup failed:', err.message)
    res.status(500).json({ error: 'entitlement lookup failed' })
  }
})

// The account page's referral card.
//
// The user id comes from the Clerk token, NEVER from the path. The older
// /api/referrals/:userId/* aliases take the id from the URL, so they cannot
// be used to read somebody else's earnings here.
app.get('/api/razorpay/referral', requireClerkUser, async (req, res) => {
  try {
    const entitlement = await readEntitlement(req.clerkUserId)

    // Only a paying subscriber is an affiliate, and the code is created on
    // first need rather than for every visitor.
    if (entitlement.active) {
      await ensureReferralAffiliate(req.clerkUserId)
    }

    const { data, error } = await supabase.rpc('referral_program_summary', {
      p_user_id: req.clerkUserId,
    })
    if (error) throw new Error(error.message)
    const row = Array.isArray(data) ? data[0] : data

    // THE RULE (owner instruction, 2026-12-12): the web app provides a referral
    // code - and therefore its two invite links, which are BUILT from that code -
    // only to someone who is a paid subscriber RIGHT NOW, on the web rail OR the
    // Play rail. `entitlement.active` above is that exact answer
    // (subscription_entitlement_any_rail), so this single flag decides both
    // cross-rail requirements: a Play subscriber gets the card too, and anyone
    // who is not paid on either rail gets nothing.
    //
    // A lapsed subscriber keeps their row in referral_codes, so links they already
    // shared stay valid for the friends who use them; this endpoint simply stops
    // handing the value back to them.
    const entitled = entitlement.active === true
    res.set('Cache-Control', 'no-store')
    res.json({
      code: entitled ? row?.code || null : null,
      is_affiliate: entitled,
      referral_count: Number(row?.referral_count || 0),
      credited_referrals: Number(row?.credited_referrals || 0),
      pending_amount: Number(row?.pending_amount || 0),
      settled_amount: Number(row?.settled_amount || 0),
      total_amount: Number(row?.total_amount || 0),
      amount_per_referral: Number(row?.amount_per_referral || 0),
    })
  } catch (err) {
    console.error('[referral] summary failed:', err.message)
    res.status(500).json({ error: 'referral summary failed' })
  }
})

// Lets the checkout form confirm a code before the customer pays. The answer
// names the reason so the UI can explain it, which is why it is authenticated:
// probing codes anonymously would let anyone test whether a code exists.
app.get('/api/razorpay/referral/validate', requireClerkUser, async (req, res) => {
  const code = normaliseReferralCode(req.query?.code)
  if (!code) return res.status(400).json({ error: 'code required' })
  try {
    const status = await validateReferralCodeForUser(code, req.clerkUserId)
    res.set('Cache-Control', 'no-store')
    res.json({ status, valid: status === 'valid' })
  } catch (err) {
    console.error('[referral] validate failed:', err.message)
    res.status(500).json({ error: 'referral validation failed' })
  }
})

// Attributes a signed-in visitor who arrived through an invite link (?ref=…),
// BEFORE any payment. This is the web twin of the app's install-referrer bind:
// the referrer's "Friends joined" count moves as soon as the friend signs in,
// which is what makes an invite link visibly work.
//
// It writes ONLY a `referral_attributions` row. No affiliate row, no coupon, no
// commission, and no entitlement is touched, so a sign-up can never earn money
// by itself — the credit still happens at the first verified payment
// (`credit_razorpay_referral_commission`). The RPC is idempotent (at most one
// attribution per referred user, ever) and rejects self-referral, so repeated
// calls, reloads and a later checkout are all harmless.
app.post('/api/razorpay/referral/attribute', requireClerkUser, async (req, res) => {
  const code = normaliseReferralCode(req.body?.code)
  if (!code) return res.status(400).json({ error: 'code required' })
  try {
    const { data, error } = await supabase.rpc('record_referral_attribution', {
      p_code: code,
      p_referred_user_id: req.clerkUserId,
    })
    if (error) throw new Error(error.message)
    res.set('Cache-Control', 'no-store')
    // `false` means the code is unknown or is the caller's own; the UI ignores
    // this silently (it must never block someone from paying).
    res.json({ attributed: Boolean(data), code })
  } catch (err) {
    console.error('[referral] attribute failed:', err.message)
    res.status(500).json({ error: 'referral attribution failed' })
  }
})

// ----- Web-only single-use discount coupons (migration 069) -----
//
// Owner rule (2026-12-12): the admin holds up to 1000 single-use discount codes.
// A code is redeemable ONCE, in the WEB APP ONLY - no Android path claims one -
// and its status flips from 'not_applied' to 'applied' exactly when the web
// redemption succeeds. 100% is the default: the year is granted outright with no
// payment. Any other percentage creates a Razorpay yearly plan priced at the
// discounted amount and subscribes the customer to it, so the reduction recurs
// with the subscription (owner's choice, 2026-12-12).
//
// `discount_coupons` has RLS and NO policies, so this server (service role) is
// the only reader/writer. The one-use claim is a conditional UPDATE on
// status = 'not_applied', which PostgreSQL executes atomically: two simultaneous
// redemptions of the same code cannot both win.

const DISCOUNT_COUPONS = 'discount_coupons'

function normaliseDiscountCode(value) {
  const s = String(value || '').trim().toUpperCase()
  return /^[A-Z0-9]{4,32}$/.test(s) ? s : null
}

/** The coupon as the admin UI sees it. */
function discountCouponView(row) {
  return {
    id: row.id,
    code: row.code,
    percent: row.percent,
    status: row.status,
    applied_at: row.applied_at,
    applied_user_id: row.applied_user_id,
    applied_rail: row.applied_rail,
    applied_ref: row.applied_ref,
    created_at: row.created_at,
  }
}

/**
 * Frees a coupon whose Razorpay subscription was never authorised.
 *
 * The owner's rule is that an abandoned checkout frees the code again. A web
 * redemption creates the subscription in Razorpay's `created` state; if the
 * customer never completes Checkout it stays `created` forever, and the code
 * would be stranded. Only that state is ever released - a subscription the
 * customer authorised (`authenticated` / `active`) keeps the code consumed.
 */
async function releaseAbandonedCoupon(row) {
  if (!row || !row.applied_ref) return false
  try {
    const { data: sub } = await supabase
      .from('razorpay_subscriptions')
      .select('status')
      .eq('subscription_id', row.applied_ref)
      .maybeSingle()
    if (!sub || sub.status !== 'created') return false
    const { error } = await supabase
      .from(DISCOUNT_COUPONS)
      .update({ status: 'not_applied', applied_at: null, applied_user_id: null, applied_rail: null, applied_ref: null })
      .eq('id', row.id)
      .eq('status', 'applied')
    return !error
  } catch (_) {
    return false
  }
}

/** Atomically claims a coupon for a web user. Throws { status, message } on refusal. */
async function claimDiscountCoupon(code, userId) {
  const attempt = () => supabase
    .from(DISCOUNT_COUPONS)
    .update({
      status: 'applied',
      applied_at: new Date().toISOString(),
      applied_user_id: userId,
      applied_rail: 'web',
    })
    .eq('code', code)
    .eq('status', 'not_applied')
    .select('*')

  let { data, error } = await attempt()
  if (error) { const e = new Error('could not apply the coupon'); e.status = 500; throw e }
  if (data && data.length) return data[0]

  const { data: row } = await supabase
    .from(DISCOUNT_COUPONS)
    .select('*')
    .eq('code', code)
    .maybeSingle()
  if (!row) { const e = new Error('unknown discount coupon'); e.status = 404; throw e }

  if (row.status === 'applied' && (await releaseAbandonedCoupon(row))) {
    ;({ data, error } = await attempt())
    if (error) { const e = new Error('could not apply the coupon'); e.status = 500; throw e }
    if (data && data.length) return data[0]
  }

  const e = new Error(row.applied_user_id === userId
    ? 'you have already applied this coupon'
    : 'this coupon has already been applied')
  e.status = 409
  throw e
}

/** Puts a claimed-but-unused coupon back into circulation after a failure. */
async function releaseDiscountCoupon(id) {
  try {
    await supabase
      .from(DISCOUNT_COUPONS)
      .update({ status: 'not_applied', applied_at: null, applied_user_id: null, applied_rail: null, applied_ref: null })
      .eq('id', id)
      .eq('status', 'applied')
  } catch (_) { /* best effort: the admin can still set it back by hand */ }
}

/** Audit pointer: which subscription the coupon paid for. */
async function recordDiscountCouponRef(id, ref) {
  try {
    await supabase.from(DISCOUNT_COUPONS).update({ applied_ref: ref }).eq('id', id)
  } catch (_) { /* the coupon stays applied; the pointer is informative only */ }
}

/** 100% coupon: a year of access written in the shape subscription_entitlement reads. */
async function grantDiscountCouponYear({ userId, coupon, planSlug, countryUsed }) {
  const now = new Date()
  const end = new Date(now.getTime() + 365 * 24 * 60 * 60 * 1000)
  const subId = 'coupon_' + coupon.code
  const { error } = await supabase.from('razorpay_subscriptions').upsert({
    subscription_id: subId,
    user_id: userId,
    plan_id: razorpayPlans[planSlug] || 'discount_coupon_free',
    plan_slug: planSlug,
    status: 'active',
    quantity: 1,
    total_count: 1,
    paid_count: 1,
    current_start: now.toISOString(),
    current_end: end.toISOString(),
    short_url: null,
    last_event_id: null,
    raw: { source: 'discount_coupon', coupon: coupon.code, percent: coupon.percent, country: countryUsed },
    updated_at: now.toISOString(),
  }, { onConflict: 'subscription_id' })
  if (error) throw new Error(error.message)
  return { subscription_id: subId, current_end: end.toISOString() }
}

/** The same country-priced yearly entry, reduced by `percent`. */
function discountedYearlyEntry(entry, percent) {
  const subunits = Math.round(Number(entry.subunits) * (100 - Number(percent)) / 100)
  const factor = Math.pow(10, Number(entry.decimals) || 0)
  return { ...entry, subunits, units: subunits / factor }
}

/**
 * Moves a coupon-discounted subscription back to the FULL-price plan for its
 * second billing cycle, so the discount is year-one only and the autopay charges
 * 0% discount from year two (owner instruction, 2026-12-12).
 *
 * Razorpay docs (PATCH /v1/subscriptions/:id): `{ plan_id,
 * schedule_change_at: 'cycle_end' }` - only for `authenticated` / `active`
 * subscriptions, no proration, and a subscription that already has a pending
 * update answers `has_scheduled_changes: true` (so this is idempotent).
 *
 * 100% trial subscriptions are skipped: they sit on the FULL plan already and
 * carry no `coupon_full_plan_id` (their first charge, at trial end, is the full
 * price). Never throws - a schedule failure must not break verify or a webhook;
 * the worst case is the discount continuing, never a wrong charge.
 */
async function scheduleCouponFullPrice(subscriptionId) {
  try {
    if (!razorpay || !subscriptionId) return
    const entity = await razorpay.getSubscription(subscriptionId)
    const notes = entity?.notes || {}
    const fullPlanId = String(notes.coupon_full_plan_id || '').trim()
    if (!fullPlanId) return
    if (entity?.has_scheduled_changes) return
    const status = String(entity?.status || '').toLowerCase()
    if (status !== 'authenticated' && status !== 'active') return
    await razorpay.updateSubscription(subscriptionId, {
      planId: fullPlanId,
      scheduleChangeAt: 'cycle_end',
    })
    console.log(`[coupon] ${subscriptionId}: full price scheduled from the next cycle`)
  } catch (err) {
    console.warn('[coupon] could not schedule the full-price renewal:', err && err.message)
  }
}

// --- admin: the 1000 coupons and their percentages ---
app.get('/api/admin/discount-coupons', requireAdmin, async (req, res, next) => {
  try {
    const status = String(req.query.status || '').trim()
    const search = String(req.query.search || '').trim().toUpperCase()
    let q = supabase.from(DISCOUNT_COUPONS).select('*').order('created_at', { ascending: true }).limit(2000)
    if (status === 'applied' || status === 'not_applied') q = q.eq('status', status)
    if (search) q = q.ilike('code', '%' + search + '%')
    const { data, error } = await q
    if (error) return res.status(500).json({ error: error.message })
    const coupons = (data || []).map(discountCouponView)
    res.set('Cache-Control', 'no-store')
    res.json({ coupons })
  } catch (err) { next(err) }
})

app.post('/api/admin/discount-coupons/percent', requireAdmin, async (req, res, next) => {
  try {
    const ids = Array.isArray(req.body?.ids)
      ? req.body.ids.filter((x) => typeof x === 'string' && x)
      : []
    const percent = Number(req.body?.percent)
    if (!ids.length) return res.status(400).json({ error: 'select at least one coupon' })
    if (!Number.isInteger(percent) || percent < 1 || percent > 100) {
      return res.status(400).json({ error: 'percent must be a whole number from 1 to 100' })
    }
    // A coupon that has already been applied keeps the percentage it was used
    // with: changing it afterwards would rewrite what a customer was charged.
    const { data, error } = await supabase
      .from(DISCOUNT_COUPONS)
      .update({ percent })
      .in('id', ids.slice(0, 2000))
      .eq('status', 'not_applied')
      .select('id')
    if (error) return res.status(500).json({ error: error.message })
    res.json({ updated: (data || []).length, percent })
  } catch (err) { next(err) }
})

// --- web app: validate (does not consume) ---
app.post('/api/discount-coupons/validate', requireClerkUser, async (req, res) => {
  const code = normaliseDiscountCode(req.body?.code)
  if (!code) return res.status(400).json({ error: 'code required' })
  try {
    const { data, error } = await supabase
      .from(DISCOUNT_COUPONS)
      .select('code, percent, status')
      .eq('code', code)
      .maybeSingle()
    if (error) return res.status(500).json({ error: 'could not check the coupon' })
    if (!data) return res.status(404).json({ error: 'unknown discount coupon' })
    if (data.status === 'applied') return res.status(409).json({ error: 'this coupon has already been applied' })
    res.set('Cache-Control', 'no-store')
    res.json({ code: data.code, percent: data.percent, status: data.status })
  } catch (err) {
    console.error('[discount-coupon] validate failed:', err.message)
    res.status(500).json({ error: 'could not check the coupon' })
  }
})

// Cancels the caller's live subscription. Irreversible on Razorpay's side:
// access continues to current_end (see the entitlement function), then stops.
app.post('/api/razorpay/cancel', requireClerkUser, async (req, res) => {
  if (!razorpay) return res.status(503).json({ error: 'razorpay not configured' })
  try {
    const { data: rows, error } = await supabase
      .from('razorpay_subscriptions')
      .select('subscription_id, user_id')
      .eq('user_id', req.clerkUserId)
      .in('status', ['authenticated', 'active', 'pending'])
      .order('created_at', { ascending: false })
      .limit(1)
    if (error) throw new Error(error.message)
    const row = rows?.[0]
    if (!row) return res.status(404).json({ error: 'no active subscription' })

    const entity = await razorpay.cancelSubscription(row.subscription_id)
    await persistRazorpaySubscription(entity, null, null)
    res.json({ cancelled: true, status: razorpayStatusOf(entity) })
  } catch (err) {
    console.error('[razorpay] cancel failed:', err.message)
    res.status(502).json({ error: 'cancel failed' })
  }
})

// Reconciles the caller's subscription with Razorpay's own record.
//
// Exists because a checkout can finish on Razorpay's side while our row still
// says "created": the browser never called /verify, the webhook was not
// registered for that mode, or it was missed. Rather than guess, this reads the
// subscription from the API - the authoritative source - and persists it.
app.post('/api/razorpay/sync', requireClerkUser, async (req, res) => {
  if (!razorpay) return res.status(503).json({ error: 'razorpay not configured' })
  try {
    const { data: rows, error } = await supabase
      .from('razorpay_subscriptions')
      .select('subscription_id')
      .eq('user_id', req.clerkUserId)
      .order('created_at', { ascending: false })
      .limit(1)
    if (error) throw new Error(error.message)
    const row = rows?.[0]
    if (!row) return res.status(404).json({ error: 'no subscription for this user' })

    const entity = await razorpay.getSubscription(row.subscription_id)
    await persistRazorpaySubscription(entity, null, null)
    const entitlement = await readEntitlement(req.clerkUserId)
    res.json({ synced: true, razorpayStatus: entity.status, entitlement })
  } catch (err) {
    console.error('[razorpay] sync failed:', err.message)
    res.status(502).json({ error: 'sync failed' })
  }
})
// Admin-only: create a subscription for an arbitrary user and hand back the
// Razorpay-hosted payment link. This is the manual sales channel — the admin
// sends the link (WhatsApp/email) and the customer pays outside the app.
app.post('/api/admin/razorpay/link', requireAdmin, async (req, res) => {
  if (!razorpay) return res.status(503).json({ error: 'razorpay not configured' })
  const userId = String(req.body?.user_id || '').trim()
  let planSlug = normalisePlanSlug(req.body?.plan || 'monthly')
  if (!userId) return res.status(400).json({ error: 'user_id required' })
  if (!planSlug) return res.status(400).json({ error: 'unknown plan' })
  let currency = planSlug === 'yearly_usd' ? 'USD' : 'INR'
  let countryUsed = planSlug === 'yearly_usd' ? 'US' : DEFAULT_VISITOR_COUNTRY
  try {
    // The USD plan may not be configured yet; provision it once, like the signed-in
    // route does, so this channel can also send the $10 US link.
    if (planSlug === 'yearly_usd') {
      await ensureYearlyUsdPlan()
    } else if (planSlug === 'yearly') {
      // Country xlsx pricing: a country on the link request picks that country's
      // local plan and currency. Without one, yearly keeps its historic INR plan.
      const country = normaliseCountryCode(req.body?.country || req.body?.country_code)
      if (country) {
        const entry = priceForCountry(country)
        planSlug = await ensureYearlyPlan(entry)
        currency = String(entry.currency || 'INR').toUpperCase()
        countryUsed = country
      }
    }
    const result = await createSubscriptionForUser({ userId, planSlug })
    res.json({ ...result, plan: planSlug, currency, country: countryUsed })
  } catch (err) {
    const status = err?.status === 409 ? 409 : err?.status === 400 ? 400 : 502
    console.error('[razorpay] admin link failed:', err.message)
    res.status(status).json({
      error: status === 409 ? 'user already subscribed' : status === 400 ? err.message : 'could not create link',
    })
  }
})

function escapePostgrestValue(value) {
  // PostgREST reserved characters (, . ( )) in values must be double-quoted
  // https://postgrest.org/en/stable/api.html#reserved-characters
  if (/[,.()]/.test(value)) {
    return `"${value.replace(/"/g, '""')}"`
  }
  return value
}

app.get('/tracks', async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('*')
      .order('featured_order', { ascending: true, nullsFirst: false })
      .order('created_at', { ascending: true })
      .limit(100)

    if (error) {
      console.error(error)
      return res.status(500).json({ error: 'Fetch failed' })
    }

    const items = data.map((t) => trackToJson(t, req))
    res.json({ items, limit: 100, nextOffset: null, total: items.length, hasMore: false })
  } catch (err) {
    next(err)
  }
})

app.get('/search', async (req, res, next) => {
  try {
    const q = (req.query.q || '').trim()
    const allMode = req.query.all === 'true'
    const tracksMode = req.query.tracks === 'true'
    const albumsMode = req.query.albums === 'true'
    const artistsMode = req.query.artists === 'true'
    const playlistsMode = req.query.playlists === 'true'

    if (!q && !allMode) return res.json([])

    let query = supabase.from('tracks').select('*').limit(30)

    if (q) {
      const pattern = escapePostgrestValue(`%${q}%`)
      const orConditions = [
        `title.ilike.${pattern}`,
        `artist_names_text.ilike.${pattern}`,
      ]
      query = query.or(orConditions.join(','))
    }

    const { data, error } = await query

    if (error) {
      console.error(error)
      return res.status(500).json({ error: 'Search failed' })
    }

    // Audio-source match format (used by matches())
    const matchItems = data.map((t) => ({
      id: t.id,
      title: t.title,
      artists: t.artist_names,
      duration: t.duration * 1000000,
      thumbnail: t.thumbnail || null,
      externalUri: `${req.protocol}://${req.get('host')}/stream/${t.id}`,
    }))

    // Full track format (used by metadata search)
    const fullTracks = data.map((t) => trackToJson(t, req))

    if (allMode) {
      return res.json({
        tracks: fullTracks,
        albums: [],
        artists: [],
        playlists: [],
      })
    }

    if (tracksMode) {
      return res.json({ items: fullTracks, limit: 30, nextOffset: null, total: fullTracks.length, hasMore: false })
    }

    if (albumsMode || artistsMode || playlistsMode) {
      return res.json({ items: [], limit: 30, nextOffset: null, total: 0, hasMore: false })
    }

    res.json(matchItems)
  } catch (err) {
    next(err)
  }
})

app.get('/stream/:id', async (req, res, next) => {
  try {
    const { data: track, error } = await supabase
      .from('tracks')
      .select('storage_path')
      .eq('id', req.params.id)
      .single()

    if (error || !track) {
      return res.status(404).json({ error: 'Track not found' })
    }

    const ext = track.storage_path.split('.').pop().toLowerCase()
    const fmt = ext === 'm4a' ? 'mp4' : ext === 'weba' ? 'webm' : ext

    // Serve audio ONLY from the Cloudflare R2 public CDN. There is deliberately
    // no Supabase Storage signed-URL fallback here: that path burned the
    // Storage CDN egress quota. An unconfigured CDN fails loudly instead.
    const publicUrl = r2PublicUrl(track.storage_path)
    if (!publicUrl) {
      return res.status(503).json({
        error: 'Audio CDN is not configured (R2_BASE_URL is missing)',
      })
    }

    res.json({
      url: publicUrl,
      container: fmt,
      type: 'lossy',
      codec: fmt === 'opus' ? 'opus' : fmt === 'mp3' ? 'mp3' : fmt,
      bitrate: fmt === 'opus' ? 96000 : 128000,
    })
  } catch (err) {
    next(err)
  }
})

// Same-origin audio proxy for the admin "Add Sync Lyrics" player.
// Streams the track bytes (with Range support for seeking) so playback does
// not depend on bucket CORS or direct cross-origin media loading.
// Audio is stored in Cloudflare R2 (when configured) or Supabase Storage, so
// we try R2 first and fall back to Supabase Storage for either backend.
const AUDIO_MIME = {
  mp3: 'audio/mpeg', m4a: 'audio/mp4', mp4: 'audio/mp4',
  opus: 'audio/ogg', oga: 'audio/ogg', ogg: 'audio/ogg',
  weba: 'audio/webm', webm: 'audio/webm',
  wav: 'audio/wav', flac: 'audio/flac',
}

app.get('/stream/:id/file', async (req, res, next) => {
  try {
    const { data: track, error } = await supabase
      .from('tracks')
      .select('storage_path')
      .eq('id', req.params.id)
      .single()

    if (error || !track) return res.status(404).json({ error: 'Track not found' })

    let buf = null
    if (r2) {
      try {
        const obj = await r2.send(new GetObjectCommand({ Bucket: R2_BUCKET, Key: track.storage_path }))
        if (obj.Body) buf = Buffer.from(await obj.Body.transformToByteArray())
      } catch (_) { /* fall through to Supabase Storage */ }
    }
    if (!buf) {
      // Deliberately NO Supabase Storage fallback — see the cached-egress notes
      // at R2_PUBLIC_BASE_URL. Fail loudly so a CDN outage is visible.
      return res.status(503).json({ error: 'Audio CDN unavailable (R2 fetch failed)' })
    }

    const ext = (track.storage_path.split('.').pop() || '').toLowerCase()
    const mime = AUDIO_MIME[ext] || 'application/octet-stream'

    res.set('Accept-Ranges', 'bytes')
    res.set('Cache-Control', 'no-store')
    res.set('Content-Type', mime)

    const m = req.headers.range && /^bytes=(\d+)-(\d*)$/.exec(req.headers.range)
    if (m) {
      const start = parseInt(m[1], 10)
      const end = m[2] ? parseInt(m[2], 10) : buf.length - 1
      const s = Math.max(0, start)
      const e = Math.min(buf.length - 1, end)
      if (s > e) {
        res.status(416)
        res.set('Content-Range', `bytes */${buf.length}`)
        return res.end()
      }
      res.status(206)
      res.set('Content-Range', `bytes ${s}-${e}/${buf.length}`)
      res.set('Content-Length', e - s + 1)
      return res.end(buf.subarray(s, e + 1))
    }

    res.set('Content-Length', buf.length)
    res.end(buf)
  } catch (err) {
    next(err)
  }
})

// Admin-only audio preview: streams an uploaded audio file (by storage path)
// with Range support so the admin can verify a just-uploaded original/karaoke
// .opus by playing it. Never exposes the raw path — the browser just plays
// this same-origin, admin-protected endpoint.
app.get('/api/admin/audio/file', requireAdmin, async (req, res, next) => {
  try {
    const path = (req.query.path || '').toString().trim()
    if (!path) return res.status(400).json({ error: 'path is required' })

    let buf = null
    if (r2) {
      try {
        const obj = await r2.send(new GetObjectCommand({ Bucket: R2_BUCKET, Key: path }))
        if (obj.Body) buf = Buffer.from(await obj.Body.transformToByteArray())
      } catch (_) { /* fall through to Supabase Storage */ }
    }
    if (!buf) {
      // Deliberately NO Supabase Storage fallback — see the cached-egress notes
      // at R2_PUBLIC_BASE_URL. Fail loudly so a CDN outage is visible.
      return res.status(503).json({ error: 'Audio CDN unavailable (R2 fetch failed)' })
    }

    const ext = (path.split('.').pop() || '').toLowerCase()
    const mime = AUDIO_MIME[ext] || 'application/octet-stream'
    // Only serve known audio extensions: the R2 bucket may later hold artwork /
    // other objects, and this admin route must never become a general file
    // exfiltration path for them.
    if (ext !== '' && !AUDIO_MIME[ext]) {
      return res.status(400).json({ error: 'Only audio files are served' })
    }

    res.set('Accept-Ranges', 'bytes')
    res.set('Cache-Control', 'no-store')
    res.set('Content-Type', mime)

    const m = req.headers.range && /^bytes=(\d+)-(\d*)$/.exec(req.headers.range)
    if (m) {
      const start = parseInt(m[1], 10)
      const end = m[2] ? parseInt(m[2], 10) : buf.length - 1
      const s = Math.max(0, start)
      const e = Math.min(buf.length - 1, end)
      if (s > e) {
        res.status(416)
        res.set('Content-Range', `bytes */${buf.length}`)
        return res.end()
      }
      res.status(206)
      res.set('Content-Range', `bytes ${s}-${e}/${buf.length}`)
      res.set('Content-Length', e - s + 1)
      return res.end(buf.subarray(s, e + 1))
    }

    res.set('Content-Length', buf.length)
    res.end(buf)
  } catch (err) {
    next(err)
  }
})

/** HEAD an R2 object to confirm it physically exists. Never throws. */
async function r2ObjectIsPresent(key) {
  if (!r2Enabled || !r2 || !key) return { exists: false, size: null, error: 'R2 not configured' }
  try {
    const head = await r2.send(new HeadObjectCommand({ Bucket: R2_BUCKET, Key: key }))
    return { exists: true, size: Number(head.ContentLength) || null, error: null }
  } catch (err) {
    if (err && err.$metadata && err.$metadata.httpStatusCode === 404) {
      return { exists: false, size: null, error: 'Not found in R2' }
    }
    return { exists: false, size: null, error: 'R2 HEAD failed' }
  }
}

// Admin: live "updated / not updated" status for a track's three audio files
// (Original Audio File, Karaoke Audio File, Ringtone File). Each is reported
// from its DB path plus an R2 HEAD existence/size check when R2 is enabled.
app.get('/api/admin/tracks/:id/audio-status', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('id, title, storage_path, karaoke_storage_path, ringtone_storage_path, ringtone_source_storage_path, updated_at')
      .eq('id', req.params.id)
      .maybeSingle()
    if (error) return res.status(500).json({ error: error.message })
    if (!data) return res.status(404).json({ error: 'Track not found' })

    const kinds = [
      { key: 'original', column: 'storage_path', label: 'Original Audio File' },
      { key: 'karaoke', column: 'karaoke_storage_path', label: 'Karaoke Audio File' },
      { key: 'ringtone', column: 'ringtone_storage_path', label: 'Ringtone File' },
      // Optional FULL-LENGTH MP3 the custom-ringtone picker cuts windows from
      // (migration 066, round-5 item 25). Reported by the same audit so a missing or
      // stale source is as visible as a missing original.
      { key: 'ringtone_source', column: 'ringtone_source_storage_path', label: 'Ringtone Source (full MP3)' },
    ]
    const statuses = await Promise.all(kinds.map(async (k) => {
      const path = (data[k.column] || '').trim()
      if (!path) return { key: k.key, label: k.label, updated: false, path: null, size: null, note: 'Not updated' }
      const head = await r2ObjectIsPresent(path)
      const unavailable = head.error === 'R2 not configured' || head.error === 'R2 HEAD failed'
      return {
        key: k.key,
        label: k.label,
        updated: unavailable ? true : head.exists,
        path,
        size: head.size,
        note: unavailable
          ? 'Recorded (R2 check unavailable)'
          : head.exists
            ? 'Updated · R2 verified'
            : 'Path set, but object missing in R2',
      }
    }))

    res.json({
      track_id: data.id,
      title: data.title,
      updated_at: data.updated_at,
      r2_verified: r2Enabled,
      checked_at: new Date().toISOString(),
      statuses,
    })
  } catch (err) { next(err) }
})

app.get('/browse/sections', async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('id, title, thumbnail, duration, artist_names')
      .limit(100)

    if (error) {
      console.error(error)
      return res.status(500).json({ error: 'Browse failed' })
    }

    // Each track is its own section — completely independent, no grouping
    const sections = data.map((t) => ({
      id: `section-${t.id}`,
      title: t.title,
      externalUri: '',
      browseMore: false,
      items: [{
        id: `album-${t.id}`,
        name: t.title,
        externalUri: '',
        artists: (t.artist_names || []).map((name) => ({
          id: name.toLowerCase().replace(/\s+/g, '-'),
          name,
          externalUri: '',
          images: null,
        })),
        images: t.thumbnail ? [{ url: t.thumbnail, width: 300, height: 300 }] : [],
        albumType: 'single',
        releaseDate: null,
      }],
    }))

    res.json({
      items: sections,
      limit: 100,
      nextOffset: null,
      total: sections.length,
      hasMore: false,
    })
  } catch (err) {
    next(err)
  }
})

app.get('/browse/sections/:id/items', async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('id, title, thumbnail, duration, artist_names')
      .limit(100)

    if (error) {
      console.error(error)
      return res.status(500).json({ error: 'Browse failed' })
    }

    const items = [{
      id: PLAYLIST_ID,
      name: 'Supabase Songs',
      description: `${data.length} devotional tracks`,
      externalUri: '',
      owner: DEFAULT_USER,
      images: data[0]?.thumbnail ? [{ url: data[0].thumbnail, width: 300, height: 300 }] : [],
    }]

    res.json({ items, limit: 50, nextOffset: null, total: items.length, hasMore: false })
  } catch (err) {
    next(err)
  }
})

app.get('/tracks/:id', async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('*')
      .eq('id', req.params.id)
      .single()

    if (error || !data) {
      return res.status(404).json({ error: 'Track not found' })
    }

    res.json(trackToJson(data, req))
  } catch (err) {
    next(err)
  }
})

app.get('/playlists/:id', async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('id, title, thumbnail')
      .limit(100)

    if (error) {
      console.error(error)
      return res.status(500).json({ error: 'Failed' })
    }

    res.json({
      id: PLAYLIST_ID,
      name: 'Supabase Songs',
      description: `${data.length} devotional tracks`,
      externalUri: '',
      owner: DEFAULT_USER,
      images: data[0]?.thumbnail ? [{ url: data[0].thumbnail, width: 300, height: 300 }] : [],
    })
  } catch (err) {
    next(err)
  }
})

app.get('/playlists/:id/tracks', async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('*')
      .order('created_at', { ascending: true })
      .limit(100)

    if (error) {
      console.error(error)
      return res.status(500).json({ error: 'Failed' })
    }

    const items = data.map((t) => trackToJson(t, req))
    res.json({ items, limit: 100, nextOffset: null, total: items.length, hasMore: false })
  } catch (err) {
    next(err)
  }
})

app.get('/albums/:id', async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('*')
      .limit(1)

    if (error || !data?.length) {
      return res.status(404).json({ error: 'Not found' })
    }

    const t = data[0]
    const artists = (t.artist_names || []).map((name) => ({
      id: name.toLowerCase().replace(/\s+/g, '-'),
      name,
      externalUri: '',
      images: null,
    }))

    res.json({
      id: req.params.id,
      name: 'Supabase Album',
      artists,
      images: t.thumbnail ? [{ url: t.thumbnail, width: 300, height: 300 }] : [],
      releaseDate: null,
      externalUri: '',
      totalTracks: 0,
      albumType: 'album',
      recordLabel: null,
      genres: [],
    })
  } catch (err) {
    next(err)
  }
})

app.get('/albums/:id/tracks', async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('*')
      .limit(100)

    if (error) {
      console.error(error)
      return res.status(500).json({ error: 'Failed' })
    }

    const items = data.map((t) => trackToJson(t, req))
    res.json({ items, limit: 100, nextOffset: null, total: items.length, hasMore: false })
  } catch (err) {
    next(err)
  }
})

app.get('/artists/:id', async (req, res, next) => {
  res.json({
    id: req.params.id,
    name: req.params.id.replace(/-/g, ' '),
    externalUri: '',
    images: [],
    genres: null,
    followers: null,
  })
})

app.get('/artists/:id/top-tracks', async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('*')
      .limit(20)

    if (error) {
      console.error(error)
      return res.status(500).json({ error: 'Failed' })
    }

    const items = data.map((t) => trackToJson(t, req))
    res.json({ items, limit: 100, nextOffset: null, total: items.length, hasMore: false })
  } catch (err) {
    next(err)
  }
})

// Public: admin-created albums with their assigned tracks. Used by the app's
// home "Albums" component to show admin albums, and by the album screen to
// play an album's tracks first-to-last. Each album includes its cover and the
// ordered list of assigned tracks (in insertion order).
app.get('/api/albums', async (req, res, next) => {
  try {
    const { data: albums, error: aErr } = await supabase
      .from('albums')
      .select('*')
      .order('featured_order', { ascending: true, nullsFirst: false })
      .order('created_at', { ascending: true })
    if (aErr) {
      console.error('[albums] fetch failed:', aErr.message)
      return res.status(500).json({ error: 'Failed to fetch albums' })
    }

    // Fetch all tracks once, then group by album membership (featured first,
    // then insertion order by created_at asc).
    const { data: allTracks, error: tErr } = await supabase
      .from('tracks')
      .select('*')
      .order('featured_order', { ascending: true, nullsFirst: false })
      .order('created_at', { ascending: true })
    if (tErr) {
      console.error('[albums] tracks fetch failed:', tErr.message)
      return res.status(500).json({ error: 'Failed to fetch album tracks' })
    }

    const trackById = {}
    for (const t of allTracks || []) trackById[t.id] = t

    // Group by the many-to-many album_songs membership with per-album order.
    const byAlbum = {}
    let albumsMode = false
    try {
      const { data: memberships, error: mErr } = await supabase
        .from('album_songs')
        .select('album_id, track_id, position')
        .order('position', { ascending: true, nullsFirst: false })
      if (!mErr && memberships && memberships.length) {
        albumsMode = true
        for (const m of memberships) {
          const t = trackById[m.track_id]
          if (t) (byAlbum[m.album_id] = byAlbum[m.album_id] || []).push({ track: t, pos: m.position ?? 0 })
        }
      }
    } catch (_) {
      albumsMode = false
    }

    // Backward compatibility: when album_songs is unavailable (migration 015
    // not applied) or empty, fall back to grouping by the legacy
    // tracks.album_id column. Also include any track whose album_id is set but
    // is not yet in album_songs, so nothing is ever lost.
    if (!albumsMode) {
      for (const t of allTracks || []) {
        if (t.album_id) (byAlbum[t.album_id] = byAlbum[t.album_id] || []).push({ track: t, pos: 0 })
      }
    } else {
      for (const t of allTracks || []) {
        if (!t.album_id) continue
        const exists = (byAlbum[t.album_id] || []).some((x) => x.track.id === t.id)
        if (!exists) (byAlbum[t.album_id] = byAlbum[t.album_id] || []).push({ track: t, pos: -1 })
      }
    }

    const items = (albums || []).map((a) => {
      const list = (byAlbum[a.id] || [])
        .slice()
        .sort((x, y) => x.pos - y.pos)
        .map((x) => trackToJson(x.track, req))
      return {
        id: a.id,
        name: a.name,
        cover_url: a.cover_url || null,
        images: a.cover_url ? [{ url: a.cover_url, width: 300, height: 300 }] : [],
        status: a.status || 'free',
        tracks: list,
      }
    })

    res.json({ items })
  } catch (err) {
    next(err)
  }
})

// Lightweight, public health check used by keep-alive pings / uptime monitors
// to prevent Render free-tier idle spin-down (cold starts). No DB, fast.
app.get('/health', (req, res) => {
  res.json({ status: 'ok', time: new Date().toISOString() })
})

app.get('/users/me', (req, res) => {  res.json(DEFAULT_USER)
})

// ----- Admin authentication (ADMIN_TOKEN) -----
//
// The admin surface (/admin page + /api/admin/*) is protected by a shared
// secret in ADMIN_TOKEN. The browser authenticates once via
// POST /api/admin/login (timing-safe comparison), which sets a short-lived,
// HttpOnly, SameSite=Strict session cookie whose value is HMAC-SHA256 signed
// with the same secret (so it cannot be forged without the token).
//
// Fail-closed: if ADMIN_TOKEN is not configured, admin endpoints return 503
// and the /admin page shows a "not configured" message — never an open admin.
// Read live from `secrets` (populated from the vault at startup).
const ADMIN_COOKIE_NAME = 'sangeet_admin_session'
const ADMIN_SESSION_TTL_SECONDS = 8 * 60 * 60 // 8 hours
const ADMIN_COOKIE_MAX_AGE = 1000 * ADMIN_SESSION_TTL_SECONDS

// Brute-force protection: limit login attempts per IP. After 10 failed/any
// attempts within 15 minutes, the IP is throttled with a 429. This prevents
// automated token guessing against the admin login endpoint.
const adminLoginLimiter = rateLimit({
  windowMs: 15 * 60 * 1000, // 15 minutes
  limit: 10, // max attempts per window
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: { error: 'Too many login attempts. Try again later.' },
})

function signAdminSession() {
  const exp = Date.now() + ADMIN_COOKIE_MAX_AGE
  const payload = `${exp}`
  const sig = crypto
    .createHmac('sha256', secrets.admin_token)
    .update(payload)
    .digest('base64url')
  return `${payload}.${sig}`
}

function verifyAdminSession(value) {
  if (!value) return false
  const [expStr, sig] = value.split('.')
  const exp = Number(expStr)
  if (!Number.isFinite(exp) || exp <= Date.now()) return false
  if (!sig) return false
  const expected = crypto
    .createHmac('sha256', secrets.admin_token)
    .update(expStr)
    .digest('base64url')
  try {
    return crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(expected))
  } catch {
    return false
  }
}

function adminSessionCookieValue(req) {
  const header = req.headers.cookie || ''
  for (const part of header.split(';')) {
    const idx = part.indexOf('=')
    if (idx === -1) continue
    const name = part.slice(0, idx).trim()
    if (name === ADMIN_COOKIE_NAME) return part.slice(idx + 1).trim()
  }
  return ''
}

// ----- Clerk (email) admin auth -----
// Optional, fail-safe: only activates when CLERK_SECRET_KEY is configured.
// If enabled and a valid Clerk session is present on a request, /api/admin/*
// is allowed. Otherwise the legacy ADMIN_TOKEN cookie flow is used, so the
// admin keeps working even before Clerk is set up.
// NOTE: clerkClient is re-initialized after vault/env secrets load (see start())
// so that a vault-loaded CLERK_SECRET_KEY takes effect without requiring a
// separate code change. clerkEnabled checks the live secrets, not just the
// captured initial client.
let clerkClient = secrets.clerk_secret_key
  ? createClerkClient({ secretKey: secrets.clerk_secret_key })
  : null
function initClerkClient() {
  if (secrets.clerk_secret_key) {
    try {
      clerkClient = createClerkClient({ secretKey: secrets.clerk_secret_key })
      console.log('[secrets] clerk client initialized')
    } catch (e) {
      console.warn(`[secrets] clerk client init failed: ${e.message}`)
      clerkClient = null
    }
  } else {
    clerkClient = null
  }
}
const clerkEnabled = () => !!secrets.clerk_secret_key && !!clerkClient

// ----- Zoho CRM Plus -----
// Optional, fail-safe and OFF by default. The client is built after the
// vault/AWS secret loads (see bootstrap) so a vault- or AWS-stored credential
// takes effect without a code change, exactly like the Clerk and Razorpay
// clients.
//
// Nothing here can break an existing request: every method of the client
// resolves to { ok, ... } and never throws, and a disabled client short
// circuits before any network call is made.
let zohoCrm = createZohoCrm({ secrets, log: console })

function initZohoCrm() {
  zohoCrm = createZohoCrm({ secrets, log: console })
  const cfg = zohoCrm.config
  if (!cfg.enabled) {
    console.log('[zoho] disabled: set ZOHO_CRM_ENABLED=1 to turn the CRM integration on')
    return
  }
  const missing = []
  if (!cfg.hasClientId) missing.push('zoho_client_id')
  if (!cfg.hasClientSecret) missing.push('zoho_client_secret')
  if (!cfg.hasRefreshToken) missing.push('zoho_refresh_token')
  if (missing.length) {
    // Enabled but incomplete: the client refuses every call (missing_credentials),
    // so the website keeps working and only the CRM sync is inert.
    console.warn(`[zoho] enabled but incomplete: missing ${missing.join(', ')}`)
    return
  }
  console.log('[zoho] enabled: partner applications and subscriptions sync to CRM')
}

function readCookie(req, name) {
  const header = req.headers.cookie || ''
  for (const part of header.split(';')) {
    const idx = part.indexOf('=')
    if (idx === -1) continue
    if (part.slice(0, idx).trim() === name) {
      const raw = part.slice(idx + 1).trim()
      try { return decodeURIComponent(raw) } catch (_) { return raw }
    }
  }
  return ''
}

// Authorised parties for session-token verification. Configurable so a preview
// deployment can add its own origin without a code change; defaults cover the
// apex and both live hosts.
const CLERK_AUTHORIZED_PARTIES = (process.env.CLERK_AUTHORIZED_PARTIES ||
  'https://soulfulbhakti.com,https://www.soulfulbhakti.com,https://admin.soulfulbhakti.com')
  .split(',')
  .map((value) => value.trim())
  .filter(Boolean)

/**
 * Non-sensitive description of a session JWT for diagnostics.
 *
 * Decodes the PAYLOAD ONLY (no signature check, no trust implied) to report the
 * issuer, authorised party and expiry - the three claims that decide whether a
 * key and a token belong together. The token itself, the signature and the full
 * subject are never logged: `sub` is truncated to 8 characters.
 */
function describeSessionToken(token) {
  const raw = String(token || '')
  try {
    const parts = raw.split('.')
    if (parts.length !== 3) return { malformed: true, len: raw.length, segments: parts.length }
    const json = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'))
    return {
      len: raw.length,
      iss: json.iss || null,
      azp: json.azp || null,
      sub: typeof json.sub === 'string' ? `${json.sub.slice(0, 8)}…` : null,
      expInSeconds: typeof json.exp === 'number' ? json.exp - Math.floor(Date.now() / 1000) : null,
    }
  } catch {
    return { unparsable: true, len: raw.length }
  }
}

async function verifyClerkRequest(req) {
  if (!clerkClient) return null
  const token = readCookie(req, '__session') ||
    (req.headers.authorization && req.headers.authorization.startsWith('Bearer ')
      ? req.headers.authorization.slice(7).trim()
      : '')
  if (!token) return null
  try {
    // `verifyToken` is a STANDALONE export of @clerk/backend. The object from
    // createClerkClient() exposes resources (users, sessions, organizations...)
    // and has NO verifyToken method, so calling it there threw
    // "clerkClient.verifyToken is not a function" on every request - and the
    // silent catch below turned that TypeError into a 401 for the whole session.
    return (await verifyToken(token, {
      secretKey: secrets.clerk_secret_key,
      authorizedParties: CLERK_AUTHORIZED_PARTIES,
    })) || null
  } catch (err) {
    // Log the REASON, never the token. Until now this catch was silent, so
    // "wrong Clerk instance" and "token rejected for another reason" were
    // indistinguishable from the outside.
    console.warn(
      '[auth] token verification failed:',
      err?.name || 'Error',
      '-',
      String(err?.message || '').slice(0, 200),
      '| expected parties:',
      CLERK_AUTHORIZED_PARTIES.join(' '),
      '| token:',
      JSON.stringify(describeSessionToken(token)),
    )
    return null
  }
}

// Public: tells the admin page whether email (Clerk) login is available and
// returns the publishable key so the front-end can render Clerk sign-in.
app.get('/api/admin/auth-config', (req, res) => {
  res.json({ clerkEnabled: clerkEnabled(), publishableKey: secrets.clerk_publishable_key || '' })
})

// Middleware protecting /api/admin/*. The cookie must be present, valid, and
// unexpired. On failure a 401 is returned (the SPA shows the login form).
async function requireAdmin(req, res, next) {
  // The legacy ADMIN_TOKEN session is checked first so that a stale or
  // non-company Clerk session can never lock a valid token session out.
  const tokenSessionOk =
    Boolean(secrets.admin_token) && verifyAdminSession(adminSessionCookieValue(req))

  // Preferred path: a valid Clerk (email) session.
  if (clerkEnabled()) {
    const claims = await verifyClerkRequest(req)
    if (claims) {
      // Strict admin email-domain policy: only @soulfulbhakti.com allowed.
      // (Requires a Clerk session-token JWT template that includes the
      //  emailAddress claim; Clerk's DEFAULT template does NOT include it.)
      const email = (claims.emailAddress || claims.email || '').toLowerCase()
      // Fail CLOSED: a claim-less session (missing emailAddress) must never
      // grant admin access — the old `email &&` guard skipped the domain
      // check when email was '' and made every signed-in Clerk user an admin.
      if (!email || !email.endsWith('@soulfulbhakti.com')) {
        // A signed-in Clerk user from an unauthorized domain OR a session
        // without the email claim must NOT be granted admin access — but must
        // NOT block a valid token session either. Fall through to the token
        // check; only 403 if that also fails, so a non-company Clerk session
        // cannot break token login.
        if (!tokenSessionOk) {
          return res.status(403).json({
            error: email
              ? 'This email domain is not authorized for the admin.'
              : 'The Clerk session is missing the admin email claim.',
          })
        }
        return next()
      }
      return next()
    }
  }
  // Fail-safe fallback: the legacy ADMIN_TOKEN session.
  if (!secrets.admin_token) {
    return res.status(503).json({ error: 'admin not configured' })
  }
  if (!tokenSessionOk) {
    return res.status(401).json({ error: 'unauthorized' })
  }
  next()
}

// Cloudflare R2 (S3-compatible) client for music uploads. Credentials come
// from the vault (secrets.*). When unset, the admin upload falls back to
// Supabase Storage (the previous behaviour).
const R2_BUCKET = process.env.R2_BUCKET_NAME || 'soulful-bhakti-music'

// ------------------------------------------------------------------
// Specials (curated home shelves + their landscape banners)
// ------------------------------------------------------------------
// The shelves themselves are derived in the app from track keywords; this
// table only stores PER-SHELF OVERRIDES: a display title/subtitle, ordering,
// hidden state, and the admin-uploaded landscape banner.
//
// The endpoints are deliberately tolerant of migration/027 not being applied
// yet: a missing table degrades to "no overrides" rather than a 500, so the
// home screen keeps working and the admin panel can still show its editor.

// ------------------------------------------------------------------
// Explicit track membership (migration 029)
//
// `special_tracks` and `featured_playlist_tracks` hold the ordered list of
// tracks the admin picked by hand, mirroring `album_songs`. Reads attach
// `trackIds` to each row; writes replace one row's list.
//
// A missing table (migration 029 not applied) degrades to "no explicit
// membership" rather than a 500, so an un-migrated project keeps working on
// keywords alone.
// ------------------------------------------------------------------
async function readMembership(table, idColumn) {
  try {
    const { data, error } = await supabase
      .from(table)
      .select(`${idColumn}, track_id, position`)
      .order('position', { ascending: true })
    if (error || !Array.isArray(data)) return {}
    const out = {}
    for (const row of data) {
      const key = row[idColumn]
      if (!key) continue
      ;(out[key] = out[key] || []).push(row.track_id)
    }
    return out
  } catch (_) {
    return {}
  }
}

// Validates a membership payload: { trackIds: [uuid, ...] }. Duplicates are
// dropped with order preserved, and every entry must be a UUID, so a stray
// value cannot reach the database as an opaque driver error.
function readTrackIdList(body) {
  const raw = body.trackIds
  if (!Array.isArray(raw)) return { error: 'trackIds must be an array' }
  if (raw.length > 1000) return { error: 'trackIds is limited to 1000 entries' }
  const seen = new Set()
  const trackIds = []
  for (const value of raw) {
    const id = String(value ?? '').trim().toLowerCase()
    if (!id) continue
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(id)) {
      return { error: `not a track id: ${String(value).slice(0, 40)}` }
    }
    if (seen.has(id)) continue
    seen.add(id)
    trackIds.push(id)
  }
  return { trackIds }
}

// Replaces one row's membership with [trackIds], in that order.
//
// Insert-then-prune rather than delete-then-insert: an upsert that fails (a
// track id that no longer exists, which the foreign key rejects) leaves the
// existing membership untouched instead of wiping it. The prune list is derived
// from the ids actually read back, so a bad filter can never delete wrong rows.
async function writeMembership(table, idColumn, id, trackIds) {
  if (trackIds.length) {
    const rows = trackIds.map((trackId, index) => ({
      [idColumn]: id,
      track_id: trackId,
      position: index,
    }))
    const { error } = await supabase
      .from(table)
      .upsert(rows, { onConflict: `${idColumn},track_id` })
    if (error) {
      // 23503 = foreign key violation, i.e. not a track in this project. That is
      // the caller's mistake, not a server fault.
      if (error.code === '23503') {
        return { badRequest: 'one of those track ids no longer exists' }
      }
      return { error: error.message }
    }
  }

  const { data: current, error: readError } = await supabase
    .from(table)
    .select('track_id')
    .eq(idColumn, id)
  if (readError) return { error: readError.message }

  const keep = new Set(trackIds)
  const stale = (Array.isArray(current) ? current : [])
    .map(r => r.track_id)
    .filter(t => !keep.has(t))
  if (stale.length) {
    const { error } = await supabase
      .from(table)
      .delete()
      .eq(idColumn, id)
      .in('track_id', stale)
    if (error) return { error: error.message }
  }
  return {}
}

// Reads special rows, returning [] when the table is absent. Each row carries
// its explicit `trackIds` (empty when nothing was picked by hand).
async function readSpecialRows() {
  try {
    const { data, error } = await supabase
      .from('specials')
      .select('*')
      .order('sort_order', { ascending: true, nullsFirst: false })
    if (error) return []
    const rows = Array.isArray(data) ? data : []
    const membership = await readMembership('special_tracks', 'special_id')
    return rows.map(row => ({ ...row, trackIds: membership[row.id] || [] }))
  } catch (_) {
    return []
  }
}

// Admin: list the special overrides.
app.get('/api/admin/specials', requireAdmin, async (req, res, next) => {
  try {
    res.json(await readSpecialRows())
  } catch (err) { next(err) }
})

// Admin: create or update one shelf's override (upsert by id).
app.put('/api/admin/specials/:id', requireAdmin, async (req, res, next) => {
  try {
    const id = String(req.params.id || '').trim()
    if (!id) return res.status(400).json({ error: 'id is required' })
    const { title, subtitle, banner_url, sort_order, is_hidden, keywords, match_keywords } = req.body || {}
    const updates = {}
    if (title !== undefined) {
      updates.title = typeof title === 'string' && title.trim() ? title.trim() : null
    }
    if (subtitle !== undefined) {
      updates.subtitle = typeof subtitle === 'string' && subtitle.trim() ? subtitle.trim() : null
    }
    if (banner_url !== undefined) {
      updates.banner_url = typeof banner_url === 'string' && banner_url.trim() ? banner_url.trim() : null
    }
    if (sort_order !== undefined) {
      updates.sort_order = sort_order == null ? null
        : (Number.isFinite(Number(sort_order)) ? Math.floor(Number(sort_order)) : null)
    }
    if (is_hidden !== undefined) updates.is_hidden = Boolean(is_hidden)
    // The shelf's automatic matching rule is data now, not the app's hardcoded
    // list (migration 029). Empty means "match nothing by keyword".
    if (keywords !== undefined) {
      const list = Array.isArray(keywords) ? keywords : String(keywords ?? '').split(',')
      updates.keywords = list
        .map(k => String(k).trim().toLowerCase())
        .filter(Boolean)
        .join(',')
    }
    if (match_keywords !== undefined) updates.match_keywords = Boolean(match_keywords)
    if (Object.keys(updates).length === 0) return res.status(400).json({ error: 'nothing to update' })
    updates.updated_at = new Date().toISOString()

    const { data, error } = await supabase
      .from('specials')
      .upsert({ id, ...updates }, { onConflict: 'id' })
      .select()
      .single()
    if (error) return res.status(500).json({ error: error.message })
    res.json(data)
  } catch (err) { next(err) }
})

// Admin: clear one shelf's overrides (reverts it to the built-in defaults).
app.delete('/api/admin/specials/:id', requireAdmin, async (req, res, next) => {
  try {
    const { error } = await supabase.from('specials').delete().eq('id', req.params.id)
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: true })
  } catch (err) { next(err) }
})

// Admin: replace one shelf's EXPLICIT track list. The body is
// { trackIds: [...] } in display order; an empty array clears the list.
// The rows in `specials` are the shelf; this is the membership.
app.put('/api/admin/specials/:id/tracks', requireAdmin, async (req, res, next) => {
  try {
    const id = String(req.params.id || '').trim()
    if (!id) return res.status(400).json({ error: 'id is required' })
    const { error: listError, trackIds } = readTrackIdList(req.body || {})
    if (listError) return res.status(400).json({ error: listError })
    const { error, badRequest } = await writeMembership('special_tracks', 'special_id', id, trackIds)
    if (badRequest) return res.status(400).json({ error: badRequest })
    if (error) return res.status(500).json({ error })
    res.json({ id, trackIds })
  } catch (err) { next(err) }
})

// ------------------------------------------------------------------
// Home wallpaper (a single app_settings row)
//
// The wallpaper is one URL stored under app_settings['home_wallpaper_url'].
// Key/value rather than a dedicated table so future single-value app settings
// need no migration. Readers treat NULL and '' as "no wallpaper".
// ------------------------------------------------------------------
const WALLPAPER_KEY = 'home_wallpaper_url'

// Admin: read the current wallpaper.
app.get('/api/admin/wallpaper', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('app_settings')
      .select('value')
      .eq('key', WALLPAPER_KEY)
      .maybeSingle()
    // A missing table (migration 028 not applied) degrades to "no wallpaper"
    // rather than a 500, so the admin panel still loads.
    if (error) return res.json({ url: null })
    res.json({ url: (data && data.value) ? data.value : null })
  } catch (err) { next(err) }
})

// Admin: set (or clear, with an empty url) the wallpaper.
app.put('/api/admin/wallpaper', requireAdmin, async (req, res, next) => {
  try {
    const { url } = req.body || {}
    if (url !== undefined && url !== null && typeof url !== 'string') {
      return res.status(400).json({ error: 'url must be a string' })
    }
    const value = typeof url === 'string' ? url.trim() : ''
    const { error } = await supabase
      .from('app_settings')
      .upsert({ key: WALLPAPER_KEY, value, updated_at: new Date().toISOString() }, { onConflict: 'key' })
    if (error) return res.status(500).json({ error: error.message })
    res.json({ url: value || null })
  } catch (err) { next(err) }
})

// ------------------------------------------------------------------
// "Newest Arrivals": tracks the admin pushes to the END of the shelf
// (owner request, 2026-12-09)
//
// The app sorts Newest Arrivals by release date, newest first, and the existing
// `tracks.featured_order` lifts a track to the FRONT. This is the mirror: an
// explicit list of track ids whose tracks sort AFTER every other track, in the
// order the ids appear.
//
// It is one JSON value in the SAME `app_settings` key/value table the wallpaper and
// the social icons already use, so it needs NO migration - which matters, because a
// new column would mean someone has to run SQL against production before the
// feature works at all. "Last of the list" is inherently an order, not a per-track
// flag, and one value makes the write atomic: the admin cannot end up with two
// half-updated orders.
// ------------------------------------------------------------------
const NEWEST_LAST_KEY = 'newest_arrivals_pushed_last'
const NEWEST_LAST_MAX = 200

function readNewestLastIds(body) {
  const raw = Array.isArray(body?.ids) ? body.ids : null
  if (raw === null) return { error: 'ids array required' }
  if (raw.length > NEWEST_LAST_MAX) {
    return { error: `at most ${NEWEST_LAST_MAX} tracks` }
  }
  const ids = []
  const seen = new Set()
  for (const item of raw) {
    const id = String(item ?? '').trim()
    // Track ids are uuids; anything else is dropped rather than stored.
    if (!id || id.length > 64) continue
    if (!/^[A-Za-z0-9_-]+$/.test(id)) continue
    if (seen.has(id)) continue
    seen.add(id)
    ids.push(id)
  }
  return { ids }
}

// Admin: read the pushed-to-end list, with titles so the panel can show names.
app.get('/api/admin/newest-last', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('app_settings')
      .select('value')
      .eq('key', NEWEST_LAST_KEY)
      .maybeSingle()
    if (error) throw error
    let ids = []
    try {
      const parsed = JSON.parse(String(data?.value ?? '[]'))
      if (Array.isArray(parsed)) ids = parsed.map((x) => String(x)).slice(0, NEWEST_LAST_MAX)
    } catch (_) {
      // Malformed value: treated as "nothing pushed", which is the correct render.
    }
    let tracks = []
    if (ids.length) {
      const { data: rows } = await supabase
        .from('tracks')
        .select('id,title')
        .in('id', ids)
      const byId = new Map((rows ?? []).map((r) => [r.id, r]))
      // Keep the STORED order, and drop ids whose track no longer exists so the
      // panel never shows a ghost row.
      tracks = ids
        .filter((id) => byId.has(id))
        .map((id) => ({ id, title: byId.get(id).title ?? id }))
    }
    res.json({ ok: true, ids, tracks })
  } catch (e) {
    next(e)
  }
})

// Admin: replace the pushed-to-end list (the whole order, in one write).
app.put('/api/admin/newest-last', requireAdmin, async (req, res, next) => {
  try {
    const parsed = readNewestLastIds(req.body)
    if (parsed.error) return res.status(400).json({ error: parsed.error })
    const { error } = await supabase
      .from('app_settings')
      .upsert(
        { key: NEWEST_LAST_KEY, value: JSON.stringify(parsed.ids), updated_at: new Date().toISOString() },
        { onConflict: 'key' }
      )
    if (error) throw error
    res.json({ ok: true, ids: parsed.ids })
  } catch (e) {
    next(e)
  }
})

// ------------------------------------------------------------------
// Social icons shown at the bottom of the app's About screen (round-5 item 24)
//
// ONE JSON value under app_settings['about_social_links'], for the same reason the
// wallpaper is a single row: no migration, and a future single-value setting needs
// none either. The app reads it through its own server (public read, anon key).
//
// Shape: [{ platform, url }, ...] in DISPLAY order. `platform` is a slug ("youtube",
// "instagram", ...) that the app maps to an icon with a safe fallback, so the admin
// can add a platform tomorrow and still get a tappable icon.
// ------------------------------------------------------------------
const SOCIAL_LINKS_KEY = 'about_social_links'
const SOCIAL_PLATFORM_MAX = 24
const SOCIAL_URL_MAX = 300
const SOCIAL_LINKS_MAX = 12

// Accepts only http(s): the app opens these in an external application, so a
// javascript:/file: target must never be storable.
function cleanSocialUrl(value) {
  const url = String(value ?? '').trim()
  if (!url) return ''
  if (url.length > SOCIAL_URL_MAX) return ''
  if (!/^https?:\/\//i.test(url)) return ''
  try {
    // eslint-disable-next-line no-new
    new URL(url)
    return url
  } catch (_) {
    return ''
  }
}

function readSocialLinks(body) {
  const raw = Array.isArray(body?.links) ? body.links : null
  if (raw === null) return { error: 'links array required' }
  if (raw.length > SOCIAL_LINKS_MAX) {
    return { error: `at most ${SOCIAL_LINKS_MAX} links` }
  }
  const links = []
  const seen = new Set()
  for (const item of raw) {
    const platform = String(item?.platform ?? '').trim().toLowerCase()
    const url = cleanSocialUrl(item?.url)
    if (!platform || !url) continue
    if (platform.length > SOCIAL_PLATFORM_MAX) continue
    if (!/^[a-z0-9_-]+$/.test(platform)) continue
    // One icon per platform: two YouTube links would render as two identical icons.
    if (seen.has(platform)) continue
    seen.add(platform)
    links.push({ platform, url })
  }
  return { links }
}

// Admin: read the configured social links.
app.get('/api/admin/social-links', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('app_settings')
      .select('value')
      .eq('key', SOCIAL_LINKS_KEY)
      .maybeSingle()
    // A missing table (migration 028 not applied) degrades to "none configured".
    if (error) return res.json({ links: [] })
    let links = []
    const value = data && data.value ? String(data.value) : ''
    if (value) {
      try {
        const decoded = JSON.parse(value)
        if (Array.isArray(decoded)) {
          links = decoded
            .map((item) => ({
              platform: String(item?.platform ?? '').trim().toLowerCase(),
              url: String(item?.url ?? '').trim(),
            }))
            .filter((item) => item.platform && item.url)
        }
      } catch (_) {
        links = []
      }
    }
    res.set('Cache-Control', 'no-store')
    res.json({ links })
  } catch (err) { next(err) }
})

// Admin: replace the whole list. An empty array clears every icon.
app.put('/api/admin/social-links', requireAdmin, async (req, res, next) => {
  try {
    const parsed = readSocialLinks(req.body || {})
    if (parsed.error) return res.status(400).json({ error: parsed.error })
    const { error } = await supabase
      .from('app_settings')
      .upsert(
        {
          key: SOCIAL_LINKS_KEY,
          value: JSON.stringify(parsed.links),
          updated_at: new Date().toISOString(),
        },
        { onConflict: 'key' },
      )
    if (error) return res.status(500).json({ error: error.message })
    res.set('Cache-Control', 'no-store')
    res.json({ links: parsed.links })
  } catch (err) { next(err) }
})

// ------------------------------------------------------------------
// Featured Playlists (the round chips under the home carousel)
// ------------------------------------------------------------------
// Reads every featured-playlist row, newest-safe: a missing table degrades to
// an empty list so an un-migrated project keeps its built-in chips.
async function readFeaturedPlaylistRows() {
  try {
    const { data, error } = await supabase.from('featured_playlists').select('*')
    if (error || !Array.isArray(data)) return []
    const membership = await readMembership('featured_playlist_tracks', 'playlist_id')
    return data.map(row => ({ ...row, trackIds: membership[row.id] || [] }))
  } catch (_) {
    return []
  }
}

// Admin: list the featured playlists.
app.get('/api/admin/featured-playlists', requireAdmin, async (req, res, next) => {
  try {
    res.json(await readFeaturedPlaylistRows())
  } catch (err) { next(err) }
})

// Validates one featured-playlist payload. Returns { error } or { row }.
// Keywords are stored as a comma-separated string; the app splits them. Both
// colors are optional and validated as hex when present.
function readFeaturedPlaylistPayload(body, { requireTitle = true } = {}) {
  const row = {}

  if (body.title !== undefined) {
    if (typeof body.title !== 'string' || !body.title.trim()) {
      return { error: 'title must be a non-empty string' }
    }
    row.title = body.title.trim()
  } else if (requireTitle) {
    return { error: 'title is required' }
  }

  if (body.keywords !== undefined) {
    const raw = body.keywords
    const list = Array.isArray(raw) ? raw : String(raw ?? '').split(',')
    row.keywords = list
      .map(k => String(k).trim().toLowerCase())
      .filter(Boolean)
      .join(',')
  }

  for (const key of ['color_from', 'color_to']) {
    if (!(key in body)) continue
    const value = body[key]
    if (value == null || value === '') { row[key] = null; continue }
    const res = cleanHexColor(value)
    if (!res.ok) return { error: `${key} must be a hex color like #RRGGBB` }
    row[key] = res.value
  }

  if (body.icon !== undefined) {
    row.icon = typeof body.icon === 'string' && body.icon.trim() ? body.icon.trim() : null
  }

  // An admin-uploaded icon wins over the glyph name in the app; the glyph stays
  // as the fallback so clearing the image never leaves an empty circle.
  if (body.icon_url !== undefined) {
    row.icon_url = typeof body.icon_url === 'string' && body.icon_url.trim()
      ? body.icon_url.trim()
      : null
  }

  // The BACKGROUND BANNER of this deity's detail screen (migration 030). Empty
  // clears it, and the app then draws its own placeholder banner instead.
  if (body.banner_url !== undefined) {
    row.banner_url = typeof body.banner_url === 'string' && body.banner_url.trim()
      ? body.banner_url.trim()
      : null
  }

  // Whether the keywords above add matching tracks on top of the explicit list.
  // false = the admin controls membership entirely by hand.
  if (body.match_keywords !== undefined) row.match_keywords = Boolean(body.match_keywords)

  if (body.sort_order !== undefined) {
    row.sort_order = body.sort_order == null ? null
      : (Number.isFinite(Number(body.sort_order)) ? Math.floor(Number(body.sort_order)) : null)
  }

  if (body.is_hidden !== undefined) row.is_hidden = Boolean(body.is_hidden)

  return { row }
}

// The upsert payload for `featured_playlists` must ALWAYS carry a title.
// `title` is `NOT NULL` with no default, and PostgreSQL enforces NOT NULL on
// the tuple PROPOSED for insertion even when `ON CONFLICT DO UPDATE` ends up
// updating an existing row (verified against Postgres: an icon-only payload
// fails with `null value in column "title" ... violates not-null constraint`
// on an existing row too). So when the payload omits a title and the row
// already exists, carry the existing title through — a content no-op, but it
// keeps the insert proposal constraint-valid on every branch.
function ensureFeaturedTitle(row, existing) {
  if (!('title' in row) && existing && typeof existing.title === 'string') {
    row.title = existing.title
  }
  return row
}

// Admin: create or update one featured playlist (upsert by id).
app.put('/api/admin/featured-playlists/:id', requireAdmin, async (req, res, next) => {
  try {
    const id = String(req.params.id || '').trim()
    if (!id) return res.status(400).json({ error: 'id is required' })
    if (!/^[a-z0-9-]{1,64}$/.test(id)) {
      return res.status(400).json({ error: 'id must be lowercase letters, digits or dashes' })
    }
    // A PUT is an upsert: it either creates the chip or edits an existing one.
    // Only CREATION really needs a name — an existing chip is edited
    // field-by-field (the icon upload/remove paths send `icon_url` alone), so a
    // missing title is fine once the row already exists. This mirrors the
    // specials endpoint, whose banner upload works the same way. A lookup
    // failure keeps requireTitle=true so the fail-closed default is unchanged.
    let requireTitle = true
    let existing = null
    try {
      const { data } = await supabase
        .from('featured_playlists')
        .select('id, title')
        .eq('id', id)
        .maybeSingle()
      existing = data || null
      if (existing) requireTitle = false
    } catch (_) { /* keep requireTitle=true */ }
    const { error: payloadError, row } = readFeaturedPlaylistPayload(req.body || {}, { requireTitle })
    if (payloadError) return res.status(400).json({ error: payloadError })
    if (Object.keys(row).length === 0) return res.status(400).json({ error: 'nothing to update' })
    // Carry the existing title into the upsert when the payload omits it (icon
    // upload / remove-icon only send { icon_url }) — see ensureFeaturedTitle.
    ensureFeaturedTitle(row, existing)

    row.updated_at = new Date().toISOString()
    const { data, error } = await supabase
      .from('featured_playlists')
      .upsert({ id, ...row }, { onConflict: 'id' })
      .select()
      .single()
    if (error) {
      // A missing `banner_url` means migration 030 was never applied. Say so in
      // plain words: the raw Postgres 42703 ("column ... does not exist") gives
      // the operator nothing to act on, and this is the one failure a banner
      // upload can hit that is not the admin's fault.
      if (error.code === '42703' && /banner_url/.test(error.message || '')) {
        return res.status(400).json({
          error: 'The database has no featured_playlists.banner_url column yet. '
            + 'Apply server/migrations/030_featured_playlist_banner.sql in Supabase '
            + '(it is a single "add column if not exists"), then try again.',
        })
      }
      return res.status(500).json({ error: error.message })
    }
    res.json(data)
  } catch (err) { next(err) }
})

// Admin: delete one featured playlist (and, by cascade, its track list).
app.delete('/api/admin/featured-playlists/:id', requireAdmin, async (req, res, next) => {
  try {
    const { error } = await supabase.from('featured_playlists').delete().eq('id', req.params.id)
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: true })
  } catch (err) { next(err) }
})

// Admin: replace one featured playlist's EXPLICIT track list. The body is
// { trackIds: [...] } in display order; an empty array clears the list.
app.put('/api/admin/featured-playlists/:id/tracks', requireAdmin, async (req, res, next) => {
  try {
    const id = String(req.params.id || '').trim()
    if (!id) return res.status(400).json({ error: 'id is required' })
    const { error: listError, trackIds } = readTrackIdList(req.body || {})
    if (listError) return res.status(400).json({ error: listError })
    const { error, badRequest } = await writeMembership('featured_playlist_tracks', 'playlist_id', id, trackIds)
    if (badRequest) return res.status(400).json({ error: badRequest })
    if (error) return res.status(500).json({ error })
    res.json({ id, trackIds })
  } catch (err) { next(err) }
})

// Public CDN base for the R2 bucket, e.g. https://music.soulfulbhakti.com
// Audio is served from here ONLY. Supabase Storage must never serve audio:
// signed-URL audio exhausted the Storage CDN (cached) egress quota in Aug 2026,
// which is what restricted the project. See the notes on the routes below.
const R2_PUBLIC_BASE_URL = (process.env.R2_BASE_URL || '').replace(/\/+$/, '')

/** Public R2 CDN URL for an object key, or null when the CDN is unconfigured. */
function r2PublicUrl(key) {
  return R2_PUBLIC_BASE_URL ? `${R2_PUBLIC_BASE_URL}/${key}` : null
}
let r2Enabled = false
let r2 = null

function initR2Client() {
  const endpoint = secrets.r2_account_id
    ? `https://${secrets.r2_account_id}.r2.cloudflarestorage.com`
    : ''
  r2Enabled = Boolean(
    endpoint && secrets.r2_access_key_id && secrets.r2_secret_access_key
  )
  r2 = r2Enabled
    ? new S3Client({
        region: 'auto',
        endpoint,
        credentials: {
          accessKeyId: secrets.r2_access_key_id,
          secretAccessKey: secrets.r2_secret_access_key,
        },
      })
    : null
}

async function uploadAudioToR2(key, body, contentType) {
  await r2.send(
    new PutObjectCommand({
      Bucket: R2_BUCKET,
      Key: key,
      Body: body,
      ContentType: contentType,
    })
  )
  return key
}

// Image objects are immutable (their keys embed a unique timestamp), so both
// the browser and the Cloudflare CDN can cache them for a year with the
// "immutable" directive: after the first visit, WebP covers load from cache
// and never touch Supabase Storage egress again.
async function uploadImageToR2(key, body, contentType) {
  await r2.send(
    new PutObjectCommand({
      Bucket: R2_BUCKET,
      Key: key,
      Body: body,
      ContentType: contentType,
      CacheControl: 'public, max-age=31536000, immutable',
    })
  )
  return key
}

// Best-effort cleanup of a replaced or deleted R2 audio object so the bucket
// never accumulates stale copies after an admin updates a mantra/track.
// Only objects matching OUR upload naming (epochms-name.opus|mp3) are ever
// deleted, so a mistaken or hand-typed path can never remove unrelated bucket
// content. Failures are logged and swallowed: cleanup must never block the
// metadata operation it follows.
async function deleteR2AudioFile(key) {
  if (!r2Enabled || typeof key !== 'string' || !key.trim()) return
  const cleanKey = key.trim()
  if (!/^\d+-.+\.(opus|mp3)$/i.test(cleanKey)) return
  try {
    await r2.send(new DeleteObjectCommand({ Bucket: R2_BUCKET, Key: cleanKey }))
  } catch (err) {
    console.warn(`[admin] failed to delete stale R2 object ${cleanKey}: ${err.message}`)
  }
}

// After a track update, drop the R2 objects that the row stopped pointing at
// (only the fields that actually CHANGED, compared against the pre-update row).
// `updates` carries the validated new values; `existing` the previous row.
async function cleanupReplacedR2Files(existing, updates) {
  if (!existing) return
  const pairs = [
    [updates && updates.storage_path, existing.storage_path],
    [updates && updates.karaoke_storage_path, existing.karaoke_storage_path],
    [updates && updates.ringtone_storage_path, existing.ringtone_storage_path],
    // The full-length ringtone source is an R2 object like the others: replacing or
    // clearing it must not leave the old object behind.
    [updates && updates.ringtone_source_storage_path, existing.ringtone_source_storage_path],
  ]
  for (const [next, prev] of pairs) {
    if (typeof next === 'string' && typeof prev === 'string' && next !== prev) {
      await deleteR2AudioFile(prev)
    }
  }
}

// ----- Admin CRUD -----
import multer from 'multer'
const upload = multer({
  storage: multer.memoryStorage(),
  // Bounds memory usage per upload: 110 MB covers the largest opus files
  // with headroom; oversized uploads are rejected with a 413.
  limits: { fileSize: 110 * 1024 * 1024 },
})

// ------------------------------------------------------------------
// Specials carousel banner geometry
// ------------------------------------------------------------------
// A Specials slide is a full-width landscape banner: the screen width less
// slideMargin (12dp) each side, so 336dp on a 360dp phone. 8:3 makes that 126dp
// tall — substantial, but it leaves the shelf below visible above the fold.
// See HomeSpecialsCarousel.bannerAspectRatio for the render side.
//
// 1440x540 is DERIVED rather than round. A slide is (screen width - 24dp), so
// 336dp on a 360dp phone and 387dp on a 411dp one; at 1440px wide the artwork is
// therefore 1:1 or better up to 4x density on a 360dp phone and up to 3.5x on a
// 411dp one, which is every mainstream phone. 1080x405 is the smallest that still
// looks sharp, 2160x810 the largest worth uploading (2.25x the bytes for no phone
// benefit — only a tablet would ever use them). The admin panel shows the same
// numbers as a spec table and validates the ratio to within 2%, because the app
// sizes the slide from the artwork's own ratio and would otherwise letterbox or
// stretch it.
const SPECIAL_BANNER_RATIO = 8 / 3
const SPECIAL_BANNER_LABEL = '8:3 (2.67:1)'
const SPECIAL_BANNER_WIDTH = 1440
const SPECIAL_BANNER_HEIGHT = 540

// The deity / featured-playlist detail banner. The detail hero is 2:1 (worth
// being stricter than the 8:3 carousel strip, which it would crop heavily).
const DEITY_BANNER_RATIO = 2
const DEITY_BANNER_LABEL = '2:1 landscape'
const DEITY_BANNER_WIDTH = 1080
const DEITY_BANNER_HEIGHT = 540

// The home wallpaper is NOT a full-screen background. The app draws it as a
// LANDSCAPE band across the top of the home page, behind the "Soulful Bhakti"
// header (see lib/modules/home/sections/home_wallpaper.dart) — the content
// below paints its own surface, so a full-screen image was only ever visible as
// that strip anyway. The upload is therefore landscape.
//
// The band is 8:3 — 0.75 of the height of the 2:1 band it used to be, at the same
// width — and the admin trims every upload to that shape before sending it here,
// so 1920x720 is the canonical stored size. One exact ratio is still deliberately
// NOT enforced at this layer: a client that skips the trim (an older admin page,
// a direct API call) must still be able to upload the artwork people actually
// have, and BoxFit.cover crops it acceptably. The range is the tolerance.
// ------------------------------------------------------------------
// PER-TRACK PHONE WALLPAPERS (migration 060)
//
// WHAT THE PLATFORM SAYS (android/app/WallpaperManager.java, SDK 36 sources):
//   * getDesiredMinimumWidth() - "Callers of setBitmap(...) should check this value
//     beforehand to make sure the supplied wallpaper respects the desired minimum
//     width. If the returned value is <= 0, the caller should use the width of the
//     default display instead."
//   * setBitmap(fullImage, visibleCropHint, allowBackup, which) with a null crop
//     hint - "the full image should be displayed if possible given the image's and
//     device's aspect ratios".
//   * The whole API requires android.permission.SET_WALLPAPER (normal, install
//     time - no runtime prompt).
//
// The shape rule below is therefore a SOURCE rule, not a rendering rule: the device
// scales/crops to its own screen, and a portrait master at least 1080px wide always
// has the pixels a 1080p phone needs. Square or landscape files are rejected because
// the launcher would crop them to a portrait strip.
const TRACK_WALLPAPER_MIN_RATIO = 0.42   // 9:21 - a tall modern phone
const TRACK_WALLPAPER_MAX_RATIO = 0.58   // 9:16 - a 16:9 screen, plus 2% slack
const TRACK_WALLPAPER_LABEL = 'portrait, 9:21 to 9:16 (0.42:1 to 0.58:1)'
const TRACK_WALLPAPER_WIDTH = 1440       // recommended master
const TRACK_WALLPAPER_HEIGHT = 3200
const TRACK_WALLPAPER_MIN_WIDTH = 1080   // below this Android upscales the artwork
const TRACK_WALLPAPER_MAX_WIDTH = 2160

const WALLPAPER_MIN_RATIO = 1.3
const WALLPAPER_MAX_RATIO = 3.2
const WALLPAPER_LABEL = 'landscape, 1.3:1 to 3.2:1, stored at 8:3'
const WALLPAPER_WIDTH = 1920
const WALLPAPER_HEIGHT = 720

// Serve admin HTML. The page itself gates on the session (checks
// /api/admin/session on load and shows a login form when unauthenticated).
// All data is protected server-side by requireAdmin regardless.
//
// Shared by both the domain root and /admin so that visiting
// https://admin.soulfulbhakti.com renders the panel directly, without a
// redirect changing the URL. Both paths serve byte-identical markup; the
// page's own calls use absolute /api/admin/* paths, so it works from either.
// Resolves a static file that ships next to this module. On a long-lived host
// that is always `__dirname`. On a serverless host the function bundle can be
// laid out differently, so the same file may sit at the working directory or in
// a `server/` subdirectory of it. Trying each in turn keeps ONE code path for
// both hosts instead of branching on environment.
function resolveStaticFile(name) {
  const candidates = [
    path.join(__dirname, name),
    path.join(process.cwd(), name),
    path.join(process.cwd(), 'server', name),
  ]
  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) return candidate
  }
  return null
}

// The largest request body THIS HOST will accept, told to the admin panel so it
// never has to discover the limit by being refused. The rules live in
// upload_limits.mjs (with their official sources) so they are unit-tested.
const HOST_UPLOAD_CAP_BYTES = hostUploadCapBytes(process.env)

function serveAdminHtml(req, res) {
  const htmlPath = resolveStaticFile('admin.html')
  if (htmlPath) {
    // Inject the public R2 CDN base so the ringtone preview player can build
    // object URLs. It is a public URL (not a secret) and is only used to
    // construct an <audio> src for an MP3 object.
    //
    // `data-upload-cap` is the host's real per-request ceiling (see
    // HOST_UPLOAD_CAP_BYTES). The panel uses it to decide, BEFORE uploading,
    // whether a file must be sent in slices because one request cannot carry it.
    const html = fs.readFileSync(htmlPath, 'utf8')
    const withConfig = html.replace(
      '<body>',
      `<body data-r2-base="${R2_PUBLIC_BASE_URL}" data-upload-cap="${HOST_UPLOAD_CAP_BYTES}">`,
    )
    res.type('html').send(withConfig)
  } else {
    res.status(500).send('admin.html not found')
  }
}

app.get('/admin', serveAdminHtml)

// ------------------------------------------------------------------
// Partner Program portal
// ------------------------------------------------------------------
// A separate public page from the admin panel: it is the partner-facing
// surface (register -> verify email -> KYC -> apply -> status -> QR/coupon).
// It is intentionally a different document from admin.html so that no admin
// markup, route name or client-side helper is reachable from the public
// page. All data still comes from /api/partner/* which is server-enforced.
function servePartnerHtml(req, res) {
  const htmlPath = resolveStaticFile('partner.html')
  if (htmlPath) {
    res.type('html').send(fs.readFileSync(htmlPath, 'utf8'))
  } else {
    res.status(500).send('partner.html not found')
  }
}

app.get('/partner', servePartnerHtml)
app.get('/partner/verified', servePartnerHtml)
app.get('/partner/verify', (req, res) => res.redirect(302, `/api/partner/verify?token=${encodeURIComponent(String(req.query.token || ''))}`))

// Registered after the admin auth middleware is defined so requireAdmin is
// available to it.
registerPartnerRoutes(app, {
  supabase,
  secrets,
  requireAdmin,
  requireClerkAdmin: verifyClerkRequest,
  publicBaseUrl: secrets.partner_public_base_url,
  log: console,
  // A getter, not a value: the CRM client is rebuilt after the vault/AWS
  // secret load, so the routes must ask for the current instance.
  zohoCrm: () => zohoCrm,
})

// Customer listening data (likes, plays, playlists, preferences, stats). Every
// route is Clerk-authenticated and consent-gated inside the module, so nothing
// here can write without the listener having accepted the gate.
registerUserDataRoutes(app, { supabase, requireClerkUser })

// Home hero banners for the website: read/add/remove, stored in app_settings so
// no migration has to be applied by hand.
registerHomeBannerRoutes(app, { supabase, requireAdmin })

// Root path: this server exists to serve the admin panel and the API, so a
// bare visit to the domain (e.g. https://admin.soulfulbhakti.com) renders the
// admin panel directly - no redirect, so the URL in the address bar is
// unchanged. Only the exact root is matched (Express 4 '/' is an exact match,
// not a wildcard), so /api/*, /stream/* and every other route are untouched.
app.get('/', serveAdminHtml)

// Login: verifies the ADMIN_TOKEN (timing-safe) and sets a signed HttpOnly
// session cookie. Rate-limited per IP to prevent brute-force guessing. The
// browser sends `{ token }` in the JSON body. The cookie is Secure (HTTPS
// only), HttpOnly, SameSite=Strict.
app.post('/api/admin/login', adminLoginLimiter, (req, res) => {
  if (!secrets.admin_token) {
    return res.status(503).json({ error: 'admin not configured' })
  }
  const { token } = req.body || {}
  // Trim to mirror the browser input (and the normalized stored secret), so
  // pasted whitespace cannot cause a false mismatch.
  const cleanToken = typeof token === 'string' ? token.trim() : ''
  if (!cleanToken) {
    return res.status(401).json({ error: 'unauthorized' })
  }
  const a = Buffer.from(cleanToken)
  const b = Buffer.from(secrets.admin_token)
  const ok = a.length === b.length && crypto.timingSafeEqual(a, b)
  if (!ok) return res.status(401).json({ error: 'unauthorized' })

  res.setHeader(
    'Set-Cookie',
    `${ADMIN_COOKIE_NAME}=${signAdminSession()}; HttpOnly; Secure; Path=/; SameSite=Strict; Max-Age=${ADMIN_SESSION_TTL_SECONDS}`
  )
  res.json({ authenticated: true })
})

// Logout: clears the session cookie.
app.post('/api/admin/logout', (req, res) => {
  res.setHeader(
    'Set-Cookie',
    `${ADMIN_COOKIE_NAME}=; HttpOnly; Secure; Path=/; SameSite=Strict; Max-Age=0`
  )
  res.json({ authenticated: false })
})

// Check current admin session state (used by the SPA on load). Mirrors
// requireAdmin: either a valid ADMIN_TOKEN session or an authorized Clerk
// (email) session counts as authenticated, so the two login methods agree
// and a Clerk-signed-in admin is not shown the token form.
app.get('/api/admin/session', async (req, res) => {
  let authenticated =
    Boolean(secrets.admin_token) && verifyAdminSession(adminSessionCookieValue(req))
  if (!authenticated && clerkEnabled()) {
    try {
      const claims = await verifyClerkRequest(req)
      if (claims) {
        const email = (claims.emailAddress || claims.email || '').toLowerCase()
        // Fail CLOSED: a valid session WITHOUT the email claim is not admin.
        if (email && email.endsWith('@soulfulbhakti.com')) authenticated = true
      }
    } catch (_) { /* stay unauthenticated */ }
  }
  res.json({ authenticated })
})

// List all tracks. Featured tracks (featured_order not null) come first in
// ascending order, everything else follows by created_at desc. This is the
// admin-facing view; the featured-first rule mirrors the home screen so the
// admin sees exactly what listeners see first.
app.get('/api/admin/tracks', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('tracks')
      .select('*')
      .order('featured_order', { ascending: true, nullsFirst: false })
      .order('created_at', { ascending: false })
    if (error) return res.status(500).json({ error: error.message })

    // Attach each track's full album membership (all albums it belongs to).
    const out = (data || []).map((t) => ({ ...t, album_ids: [t.album_id].filter(Boolean) }))
    try {
      const { data: memberships, error: mErr } = await supabase
        .from('album_songs')
        .select('track_id, album_id')
        .order('position', { ascending: true })
      if (!mErr && memberships) {
        const byTrack = {}
        for (const m of memberships) {
          ;(byTrack[m.track_id] = byTrack[m.track_id] || []).push(m.album_id)
        }
        for (const t of out) {
          if (byTrack[t.id] && byTrack[t.id].length) t.album_ids = byTrack[t.id]
        }
      }
    } catch (_) { /* migration 015 not applied — fall back to album_id only */ }

    // Phone-wallpaper availability for every track, in ONE query for the whole
    // list (never one request per row - that is what would make the Tracks tab
    // slow). `wallpaper_count` is what the Tracks tab's "Wallpapers" column
    // renders:
    //   n > 0 -> that many phone wallpapers are uploaded for the track
    //   0     -> none uploaded
    //   null  -> the track_wallpapers table is missing (migration 060 not run),
    //            so the UI shows "?" instead of a misleading "none"
    //
    // Reference data only: a failure here must never fail the track list, so
    // every failure path falls back to null (unknown) and the rows still return.
    try {
      const { data: wallpaperRows, error: wallpaperError } = await supabase
        .from('track_wallpapers')
        .select('track_id')
      if (wallpaperError) {
        if (!isMissingWallpaperTable(wallpaperError)) {
          console.error('[tracks] wallpaper counts failed:', wallpaperError.message)
        }
        for (const t of out) t.wallpaper_count = null
      } else {
        const wallpaperByTrack = Object.create(null)
        for (const row of wallpaperRows || []) {
          if (!row || !row.track_id) continue
          wallpaperByTrack[row.track_id] = (wallpaperByTrack[row.track_id] || 0) + 1
        }
        for (const t of out) t.wallpaper_count = wallpaperByTrack[t.id] || 0
      }
    } catch (err) {
      console.error('[tracks] wallpaper counts threw:', err && err.message)
      for (const t of out) t.wallpaper_count = null
    }

    res.json(out)
  } catch (err) { next(err) }
})

// ----- Per-track information shown by the app's (i) dialog (migration 059) -----
//
// Five optional, admin-authored facts about a track: when it was released, its
// own YouTube link, the channel that published it, and the writer/composer
// credits. Title and Duration (seconds) need no column - `title` and `duration`
// already exist and the dialog has always shown them.
//
// Every field is OPTIONAL and every field is TEXT. `released_on` is deliberately
// not a DATE: the label the owner types ("12 March 2025", "2024") is the label
// the dialog shows, and a DATE column would force a format the app would have to
// undo. There is no validation beyond a trimmed, length-capped string, so an
// admin can never wedge a save with a value the database rejects.
const TRACK_INFO_COLUMNS = [
  'released_on',
  'youtube_url',
  'channel_name',
  'writer',
  'composer',
]

// Longest value accepted for any of the above. A YouTube URL plus its query
// string is well under this; the cap exists so one field cannot become a blob.
const TRACK_INFO_MAX_LENGTH = 500

/** Reads the (i)-dialog fields out of a request body.
 *
 *  A key that is ABSENT is not returned at all, so a PUT never clears a field it
 *  did not mention. A key that is present but blank becomes `null`, which is how
 *  the admin clears one.
 */
function readTrackInfo(body) {
  const out = {}
  const source = body || {}
  for (const key of TRACK_INFO_COLUMNS) {
    if (!(key in source)) continue
    const raw = source[key]
    if (raw == null) {
      out[key] = null
      continue
    }
    const value = String(raw).trim()
    out[key] = value ? value.slice(0, TRACK_INFO_MAX_LENGTH) : null
  }
  return out
}

/** The hint shown when a save carries these fields but migration 059 was never
 *  applied. Naming the migration is more useful than echoing PostgREST. */
const TRACK_INFO_COLUMN_HINT =
  'The track-information columns do not exist yet: run server/migrations/059_track_info.sql in Supabase once. ' +
  'Saving works without them; the values are simply not stored.'

/** True when a PostgREST error says one of the migration-059 columns is absent. */
function isMissingTrackInfoColumn(error) {
  const message = String((error && error.message) || '')
  if (!message) return false
  return TRACK_INFO_COLUMNS.some((column) => message.includes(column))
}

// Create track
app.post('/api/admin/tracks', requireAdmin, async (req, res, next) => {
  try {
    const { title, artist_names, album, album_id, album_ids, duration, thumbnail, storage_path, karaoke_storage_path, ringtone_storage_path, ringtone_source_storage_path, status, lyrics, synced_lyrics, synced_lyrics_en, synced_lyrics_hi, synced_lyrics_en_tr, synced_lyrics_hi_tr, plain_lyrics, plain_lyrics_en, plain_lyrics_hi, plain_lyrics_en_tr, plain_lyrics_hi_tr, language, tags, featured_order, trending_bonus } = req.body || {}
    if (typeof title !== 'string' || !title.trim()) return res.status(400).json({ error: 'title is required' })
    if (typeof storage_path !== 'string' || !storage_path.trim()) return res.status(400).json({ error: 'storage_path is required' })
    const createLyricsError = syncedLyricsRejection(req.body || {})
    if (createLyricsError) return res.status(400).json({ error: createLyricsError })
    const cleanTitle = title.trim()
    const cleanArtists = Array.isArray(artist_names) && artist_names.length
      ? artist_names.map((a) => String(a).trim()).filter(Boolean)
      : ['Unknown Artist']
    const cleanDuration = Number.isFinite(Number(duration)) && Number(duration) >= 0 ? Math.floor(Number(duration)) : 0
    const cleanStatus = status === 'paid' ? 'paid' : 'free'
    const cleanFeatured = featured_order == null ? null
      : (Number.isInteger(Number(featured_order)) && Number(featured_order) > 0 ? Math.floor(Number(featured_order)) : null)
    const albumIds = albumIdsFrom({ album_ids, album_id })
    const createColors = readCardColors(req.body || {}, TRACK_COLOR_KEYS)
    if (createColors.error) return res.status(400).json({ error: createColors.error })
    // The (i)-dialog fields are folded in here rather than written separately so
    // there is ONE insert. A build of the admin that predates them simply does
    // not send them, and `readTrackInfo` returns an empty object.
    const insertPayload = {
      title: cleanTitle,
      artist_names: cleanArtists,
      artist_names_text: cleanArtists.join(', '),
      album: typeof album === 'string' && album.trim() ? album.trim() : cleanTitle,
      album_id: albumIds[0] || null,
      duration: cleanDuration,
      thumbnail: typeof thumbnail === 'string' && thumbnail.trim() ? thumbnail.trim() : null,
      storage_path: storage_path.trim(),
      karaoke_storage_path: typeof karaoke_storage_path === 'string' && karaoke_storage_path.trim() ? karaoke_storage_path.trim() : null,
      ringtone_storage_path: typeof ringtone_storage_path === 'string' && ringtone_storage_path.trim() ? ringtone_storage_path.trim() : null,
      status: cleanStatus,
      card_bg_color: createColors.colors.card_bg_color ?? null,
      card_text_color: createColors.colors.card_text_color ?? null,
      miniplayer_bg_color: createColors.colors.miniplayer_bg_color ?? null,
      lyrics: typeof lyrics === 'string' && lyrics.trim() ? lyrics : null,
      synced_lyrics: typeof synced_lyrics === 'string' && synced_lyrics.trim() ? synced_lyrics : null,
      synced_lyrics_en: typeof synced_lyrics_en === 'string' && synced_lyrics_en.trim() ? synced_lyrics_en : null,
      synced_lyrics_hi: typeof synced_lyrics_hi === 'string' && synced_lyrics_hi.trim() ? synced_lyrics_hi : null,
      synced_lyrics_en_tr: typeof synced_lyrics_en_tr === 'string' && synced_lyrics_en_tr.trim() ? synced_lyrics_en_tr : null,
      synced_lyrics_hi_tr: typeof synced_lyrics_hi_tr === 'string' && synced_lyrics_hi_tr.trim() ? synced_lyrics_hi_tr : null,
      plain_lyrics: typeof plain_lyrics === 'string' && plain_lyrics.trim() ? plain_lyrics : null,
      plain_lyrics_en: typeof plain_lyrics_en === 'string' && plain_lyrics_en.trim() ? plain_lyrics_en : null,
      plain_lyrics_hi: typeof plain_lyrics_hi === 'string' && plain_lyrics_hi.trim() ? plain_lyrics_hi : null,
      plain_lyrics_en_tr: typeof plain_lyrics_en_tr === 'string' && plain_lyrics_en_tr.trim() ? plain_lyrics_en_tr : null,
      plain_lyrics_hi_tr: typeof plain_lyrics_hi_tr === 'string' && plain_lyrics_hi_tr.trim() ? plain_lyrics_hi_tr : null,
      language: typeof language === 'string' && language.trim() ? language.trim() : null,
      tags: cleanTags(tags),
      featured_order: cleanFeatured,
      // Extra play count for Top Trending (migration 064). Optional on create: an
      // absent/invalid value simply inserts 0, which is the column default, so a
      // create that knows nothing about trending bonuses behaves exactly as before.
      trending_bonus: Number.isInteger(Number(trending_bonus)) && Number(trending_bonus) >= 0
        ? Math.min(Math.floor(Number(trending_bonus)), 1000000)
        : 0,
      ...readTrackInfo(req.body || {}),
    }
    let { data, error } = await supabase.from('tracks').insert(insertPayload).select().single()
    if (error && isMissingTrackInfoColumn(error)) {
      // Migration 059 not applied yet: create the track without the extra
      // fields rather than refusing the save. The admin is told why.
      for (const column of TRACK_INFO_COLUMNS) delete insertPayload[column]
      const retry = await supabase.from('tracks').insert(insertPayload).select().single()
      data = retry.data
      error = retry.error
      if (!error) res.set('X-Track-Info', 'columns-missing')
    }
    if (error) {
      // A save that carries the mini player colour before migrations/030 has been
      // run lands here. Name the migration instead of echoing PostgREST.
      if (isMissingColumnError(error, 'miniplayer_bg_color')) {
        return res.status(409).json({ error: MINIPLAYER_COLUMN_HINT })
      }
      return res.status(500).json({ error: error.message })
    }

    // Record full album membership (multi-album). Best-effort: if migration
    // 015 is not applied, the track still keeps its primary album_id.
    if (albumIds.length > 0) {
      try { await setTrackAlbums(supabase, data.id, albumIds) } catch (_) {}
    }
    res.status(201).json(data)
  } catch (err) { next(err) }
})

// Update track
app.put('/api/admin/tracks/:id', requireAdmin, async (req, res, next) => {
  try {
    const { title, artist_names, album, album_id, album_ids, duration, thumbnail, storage_path, karaoke_storage_path, ringtone_storage_path, ringtone_source_storage_path, status, lyrics, synced_lyrics, synced_lyrics_en, synced_lyrics_hi, synced_lyrics_en_tr, synced_lyrics_hi_tr, plain_lyrics, plain_lyrics_en, plain_lyrics_hi, plain_lyrics_en_tr, plain_lyrics_hi_tr, language, tags, featured_order, trending_bonus } = req.body || {}
    // Refuse non-SRT timed lyrics before anything is read or written: this is
    // the same contract the admin page enforces, now enforced for every caller.
    const updateLyricsError = syncedLyricsRejection(req.body || {})
    if (updateLyricsError) return res.status(400).json({ error: updateLyricsError })
    // The pre-update audio paths, needed to delete the R2 objects this row no
    // longer points at after a successful save.
    const { data: existing } = await supabase
      .from('tracks')
      .select('storage_path, karaoke_storage_path, ringtone_storage_path')
      .eq('id', req.params.id)
      .single()
    const albumIds = album_ids !== undefined ? albumIdsFrom({ album_ids }) : null
    const updates = {}
    if (title !== undefined) {
      if (typeof title !== 'string' || !title.trim()) return res.status(400).json({ error: 'title must be a non-empty string' })
      updates.title = title.trim()
    }
    if (artist_names !== undefined) {
      if (!Array.isArray(artist_names)) return res.status(400).json({ error: 'artist_names must be an array' })
      const clean = artist_names.map((a) => String(a).trim()).filter(Boolean)
      updates.artist_names = clean
      updates.artist_names_text = clean.join(', ')
    }
    if (album !== undefined) updates.album = typeof album === 'string' && album.trim() ? album.trim() : null
    if (album_id !== undefined) updates.album_id = typeof album_id === 'string' && album_id.trim() ? album_id.trim() : null
    if (albumIds !== null) updates.album_id = albumIds[0] || null
    if (duration !== undefined) {
      if (!Number.isFinite(Number(duration)) || Number(duration) < 0) return res.status(400).json({ error: 'duration must be a non-negative number' })
      updates.duration = Math.floor(Number(duration))
    }
    if (thumbnail !== undefined) updates.thumbnail = typeof thumbnail === 'string' && thumbnail.trim() ? thumbnail.trim() : null
    if (storage_path !== undefined) {
      if (typeof storage_path !== 'string' || !storage_path.trim()) return res.status(400).json({ error: 'storage_path must be a non-empty string' })
      updates.storage_path = storage_path.trim()
    }
    if (karaoke_storage_path !== undefined) {
      updates.karaoke_storage_path = typeof karaoke_storage_path === 'string' && karaoke_storage_path.trim() ? karaoke_storage_path.trim() : null
    }
    if (ringtone_storage_path !== undefined) {
      updates.ringtone_storage_path = typeof ringtone_storage_path === 'string' && ringtone_storage_path.trim() ? ringtone_storage_path.trim() : null
    }
    if (ringtone_source_storage_path !== undefined) {
      // Optional FULL-LENGTH MP3 the custom-ringtone picker cuts 25-30 s windows from
      // (migration 066, round-5 item 25). Same shape as the short clip.
      updates.ringtone_source_storage_path =
        typeof ringtone_source_storage_path === 'string' && ringtone_source_storage_path.trim()
          ? ringtone_source_storage_path.trim()
          : null
    }
    if (status !== undefined) updates.status = status === 'paid' ? 'paid' : 'free'
    if (lyrics !== undefined) updates.lyrics = typeof lyrics === 'string' && lyrics.trim() ? lyrics : null
    if (synced_lyrics !== undefined) updates.synced_lyrics = typeof synced_lyrics === 'string' && synced_lyrics.trim() ? synced_lyrics : null
    if (synced_lyrics_en !== undefined) updates.synced_lyrics_en = typeof synced_lyrics_en === 'string' && synced_lyrics_en.trim() ? synced_lyrics_en : null
    if (synced_lyrics_hi !== undefined) updates.synced_lyrics_hi = typeof synced_lyrics_hi === 'string' && synced_lyrics_hi.trim() ? synced_lyrics_hi : null
    if (synced_lyrics_en_tr !== undefined) updates.synced_lyrics_en_tr = typeof synced_lyrics_en_tr === 'string' && synced_lyrics_en_tr.trim() ? synced_lyrics_en_tr : null
    if (synced_lyrics_hi_tr !== undefined) updates.synced_lyrics_hi_tr = typeof synced_lyrics_hi_tr === 'string' && synced_lyrics_hi_tr.trim() ? synced_lyrics_hi_tr : null
    if (plain_lyrics !== undefined) updates.plain_lyrics = typeof plain_lyrics === 'string' && plain_lyrics.trim() ? plain_lyrics : null
    if (plain_lyrics_en !== undefined) updates.plain_lyrics_en = typeof plain_lyrics_en === 'string' && plain_lyrics_en.trim() ? plain_lyrics_en : null
    if (plain_lyrics_hi !== undefined) updates.plain_lyrics_hi = typeof plain_lyrics_hi === 'string' && plain_lyrics_hi.trim() ? plain_lyrics_hi : null
    if (plain_lyrics_en_tr !== undefined) updates.plain_lyrics_en_tr = typeof plain_lyrics_en_tr === 'string' && plain_lyrics_en_tr.trim() ? plain_lyrics_en_tr : null
    if (plain_lyrics_hi_tr !== undefined) updates.plain_lyrics_hi_tr = typeof plain_lyrics_hi_tr === 'string' && plain_lyrics_hi_tr.trim() ? plain_lyrics_hi_tr : null
    if (language !== undefined) updates.language = typeof language === 'string' && language.trim() ? language.trim() : null
    if (tags !== undefined) updates.tags = cleanTags(tags)
    // Optional per-track colors (card box background + text, and the mini
    // player's own background). Malformed values are rejected rather than
    // silently dropped. Only the keys actually supplied are assigned, so a
    // request that changes one colour never clears the others.
    const colorResult = readCardColors(req.body || {}, TRACK_COLOR_KEYS)
    if (colorResult.error) return res.status(400).json({ error: colorResult.error })
    Object.assign(updates, colorResult.colors)
    if (featured_order !== undefined) {
      updates.featured_order = featured_order == null ? null
        : (Number.isInteger(Number(featured_order)) && Number(featured_order) > 0 ? Math.floor(Number(featured_order)) : null)
    }
    if (trending_bonus !== undefined) {
      // How much EXTRA play count the admin adds to this track for Top Trending
      // (migration 064), replacing pinning as the way to influence that list.
      // Only a non-negative integer is accepted: a negative value would be a
      // DEMOTION, which is a different feature nobody asked for, so it is refused
      // rather than silently clamped to 0. The upper bound stops a typo like
      // "1000000" from permanently dominating the list.
      if (trending_bonus == null) {
        updates.trending_bonus = 0
      } else {
        const bonus = Number(trending_bonus)
        if (!Number.isInteger(bonus) || bonus < 0) {
          return res.status(400).json({
            error: 'trending_bonus must be a non-negative integer',
          })
        }
        if (bonus > 1000000) {
          return res.status(400).json({ error: 'trending_bonus is too large' })
        }
        updates.trending_bonus = bonus
      }
    }
    // The (i)-dialog fields (migration 059). Only the keys the request actually
    // mentions are assigned, so a save that changes the title cannot blank the
    // writer credit, while a blank value from the admin DOES clear one.
    Object.assign(updates, readTrackInfo(req.body || {}))
    if (Object.keys(updates).length === 0) return res.status(400).json({ error: 'no fields to update' })
    const { data, error } = await supabase.from('tracks').update(updates).eq('id', req.params.id).select().single()
    if (error) {
      // Migration 059 not applied yet: save everything else, and name the
      // migration so the admin knows why the extra fields vanished.
      if (isMissingTrackInfoColumn(error)) {
        for (const column of TRACK_INFO_COLUMNS) delete updates[column]
        if (Object.keys(updates).length > 0) {
          const retry = await supabase.from('tracks').update(updates).eq('id', req.params.id).select().single()
          if (!retry.error) {
            if (albumIds !== null) { try { await setTrackAlbums(supabase, req.params.id, albumIds) } catch (_) {} }
            await cleanupReplacedR2Files(existing, updates)
            res.set('X-Track-Info', 'columns-missing')
            return res.json(retry.data)
          }
        }
        return res.status(409).json({ error: TRACK_INFO_COLUMN_HINT })
      }
      // Checked BEFORE the transliteration retry below: that retry strips columns
      // and reports success, which would silently discard the admin's colour.
      if (isMissingColumnError(error, 'miniplayer_bg_color')) {
        return res.status(409).json({ error: MINIPLAYER_COLUMN_HINT })
      }
      // The transliteration columns need migrations/012 to be run once in
      // Supabase. If they are missing, retry without them so saving the
      // translations still works (transliterations are simply not stored yet).
      const missingTrColumns = error.code === 'PGRST204' || error.code === '42703' ||
        /synced_lyrics_en_tr|synced_lyrics_hi_tr/.test(error.message || '')
      if (missingTrColumns && ('synced_lyrics_en_tr' in updates || 'synced_lyrics_hi_tr' in updates)) {
        delete updates.synced_lyrics_en_tr
        delete updates.synced_lyrics_hi_tr
        const retry = await supabase.from('tracks').update(updates).eq('id', req.params.id).select().single()
        if (!retry.error) {
          if (albumIds !== null) { try { await setTrackAlbums(supabase, req.params.id, albumIds) } catch (_) {} }
          await cleanupReplacedR2Files(existing, updates)
          return res.json(retry.data)
        }
      }
      return res.status(500).json({ error: error.message })
    }
    if (albumIds !== null) { try { await setTrackAlbums(supabase, req.params.id, albumIds) } catch (_) {} }
    await cleanupReplacedR2Files(existing, updates)
    res.json(data)
  } catch (err) { next(err) }
})

// ----- Per-track phone wallpapers (migration 060) -----
//
// One row per uploaded image, any number per track. The admin panel uploads each
// file through /api/admin/upload (kind=track_wallpaper, which enforces WebP +
// portrait + >=1080px) and then POSTs the resulting storage path here.
//
// Every route tolerates the table being absent (migration not applied yet) by
// answering 503 with a message naming the migration, instead of a raw PostgREST
// error - the same shape as the mini-player colour hint.

const TRACK_WALLPAPER_MIGRATION_HINT =
  'The track_wallpapers table does not exist yet: run server/migrations/060_track_wallpapers.sql in Supabase once.'

function isMissingWallpaperTable(error) {
  const message = String((error && error.message) || '')
  return message.includes('track_wallpapers') || (error && error.code === '42P01')
}

/** Best-effort removal of a wallpaper object after its row is deleted.
 *
 *  Mirrors deleteR2AudioFile's safety rule: only keys matching OUR upload naming
 *  (images/<epochms>-<name>.<ext>) are ever deleted, so a hand-typed or malformed
 *  storage_path cannot remove unrelated bucket content. A failure is logged and
 *  swallowed - the row is already gone, and an orphaned object is the least
 *  harmful outcome.
 */
async function deleteR2ImageFile(key) {
  if (!r2Enabled || typeof key !== 'string' || !key.trim()) return
  const cleanKey = key.trim()
  if (!/^images\/[0-9]+-.+\.(webp|png|jpg|jpeg)$/i.test(cleanKey)) {
    console.warn('[admin] refusing to delete a non-wallpaper-looking key:', cleanKey)
    return
  }
  try {
    await r2.send(new DeleteObjectCommand({ Bucket: R2_BUCKET, Key: cleanKey }))
  } catch (err) {
    console.warn(`[admin] failed to delete R2 object ${cleanKey}: ${err.message}`)
  }
}

app.get('/api/admin/tracks/:id/wallpapers', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('track_wallpapers')
      .select('id, storage_path, width, height, sort_order, created_at')
      .eq('track_id', req.params.id)
      .order('sort_order', { ascending: true })
      .order('created_at', { ascending: true })
    if (error) {
      if (isMissingWallpaperTable(error)) return res.status(503).json({ error: TRACK_WALLPAPER_MIGRATION_HINT })
      return res.status(500).json({ error: error.message })
    }
    res.json({
      items: (data || []).map((row) => ({
        id: row.id,
        url: r2Enabled ? r2PublicUrl(row.storage_path) : row.storage_path,
        storage_path: row.storage_path,
        width: row.width,
        height: row.height,
        sort_order: row.sort_order,
      })),
    })
  } catch (err) { next(err) }
})

app.post('/api/admin/tracks/:id/wallpapers', requireAdmin, async (req, res, next) => {
  try {
    const storage_path = String(req.body?.storage_path || '').trim()
    if (!storage_path) return res.status(400).json({ error: 'storage_path is required' })
    const width = Number(req.body?.width) || 0
    const height = Number(req.body?.height) || 0
    // Append, so an upload always lands after what is already there and the admin
    // never has to think about ordering.
    let nextOrder = 0
    const { data: existing } = await supabase
      .from('track_wallpapers')
      .select('sort_order')
      .eq('track_id', req.params.id)
      .order('sort_order', { ascending: false })
      .limit(1)
    if (existing && existing[0]) nextOrder = (Number(existing[0].sort_order) || 0) + 1

    const { data, error } = await supabase
      .from('track_wallpapers')
      .insert({ track_id: req.params.id, storage_path, width, height, sort_order: nextOrder })
      .select()
      .single()
    if (error) {
      if (isMissingWallpaperTable(error)) return res.status(503).json({ error: TRACK_WALLPAPER_MIGRATION_HINT })
      return res.status(500).json({ error: error.message })
    }
    res.status(201).json({
      id: data.id,
      url: r2Enabled ? r2PublicUrl(data.storage_path) : data.storage_path,
      storage_path: data.storage_path,
      width: data.width,
      height: data.height,
      sort_order: data.sort_order,
    })
  } catch (err) { next(err) }
})

app.delete('/api/admin/tracks/:id/wallpapers/:wallpaperId', requireAdmin, async (req, res, next) => {
  try {
    const { data: row, error: readError } = await supabase
      .from('track_wallpapers')
      .select('storage_path')
      .eq('id', req.params.wallpaperId)
      .eq('track_id', req.params.id)
      .single()
    if (readError) {
      if (isMissingWallpaperTable(readError)) return res.status(503).json({ error: TRACK_WALLPAPER_MIGRATION_HINT })
      return res.status(404).json({ error: 'wallpaper not found' })
    }
    const { error } = await supabase
      .from('track_wallpapers')
      .delete()
      .eq('id', req.params.wallpaperId)
      .eq('track_id', req.params.id)
    if (error) return res.status(500).json({ error: error.message })
    if (r2Enabled && row && row.storage_path) await deleteR2ImageFile(row.storage_path)
    res.json({ ok: true })
  } catch (err) { next(err) }
})

// Server-side mirror of isValidSrt() in admin.html.
//
// The client check protects the manual editor, but the Auto-Sync write path
// runs server-side and must not depend on the client having validated anything.
// Both share the same contract, which admin.html's SRT guard and the Flutter
// client's parser both rely on: each block is an optional index line, then a
// cue timing line, then at least one text line.
function isValidSrtText(text) {
  const blocks = String(text || '').replace(/\r/g, '').trim().split(/\n\s*\n/).filter((b) => b.trim())
  if (!blocks.length) return true
  const cue = /^\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}\s*-->\s*\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}/
  return blocks.every((block) => {
    const lines = block.split('\n').filter((l) => l.trim())
    if (lines.length < 2) return false
    if (/^\d+$/.test(lines[0].trim())) lines.shift()
    return cue.test(lines[0]) && lines.length >= 2
  })
}

// Every synced-lyrics column this API accepts. Kept next to the validator so a
// new column cannot be added to the PUT/POST contract without being validated.
const SYNCED_LYRIC_COLUMNS = [
  'synced_lyrics',
  'synced_lyrics_en',
  'synced_lyrics_hi',
  'synced_lyrics_en_tr',
  'synced_lyrics_hi_tr',
]

// Rejects a write whose timed lyrics are not SRT.
//
// WHY THIS IS SERVER-SIDE. The admin page has its own `isValidSrt` guard, but a
// guard the server does not repeat is only a UI hint: any request that skips the
// page (an older tab, a script, a direct API call) could store text the app
// cannot parse. The catalogue's own history shows why that matters - 50 of 79
// tracks hold SRT and the client parses SRT FIRST, so a malformed value does not
// degrade gracefully, it removes that song's synced lyrics entirely.
//
// `undefined`/`null` mean "leave this column alone" and `''` means "clear it",
// both of which are allowed. Only a non-empty value has to be valid.
function syncedLyricsRejection(payload) {
  if (!payload || typeof payload !== 'object') return null
  for (const col of SYNCED_LYRIC_COLUMNS) {
    const value = payload[col]
    if (value === undefined || value === null) continue
    if (typeof value !== 'string') {
      return `${col} must be a string (or null to clear it).`
    }
    if (value.trim() && !isValidSrtText(value)) {
      return `${col} is not valid SRT. Every cue needs a numeric index line, ` +
        'a `HH:MM:SS,mmm --> HH:MM:SS,mmm` timing line, then at least one text ' +
        'line, with a blank line between cues.'
    }
  }
  return null
}

// The synced columns this endpoint may produce. Used both to validate a caller's
// `columns` restriction and to keep the response honest about what it touched.
// Same source of truth as the write validator above: one list, so a column can
// never be writable but unvalidated (or vice versa).
const SYNC_COLUMNS = SYNCED_LYRIC_COLUMNS

// ============================================================================
// POST /api/admin/tracks/:id/auto-sync
// ============================================================================
//
// Sends a track's audio to Deepgram, aligns the returned word timings against
// the track's `plain_lyrics`, and returns REVIEW SUGGESTIONS.
//
// By default this endpoint writes NOTHING. Without `write: true` it is purely
// a proposal, and the admin reviews and saves through the normal editor.
//
// With an explicit `write: true` it may store the timings, but only when ALL
// of these hold (see the write block for the enforcement):
//   - every single line cleared the confidence bar (alignment.ok)
//   - the track has no existing timed lyrics (checked against the DB row)
//   - every output line is byte-identical to the author's `plain_lyrics`
//   - every rendered SRT passes the same validator the client uses
// and the write is verified by re-reading the row and comparing, then
// reversed automatically if the read-back does not match. The previous values
// are stored on the audit row so it can be rolled back afterwards.
//
// Why it is not "align and write, always":
//   1. STT is not forced alignment. Deepgram's /v1/listen re-transcribes; it
//      does not align a known script to audio, and there is no forced-alignment
//      parameter. Singing makes word timings materially less reliable than
//      speech (sustained vowels, elided consonants, percussive masking).
//   2. A plausible-but-wrong timestamp is far worse than a missing one: it
//      ships silently to listeners and looks authoritative.
//   3. Existing hand-timed LRCs are ground truth and are never overwritten.
//
// ============================================================================
// POST /api/admin/tracks/:id/sync-from-srt
//
// Owner uploads an SRT (like a hand-timed draft) and the system builds the three
// sync columns from it: Telugu re-timed against the real audio, then English
// (translation) and English (transliteration) rendered from the plain columns.
//
// WHERE THE WORK RUNS
//   The alignment (WhisperX + a Whisper large-v3 cross-check) is compute-heavy and
//   runs in GitHub Actions, never here. This endpoint only validates the upload,
//   stages it and dispatches the workflow.
//
// HOW THE SRT REACHES THE RUNNER (option C)
//   It is written into the track's `synced_lyrics` and the runner reads it back as
//   the alignment script, then overwrites it with the aligned result. No staging
//   table, no schema change, and nothing appears in public CI logs. If the run
//   fails the upload simply stays until it is re-run.
//
// FAIL-CLOSED
//   No GitHub token -> 503 with an explicit message, exactly like Auto-Sync when
//   the Deepgram key is missing. A rejected upload writes nothing.
// ============================================================================
const GH_OWNER = 'satyamnag'
const GH_REPO = 'music-streaming-app-server'
const GH_WORKFLOW_FILE = 'sync-from-srt.yml'
const GH_REF = 'main'
const SYNC_FROM_SRT_MAX_CHARS = 200000

// ============================================================================
// Automatic 512x512 cover renditions
//
// The Android app draws grid cards, list rows, the miniplayer and the media
// notification from `thumbnails/variants/512/<name>`, and only the full player
// uses the original (lib/services/images/cover_renditions.dart). Those
// renditions are built by the "Cover Variants (512x512 WebP)" workflow, which
// runs on a six-hour schedule - so a cover uploaded now would be missing from
// every small surface for up to six hours, and the track would look coverless
// everywhere except the full player.
//
// Fix: dispatch a TARGETED run as soon as a cover lands, passing the file names
// that need a rendition. One cover takes seconds instead of a full sweep.
//
// Two deliberate properties:
//   * batched - names are collected briefly and sent as a single run, so
//     uploading twenty covers starts one job rather than twenty;
//   * fire-and-forget - the upload response never waits on GitHub, and every
//     failure is swallowed with a warning. The six-hour sweep remains the
//     safety net, so a failed dispatch delays a rendition, never loses it.
// ============================================================================
const COVER_VARIANTS_WORKFLOW = 'cover-variants.yml'
const COVER_DISPATCH_WINDOW_MS = 20000
const COVER_DISPATCH_MAX_BATCH = 25
const pendingCoverNames = new Set()
let coverDispatchTimer = null

async function dispatchCoverVariants(names) {
  const token = String(secrets.github_actions_token || '').trim()
  if (!token) {
    console.warn('[covers] no github_actions_token: skipping the rendition dispatch (the six-hour sweep will catch up)')
    return
  }
  try {
    const response = await fetch(
      `https://api.github.com/repos/${GH_OWNER}/${GH_REPO}/actions/workflows/${COVER_VARIANTS_WORKFLOW}/dispatches`,
      {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          Accept: 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
          'Content-Type': 'application/json',
          'User-Agent': 'soulful-bhakti-admin',
        },
        body: JSON.stringify({ ref: GH_REF, inputs: { targets: names.join(',') } }),
      },
    )
    if (!response.ok) {
      const detail = await response.text().catch(() => '')
      console.warn(`[covers] dispatch refused (HTTP ${response.status}): ${detail.slice(0, 160)}; the sweep will catch up`)
      return
    }
    console.log(`[covers] rendition run dispatched for ${names.length} cover(s)`)
  } catch (error) {
    console.warn(`[covers] dispatch failed (${error.message}); the sweep will catch up`)
  }
}

function flushPendingCoverVariants() {
  if (coverDispatchTimer) {
    clearTimeout(coverDispatchTimer)
    coverDispatchTimer = null
  }
  const batch = [...pendingCoverNames]
  pendingCoverNames.clear()
  if (batch.length) void dispatchCoverVariants(batch)
}

// Queue one cover for a rendition. Safe to call on every upload.
function queueCoverVariant(name) {
  const clean = String(name || '').trim()
  if (!clean) return
  pendingCoverNames.add(clean)
  if (pendingCoverNames.size >= COVER_DISPATCH_MAX_BATCH) {
    flushPendingCoverVariants()
    return
  }
  if (coverDispatchTimer) return
  coverDispatchTimer = setTimeout(() => {
    coverDispatchTimer = null
    const batch = [...pendingCoverNames]
    pendingCoverNames.clear()
    if (batch.length) void dispatchCoverVariants(batch)
  }, COVER_DISPATCH_WINDOW_MS)
  // A serverless instance can be frozen before the timer fires; that is safe
  // because the sweep covers it. unref() keeps a long-lived host from being held
  // open by a pending dispatch.
  if (typeof coverDispatchTimer.unref === 'function') coverDispatchTimer.unref()
}


// Minimal, dependency-free SRT reader. Deliberately local: this route must not
// depend on the shape of any other helper.
function parseSrtCueList(srt) {
  const out = []
  const blocks = String(srt).replace(/\r\n/g, '\n').trim().split(/\n\n+/)
  for (const block of blocks) {
    const lines = block.split('\n').filter((l) => l.trim())
    const timeIdx = lines.findIndex((l) => l.includes('-->'))
    if (timeIdx === -1) continue
    const m = lines[timeIdx].match(/(\d+):(\d+):(\d+),(\d+)\s*-->\s*(\d+):(\d+):(\d+),(\d+)/)
    if (!m) continue
    const start = +m[1] * 3600 + +m[2] * 60 + +m[3] + +m[4] / 1000
    const end = +m[5] * 3600 + +m[6] * 60 + +m[7] + +m[8] / 1000
    const text = lines.slice(timeIdx + 1).join(' ').trim()
    if (!text || !(end > start)) continue
    out.push({ start, end, text })
  }
  return out
}

app.post('/api/admin/tracks/:id/sync-from-srt', requireAdmin, async (req, res) => {
  try {
    const token = String(secrets.github_actions_token || '').trim()
    if (!token) {
      return res.status(503).json({
        error: 'Build-from-SRT is not configured: the GitHub Actions token is missing. ' +
               'Store a fine-grained PAT (Actions: read & write) as `github_actions_token`.',
      })
    }

    const body = req.body || {}
    const srt = typeof body.srt === 'string' ? body.srt : ''
    if (!srt.trim()) return res.status(400).json({ error: 'No SRT content was uploaded.' })
    if (srt.length > SYNC_FROM_SRT_MAX_CHARS) {
      return res.status(413).json({ error: `That SRT is ${srt.length} characters, above the ${SYNC_FROM_SRT_MAX_CHARS} limit.` })
    }

    const cues = parseSrtCueList(srt)
    if (!cues.length) {
      return res.status(400).json({
        error: 'No timed lyric cues were found in that file. Expected SubRip blocks: an index, a ' +
               '`00:00:00,000 --> 00:00:05,000` line, then the text.',
      })
    }

    const { data: track, error } = await supabase
      .from('tracks')
      .select('id, title, duration, storage_path, plain_lyrics, synced_lyrics')
      .eq('id', req.params.id)
      .maybeSingle()
    if (error) return res.status(500).json({ error: error.message })
    if (!track) return res.status(404).json({ error: 'Track not found' })
    if (!String(track.plain_lyrics || '').trim()) {
      return res.status(400).json({
        error: 'This track has no plain Telugu lyrics. They are the script the timings are ' +
               'matched against and the source of the two English columns, so nothing can be built.',
      })
    }
    if (!track.storage_path) return res.status(400).json({ error: 'This track has no audio file.' })

    // Every uploaded cue must be an EXACT plain-lyric line. Without this the runner
    // would align text that is not in the song.
    const plainLines = splitLyricLines(track.plain_lyrics)
      .map((l) => String(l).trim())
      .filter((l) => classifyLine(String(l)) === 'lyric')
    const allowed = new Set(plainLines)
    const unmatched = cues.filter((c) => !allowed.has(c.text))
    if (unmatched.length) {
      return res.status(400).json({
        error: `${unmatched.length} cue(s) in that SRT are not exact plain-lyric lines of this ` +
               'track, so they cannot be aligned.',
        first_unmatched: unmatched[0].text.slice(0, 120),
        plain_line_count: plainLines.length,
      })
    }
    // A bhajan returns to the pallavi after each charanam, so a backward jump in
    // plain-lyric index is normal structure - only the count is sanity-checked.
    const distinct = new Set(cues.map((c) => c.text)).size
    if (cues.length > distinct * 10) {
      return res.status(400).json({
        error: `${cues.length} cues for ${distinct} distinct lines looks like a broken upload.`,
      })
    }

    // Stage the upload where the runner will read it (option C).
    const staged = cues
      .map((c, i) => `${i + 1}\n${formatSrtTime(c.start)} --> ${formatSrtTime(c.end)}\n${c.text}\n`)
      .join('\n')
    const { error: stageErr } = await supabase
      .from('tracks')
      .update({ synced_lyrics: staged })
      .eq('id', track.id)
    if (stageErr) return res.status(500).json({ error: `Could not stage the upload: ${stageErr.message}` })

    // Dispatch the pipeline. Same request the `gh workflow run` CLI issues.
    const dispatch = await fetch(
      `https://api.github.com/repos/${GH_OWNER}/${GH_REPO}/actions/workflows/${GH_WORKFLOW_FILE}/dispatches`,
      {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          Accept: 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
          'Content-Type': 'application/json',
          'User-Agent': 'soulful-bhakti-admin',
        },
        body: JSON.stringify({
          ref: GH_REF,
          inputs: {
            track_id: String(track.id),
            write: 'true',
            shift: String(Number(body.shift) || 0),
            music_gap: String(Number(body.music_gap) || 3),
          },
        }),
      },
    )
    if (!dispatch.ok) {
      const detail = await dispatch.text().catch(() => '')
      return res.status(502).json({
        error: `GitHub refused the dispatch (HTTP ${dispatch.status}).`,
        detail: detail.slice(0, 300),
        note: 'The upload was staged in synced_lyrics but no job is running.',
      })
    }

    return res.json({
      ok: true,
      staged_cues: cues.length,
      plain_lines: plainLines.length,
      workflow: GH_WORKFLOW_FILE,
      ref: GH_REF,
      run_url: `https://github.com/${GH_OWNER}/${GH_REPO}/actions/workflows/${GH_WORKFLOW_FILE}`,
      note: 'The three columns are written only if every validation passes; a backup is taken first.',
    })
  } catch (err) {
    console.error('[sync-from-srt]', err)
    return res.status(500).json({ error: err.message || 'Unexpected error' })
  }
})

function formatSrtTime(sec) {
  const total = Math.max(0, Math.round(Number(sec) * 1000))
  const h = Math.floor(total / 3600000)
  const m = Math.floor((total % 3600000) / 60000)
  const s = Math.floor((total % 60000) / 1000)
  const ms = total % 1000
  return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')},${String(ms).padStart(3, '0')}`
}

// Cost note: each call is a billable Deepgram request. `force` re-runs a track
// that already has synced lyrics; without it those tracks are refused early so
// verified work is never even re-transcribed.
app.post('/api/admin/tracks/:id/auto-sync', requireAdmin, async (req, res, next) => {
  const startedAt = Date.now()
  try {
    if (!secrets.deepgram_api_key) {
      return res.status(503).json({
        error: 'Auto-Sync is not configured: the Deepgram API key is missing. ' +
               'Store it in Supabase Vault as `deepgram_api_key`.',
      })
    }

    const { data: track, error } = await supabase
      .from('tracks')
      .select(
        'id, title, storage_path, duration, language, ' +
        'synced_lyrics, synced_lyrics_en, synced_lyrics_hi, synced_lyrics_en_tr, synced_lyrics_hi_tr, ' +
        'plain_lyrics, plain_lyrics_en, plain_lyrics_hi, plain_lyrics_en_tr, plain_lyrics_hi_tr'
      )
      .eq('id', req.params.id)
      .maybeSingle()

    if (error) return res.status(500).json({ error: error.message })
    if (!track) return res.status(404).json({ error: 'Track not found' })

    const force = req.body && (req.body.force === true || req.body.force === 'true')

    // Never re-transcribe (or overwrite) verified hand-timed work by default.
    const existingTimed = parseTimedLyrics(track.synced_lyrics)
    if (existingTimed.length && !force) {
      return res.status(409).json({
        error: 'This track already has sync lyrics. Auto-Sync refuses to touch verified timings.',
        existing_cue_count: existingTimed.length,
        hint: 'Send { "force": true } to re-run it as a suggestion only. Nothing is written either way.',
      })
    }

    const plain = (track.plain_lyrics || '').trim()
    if (!plain) {
      return res.status(400).json({
        error: 'This track has no plain lyrics to align against. Fill in the Plain Telugu lyrics first — ' +
               'they are the script the timings are matched to.',
      })
    }

    // Telugu is the only language aligned: all five lyric columns share one
    // line-by-line timeline, so one alignment covers every language.
    if (!track.storage_path) {
      return res.status(400).json({ error: 'This track has no audio file to transcribe.' })
    }

    // --- Fetch the audio from R2 (the only configured backend) --------------
    //
    // The whole object is buffered because the Deepgram pre-recorded API is a
    // single POST. That makes the byte size a memory commitment on this process,
    // so it is bounded explicitly: nova-3 accepts up to 2 GB / 10 hours, which
    // is far beyond any track here, and an unbounded read would let one request
    // exhaust the container. A generous ceiling well above a normal song keeps
    // real tracks working while refusing the pathological case.
    const AUTO_SYNC_MAX_AUDIO_BYTES = 40 * 1024 * 1024

    let audio = null
    if (r2) {
      try {
        const head = await r2.send(new HeadObjectCommand({ Bucket: R2_BUCKET, Key: track.storage_path }))
        const size = Number(head.ContentLength) || 0
        if (size > AUTO_SYNC_MAX_AUDIO_BYTES) {
          return res.status(413).json({
            error: `That audio file is ${(size / 1048576).toFixed(1)} MB, above the ` +
                   `${AUTO_SYNC_MAX_AUDIO_BYTES / 1048576} MB Auto-Sync limit.`,
          })
        }
        const obj = await r2.send(new GetObjectCommand({ Bucket: R2_BUCKET, Key: track.storage_path }))
        if (obj.Body) audio = Buffer.from(await obj.Body.transformToByteArray())
      } catch (_) { /* reported below */ }
    }
    if (!audio) {
      return res.status(503).json({ error: 'Audio CDN unavailable (R2 fetch failed).' })
    }

    // The SHA is recorded in the audit row. If a wrong-audio alignment is ever
    // suspected, this is the only way to prove which bytes produced it.
    const storageSha256 = crypto.createHash('sha256').update(audio).digest('hex')

    // --- Transcribe with Deepgram ------------------------------------------
    // nova-3 + Telugu, per Deepgram's published model/language table.
    // smart_format and punctuate are OFF on purpose: formatting rewrites the
    // words ("twenty five" -> "25"), which only adds noise when the goal is to
    // match the author's own text.
    const params = new URLSearchParams({
      model: 'nova-3',
      language: 'te',
      smart_format: 'false',
      punctuate: 'false',
      utterances: 'false',
      diarize: 'false',
    })

    // Bias the recogniser towards this track's OWN plain-lyric words. `keyterm`
    // is a repeated query parameter (one repeat per term), so URLSearchParams'
    // append() is exactly the format Deepgram's docs require - never a single
    // comma/semicolon-joined value, which the API accepts but silently ignores.
    const keyterms = buildKeyterms(plain)
    for (const term of keyterms) params.append('keyterm', term)
    if (keyterms.length) {
      console.log(`[auto-sync] biasing Deepgram with ${keyterms.length} keyterms (max ${MAX_KEYTERMS})`)
    }

    // The base URL is overridable ONLY so the test suite can point it at a
    // local stub. It defaults to the real API, so production behaviour is
    // unchanged and the endpoint cannot be redirected by a request.
    const deepgramBase = process.env.DEEPGRAM_API_URL || 'https://api.deepgram.com'
    const dgRes = await fetch(`${deepgramBase}/v1/listen?${params.toString()}`, {
      method: 'POST',
      headers: {
        Authorization: `Token ${secrets.deepgram_api_key}`,
        'Content-Type': 'application/octet-stream',
      },
      body: audio,
    })

    if (!dgRes.ok) {
      const detail = await dgRes.text().catch(() => '')
      console.error(`[auto-sync] Deepgram ${dgRes.status} for track ${track.id}`)
      return res.status(502).json({
        error: `Transcription failed (Deepgram ${dgRes.status}).`,
        detail: detail.slice(0, 400),
      })
    }

    const dgJson = await dgRes.json()
    const alt = dgJson?.results?.channels?.[0]?.alternatives?.[0]
    const words = Array.isArray(alt?.words)
      ? alt.words.map((w) => ({
          word: w.punctuated_word || w.word || '',
          start: Number(w.start) || 0,
          end: Number(w.end) || 0,
          confidence: typeof w.confidence === 'number' ? w.confidence : 0,
        }))
      : []

    const audioDuration = Number(dgJson?.metadata?.duration) || Number(track.duration) || null

    // --- Align --------------------------------------------------------------
    const floor = Number(req.body?.confidence_floor)
    const alignment = alignLyrics({
      plainLyrics: plain,
      words,
      audioDuration,
      confidenceFloor: Number.isFinite(floor) && floor > 0 && floor <= 1 ? floor : DEFAULT_CONFIDENCE_FLOOR,
    })

    // --- Bounded rescue of lines the global pass left EMPTY -----------------
    //
    // A line reporting `words 0/4` has no time at all, so the SRT would skip it.
    // The rescue may only look BETWEEN that line's placed neighbours and caps
    // confidence at 0.45 (below the 0.55 write floor), so it can never move a
    // measured line, never pull a word from another stanza, and never write
    // itself to the database. Rescued lines always stay in the review list.
    const rescue = rescueUnplacedLines(alignment, words)
    if (rescue.rescued) {
      alignment.buildableLineCount = alignment.lines.filter(
        (l) => l.startSeconds !== null && l.startSeconds !== undefined
      ).length
    }

    // --- Optional second opinion (OpenAI) ----------------------------------
    //
    // DEFAULT OFF: requires OPENAI_SECOND_OPINION=1 AND a key. Its only power is
    // to POSITION A LINE THE ALIGNER COULD NOT PLACE, using the MEASURED
    // start/end of an existing transcript segment - it is never asked for a
    // timestamp and cannot create one. Assisted lines are capped below the
    // confidence floor on purpose, so this can never turn a refused alignment
    // into an automatic database write. Every failure mode (no key, disabled,
    // timeout, refusal, bad JSON) leaves the deterministic result untouched.
    let secondOpinion = null
    if (process.env.OPENAI_SECOND_OPINION === '1' && secrets.openai_api_key) {
      try {
        const lyricLines = splitLyricLines(plain)
          .map((text, index) => ({ index, text: String(text).trim() }))
          .filter((l) => classifyLine(l.text) === 'lyric')
        const segments = segmentTranscript(words)
        secondOpinion = await secondOpinionPicks({
          apiKey: secrets.openai_api_key,
          lines: lyricLines,
          segments,
        })
        secondOpinion.applied = 0
        if (secondOpinion.ok) {
          const applied = applySecondOpinion(alignment, secondOpinion.picks, segments)
          secondOpinion.applied = applied.placed
          // Keep the reported placement count truthful after the assist.
          alignment.buildableLineCount = alignment.lines.filter(
            (l) => l.startSeconds !== null && l.startSeconds !== undefined
          ).length
        }
      } catch (_) {
        // Fail closed: the deterministic alignment stands on its own.
        secondOpinion = { ok: false, reason: 'unexpected_error', picks: [], applied: 0 }
      }
    }

    // --- Final stage: never emit an incomplete timeline ---------------------
    //
    // Whatever the two passes above could not place is now given a cue inside its
    // own neighbour gap, so no line is silently SKIPPED by the SRT. These lines
    // carry confidence 0 and `interpolated: true`, which means the write gate
    // still refuses them unless the operator explicitly allows it
    // (AUTOSYNC_ALLOW_INTERPOLATED=1) - a guess is never written silently.
    const interpolation = interpolateUnplacedLines(alignment)
    if (interpolation.interpolated) {
      alignment.buildableLineCount = alignment.lines.filter(
        (l) => l.startSeconds !== null && l.startSeconds !== undefined
      ).length
    }

    // --- Render the proposed SRT for every language column ------------------
    // Line timings are keyed by the plain-lyrics line index, so all five
    // columns share one timeline. Unsung lines ({Section}, blank separators)
    // get an interpolated time so no row loses its position.
    const baseLines = splitLyricLines(plain)
    const totalLines = baseLines.length
    const lineTimings = new Array(totalLines).fill(null)
    for (const l of alignment.lines) lineTimings[l.lineIndex] = l.startSeconds
    const filledTimings = fillUnsungTimings(lineTimings)

    const variants = {
      synced_lyrics: track.plain_lyrics,
      synced_lyrics_en: track.plain_lyrics_en,
      synced_lyrics_hi: track.plain_lyrics_hi,
      synced_lyrics_en_tr: track.plain_lyrics_en_tr,
      synced_lyrics_hi_tr: track.plain_lyrics_hi_tr,
    }
    const proposed = {}
    for (const [column, plainVariant] of Object.entries(variants)) {
      if (!plainVariant || !String(plainVariant).trim()) continue
      proposed[column] = buildSrtForVariant(plainVariant, filledTimings, totalLines)
    }

    // Snapshot the CURRENT values of every column the write path may touch,
    // taken from the DB row read at the top of this handler. Stored on the
    // audit row so a write can always be reversed.
    const previousSrt = {
      synced_lyrics: track.synced_lyrics ?? null,
      synced_lyrics_en: track.synced_lyrics_en ?? null,
      synced_lyrics_hi: track.synced_lyrics_hi ?? null,
      synced_lyrics_en_tr: track.synced_lyrics_en_tr ?? null,
      synced_lyrics_hi_tr: track.synced_lyrics_hi_tr ?? null,
    }

    // --- Enhanced timeline: {{Music}} banners + repeated occurrences --------
    //
    // `proposed` above is the legacy line-only SRT and is left untouched, so
    // the reviewed output of a track that asks for nothing new is byte-identical
    // to before. The enhanced timeline adds exactly two things on top of the
    // same measured word timings:
    //
    //   * `{{Music}}` cues wherever the voice covers nothing (intro, interludes,
    //     outro), so the timeline is continuous from 00:00:00,000 to the end of
    //     the audio instead of freezing on the last sung line.
    //   * one cue per SUNG OCCURRENCE of a line, including lines the author
    //     wrote once but the singer repeats.
    //
    // The timeline is built ONCE from the Telugu alignment and then rendered per
    // column, so all five columns keep the same cue count and the same start/end
    // times. Rendering separately would let a Telugu-only banner shift every
    // later row in the translation columns.
    const cueBuild = buildSyncCues({
      plainLyrics: plain,
      alignment,
      words,
      audioDuration,
    })
    const enhanced = {}
    for (const [column, plainVariant] of Object.entries(variants)) {
      if (!plainVariant || !String(plainVariant).trim()) continue
      enhanced[column] = renderCuesForVariant(cueBuild.cues, plainVariant, totalLines)
    }

    // --- Optional WRITE path (opt-in, gated, verified, reversible) ----------
    //
    // Reached only with an explicit ?write=true. Four independent conditions
    // must ALL hold before a single byte is written:
    //
    //   1. alignment.ok is true — every line cleared the confidence bar. A
    //      partial alignment is never written; that is the whole point of the
    //      gate, and it is why the response can still say "Needs review".
    //   2. The track has no existing timed lyrics. Verified against the DB row
    //      re-read here, not the request body, so a stale client cannot cause
    //      an overwrite of verified hand-timed work.
    //   3. Every proposed line is byte-identical to its `plain_lyrics`
    //      counterpart. Auto-Sync must never rewrite the author's words.
    //   4. Every rendered SRT passes the same validity check admin.html
    //      enforces, so an invalid SRT can never reach the app.
    //
    // The previous values are captured first and stored on the audit row, so
    // the write is reversible via the rollback endpoint.
    const wantWrite = req.body && (req.body.write === true || req.body.write === 'true')
    // Opt-in per request. Absent/false keeps the legacy line-only output, so an
    // existing client that never sends this field behaves exactly as before.
    const wantEnhance = req.body && (req.body.enhance === true || req.body.enhance === 'true')

    // Optional column restriction, so the admin can run ONE column at a time
    // (Telugu, then the translation, then the transliteration), review it, save
    // it, and only then move on. Absent = every column present, as before.
    const requestedColumns = Array.isArray(req.body && req.body.columns)
      ? req.body.columns.filter((c) => typeof c === 'string' && SYNC_COLUMNS.includes(c))
      : null
    const restrict = (obj) => (requestedColumns
      ? Object.fromEntries(Object.entries(obj).filter(([k]) => requestedColumns.includes(k)))
      : obj)

    const proposedOut = restrict(proposed)
    const enhancedOut = restrict(enhanced)
    const toWrite = wantEnhance ? enhancedOut : proposedOut

    let writeResult = { wrote: false, reason: 'not_requested', columns: [] }

    if (wantWrite) {
      // Opt-in relaxation: allow a write when some lines are only interpolated,
      // PROVIDED every lyric line at least HAS a position. Off by default because
      // an interpolated cue is an estimate, not evidence; turning it on is the
      // operator's explicit decision to accept that.
      const allowInterpolated = process.env.AUTOSYNC_ALLOW_INTERPOLATED === '1'
      const allLyricLinesPlaced = alignment.lines.every(
        (l) => classifyLine(l.text) !== 'lyric'
          || (l.startSeconds !== null && l.startSeconds !== undefined)
      )
      const gatePassed = alignment.ok || (allowInterpolated && allLyricLinesPlaced)
      if (!gatePassed) {
        writeResult = { wrote: false, reason: 'alignment_not_ok' }
      } else if (existingTimed.length) {
        writeResult = { wrote: false, reason: 'existing_verified_timings' }
      } else if (!Object.keys(toWrite).length) {
        writeResult = { wrote: false, reason: 'nothing_to_write' }
      } else {
        // (3) The rendered text must contain the author's exact lines.
        const baseLinesForCheck = splitLyricLines(plain)
        const linesMatchPlain = alignment.lines.every(
          (l) => classifyLine(l.text) !== 'lyric' || baseLinesForCheck[l.lineIndex] === l.text
        )
        // (4) Every rendered SRT must be structurally valid.
        const allValidSrt = Object.values(toWrite).every((srt) => isValidSrtText(srt))

        if (!linesMatchPlain) {
          writeResult = { wrote: false, reason: 'line_text_mismatch' }
        } else if (!allValidSrt) {
          writeResult = { wrote: false, reason: 'invalid_srt' }
        } else {
          try {
            const { data: written, error: writeErr } = await supabase
              .from('tracks')
              .update(toWrite)
              .eq('id', track.id)
              .select('id, synced_lyrics, synced_lyrics_en, synced_lyrics_hi, synced_lyrics_en_tr, synced_lyrics_hi_tr')
              .single()

            if (writeErr) {
              writeResult = { wrote: false, reason: 'db_error', detail: writeErr.message }
            } else {
              // Read-back verification: the row we just wrote must round-trip
              // to exactly the text we sent. This catches a silent
              // partial-update or an encoding mangling between us and Postgres.
              const mismatched = Object.keys(toWrite).filter(
                (col) => String(written?.[col] ?? '') !== String(toWrite[col] ?? '')
              )
              if (mismatched.length) {
                // Put the originals back: a partially-correct write is worse
                // than no write at all.
                await supabase.from('tracks').update(previousSrt).eq('id', track.id)
                writeResult = { wrote: false, reason: 'readback_mismatch', detail: mismatched.join(', ') }
              } else {
                writeResult = { wrote: true, reason: null, columns: Object.keys(toWrite) }
              }
            }
          } catch (writeExcept) {
            await supabase.from('tracks').update(previousSrt).eq('id', track.id).then(() => {}, () => {})
            writeResult = { wrote: false, reason: 'exception', detail: writeExcept.message }
          }
        }
      }
    }

    // --- Audit the attempt --------------------------------------------------
    // Best-effort: the audit table ships in migration 036. If it has not been
    // applied yet, the feature still works and simply logs instead.
    //
    // The actor is resolved here rather than read off `req`: requireAdmin is a
    // shared guard for the whole admin surface and deliberately does not mutate
    // the request, so changing it to attach an identity would alter behaviour
    // for every admin route. Resolving it locally keeps this change contained.
    let actor = 'admin-token'
    try {
      if (clerkEnabled()) {
        const claims = await verifyClerkRequest(req)
        const email = (claims && (claims.emailAddress || claims.email)) || ''
        if (email) actor = String(email).toLowerCase()
      }
    } catch (_) { /* fall back to the token identity */ }

    let auditId = null
    try {
      const { data: auditRow } = await supabase
        .from('lyric_auto_sync_runs')
        .insert({
          track_id: track.id,
          track_title: track.title || null,
          storage_path: track.storage_path,
          storage_sha256: storageSha256,
          requested_by: actor,
          model: 'nova-3',
          language: 'te',
          accepted: alignment.ok,
          reason: alignment.reason,
          match_rate: alignment.matchRate,
          overall_confidence: alignment.overallConfidence,
          line_total: alignment.lines.length,
          line_placed: alignment.buildableLineCount,
          lines: alignment.lines,
          transcript_words: words.slice(0, 5000),
          audio_duration: audioDuration,
          api_cost_note: `deepgram nova-3 te, ${audio.length} bytes`,
          // Write-path bookkeeping (migration 037). `previous_srt` holds what
          // was there BEFORE the write, which is what makes rollback possible.
          wrote_to_tracks: writeResult.wrote,
          previous_srt: writeResult.wrote ? previousSrt : null,
          written_columns: writeResult.wrote ? writeResult.columns : null,
        })
        .select('id')
        .single()
      auditId = auditRow?.id ?? null
    } catch (auditErr) {
      console.warn(`[auto-sync] audit insert skipped: ${auditErr.message}`)
    }

    // --- Respond. NOTE: nothing above wrote to `tracks`. --------------------
    // One floor, used for BOTH the count and the per-line flag, so the review UI
    // can never disagree with the number it is shown.
    const effFloor = Number.isFinite(floor) && floor > 0 && floor <= 1 ? floor : DEFAULT_CONFIDENCE_FLOOR
    const unacceptable = alignment.lines.filter(
      (l) => l.startSeconds === null || l.confidence < effFloor
    )

    res.json({
      ok: alignment.ok,
      reason: alignment.reason,
      track_id: track.id,
      title: track.title,
      model: 'nova-3',
      language: 'te',
      audio_duration: audioDuration,
      storage_sha256: storageSha256,
      audit_id: auditId,
      elapsed_ms: Date.now() - startedAt,
      match_rate: alignment.matchRate,
      // Lines the bounded rescue gave a position to (they had NO words at all).
      rescued_lines: rescue.rescued || 0,
      // Lines placed only by bounded interpolation (confidence 0, estimate only).
      interpolated_lines: interpolation.interpolated || 0,
      // Present only when the optional OpenAI assist actually ran. `applied` is
      // the number of previously-unplaced lines it positioned.
      second_opinion: secondOpinion ? {
        enabled: true,
        ok: secondOpinion.ok,
        reason: secondOpinion.reason || null,
        model: secondOpinion.model || null,
        applied: secondOpinion.applied || 0,
      } : null,
      overall_confidence: alignment.overallConfidence,
      line_total: alignment.lines.length,
      line_placed: alignment.buildableLineCount,
      line_flagged: unacceptable.length,
      // Per-line detail for the review UI, including lines that could not be
      // placed so the admin can see exactly which ones need attention.
      lines: alignment.lines.map((l) => ({
        line_index: l.lineIndex,
        text: l.text,
        kind: classifyLine(l.text),
        start_seconds: l.startSeconds,
        end_seconds: l.endSeconds,
        confidence: l.confidence,
        matched_keys: l.matchedKeys,
        total_keys: l.totalKeys,
        word_count: l.wordCount,
        asr_confidence: l.asrConfidence,
        // Server-side truth for "needs checking", so the UI never re-derives it
        // with a different threshold than the one that gates the write.
        flagged: l.startSeconds === null || l.confidence < effFloor,
      })),
      // Proposed SRT text per column — pre-filled into the editor, NOT saved.
      proposed: proposedOut,
      // The same proposal with {{Music}} gaps and repeated occurrences timed.
      // Returned alongside the legacy shape so the admin can choose, and so an
      // older client that only reads `proposed` is unaffected.
      proposed_enhanced: enhancedOut,
      // Which columns this run actually produced (respects `columns`).
      columns: Object.keys(toWrite),
      enhance_requested: wantEnhance,
      music_cue_count: cueBuild.musicCueCount,
      repeat_cue_count: cueBuild.repeatCueCount,
      cue_count: cueBuild.cues.length,
      words: words.length,
      // The write path is opt-in; this reports exactly what happened.
      wrote_to_database: writeResult.wrote,
      write_requested: wantWrite,
      write_blocked_reason: writeResult.wrote ? null : (wantWrite ? writeResult.reason : null),
      write_detail: writeResult.detail || null,
      written_columns: writeResult.columns,
      rollback_available: writeResult.wrote && auditId !== null,
    })
  } catch (err) { next(err) }
})

// Delete track
// ============================================================================
// POST /api/admin/tracks/:id/sync-variant
// ============================================================================
//
// Builds ONE translation / transliteration SYNC column from the track's EXISTING
// Telugu sync lyrics, without transcribing anything again.
//
// Inputs, each optional by design:
//   * Telugu sync lyrics (required - they are the timeline being copied),
//   * the Telugu plain column (the line-parallel reference),
//   * the target column's own plain lyrics (the text placed on that timeline).
//
// It never invents text: a line the target column does not have is skipped, so a
// partially translated column comes out shorter rather than mixing languages.
// Times are copied verbatim from the Telugu cues - the same milliseconds.
//
// Writes only when `write: true`, only that one column, and always verified by
// re-reading the row (reverted on mismatch).
app.post('/api/admin/tracks/:id/sync-variant', requireAdmin, async (req, res, next) => {
  try {
    const TARGETS = {
      en: { plain: 'plain_lyrics_en', synced: 'synced_lyrics_en', label: 'English (Translation)' },
      en_tr: { plain: 'plain_lyrics_en_tr', synced: 'synced_lyrics_en_tr', label: 'English (Transliteration)' },
      hi: { plain: 'plain_lyrics_hi', synced: 'synced_lyrics_hi', label: 'Hindi (Translation)' },
      hi_tr: { plain: 'plain_lyrics_hi_tr', synced: 'synced_lyrics_hi_tr', label: 'Hindi (Transliteration)' },
    }
    const target = String((req.body && req.body.target) || '').trim()
    const spec = TARGETS[target]
    if (!spec) {
      return res.status(400).json({ error: 'target must be one of: en, en_tr, hi, hi_tr' })
    }

    const { data: track, error } = await supabase
      .from('tracks')
      .select(`id, title, plain_lyrics, synced_lyrics, ${spec.plain}, ${spec.synced}`)
      .eq('id', req.params.id)
      .maybeSingle()
    if (error) return res.status(500).json({ error: error.message })
    if (!track) return res.status(404).json({ error: 'Track not found' })

    if (!String(track.plain_lyrics || '').trim()) {
      return res.status(400).json({ error: 'This track has no Telugu plain lyrics to align against.' })
    }
    if (!String(track.synced_lyrics || '').trim()) {
      return res.status(400).json({
        error: 'This track has no Telugu sync lyrics yet. Run Auto-Sync first - ' +
               'it produces the Telugu timeline every other column is copied from.',
      })
    }
    const targetPlain = String(track[spec.plain] || '')
    if (!targetPlain.trim()) {
      return res.status(400).json({
        error: `This track has no ${spec.label} plain lyrics to place on the timeline.`,
      })
    }

    const timeline = parseSrtTimeline(track.synced_lyrics)
    if (!timeline.length) {
      return res.status(400).json({
        error: 'The Telugu sync lyrics could not be parsed as SRT. Re-run Auto-Sync.',
      })
    }

    // --- Line correspondence ------------------------------------------------
    //
    // A translation is not always line-parallel: one Telugu line may become two
    // English lines, or two Telugu lines one English sentence. Positional mapping
    // then puts the wrong text on a cue and truncates the tail. When the counts
    // differ (or the caller asks), the model supplies the CORRESPONDENCE only -
    // no audio, no timings, and this path never calls Deepgram.
    //
    // Deterministic whenever the columns are parallel; the model is a fallback,
    // and a failure simply falls back to positional mapping (today's behaviour).
    const teLines = splitLyricLines(track.plain_lyrics).map((l) => l.trim())
    const targetLines = splitLyricLines(targetPlain).map((l) => l.trim())
    const wantMap = req.body && (req.body.use_openai === true || req.body.use_openai === 'true')
    const nonParallel = targetLines.length !== teLines.length

    let lineMap = null
    let mapping = null
    if (wantMap || nonParallel) {
      if (!secrets.openai_api_key) {
        mapping = { ok: false, reason: 'no_api_key' }
      } else {
        mapping = await mapTranslationLines({
          apiKey: secrets.openai_api_key,
          teluguLines: teLines,
          targetLines,
        })
        if (mapping.ok) lineMap = mapping.map
      }
    }

    const derived = deriveVariantSrt({
      teluguPlain: track.plain_lyrics,
      timeline,
      targetPlain,
      lineMap,
    })

    // `matched` (not `cues`) is the real signal: the {{Music}} banner is
    // language-independent, so a column with no translated lines could otherwise
    // look like a success with one banner in it.
    if (!derived.matched) {
      return res.status(422).json({
        error: `No ${spec.label} line could be matched to the Telugu timeline. ` +
               'Check that the plain columns are line-parallel.',
        timeline_cues: timeline.length,
        skipped: derived.skipped,
      })
    }

    const wantWrite = req.body && (req.body.write === true || req.body.write === 'true')
    let wrote = false
    let writeError = null

    if (wantWrite) {
      if (!isValidSrtText(derived.srt)) {
        writeError = 'invalid_srt'
      } else {
        const previous = track[spec.synced] ?? null
        const { data: written, error: writeErr } = await supabase
          .from('tracks')
          .update({ [spec.synced]: derived.srt })
          .eq('id', track.id)
          .select(`id, ${spec.synced}`)
          .single()
        if (writeErr) {
          writeError = writeErr.message
        } else if (String(written?.[spec.synced] ?? '') !== derived.srt) {
          // Never leave a half-written column behind.
          await supabase.from('tracks').update({ [spec.synced]: previous }).eq('id', track.id)
            .then(() => {}, () => {})
          writeError = 'readback_mismatch'
        } else {
          wrote = true
        }
      }
    }

    res.json({
      ok: true,
      track_id: track.id,
      target,
      column: spec.synced,
      label: spec.label,
      timeline_cues: timeline.length,
      cues: derived.cues,
      matched: derived.matched,
      skipped: derived.skipped,
      // How the target lines were matched to the Telugu ones. `positional` means
      // the columns were parallel (no model call); `model` means the counts
      // differed and the correspondence came from the model.
      line_counts: { telugu: teLines.length, target: targetLines.length },
      line_mapping: lineMap ? 'model' : 'positional',
      mapping_reason: mapping && !mapping.ok ? mapping.reason : null,
      proposed: { [spec.synced]: derived.srt },
      wrote_to_database: wrote,
      write_requested: wantWrite,
      write_blocked_reason: wantWrite && !wrote ? writeError : null,
    })
  } catch (err) { next(err) }
})

// ============================================================================
// POST /api/admin/tracks/:id/auto-sync/rollback/:runId
// ============================================================================
//
// Restores the lyric columns a specific Auto-Sync run overwrote, using the
// `previous_srt` snapshot stored on that run's audit row (migration 037).
//
// This exists because the write path replaces existing data, and a write
// without a tested way back is not a safe write. A run can only be rolled
// back once, and only by the exact run id that performed the write.
app.post('/api/admin/tracks/:id/auto-sync/rollback/:runId', requireAdmin, async (req, res, next) => {
  try {
    const { data: run, error } = await supabase
      .from('lyric_auto_sync_runs')
      .select('id, track_id, wrote_to_tracks, previous_srt, written_columns, rolled_back_at, created_at')
      .eq('id', req.params.runId)
      .maybeSingle()

    if (error) return res.status(500).json({ error: error.message })
    if (!run) return res.status(404).json({ error: 'Auto-Sync run not found' })

    // The run id must belong to the track in the URL, so a mistyped id cannot
    // restore one track's lyrics onto another.
    if (String(run.track_id) !== String(req.params.id)) {
      return res.status(409).json({ error: 'That run belongs to a different track.' })
    }
    if (!run.wrote_to_tracks) {
      return res.status(409).json({ error: 'That run did not write anything, so there is nothing to roll back.' })
    }
    if (run.rolled_back_at) {
      return res.status(409).json({
        error: 'That run has already been rolled back.',
        rolled_back_at: run.rolled_back_at,
      })
    }
    const previous = run.previous_srt
    if (!previous || typeof previous !== 'object') {
      return res.status(409).json({ error: 'No backup was recorded for that run.' })
    }

    // Only restore the columns this run actually wrote.
    const restore = {}
    for (const col of (run.written_columns || Object.keys(previous))) {
      if (col in previous) restore[col] = previous[col]
    }
    if (!Object.keys(restore).length) {
      return res.status(409).json({ error: 'No restorable columns recorded for that run.' })
    }

    const { data: restored, error: restoreErr } = await supabase
      .from('tracks')
      .update(restore)
      .eq('id', req.params.id)
      .select('id, ' + Object.keys(restore).join(', '))
      .single()

    if (restoreErr) return res.status(500).json({ error: restoreErr.message })

    // Verify the restore round-tripped, then mark the run consumed.
    const mismatched = Object.keys(restore).filter(
      (col) => String(restored?.[col] ?? '') !== String(restore[col] ?? '')
    )
    if (mismatched.length) {
      return res.status(500).json({
        error: 'Rollback did not round-trip; the track may be in a mixed state.',
        detail: mismatched.join(', '),
      })
    }

    // Stamp the run so it can never be rolled back twice (which would restore
    // stale content over newer edits).
    await supabase
      .from('lyric_auto_sync_runs')
      .update({ rolled_back_at: new Date().toISOString() })
      .eq('id', run.id)

    res.json({ ok: true, restored_columns: Object.keys(restore), run_id: run.id })
  } catch (err) { next(err) }
})

app.delete('/api/admin/tracks/:id', requireAdmin, async (req, res, next) => {
  try {
    // Read the audio paths first so the R2 objects can be cleaned up after
    // the row is gone (best-effort; the delete itself never depends on it).
    const { data: existing } = await supabase
      .from('tracks')
      .select('storage_path, karaoke_storage_path, ringtone_storage_path')
      .eq('id', req.params.id)
      .single()
    const { error } = await supabase.from('tracks').delete().eq('id', req.params.id)
    if (error) return res.status(500).json({ error: error.message })
    if (existing) {
      await deleteR2AudioFile(existing.storage_path)
      await deleteR2AudioFile(existing.karaoke_storage_path)
      await deleteR2AudioFile(existing.ringtone_storage_path)
    }
    res.json({ success: true })
  } catch (err) { next(err) }
})

// ------------------------------------------------------------------
// Google Translation + Transliteration (admin "Update Translation &
// Transliteration" button in the Add Sync Lyrics editor).
//
// Translation uses the official Google Cloud Translation - Basic (v2) API
// (https://cloud.google.com/translate/docs/basic/translating-text) with an
// API key from GOOGLE_TRANSLATE_API_KEY.
//
// Transliteration:
//   * Telugu -> Latin (English column): Google Translate romanization
//     (translate_a/single with dt=rm), the same service translate.google.com
//     uses.
//   * Telugu -> Devanagari (Hindi column): deterministic 1:1 Brahmic script
//     conversion (teluguToDevanagari) — always phonetically exact.
// ------------------------------------------------------------------

// Normalizes a comma-separated tags string (e.g. "bhajan, devotional") to a
// clean ", "-joined value, or null when empty.
function cleanTags(v) {
  if (typeof v !== 'string') return null
  const tags = v.split(',').map((s) => s.trim()).filter(Boolean)
  return tags.length ? tags.join(', ') : null
}

// ------------------------------------------------------------------
// Cover image proxy (admin only) — powers the "From cover" palette picker.
// ------------------------------------------------------------------
// The admin panel extracts a palette from a cover by drawing it to a canvas
// and reading the pixels. That requires the image host to send CORS headers;
// Supabase Storage public buckets do (`Access-Control-Allow-Origin: *`), but
// a custom R2/CDN hostname may not. When the browser cannot read the image
// directly it asks this endpoint instead, which fetches the bytes
// server-side (no browser CORS involved) and streams them back same-origin.
//
// Hardened deliberately:
//  - admin-only (requireAdmin)
//  - https only, and only the known cover hosts (Supabase Storage public
//    objects + the configured R2 CDN), so this can never become an open
//    proxy for arbitrary URLs
//  - images only, with a byte cap and a timeout
const COVER_PROXY_MAX_BYTES = 8 * 1024 * 1024
const COVER_PROXY_TIMEOUT_MS = 10000

function isAllowedCoverUrl(raw) {
  let url
  try {
    url = new URL(raw)
  } catch {
    return false
  }
  if (url.protocol !== 'https:') return false

  // The configured R2/CDN host.
  if (R2_PUBLIC_BASE_URL) {
    try {
      if (url.hostname === new URL(R2_PUBLIC_BASE_URL).hostname) return true
    } catch (_) { /* ignore a malformed env value */ }
  }

  // Supabase Storage public objects (covers currently live in these buckets).
  if (/\.supabase\.co$/i.test(url.hostname) &&
      url.pathname.startsWith('/storage/v1/object/public/')) {
    return true
  }
  return false
}

app.get('/api/admin/cover-proxy', requireAdmin, async (req, res, next) => {
  try {
    const target = String(req.query.url || '')
    if (!target) return res.status(400).json({ error: 'url is required' })
    if (!isAllowedCoverUrl(target)) {
      return res.status(400).json({ error: 'Only https Supabase Storage or CDN cover URLs are allowed' })
    }

    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(), COVER_PROXY_TIMEOUT_MS)
    let upstream
    try {
      upstream = await fetch(target, { signal: controller.signal, redirect: 'follow' })
    } finally {
      clearTimeout(timer)
    }
    if (!upstream.ok) {
      return res.status(502).json({ error: `Cover fetch failed (${upstream.status})` })
    }

    const type = upstream.headers.get('content-type') || ''
    if (!/^image\//i.test(type)) {
      return res.status(415).json({ error: 'That URL is not an image' })
    }
    const declared = Number(upstream.headers.get('content-length') || 0)
    if (declared && declared > COVER_PROXY_MAX_BYTES) {
      return res.status(413).json({ error: 'Cover image is too large' })
    }

    const buffer = Buffer.from(await upstream.arrayBuffer())
    if (buffer.length > COVER_PROXY_MAX_BYTES) {
      return res.status(413).json({ error: 'Cover image is too large' })
    }

    // Same-origin delivery so the admin canvas is never tainted.
    res.set('Content-Type', type)
    res.set('Cache-Control', 'private, max-age=300')
    res.send(buffer)
  } catch (err) {
    if (err && err.name === 'AbortError') {
      return res.status(504).json({ error: 'Cover fetch timed out' })
    }
    next(err)
  }
})



// ------------------------------------------------------------------
// Card colors (admin-configurable box + text color per track/album)
// ------------------------------------------------------------------

// Accepts only a 3- or 6-digit hex color and normalizes it to lowercase
// `#rrggbb`, which is what the app and the web UI both parse. Returns:
//   { ok: true,  value: '#rrggbb' }  -> a valid color
//   { ok: true,  value: null }       -> an explicit "unset" (empty/null)
//   { ok: false }                    -> malformed input (caller sends 400)
// Anything that is not a string is treated as malformed rather than silently
// ignored, so a bad admin value can never be written silently.
function cleanHexColor(v) {
  if (v === null || v === undefined) return { ok: true, value: null }
  if (typeof v !== 'string') return { ok: false }
  const raw = v.trim()
  if (!raw) return { ok: true, value: null }
  const m = /^#?([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/.exec(raw)
  if (!m) return { ok: false }
  let hex = m[1].toLowerCase()
  if (hex.length === 3) hex = hex.split('').map((c) => c + c).join('')
  return { ok: true, value: `#${hex}` }
}

// Reads the optional color fields off an admin request body and returns either
// `{ error }` (bad value -> 400) or `{ colors }` containing only the keys the
// caller actually supplied, so a PATCH-style update never clobbers a color the
// admin did not touch.
//
// [keys] is a parameter because the TRACK-only `miniplayer_bg_color` is not a
// column on `albums`: the album routes keep the default list, so a value the
// admin never sends can not reach an album write and be rejected by PostgREST.
function readCardColors(body, keys = ['card_bg_color', 'card_text_color']) {
  const colors = {}
  for (const key of keys) {
    if (!(key in body)) continue
    const res = cleanHexColor(body[key])
    if (!res.ok) {
      return { error: `${key} must be a hex color like #RRGGBB or #RGB` }
    }
    colors[key] = res.value
  }
  return { colors }
}

// The color fields a TRACK accepts: the two shared card colors plus the mini
// player's own background, which only a track has.
const TRACK_COLOR_KEYS = [
  'card_bg_color',
  'card_text_color',
  'miniplayer_bg_color',
]

// PostgREST's "no such column" code, and the raw Postgres one. Either appears when
// a migration that adds a column has not been run against the database yet.
function isMissingColumnError(error, column) {
  if (!error) return false
  if (error.code !== 'PGRST204' && error.code !== '42703') return false
  // Both codes name the column in the message; matching on it keeps this from
  // claiming a migration is missing when something else is wrong.
  return !column || String(error.message || '').includes(column)
}

// Shown when the mini player colour is written before migrations/030 has been run.
// The whole point is to name the file to run: an admin who has never heard of
// `miniplayer_bg_color` learns nothing from a raw PostgREST error, and would
// reasonably conclude the feature is broken rather than un-migrated.
const MINIPLAYER_COLUMN_HINT =
  'The tracks table has no miniplayer_bg_color column yet, so this save was ' +
  'refused rather than quietly dropping the colour. Run ' +
  'server/migrations/030_track_miniplayer_bg_color.sql once in the Supabase SQL ' +
  'Editor (Dashboard > SQL Editor), then save again. Clearing the Mini player ' +
  'background field will also let the rest of the form save without it.'

const GOOGLE_TRANSLATE_KEY = () => secrets.google_translate_api_key || ''

// Translates Telugu lines into English and Hindi (official Cloud Translation v2).
app.post('/api/admin/google/translate', requireAdmin, async (req, res, next) => {
  try {
    const googleKey = GOOGLE_TRANSLATE_KEY()
    if (!googleKey) {
      return res.status(503).json({ error: 'GOOGLE_TRANSLATE_API_KEY is not configured' })
    }
    const lines = (req.body?.lines || [])
      .filter((l) => typeof l === 'string' && l.trim())
      .slice(0, 200)
    if (!lines.length) return res.json({ en: [], hi: [] })

    const call = async (target) => {
      const r = await fetch(
        `https://translation.googleapis.com/language/translate/v2?key=${encodeURIComponent(googleKey)}`,
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ q: lines, source: 'te', target, format: 'text' }),
        },
      )
      const data = await r.json()
      if (data.error) throw new Error(data.error.message || `translate ${target} failed`)
      return data.data.translations.map((t) => t.translatedText)
    }

    const [en, hi] = await Promise.all([call('en'), call('hi')])
    res.json({ en, hi })
  } catch (err) {
    res.status(502).json({ error: err.message || 'Google translation failed' })
  }
})

// ------------------------------------------------------------------
// Google Transliteration (Telugu -> Latin) — Google Translate romanization
// endpoint (translate_a/single with dt=rm, tl=te = pure phonetic). This is
// the same Google transliteration service translate.google.com uses. The
// official Cloud Translation romanizeText API does NOT support Telugu (the
// supported-languages table lists Telugu only under "Transliteration", which
// is the romanized->script direction), so this endpoint is the Google source
// for Telugu script -> Latin.
// A browser User-Agent is sent because the endpoint rejects datacenter
// clients that omit one.
// ------------------------------------------------------------------

// Google Translate romanization: Telugu script -> Latin (pure phonetic).
// Several Google hosts serve the same translate_a endpoint; some network
// egress (datacenter IPs) is blocked on one host but not another, so we try
// them in order with a browser User-Agent.
const ROMANIZATION_HOSTS = [
  'https://translate.googleapis.com/translate_a/single',
  'https://translate.google.com/translate_a/single',
]
async function romanizeGtx(line) {
  const headers = {
    'User-Agent':
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
    'Accept': '*/*',
  }
  for (const host of ROMANIZATION_HOSTS) {
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        const r = await fetch(
          `${host}?client=gtx&sl=te&tl=te&dt=rm&q=${encodeURIComponent(line)}`,
          { headers },
        )
        if (!r.ok) continue
        const data = await r.json()
        const c0 = data?.[0]?.[0]
        if (Array.isArray(c0) && typeof c0[3] === 'string' && c0[3]) return c0[3]
        if (Array.isArray(c0) && typeof c0[2] === 'string' && c0[2]) return c0[2]
        if (Array.isArray(data[1]) && typeof data[1][3] === 'string') return data[1][3]
      } catch (_) { /* try next host/attempt */ }
    }
  }
  return ''
}

// Deterministic Telugu -> Devanagari conversion (1:1 Brahmic mapping, always
// phonetically exact; the virama becomes the halant so conjuncts stay exact).
const TE2DE = {
  '\u0C05':'\u0905','\u0C06':'\u0906','\u0C07':'\u0907','\u0C08':'\u0908','\u0C09':'\u0909','\u0C0A':'\u090A','\u0C0B':'\u090B','\u0C0C':'\u090C',
  '\u0C0E':'\u090F','\u0C0F':'\u090F','\u0C10':'\u0910','\u0C12':'\u0913','\u0C13':'\u0913','\u0C14':'\u0914',
  '\u0C15':'\u0915','\u0C16':'\u0916','\u0C17':'\u0917','\u0C18':'\u0918','\u0C19':'\u0919','\u0C1A':'\u091A','\u0C1B':'\u091B',
  '\u0C1C':'\u091C','\u0C1D':'\u091D','\u0C1E':'\u091E','\u0C1F':'\u091F','\u0C20':'\u0920','\u0C21':'\u0921','\u0C22':'\u0922',
  '\u0C23':'\u0923','\u0C24':'\u0924','\u0C25':'\u0925','\u0C26':'\u0926','\u0C27':'\u0927','\u0C28':'\u0928','\u0C2A':'\u092A',
  '\u0C2B':'\u092B','\u0C2C':'\u092C','\u0C2D':'\u092D','\u0C2E':'\u092E','\u0C2F':'\u092F','\u0C30':'\u0930','\u0C32':'\u0932',
  '\u0C33':'\u0933','\u0C35':'\u0935','\u0C36':'\u0936','\u0C37':'\u0937','\u0C38':'\u0938','\u0C39':'\u0939',
  '\u0C3E':'\u093E','\u0C3F':'\u093F','\u0C40':'\u0940','\u0C41':'\u0941','\u0C42':'\u0942','\u0C43':'\u0943','\u0C44':'\u0944',
  '\u0C46':'\u0947','\u0C47':'\u0947','\u0C48':'\u0948','\u0C4A':'\u094B','\u0C4B':'\u094B','\u0C4C':'\u094C',
  '\u0C02':'\u0902','\u0C03':'\u0903','\u0C4D':'\u094D',
  '\u0C66':'\u0966','\u0C67':'\u0967','\u0C68':'\u0968','\u0C69':'\u0969','\u0C6A':'\u096A','\u0C6B':'\u096B','\u0C6C':'\u096C','\u0C6D':'\u096D','\u0C6E':'\u096E','\u0C6F':'\u096F',
}
function teluguToDevanagari(text) {
  return [...text].map((c) => TE2DE[c] || c).join('')
}

// Transliterates Telugu lines into English (Latin, Google Translate
// romanization) and Hindi (Devanagari, deterministic script conversion).
app.post('/api/admin/google/transliterate', requireAdmin, async (req, res, next) => {
  try {
    const lines = (req.body?.lines || [])
      .filter((l) => typeof l === 'string' && l.trim())
      .slice(0, 200)
    if (!lines.length) return res.json({ en: [], hi: [] })

    const en = []
    const hi = []
    for (const line of lines) {
      en.push(await romanizeGtx(line))
      hi.push(teluguToDevanagari(line))
    }

    const failed = lines.filter((_, i) => !en[i]).length
    if (failed === lines.length) {
      return res.status(502).json({
        error: 'Google transliteration returned no results — the romanization service may be temporarily blocked from this server',
      })
    }
    res.json({ en, hi, warning: failed > 0 ? `${failed} line(s) could not be transliterated` : undefined })
  } catch (err) {
    res.status(502).json({ error: err.message || 'Google transliteration failed' })
  }
})

// List admin-created albums. Used by the admin UI and to feed the home
// "Albums" component. Featured albums (featured_order not null) come first in
// ascending order, everything else follows by created_at desc.
app.get('/api/admin/albums', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('albums')
      .select('*')
      .order('featured_order', { ascending: true, nullsFirst: false })
      .order('created_at', { ascending: false })
    if (error) return res.status(500).json({ error: error.message })
    // Attach each album's track ORDER (`album_songs.position`, ascending) so the
    // admin can see and edit the sequence the app already renders by. When
    // `album_songs` is unavailable or empty the map is empty and every album
    // carries an empty list - the same compatibility stance the catalogue read
    // takes (see the "Backward compatibility" block in the catalogue route).
    const membership = await readMembership('album_songs', 'album_id')
    res.json((data || []).map((row) => ({ ...row, trackIds: membership[row.id] || [] })))
  } catch (err) { next(err) }
})

// Rewrite ONE album's track order.
//
// ORDERING ONLY, by design. `writeMembership` (used by the featured playlists)
// PRUNES rows that are absent from the list, which for an album would silently
// detach tracks from it - a destructive side effect nobody asked for. This route
// therefore only rewrites `position` for tracks that are ALREADY members: the
// supplied ids that belong to the album are placed first in the given order, any
// other member keeps its relative order after them, and ids that are not members
// are ignored. Membership itself is still edited from the track form's album
// selector, exactly as before.
app.put('/api/admin/albums/:id/tracks', requireAdmin, async (req, res, next) => {
  try {
    const raw = Array.isArray(req.body?.trackIds) ? req.body.trackIds : null
    if (!raw) return res.status(400).json({ error: 'trackIds array required' })
    if (raw.length > 500) return res.status(400).json({ error: 'too many tracks' })

    const albumId = req.params.id
    const { data: current, error: readError } = await supabase
      .from('album_songs')
      .select('track_id, position')
      .eq('album_id', albumId)
    if (readError) return res.status(500).json({ error: readError.message })

    const members = (Array.isArray(current) ? current : []).map((r) => ({
      id: String(r.track_id),
      pos: Number(r.position) || 0,
    }))
    if (!members.length) {
      return res.status(400).json({ error: 'this album has no tracks to order yet' })
    }
    const isMember = new Set(members.map((m) => m.id))

    const ordered = []
    const placed = new Set()
    for (const value of raw) {
      const id = String(value ?? '').trim()
      if (!id || placed.has(id) || !isMember.has(id)) continue
      placed.add(id)
      ordered.push(id)
    }
    // Anything the caller did not mention stays in the album, after the ordered
    // ones, keeping its previous relative order.
    members
      .filter((m) => !placed.has(m.id))
      .sort((a, b) => a.pos - b.pos)
      .forEach((m) => ordered.push(m.id))

    const rows = ordered.map((trackId, position) => ({
      album_id: albumId,
      track_id: trackId,
      position,
    }))
    const { error } = await supabase
      .from('album_songs')
      .upsert(rows, { onConflict: 'album_id,track_id' })
    if (error) return res.status(500).json({ error: error.message })
    res.json({ id: albumId, trackIds: ordered })
  } catch (err) { next(err) }
})

// ----- "<Language> Songs" sequencing (owner's round-5 item 9) -----
//
// The language shelves are grouped by `tracks.language`, so their order was
// whatever the catalogue returned. These two routes let the admin sequence each
// language's tracks, mirroring the album-ordering pattern one screen above
// (`album_songs.position`) rather than inventing a second mechanism.
//
// Read: every language that HAS a saved order, as { language: [trackId, ...] } in
// position order. A language with no order is simply absent, which is what "no
// custom order" means.
app.get('/api/admin/language-orders', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('language_song_order')
      .select('language, track_id, position')
      .order('position', { ascending: true })
    if (error) {
      const message = String(error.message || '')
      // Migration 065 not applied yet: report it by name instead of a raw PostgREST
      // error, and let the panel keep working with no custom orders.
      if (error.code === '42P01' || error.code === 'PGRST205' || message.includes('does not exist') || message.includes('schema cache')) {
        return res.status(503).json({
          error: 'run server/migrations/065_language_song_order.sql in Supabase once',
        })
      }
      return res.status(500).json({ error: message })
    }
    const orders = {}
    for (const row of Array.isArray(data) ? data : []) {
      const language = String(row.language || '').trim()
      const trackId = String(row.track_id || '').trim()
      if (!language || !trackId) continue
      ;(orders[language] = orders[language] || []).push(trackId)
    }
    res.set('Cache-Control', 'no-store')
    res.json({ orders })
  } catch (err) { next(err) }
})

// Write ONE language's order. The position of each id IS the play order.
//
// Unlike albums, pruning here is harmless and intended: membership of a language
// comes from `tracks.language`, NOT from this table, so dropping a row only means
// "this track keeps the catalogue order" - it never removes the track from the
// language shelf.
app.put('/api/admin/language-orders/:language/tracks', requireAdmin, async (req, res, next) => {
  try {
    const language = String(req.params.language || '').trim()
    if (!language) return res.status(400).json({ error: 'language is required' })
    if (language.length > 60) return res.status(400).json({ error: 'language name is too long' })

    const raw = Array.isArray(req.body?.trackIds) ? req.body.trackIds : null
    if (!raw) return res.status(400).json({ error: 'trackIds array required' })
    if (raw.length > 500) return res.status(400).json({ error: 'too many tracks' })

    const trackIds = []
    const seen = new Set()
    for (const value of raw) {
      const id = String(value ?? '').trim()
      if (!id || seen.has(id)) continue
      seen.add(id)
      trackIds.push(id)
    }

    if (!trackIds.length) {
      // An empty list clears the custom order for this language.
      const { error } = await supabase
        .from('language_song_order')
        .delete()
        .eq('language', language)
      if (error) return res.status(500).json({ error: error.message })
      return res.json({ language, trackIds: [] })
    }

    const rows = trackIds.map((trackId, position) => ({
      language,
      track_id: trackId,
      position,
    }))
    const { error } = await supabase
      .from('language_song_order')
      .upsert(rows, { onConflict: 'language,track_id' })
    if (error) {
      // 23503 = foreign key violation: one of those ids is not a track.
      if (error.code === '23503') {
        return res.status(400).json({ error: 'one of those track ids no longer exists' })
      }
      const message = String(error.message || '')
      if (error.code === '42P01' || error.code === 'PGRST205' || message.includes('does not exist') || message.includes('schema cache')) {
        return res.status(503).json({
          error: 'run server/migrations/065_language_song_order.sql in Supabase once',
        })
      }
      return res.status(500).json({ error: message })
    }

    // Drop anything this list no longer mentions, so re-ordering repeatedly cannot
    // accumulate stale rows (they would be ignored anyway, but they would grow).
    const keep = new Set(trackIds)
    const { data: current, error: readError } = await supabase
      .from('language_song_order')
      .select('track_id')
      .eq('language', language)
    if (readError) return res.status(500).json({ error: readError.message })
    const stale = (Array.isArray(current) ? current : [])
      .map((r) => String(r.track_id))
      .filter((id) => !keep.has(id))
    if (stale.length) {
      const { error: deleteError } = await supabase
        .from('language_song_order')
        .delete()
        .eq('language', language)
        .in('track_id', stale)
      if (deleteError) return res.status(500).json({ error: deleteError.message })
    }

    res.json({ language, trackIds })
  } catch (err) { next(err) }
})

// Create an admin album (name + cover photo URL).
app.post('/api/admin/albums', requireAdmin, async (req, res, next) => {
  try {
    const { name, cover_url, featured_order, status } = req.body || {}
    if (typeof name !== 'string' || !name.trim()) return res.status(400).json({ error: 'name is required' })
    const cleanFeatured = featured_order == null ? null
      : (Number.isInteger(Number(featured_order)) && Number(featured_order) > 0 ? Math.floor(Number(featured_order)) : null)
    const albumColors = readCardColors(req.body || {})
    if (albumColors.error) return res.status(400).json({ error: albumColors.error })
    const { data, error } = await supabase
      .from('albums')
      .insert({
        name: name.trim(),
        cover_url: typeof cover_url === 'string' && cover_url.trim() ? cover_url.trim() : null,
        featured_order: cleanFeatured,
        status: status === 'paid' ? 'paid' : 'free',
        card_bg_color: albumColors.colors.card_bg_color ?? null,
        card_text_color: albumColors.colors.card_text_color ?? null,
      })
      .select()
      .single()
    if (error) return res.status(500).json({ error: error.message })
    res.status(201).json(data)
  } catch (err) { next(err) }
})

// Update an admin album (name + cover photo URL + status).
app.put('/api/admin/albums/:id', requireAdmin, async (req, res, next) => {
  try {
    const { name, cover_url, featured_order, status } = req.body || {}
    const updates = {}
    if (name !== undefined) {
      if (typeof name !== 'string' || !name.trim()) return res.status(400).json({ error: 'name must be a non-empty string' })
      updates.name = name.trim()
    }
    if (cover_url !== undefined) updates.cover_url = typeof cover_url === 'string' && cover_url.trim() ? cover_url.trim() : null
    if (featured_order !== undefined) {
      updates.featured_order = featured_order == null ? null
        : (Number.isInteger(Number(featured_order)) && Number(featured_order) > 0 ? Math.floor(Number(featured_order)) : null)
    }
    if (status !== undefined) updates.status = status === 'paid' ? 'paid' : 'free'
    // Optional per-album card colors (box background + text).
    const albumColorUpdates = readCardColors(req.body || {})
    if (albumColorUpdates.error) return res.status(400).json({ error: albumColorUpdates.error })
    Object.assign(updates, albumColorUpdates.colors)
    if (Object.keys(updates).length === 0) return res.status(400).json({ error: 'nothing to update' })
    const { data, error } = await supabase.from('albums').update(updates).eq('id', req.params.id).select().single()
    if (error) return res.status(500).json({ error: error.message })
    res.json(data)
  } catch (err) { next(err) }
})

// Delete an admin album. Tracks assigned to it keep their legacy `album` text
// (their album_id is set to null by the FK on delete set null).
app.delete('/api/admin/albums/:id', requireAdmin, async (req, res, next) => {
  try {
    const { error } = await supabase.from('albums').delete().eq('id', req.params.id)
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: true })
  } catch (err) { next(err) }
})

// ------------------------------------------------------------------
// Featured ordering (admin "Arrange Songs" / "Arrange Albums")
//
// Each endpoint receives the COMPLETE desired featured id list, in order:
//   POST /api/admin/featured/tracks   { ids: ["uuid", ...] }
//   POST /api/admin/featured/albums   { ids: ["uuid", ...] }
//
// Delegates to the atomic Postgres function reorder_featured_* which
// assigns featured_order = 1..n for the listed ids and clears
// featured_order for any previously-featured row not in the list.
// Empty ids => unfeature everything.
// ------------------------------------------------------------------
function parseFeaturedIds(raw) {
  if (!Array.isArray(raw)) return null
  const seen = new Set()
  const ids = []
  for (const v of raw) {
    if (typeof v !== 'string' || !v.trim()) return null
    const id = v.trim()
    if (!seen.has(id)) { seen.add(id); ids.push(id) }
  }
  if (ids.length > 2000) return null
  return ids
}

app.post('/api/admin/featured/tracks', requireAdmin, async (req, res, next) => {
  try {
    const ids = parseFeaturedIds(req.body?.ids)
    if (ids === null) return res.status(400).json({ error: 'ids must be an array of id strings (max 2000)' })
    const { data, error } = await supabase.rpc('reorder_featured_tracks', { p_ids: ids })
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: true })
  } catch (err) { next(err) }
})

app.post('/api/admin/featured/albums', requireAdmin, async (req, res, next) => {
  try {
    const ids = parseFeaturedIds(req.body?.ids)
    if (ids === null) return res.status(400).json({ error: 'ids must be an array of id strings (max 2000)' })
    const { data, error } = await supabase.rpc('reorder_featured_albums', { p_ids: ids })
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: true })
  } catch (err) { next(err) }
})


// ------------------------------------------------------------------
// Trending ordering (admin "Arrange Top Trending")
//
//   POST /api/admin/trending/tracks   { ids: ["uuid", ...] }
//
// Same contract as the featured endpoints: the COMPLETE desired pinned
// list, in order. Delegates to the atomic reorder_trending_tracks, which
// assigns trending_order = 1..n for the listed ids and clears it for any
// previously-pinned row that is not in the list. An empty list clears
// every pin, so Top Trending falls back to the play-count ranking.
//
// `trending_order` is a separate column from `featured_order` on purpose:
// pinning a song as trending must not move it in Newest Arrivals.
// ------------------------------------------------------------------
app.post('/api/admin/trending/tracks', requireAdmin, async (req, res, next) => {
  try {
    const ids = parseFeaturedIds(req.body?.ids)
    if (ids === null) return res.status(400).json({ error: 'ids must be an array of id strings (max 2000)' })
    const { data, error } = await supabase.rpc('reorder_trending_tracks', { p_ids: ids })
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: true })
  } catch (err) { next(err) }
})


// Upload file (audio -> Cloudflare R2 when configured, else Supabase Storage;
// images -> Cloudflare R2 (immutable, far-future cache) when configured, else
// Supabase Storage thumbnails bucket).
app.post('/api/admin/upload', requireAdmin, upload.single('file'), async (req, res, next) => {
  try {
    if (!req.file) return res.status(400).json({ error: 'No file uploaded' })
    const ext = req.file.originalname.split('.').pop().toLowerCase()
    const isImage = ['png', 'jpg', 'jpeg', 'webp'].includes(ext)
    const isAudio = ext === 'opus'
    // MP3 is the ringtone format: Android's RingtoneManager does not accept
    // .opus, and the app cuts custom ringtones by walking MPEG frames. TWO kinds
    // are MP3 - the short ready-made clip (`ringtone`) and the full-length source
    // the app takes 25-30 s windows from (`ringtone_source`, migration 066).
    // The source kind was missing here, so ANY full-length source was refused
    // with "Allowed: .opus for audio, .mp3 for ringtones..." whatever its size.
    const isMp3Ringtone = ext === 'mp3' && Boolean(
      req.body && (req.body.kind === 'ringtone' || req.body.kind === 'ringtone_source')
    )
    if (!isImage && !isAudio && !isMp3Ringtone) {
      return res.status(400).json({
        error: 'Allowed: .opus for audio, .mp3 for ringtones and ringtone sources, '
          + '.png/.jpg/.jpeg/.webp for thumbnails',
      })
    }

    // Track thumbnails are STRICTLY WebP (enforced server-side so the rule
    // cannot be bypassed by hitting the API directly). Album covers are
    // unaffected (they omit the kind flag).
    if (req.body && req.body.kind === 'track_thumb' && ext !== 'webp') {
      return res.status(400).json({ error: 'Track thumbnail must be a WebP file' })
    }

    // Featured Playlist chip icons: STRICTLY WebP as well. No aspect ratio is
    // enforced on purpose — the app draws the icon inside a circle with
    // BoxFit.cover, so a slightly non-square export is cropped to its centre
    // rather than distorted, and rejecting it would be friction with no benefit.
    // A square export is still what the admin panel asks for.
    if (req.body && req.body.kind === 'chip_icon' && ext !== 'webp') {
      return res.status(400).json({ error: 'Chip icon must be a WebP file' })
    }

    // Specials carousel banners are STRICTLY WebP AND strictly landscape at
    // 8:3 (2.667:1). Enforced here from the file header so the rule holds even
    // when the API is called directly, not just through the admin panel.
    if (req.body && req.body.kind === 'special_banner') {
      if (ext !== 'webp') {
        return res.status(400).json({ error: 'Special banner must be a WebP file' })
      }
      const size = readWebpSize(req.file.buffer)
      if (!size) {
        return res.status(400).json({ error: 'Could not read that WebP image (is the file complete?)' })
      }
      if (!matchesAspectRatio(size, SPECIAL_BANNER_RATIO)) {
        return res.status(400).json({
          error: `Special banner must be landscape ${SPECIAL_BANNER_LABEL} `
            + `(got ${size.width}x${size.height}). `
            + `Recommended ${SPECIAL_BANNER_WIDTH}x${SPECIAL_BANNER_HEIGHT}.`,
        })
      }
    }

    // The deity / featured-playlist DETAIL banner (migration 030). Strictly
    // WebP and strictly 2:1, because the detail hero renders at 2:1 and would
    // crop an 8:3 strip badly. Enforced from the file header so the rule holds
    // even when the API is called directly rather than through the admin panel.
    if (req.body && req.body.kind === 'deity_banner') {
      if (ext !== 'webp') {
        return res.status(400).json({ error: 'Deity banner must be a WebP file' })
      }
      const size = readWebpSize(req.file.buffer)
      if (!size) {
        return res.status(400).json({ error: 'Could not read that WebP image (is the file complete?)' })
      }
      if (!matchesAspectRatio(size, DEITY_BANNER_RATIO)) {
        return res.status(400).json({
          error: `Deity banner must be landscape ${DEITY_BANNER_LABEL} `
            + `(got ${size.width}x${size.height}). `
            + `Recommended ${DEITY_BANNER_WIDTH}x${DEITY_BANNER_HEIGHT}.`,
        })
      }
    }

    // The home wallpaper is a landscape band across the top of the home screen
    // (see lib/modules/home/sections/home_wallpaper.dart): STRICTLY WebP and
    // STRICTLY landscape, so it reads as a banner instead of a squashed
    // full-screen photo. The ratio is enforced from the file header so the rule
    // holds even when the API is called directly rather than through the admin
    // panel.
    if (req.body && req.body.kind === 'home_wallpaper') {
      if (ext !== 'webp') {
        return res.status(400).json({ error: 'Wallpaper must be a WebP file' })
      }
      const size = readWebpSize(req.file.buffer)
      if (!size) {
        return res.status(400).json({ error: 'Could not read that WebP image (is the file complete?)' })
      }
      if (!matchesAspectRatioRange(size, WALLPAPER_MIN_RATIO, WALLPAPER_MAX_RATIO)) {
        return res.status(400).json({
          error: `Wallpaper must be ${WALLPAPER_LABEL} `
            + `(got ${size.width}x${size.height}). `
            + `Recommended ${WALLPAPER_WIDTH}x${WALLPAPER_HEIGHT}.`,
        })
      }
    }

    // The website home hero banner (admin-uploaded art behind the "Become a
    // Member" copy). STRICTLY WebP, and STRICTLY wide landscape: the hero is a band
    // on desktop and a tall crop on a phone, so anything squarer than 2:1 loses its
    // subject to object-cover. Read from the file header, so a direct API call
    // cannot bypass what the admin panel asks for.
    if (req.body && req.body.kind === 'home_banner') {
      if (ext !== 'webp') {
        return res.status(400).json({ error: 'Home banner must be a WebP file' })
      }
      const size = readWebpSize(req.file.buffer)
      if (!size) {
        return res.status(400).json({ error: 'Could not read that WebP image (is the file complete?)' })
      }
      if (!matchesAspectRatioRange(size, 2.0, 6.0)) {
        return res.status(400).json({
          error: `Home banner must be wide landscape, between 2:1 and 6:1 `
            + `(got ${size.width}x${size.height}). Recommended 2400x800.`,
        })
      }
    }

    // Per-track phone wallpaper (migration 060). STRICTLY WebP, STRICTLY portrait
    // inside 9:21..9:16, at least 1080px wide - all read from the file header, so a
    // direct API call cannot bypass what the admin panel asks for.
    if (req.body && req.body.kind === 'track_wallpaper') {
      if (ext !== 'webp') {
        return res.status(400).json({ error: 'Wallpaper must be a WebP file' })
      }
      const size = readWebpSize(req.file.buffer)
      if (!size) {
        return res.status(400).json({ error: 'Could not read that WebP image (is the file complete?)' })
      }
      if (!matchesAspectRatioRange(size, TRACK_WALLPAPER_MIN_RATIO, TRACK_WALLPAPER_MAX_RATIO)) {
        return res.status(400).json({
          error: `Wallpaper must be ${TRACK_WALLPAPER_LABEL} `
            + `(got ${size.width}x${size.height}). `
            + `Recommended ${TRACK_WALLPAPER_WIDTH}x${TRACK_WALLPAPER_HEIGHT}.`,
        })
      }
      if (size.width < TRACK_WALLPAPER_MIN_WIDTH || size.width > TRACK_WALLPAPER_MAX_WIDTH) {
        return res.status(400).json({
          error: `Wallpaper width must be between ${TRACK_WALLPAPER_MIN_WIDTH} and `
            + `${TRACK_WALLPAPER_MAX_WIDTH}px (got ${size.width}px). `
            + `Recommended ${TRACK_WALLPAPER_WIDTH}x${TRACK_WALLPAPER_HEIGHT}.`,
        })
      }
    }

    const fileName = `${Date.now()}-${req.file.originalname}`
    const contentType = isImage
      ? (ext === 'png' ? 'image/png' : ext === 'webp' ? 'image/webp' : 'image/jpeg')
      : (isMp3Ringtone ? 'audio/mpeg' : 'audio/ogg')

    if (isAudio || isMp3Ringtone) {
      // Audio (originals and ringtone clips) MUST go to Cloudflare R2. Storing
      // audio in Supabase Storage is what exhausted the Storage CDN egress
      // quota, so we refuse rather than silently falling back to it.
      if (!r2Enabled) {
        return res.status(503).json({
          error: 'Audio storage (R2) is not configured — refusing to store audio in Supabase Storage',
        })
      }
      const key = await uploadAudioToR2(fileName, req.file.buffer, contentType)
      return res.json({ storage_path: key })
    }

    // Only images reach this point; audio is handled above and always uses R2.
    // Images go to Cloudflare R2 with a far-future immutable cache when R2 is
    // configured (fastest browser/CDN loading + zero Supabase Storage egress
    // for images); otherwise we fall back to the Supabase thumbnails bucket so
    // nothing breaks while R2 is unavailable.
    const imageKey = `images/${fileName}`
    if (r2Enabled) {
      await uploadImageToR2(imageKey, req.file.buffer, contentType)
      // Ask for the 512 rendition the app's cards request, so a freshly uploaded
      // cover is not missing from every small surface until the next sweep.
      queueCoverVariant(fileName)
      // `storage_path` is the KEY, and it is additive: the cover flow keeps reading
      // `thumbnail_url`, while the wallpaper flow needs the key because its table
      // stores the key and the app builds the URL from the R2 base itself (the same
      // convention as audio and ringtone paths). `width`/`height` are reported for
      // the wallpaper kind so the admin never has to type them.
      const payload = { thumbnail_url: r2PublicUrl(imageKey), storage_path: imageKey }
      if (req.body && req.body.kind === 'track_wallpaper') {
        const size = readWebpSize(req.file.buffer)
        if (size) { payload.width = size.width; payload.height = size.height }
      }
      return res.json(payload)
    }
    const bucket = 'thumbnails'
    const { data, error } = await supabase.storage.from(bucket).upload(fileName, req.file.buffer, {
      contentType,
      upsert: false,
      cacheControl: '31536000',
    })
    if (error) return res.status(500).json({ error: error.message })
    const { data: { publicUrl } } = supabase.storage.from(bucket).getPublicUrl(fileName)
    queueCoverVariant(fileName)
    const payload = { thumbnail_url: publicUrl, storage_path: fileName }
    if (req.body && req.body.kind === 'track_wallpaper') {
      const size = readWebpSize(req.file.buffer)
      if (size) { payload.width = size.width; payload.height = size.height }
    }
    res.json(payload)
  } catch (err) { next(err) }
})

// ------------------------------------------------------------------
// Large audio uploads: slices + join
// ------------------------------------------------------------------
// The browser cuts a file that is too big for one request into slices, each slice
// becomes a temporary R2 object, and one small JSON request joins them byte for
// byte. The limits, the key format and the validation live in upload_limits.mjs
// (which also carries the official sources for WHY the single-request and
// multipart paths cannot solve this), so they are unit-tested without booting a
// server, a database or R2.
const uploadPart = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: UPLOAD_PART_MAX_BYTES },
})

/** Whole R2 object as a Buffer. SDK v3 exposes transformToByteArray(); the stream
 *  form is kept as a fallback so this cannot break on a different SDK build. */
async function readR2ObjectBuffer(key) {
  const obj = await r2.send(new GetObjectCommand({ Bucket: R2_BUCKET, Key: key }))
  const body = obj && obj.Body
  if (!body) throw new Error(`R2 returned no body for ${key}`)
  if (typeof body.transformToByteArray === 'function') {
    return Buffer.from(await body.transformToByteArray())
  }
  const chunks = []
  for await (const chunk of body) chunks.push(Buffer.from(chunk))
  return Buffer.concat(chunks)
}

// One slice. Stored under a temporary key; the slice's own filename carries no
// meaning (the FINAL filename is validated when the parts are joined), so the
// only thing checked here is that this admin is sending bytes at all.
app.post(
  '/api/admin/upload-part',
  requireAdmin,
  uploadPart.single('file'),
  async (req, res, next) => {
    try {
      if (!r2Enabled) {
        return res.status(503).json({ error: 'Audio storage (R2) is not configured' })
      }
      if (!req.file || !req.file.buffer || !req.file.buffer.length) {
        return res.status(400).json({ error: 'No bytes in this slice' })
      }
      const token = String((req.body && req.body.token) || '').trim().toLowerCase()
      if (!/^[a-z0-9]{8,64}$/.test(token)) {
        return res.status(400).json({ error: 'invalid upload token' })
      }
      const index = Number((req.body && req.body.index) || 0)
      if (!Number.isInteger(index) || index < 0 || index >= UPLOAD_MAX_PARTS) {
        return res.status(400).json({ error: `slice index must be 0..${UPLOAD_MAX_PARTS - 1}` })
      }
      const key = uploadPartKey(token, index)
      await r2.send(new PutObjectCommand({
        Bucket: R2_BUCKET,
        Key: key,
        Body: req.file.buffer,
        ContentType: 'application/octet-stream',
      }))
      res.json({ key, bytes: req.file.buffer.length })
    } catch (err) { next(err) }
  },
)

// Join the slices into the object the catalogue will point at.
app.post('/api/admin/upload-compose', requireAdmin, async (req, res, next) => {
  let tempKeys = []
  try {
    if (!r2Enabled) {
      return res.status(503).json({
        error: 'Audio storage (R2) is not configured — refusing to store audio in Supabase Storage',
      })
    }
    const body = req.body || {}
    const validated = validatePartKeys(body.parts)
    if (validated.error) return res.status(400).json({ error: validated.error })
    const { token, keys } = validated
    tempKeys = keys

    const finalName = sanitizeUploadFilename(body.filename)
    const contentType = audioUploadType(finalName, body.kind)
    if (!contentType) {
      return res.status(400).json({
        error: 'Allowed: .opus for audio, .mp3 for ringtones and ringtone sources',
      })
    }

    // Read the slices in SLICE order so the joined bytes are the original file,
    // byte for byte.
    const buffers = []
    let totalBytes = 0
    for (const key of keys) {
      const buffer = await readR2ObjectBuffer(key)
      totalBytes += buffer.length
      if (totalBytes > UPLOAD_MAX_TOTAL_BYTES) {
        return res.status(413).json({
          error: `The joined file would exceed ${Math.round(UPLOAD_MAX_TOTAL_BYTES / 1048576)} MB. `
            + 'Upload it at the Render admin panel (music-streaming-app-server.onrender.com/admin).',
        })
      }
      buffers.push(buffer)
    }
    if (totalBytes === 0) {
      return res.status(400).json({ error: 'The joined file is empty' })
    }

    const key = await uploadAudioToR2(
      `${Date.now()}-${finalName}`,
      Buffer.concat(buffers),
      contentType,
    )
    res.json({ storage_path: key, bytes: totalBytes, upload_token: token })
  } catch (err) {
    next(err)
  } finally {
    // The temporary slices are dead the moment the join finishes (or fails).
    // Best effort and never blocking: a leftover slice wastes a few bytes, it
    // must not fail an upload that already succeeded.
    for (const key of tempKeys) {
      try {
        await r2.send(new DeleteObjectCommand({ Bucket: R2_BUCKET, Key: key }))
      } catch (_) { /* ignore */ }
    }
  }
})

// ----- Affiliate & Coupon Admin -----
//
// Affiliate marketing rules (enforced server-side):
//  - Coupons are attribution-only codes issued to external marketers.
//  - Affiliate commission applies ONLY to the yearly plan (soulful_yearly)
//    and is a FLAT ₹100 per successful yearly sale (see migration 007).
//  - Commission is credited exclusively from verified Superwall webhooks.

// List affiliates (with their coupon count)
app.get('/api/admin/affiliates', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('affiliates')
      .select('*, coupons:coupons(id)')
      .order('created_at', { ascending: false })
    if (error) return res.status(500).json({ error: error.message })
    res.json(data || [])
  } catch (err) { next(err) }
})

// Create an affiliate (external marketer) with an admin-decided commission
// amount per yearly sale and a QR referrer code.
app.post('/api/admin/affiliates', requireAdmin, async (req, res, next) => {
  try {
    const { name, contact_email, commission_amount, referrer_code } = req.body || {}
    if (!name || !name.trim()) return res.status(400).json({ error: 'name required' })
    const amount =
      commission_amount != null && Number(commission_amount) >= 0
        ? Number(commission_amount)
        : 0
    // Referrer code: admin-supplied (upper-cased) or auto-generated.
    let code = null
    if (referrer_code && String(referrer_code).trim()) {
      const clean = String(referrer_code).trim().toUpperCase()
      if (!/^[A-Z0-9][A-Z0-9-]{2,31}$/.test(clean)) {
        return res.status(400).json({ error: 'referrer code must be 3-32 letters, numbers or hyphens' })
      }
      code = clean
    } else {
      code = `AFF-${crypto.randomBytes(4).toString('hex').toUpperCase()}`
    }
    const { data, error } = await supabase
      .from('affiliates')
      .insert({
        name: name.trim(),
        contact_email: contact_email || null,
        commission_amount: amount,
        referrer_code: code,
      })
      .select()
      .single()
    if (error) {
      if (error.code === '23505') {
        return res.status(409).json({ error: 'that referrer code is already in use' })
      }
      return res.status(500).json({ error: error.message })
    }
    res.status(201).json(data)
  } catch (err) { next(err) }
})

// Update an affiliate (name, contact, commission amount, referrer code)
app.put('/api/admin/affiliates/:id', requireAdmin, async (req, res, next) => {
  try {
    const { name, contact_email, commission_amount, referrer_code } = req.body || {}
    const updates = {}
    if (name !== undefined) updates.name = String(name).trim()
    if (contact_email !== undefined) updates.contact_email = contact_email || null
    if (commission_amount !== undefined && Number(commission_amount) >= 0) {
      updates.commission_amount = Number(commission_amount)
    }
    if (referrer_code !== undefined) {
      const clean = String(referrer_code).trim().toUpperCase()
      if (!/^[A-Z0-9][A-Z0-9-]{2,31}$/.test(clean)) {
        return res.status(400).json({ error: 'referrer code must be 3-32 letters, numbers or hyphens' })
      }
      updates.referrer_code = clean
    }
    if (Object.keys(updates).length === 0) {
      return res.status(400).json({ error: 'nothing to update' })
    }
    const { data, error } = await supabase
      .from('affiliates')
      .update(updates)
      .eq('id', req.params.id)
      .select()
      .single()
    if (error) {
      if (error.code === '23505') {
        return res.status(409).json({ error: 'that referrer code is already in use' })
      }
      return res.status(500).json({ error: error.message })
    }
    res.json(data)
  } catch (err) { next(err) }
})

// Generate (or return) the QR code image for an affiliate's install deep
// link. The QR encodes the Google Play Store listing URL with an
// install-referrer carrying the affiliate's referrer code:
//   https://play.google.com/store/apps/details?id=com.soulfulbhakti.app&referrer=utm_source=<referrer_code>
// Scanned by a customer -> opens Play Store -> installs -> on first launch
// the app reads the referrer (Install Referrer API) to attribute the user.
// Returns a PNG image (application/png). Requires an admin session.
app.get('/api/admin/affiliates/:id/qr.png', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('affiliates')
      .select('id, name, referrer_code')
      .eq('id', req.params.id)
      .maybeSingle()
    if (error) return res.status(500).json({ error: error.message })
    if (!data || !data.referrer_code) {
      return res.status(404).json({ error: 'affiliate has no referrer code' })
    }
    const installUrl =
      'https://play.google.com/store/apps/details?id=com.soulfulbhakti.app' +
      '&referrer=utm_source=' + encodeURIComponent(data.referrer_code)
    const png = await QRCode.toBuffer(installUrl, {
      width: 320,
      margin: 1,
      errorCorrectionLevel: 'M',
    })
    res.set('Content-Type', 'image/png')
    res.set('Cache-Control', 'no-store')
    res.send(png)
  } catch (err) { next(err) }
})

// Delete an affiliate (cascades to coupons + attributions; commission rows
// are preserved for the ledger).
app.delete('/api/admin/affiliates/:id', requireAdmin, async (req, res, next) => {
  try {
    const { error } = await supabase
      .from('affiliates')
      .delete()
      .eq('id', req.params.id)
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: true })
  } catch (err) { next(err) }
})

// List coupons (with affiliate name)
app.get('/api/admin/coupons', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('coupons')
      .select('*, affiliate:affiliates(name)')
      .order('created_at', { ascending: false })
    if (error) return res.status(500).json({ error: error.message })
    res.json(data || [])
  } catch (err) { next(err) }
})

// Create a coupon code assigned to an affiliate marketer.
// Body: { code, affiliate_id, max_redemptions?, expires_at? }
app.post('/api/admin/coupons', requireAdmin, async (req, res, next) => {
  try {
    const { code, affiliate_id, max_redemptions, expires_at } = req.body || {}
    if (typeof code !== 'string' || !code.trim()) return res.status(400).json({ error: 'code required' })
    if (typeof affiliate_id !== 'string' || !affiliate_id.trim()) return res.status(400).json({ error: 'affiliate_id required' })
    const normalized = code.trim().toUpperCase()
    if (!/^[A-Z0-9][A-Z0-9-]*$/.test(normalized)) {
      return res.status(400).json({ error: 'code must be letters, numbers or hyphens' })
    }
    let cleanMax = null
    if (max_redemptions !== undefined && max_redemptions !== null && max_redemptions !== '') {
      const n = Number(max_redemptions)
      if (!Number.isInteger(n) || n <= 0) return res.status(400).json({ error: 'max_redemptions must be a positive integer' })
      cleanMax = n
    }
    const { data, error } = await supabase
      .from('coupons')
      .insert({
        code: normalized,
        affiliate_id,
        max_redemptions: cleanMax,
        expires_at: expires_at || null,
      })
      .select('*, affiliate:affiliates(name)')
      .single()
    if (error) return res.status(500).json({ error: error.message })
    res.status(201).json(data)
  } catch (err) { next(err) }
})

// Pause/resume a coupon (status: active|paused)
app.put('/api/admin/coupons/:id', requireAdmin, async (req, res, next) => {
  try {
    const { status } = req.body || {}
    if (status !== 'active' && status !== 'paused') {
      return res.status(400).json({ error: "status must be 'active' or 'paused'" })
    }
    const { data, error } = await supabase
      .from('coupons')
      .update({ status })
      .eq('id', req.params.id)
      .select()
      .single()
    if (error) return res.status(500).json({ error: error.message })
    res.json(data)
  } catch (err) { next(err) }
})

// List affiliate commissions (earnings ledger)
// ----- Brand-owned channel links (migration 052) -----
//
// Three invite links, one per traffic source. They are NOT affiliate links: the
// code they carry belongs to a `channel_*` identity that can never be an active
// subscriber, so the referral credit rule refuses to pay ₹51 on them by
// construction. What they give instead is measurement: clicks (recorded here),
// plus sign-ups and paying accounts (joined in admin_channel_summary).
//
// The Android app reads the code from `utm_source` (ReferrerBridge
// .parseUtmSource) and tolerates the extra utm_medium / utm_campaign params, so
// the channel tags travel with the install without any app change.
const PLAY_PACKAGE = 'com.soulfulbhakti.app'

const CHANNEL_LINKS = {
  fb: { channel: 'facebook', code: 'SBFBORG' },
  ig: { channel: 'instagram', code: 'SBIGORG' },
  yt: { channel: 'youtube', code: 'SBYTORG' },
  wa: { channel: 'whatsapp', code: 'SBWAORG' },
  pin: { channel: 'pinterest', code: 'SBPINORG' },
  li: { channel: 'linkedin', code: 'SBLINORG' },
  tk: { channel: 'tiktok', code: 'SBTIKORG' },
  em: { channel: 'email', code: 'SBEMAILORG' },
  rc: { channel: 'rc', code: 'SBRCORG' },
  th: { channel: 'threads', code: 'SBTHRORG' },
}

/** channel name -> the slug used in the published short link. */
const CHANNEL_SLUGS = {
  facebook: 'fb',
  instagram: 'ig',
  youtube: 'yt',
  whatsapp: 'wa',
  pinterest: 'pin',
  linkedin: 'li',
  tiktok: 'tk',
  email: 'em',
  rc: 'rc',
  threads: 'th',
}

function channelSlug(channel) {
  return CHANNEL_SLUGS[channel] || String(channel || '')
}

/** The Play Store URL whose install-referrer carries the code + utm tags. */
function playLinkWithReferrer(code, medium, campaign) {
  const referrer = `utm_source=${code}&utm_medium=${medium}&utm_campaign=${campaign}`
  return `https://play.google.com/store/apps/details?id=${PLAY_PACKAGE}&referrer=${encodeURIComponent(referrer)}`
}

/** The Play Store URL whose install-referrer carries the channel code + tags. */
function channelPlayLink(channel, code) {
  return playLinkWithReferrer(code, 'social', channel)
}

/**
 * Public short link for ONE subscriber's invite: /r/<CODE>.
 *
 * The published form is https://soulfulbhakti.com/i/<CODE> (web app route that
 * forwards here). Only a code that exists in referral_codes is forwarded, so
 * this can never act as an open redirect; the click is recorded best-effort and
 * the redirect carries the code in `utm_source` exactly as the app expects.
 */
app.get('/r/:code', async (req, res) => {
  const code = String(req.params.code || '').trim().toUpperCase()
  if (!/^[A-Z0-9]{4,32}$/.test(code)) {
    return res.status(404).type('text/plain').send('Unknown link')
  }
  try {
    const { data, error } = await supabase
      .from('referral_codes')
      .select('code')
      .eq('code', code)
      .maybeSingle()
    if (error) {
      console.warn('[invite] code lookup failed:', error.message)
      return res.status(503).type('text/plain').send('Link temporarily unavailable')
    }
    if (!data) return res.status(404).type('text/plain').send('Unknown link')

    // Best-effort click log: a failure here must never block the devotee.
    try {
      const { error: clickError } = await supabase
        .from('referral_invite_clicks')
        .insert({ code, source_path: `/i/${code}` })
      if (clickError) console.warn('[invite] click not recorded:', clickError.message)
    } catch (clickErr) {
      console.warn('[invite] click not recorded:', clickErr.message)
    }

    res.set('Cache-Control', 'no-store')
    return res.redirect(302, playLinkWithReferrer(code, 'referral', 'affiliate'))
  } catch (err) {
    console.warn('[invite] failed:', err.message)
    return res.status(503).type('text/plain').send('Link temporarily unavailable')
  }
})

// ---------------------------------------------------------------------------
// Human-or-machine for short-link hits
//
// The rules live in libs/click_filter.mjs so they can be exercised without a
// database (test/channel-click-filter.test.mjs). They exist because every fetch
// of /go/<slug> used to be stored as a "click": link previews and scrapers
// inflated the dashboard to 1,121 clicks against one real sign-up, with a flat
// 24-hour spread and twin bursts at exactly 03:00 on consecutive days.
//
// NOTHING in that filter can block the redirect below. The handler always sends
// the visitor on and only asks whether to record; a false negative would
// silently stop counting people, an exception would break every short link.
// ---------------------------------------------------------------------------

/** Public short link: counts the click, then sends the visitor to the store. */
app.get('/go/:slug', async (req, res) => {
  const cfg = CHANNEL_LINKS[String(req.params.slug || '').toLowerCase()]
  if (!cfg) return res.status(404).type('text/plain').send('Unknown link')
  // Best-effort click log. A logging failure, or a request that is not a person,
  // must never block the visitor: the redirect below always runs.
  try {
    if (shouldCountClick(req, cfg.channel)) {
      const { error } = await supabase.from('referral_channel_clicks').insert({
        channel: cfg.channel,
        code: cfg.code,
        source_path: `/go/${String(req.params.slug || '').toLowerCase()}`,
      })
      if (error) console.warn('[channels] click not recorded:', error.message)
    }
  } catch (err) {
    console.warn('[channels] click not recorded:', err.message)
  }
  res.set('Cache-Control', 'no-store')
  return res.redirect(302, channelPlayLink(cfg.channel, cfg.code))
})

/** Admin: per-channel clicks, sign-ups, paying accounts, Play revenue + links. */
app.get('/api/admin/channels', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase.rpc('admin_channel_summary')
    if (error) return res.status(500).json({ error: error.message })
    // The published short link must live on the PUBLIC domain, never on `admin.`
    // (a devotee should never see an infrastructure hostname). The web app owns
    // /go/<slug> there and forwards to this server's /go/<slug>, which records
    // the click and answers with the store redirect.
    const base = String(process.env.CHANNEL_LINK_BASE || 'https://soulfulbhakti.com').replace(/\/+$/, '')
    const channels = (data || []).map((row) => ({
      ...row,
      short_link: `${base}/go/${channelSlug(row.channel)}`,
      play_link: channelPlayLink(row.channel, row.code),
    }))
    res.set('Cache-Control', 'no-store')
    res.json({ channels })
  } catch (err) { next(err) }
})

// ----- Affiliate / referral administration (migration 047) -----
//
// The customer-facing /account card answers "what did I earn". These endpoints
// answer the business questions: which affiliate brought which paying customer,
// with which store order id, on which rail, and is the ₹51 credited.
//
// Emails are not stored by Clerk-side tables, so `user_directory` holds them
// (written from Superwall's subscriber attributes). `sync-directory` fills the
// gaps from Superwall's official API on demand, in bounded batches.

/** Upserts one email/name pair into the admin directory. Never throws. */
async function upsertUserDirectory(userId, { email, name, source }) {
  const id = String(userId || '')
  if (!id.startsWith('user_')) return
  if (!email && !name) return
  try {
    const { error } = await supabase.from('user_directory').upsert(
      {
        user_id: id,
        email: email ? String(email).trim().toLowerCase().slice(0, 320) : null,
        name: name ? String(name).trim().slice(0, 200) : null,
        source: String(source || 'superwall-webhook'),
        updated_at: new Date().toISOString(),
      },
      { onConflict: 'user_id' },
    )
    if (error) console.warn('[directory] upsert failed:', error.message)
  } catch (err) {
    console.warn('[directory] upsert failed:', err.message)
  }
}

/** Records one store purchase by a referred user (admin audit trail). */
async function recordReferralPurchase({ userId, orderId, productId, rail, amount, occurredAt, status, sourceEventId }) {
  const id = String(userId || '')
  if (!id.startsWith('user_')) return
  if (!orderId || !productId) return
  try {
    const { error } = await supabase.from('referral_purchases').upsert(
      {
        source_event_id: String(sourceEventId || `order:${orderId}`).slice(0, 200),
        referred_user_id: id,
        order_id: String(orderId).slice(0, 120),
        product_id: String(productId).slice(0, 120),
        rail: rail === 'web' ? 'web' : rail === 'play' ? 'play' : 'other',
        amount: Number.isFinite(Number(amount)) ? Number(amount) : null,
        status: String(status || 'processed').slice(0, 40),
        occurred_at: occurredAt || new Date().toISOString(),
      },
      { onConflict: 'source_event_id' },
    )
    if (error) console.warn('[referral] purchase link failed:', error.message)
  } catch (err) {
    console.warn('[referral] purchase link failed:', err.message)
  }
}

/**
 * Fills `user_directory` from Superwall for users that appear in the referral
 * tables but have no email yet. Bounded so one click cannot hammer the API.
 */
async function syncReferralDirectory({ limit = 25 } = {}) {
  const { data: missing, error } = await supabase
    .from('user_directory')
    .select('user_id')
    .limit(1)
  // The directory read only tells us it exists; the real missing set comes from
  // the referral tables below, so a failed probe is not fatal.
  if (error) console.warn('[directory] probe failed:', error.message)

  const wanted = new Set()
  const { data: attributions } = await supabase
    .from('referral_attributions')
    .select('referrer_user_id, referred_user_id')
    .limit(1000)
  for (const row of attributions || []) {
    if (row?.referrer_user_id) wanted.add(row.referrer_user_id)
    if (row?.referred_user_id) wanted.add(row.referred_user_id)
  }
  const { data: commissions } = await supabase
    .from('commissions')
    .select('referrer_user_id, referred_user_id')
    .limit(1000)
  for (const row of commissions || []) {
    if (row?.referrer_user_id) wanted.add(row.referrer_user_id)
    if (row?.referred_user_id) wanted.add(row.referred_user_id)
  }
  // Subscribers who were never referred also need a face in the admin lists
  // (the Subscriptions view shows the email next to the Clerk id).
  for (const table of ['play_subscriptions', 'razorpay_subscriptions']) {
    const { data: subs } = await supabase.from(table).select('user_id').limit(2000)
    for (const row of subs || []) {
      if (row?.user_id) wanted.add(row.user_id)
    }
  }

  const { data: known } = await supabase
    .from('user_directory')
    .select('user_id')
    .limit(2000)
  const have = new Set((known || []).map((r) => r.user_id))
  const todo = [...wanted].filter((id) => id && id.startsWith('user_') && !have.has(id))

  if (!superwallSyncConfigured()) {
    return { updated: 0, remaining: todo.length, reason: 'superwall sync not configured' }
  }
  let updated = 0
  for (const userId of todo.slice(0, Math.min(Math.max(limit, 1), 50))) {
    try {
      const found = await lookupUserEmail(userId)
      if (found?.email || found?.name) {
        await upsertUserDirectory(userId, {
          email: found.email || null,
          name: found.name || null,
          source: 'lookup',
        })
        updated++
      }
    } catch (_) {
      /* bounded best-effort: one user must not stop the batch */
    }
  }
  return { updated, remaining: Math.max(todo.length - updated, 0) }
}

/**
 * The email a user signed up with, from Clerk - the identity provider that
 * actually owns it.
 *
 * Superwall only knows people who used the Android app, so a WEB (Razorpay)
 * subscriber has no Superwall record and no attributes to read: their email
 * exists only in Clerk. Bounded and fully guarded: any failure returns null so
 * one lookup can never stop the batch.
 */
async function lookupClerkEmail(userId) {
  if (!clerkClient || !String(userId || '').startsWith('user_')) return null
  try {
    const user = await clerkClient.users.getUser(String(userId))
    const primaryId = user?.primaryEmailAddressId
    const emails = Array.isArray(user?.emailAddresses) ? user.emailAddresses : []
    const chosen = emails.find((e) => e?.id === primaryId) || emails[0]
    const email = chosen?.emailAddress
    if (!email) return null
    return {
      email: String(email),
      name: [user?.firstName, user?.lastName].filter(Boolean).join(' ') || user?.username || null,
    }
  } catch (err) {
    // Unknown user, revoked key, network: none of these should break a batch.
    return null
  }
}

/**
 * Batch version of lookupClerkEmail for a list of Clerk user ids.
 *
 * Used by the Subscriptions by store list: its SQL view only joins our own
 * user_directory, so a subscriber with no directory row had no email and the
 * row fell back to the Clerk id - printed twice, once as the name line and again
 * underneath. Clerk's getUserList accepts a `userId` filter (verified in the
 * installed @clerk/backend 1.27 type definitions), so up to 100 users are
 * resolved per call. Never throws: a failed batch falls back to single lookups,
 * and a lookup that still fails simply leaves the id as the label.
 */
async function lookupClerkEmails(userIds) {
  const result = new Map()
  if (!clerkClient) return result
  const ids = [...new Set((userIds || []).filter((id) => typeof id === 'string' && id.startsWith('user_')))]
  const pick = (user) => {
    const primaryId = user?.primaryEmailAddressId
    const emails = Array.isArray(user?.emailAddresses) ? user.emailAddresses : []
    const chosen = emails.find((e) => e?.id === primaryId) || emails[0]
    const email = chosen?.emailAddress
    if (!email) return null
    return {
      email: String(email),
      name: [user?.firstName, user?.lastName].filter(Boolean).join(' ') || user?.username || null,
    }
  }
  for (let i = 0; i < ids.length; i += 100) {
    const chunk = ids.slice(i, i + 100)
    try {
      const raw = await clerkClient.users.getUserList({ userId: chunk, limit: 100 })
      const users = Array.isArray(raw) ? raw : raw?.data || []
      for (const user of users) {
        const hit = pick(user)
        if (hit && user?.id) result.set(user.id, hit)
      }
    } catch (err) {
      for (const id of chunk) {
        const hit = await lookupClerkEmail(id)
        if (hit) result.set(id, hit)
      }
    }
  }
  return result
}

/**
 * Resolves one user's email, trying every source that can legitimately answer:
 * Superwall attributes (app users), the Superwall users query, then Clerk (the
 * authoritative source, and the only one for web-only subscribers).
 */
async function lookupUserEmail(userId) {
  const fromSuperwall = await lookupSuperwallEmail(userId)
  if (fromSuperwall) return { email: fromSuperwall, name: null }
  return await lookupClerkEmail(userId)
}

/**
 * Resolves one user's email from Superwall. Two official shapes are tried: the
 * user-attributes endpoint (cheap) and, if that yields nothing, the users query
 * with a search term (which returns the attribute columns as a table).
 */async function lookupSuperwallEmail(userId) {
  const withTimeout = async (fn) => {
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(), SUPERWALL_API_TIMEOUT_MS)
    try {
      return await fn(controller.signal)
    } finally {
      clearTimeout(timer)
    }
  }
  const pick = (v) => (v && typeof v === 'object' && 'value' in v ? v.value : v)
  const headers = { Authorization: `Bearer ${secrets.superwall_api_key}` }

  // 1) GET /v2/users/{id}/attributes
  try {
    const res = await withTimeout((signal) =>
      fetch(
        `${SUPERWALL_API_BASE_URL}/v2/users/${encodeURIComponent(userId)}/attributes?application_id=${encodeURIComponent(
          secrets.superwall_application_id,
        )}`,
        { headers, signal },
      ),
    )
    if (res.ok) {
      const payload = await res.json().catch(() => null)
      const attrs = payload?.attributes || payload?.data?.attributes || payload?.data || {}
      const email = pick(attrs.email)
      if (email) return String(email)
    }
  } catch (_) {
    /* fall through to the query */
  }

  // 2) POST /v2/users/query with a search term (documented, returns columns)
  try {
    const res = await withTimeout((signal) =>
      fetch(`${SUPERWALL_API_BASE_URL}/v2/users/query`, {
        method: 'POST',
        headers: { ...headers, 'Content-Type': 'application/json' },
        body: JSON.stringify({ application_id: secrets.superwall_application_id, search_term: userId }),
        signal,
      }),
    )
    if (!res.ok) return null
    const payload = await res.json().catch(() => null)
    const row = (payload?.rows || []).find(
      (r) => String(r?.appUserId || '').toLowerCase() === userId.toLowerCase(),
    )
    return row?.email ? String(row.email) : null
  } catch (_) {
    return null
  }
}

// Every subscription, one list, rail as a filter (migration 051).
// Play rows come from play_subscriptions, web rows from razorpay_subscriptions;
// the customer's email sits next to their Clerk id, with the store reference,
// the referrer and the ₹51 state.
app.get('/api/admin/subscriptions', requireAdmin, async (req, res, next) => {
  try {
    const rail = String(req.query.rail || '').trim()
    const status = String(req.query.status || '').trim()
    if (rail && !['play', 'web'].includes(rail)) {
      return res.status(400).json({ error: 'rail must be play or web' })
    }
    if (status && !['active', 'inactive'].includes(status)) {
      return res.status(400).json({ error: 'status must be active or inactive' })
    }
    // 'real' (default) hides subscriptions belonging to users marked Test;
    // 'test' shows only those.
    const kind = String(req.query.kind || 'real').trim().toLowerCase() === 'test' ? 'test' : 'real'
    const { data, error } = await supabase.rpc('admin_subscriptions', {
      p_rail: rail || null,
      p_status: status || null,
      p_search: String(req.query.search || '').trim() || null,
      p_limit: Math.min(Math.max(Number(req.query.limit) || 200, 1), 500),
    })
    if (error) return res.status(500).json({ error: error.message })
    const rows = Array.isArray(data) ? data : []
    // Fill the emails the SQL view could not know (a subscriber with no
    // user_directory row): the row otherwise fell back to the Clerk id as the
    // name line AND printed the id again underneath. Resolve from Clerk so every
    // row reads "email, then Clerk id". A failed lookup never fails the list.
    const needEmail = []
    for (const r of rows) {
      if (!String(r.email || '').trim() && r.customer_user_id) needEmail.push(r.customer_user_id)
      if (!String(r.referrer_email || '').trim() && r.referrer_user_id) needEmail.push(r.referrer_user_id)
    }
    if (needEmail.length) {
      try {
        const found = await lookupClerkEmails(needEmail)
        for (const r of rows) {
          const cust = found.get(r.customer_user_id)
          if (!String(r.email || '').trim() && cust) {
            r.email = cust.email
            if (!String(r.name || '').trim() && cust.name) r.name = cust.name
          }
          const ref = found.get(r.referrer_user_id)
          if (!String(r.referrer_email || '').trim() && ref) r.referrer_email = ref.email
        }
      } catch (err) {
        console.warn('[admin] subscription email fill failed:', err.message)
      }
    }
    // Real Subscribers / Test Subscribers: the same test-user flag the Signed-up
    // users tab uses (app_settings "test_users"). A subscription is Test when its
    // customer is flagged, Real otherwise. A missing/failed read yields an empty
    // set, so the list never fails because of it.
    const testIds = await loadTestUserIds()
    for (const r of rows) r.is_test = testIds.has(r.customer_user_id)
    const visible = rows.filter((r) => (kind === 'test' ? r.is_test : !r.is_test))
    res.set('Cache-Control', 'no-store')
    res.json({ subscriptions: visible })
  } catch (err) { next(err) }
})

// ----- Every signed-up user, paid or not (Clerk + our entitlement tables) -----
//
// Clerk is the identity provider: it is the ONLY complete list of people who
// signed up, and the only source of an email for a user who never opened the
// Android app. Our tables then say whether that person is paying right now, on
// which rail, and whether a referral earned ₹51.
//
// Read-only: two Clerk fields (created/last sign-in) plus a SELECT per table.
// Bounded page size, admin session required, nothing cached.

/**
 * Clerk login sessions for a page of users.
 *
 * Clerk's SessionActivity records browserName / browserVersion / deviceType /
 * isMobile (docs: /docs/reference/backend/types/backend-session-activity).
 * Measured on 2026-12-17: the Android app's native Clerk SDK signs in over
 * OkHttp, and Clerk reports that session as browserName = "OkHttp"; the web
 * app's sessions report Chrome / Safari / Firefox and so on. user_sessions.mjs
 * classifies each session on that exact evidence (Unknown when no browserName,
 * never a guess).
 *
 * The Signed-up users tab shows every RETAINED login session per user (time,
 * count, Web vs Play), so this paginates Clerk's getSessionList (limit 100, up
 * to 20 pages = 2000 sessions per user; anything beyond that is returned with
 * truncated=true instead of silently undercounting). Clerk's official
 * getSessionList spec warns that old/inactive sessions are periodically cleaned
 * up and not returned, so an empty list is not proof of zero lifetime logins;
 * the UI handles that via last_sign_in_at. Results are cached in memory for 60
 * seconds so quick reloads do not re-ask Clerk for every row while the login
 * times/counts stay close to live. A failed read stays null for that user (no
 * false zero); never throws.
 */
const CLERK_SESSION_TTL_MS = 60 * 1000
const CLERK_SESSION_PAGE_SIZE = 100
const CLERK_SESSION_MAX_PAGES = 20
const clerkSessionCache = new Map() // userId -> { summary, at }

async function loadClerkSessionSummaries(userIds) {
  const out = new Map()
  if (!clerkClient) return out
  const ids = [...new Set((userIds || []).filter((id) => typeof id === 'string' && id.startsWith('user_')))]
  const now = Date.now()
  const todo = []
  for (const id of ids) {
    const hit = clerkSessionCache.get(id)
    if (hit && now - hit.at < CLERK_SESSION_TTL_MS) {
      out.set(id, hit.summary)
    } else {
      todo.push(id)
    }
  }
  const queue = [...todo]
  const workers = Array.from({ length: 8 }, async () => {
    while (queue.length) {
      const id = queue.shift()
      try {
        const summary = await fetchClerkSessionSummary(
          (params) => clerkClient.sessions.getSessionList(params),
          id,
          { pageSize: CLERK_SESSION_PAGE_SIZE, maxPages: CLERK_SESSION_MAX_PAGES },
        )
        clerkSessionCache.set(id, { summary, at: Date.now() })
        out.set(id, summary)
      } catch (_) { /* this user's login history stays unavailable (null) */ }
    }
  })
  await Promise.all(workers)
  return out
}

/** Positive Play evidence only: any Clerk session classified as Play (OkHttp). */
async function lookupClerkAppSessions(userIds) {
  const summaries = await loadClerkSessionSummaries(userIds)
  const app = new Set()
  for (const [id, summary] of summaries) {
    if (summary && summary.play > 0) app.add(id)
  }
  return app
}

/** Paid state + referral context for a page of user ids. Never throws. */
async function loadUserEnrichment(userIds, options = {}) {
  const withLogins = Boolean(options && options.withLogins)
  const ids = (userIds || []).filter((id) => typeof id === 'string' && id.startsWith('user_'))
  const empty = {
    subs: new Map(),
    attributions: new Map(),
    commissions: new Map(),
    directory: new Map(),
    phones: new Map(),
    playUsers: new Set(),
    webUsers: new Set(),
    appRecords: new Set(),
    clerkAppSessions: new Set(),
    logins: new Map(),
  }
  if (!ids.length) return empty

  const grab = async (table, column, select) => {
    try {
      const { data, error } = await supabase.from(table).select(select).in(column, ids)
      if (error) return []
      return Array.isArray(data) ? data : []
    } catch (_) {
      return []
    }
  }

  const [playRows, webRows, attributionRows, commissionRows, directoryRows, phoneRows] = await Promise.all([
    grab('play_subscriptions', 'user_id', 'user_id, product_id, status, current_end, subscription_id, updated_at'),
    grab('razorpay_subscriptions', 'user_id', 'user_id, plan_slug, status, current_end, subscription_id, updated_at'),
    grab('referral_attributions', 'referred_user_id', 'referred_user_id, referrer_user_id, code, created_at'),
    grab('commissions', 'referred_user_id', 'referred_user_id, commission_amount, status, product_id, created_at'),
    grab('user_directory', 'user_id', 'user_id, email, name, source'),
    // Mob. no. for the Signed-up users tab (migration 064). Keyed by the Clerk
    // user id; both the app's and the web's /api/me/phone write it. A missing
    // table degrades to "no phone" (grab swallows the error).
    grab('user_phone', 'user_id', 'user_id, country_code, phone'),
  ])

  const subs = new Map()
  const put = (row, rail, product, storeRef) => {
    const active =
      rail === 'play'
        ? (row.status === 'active' && (!row.current_end || new Date(row.current_end) >= new Date())) ||
          (['cancelled', 'paused'].includes(row.status) &&
            row.current_end &&
            new Date(row.current_end) >= new Date())
        : ['active', 'authenticated'].includes(row.status) ||
          (row.status === 'pending' &&
            row.current_end &&
            new Date(row.current_end).getTime() + 72 * 3600 * 1000 > Date.now()) ||
          (['cancelled', 'halted'].includes(row.status) &&
            row.current_end &&
            new Date(row.current_end) >= new Date())
    const existing = subs.get(row.user_id)
    // Prefer an active row; otherwise keep the one with the latest end date.
    const better =
      !existing ||
      (active && !existing.active) ||
      (active === existing.active &&
        new Date(row.current_end || 0) > new Date(existing.current_end || 0))
    if (better) {
      subs.set(row.user_id, {
        rail,
        product,
        status: row.status,
        active: Boolean(active),
        current_end: row.current_end || null,
        store_ref: storeRef || null,
      })
    }
  }
  for (const row of playRows) put(row, 'play', row.product_id, row.subscription_id)
  for (const row of webRows) put(row, 'web', row.plan_slug, row.subscription_id)

  // Which store an account belongs to (see ./user_store.mjs).
  //
  // Play side - any of these can only exist because the Android app ran:
  //   * a play_subscriptions row (the app's Play billing),
  //   * a referral_purchases row with rail 'play',
  //   * a referral_bind_log row (the app's Play install-referrer bind),
  //   * a user_directory row whose source is 'superwall-*' (Superwall is the
  //     app's paywall; the web app never talks to it),
  //   * a row in one of the tables ONLY the app writes: user_consent,
  //     user_content_preferences, user_preferences, user_playlists (the web keeps
  //     likes and playlists in the browser and never touches these).
  // Web side - a razorpay_subscriptions row, which only the web checkout produces.
  //
  // The four app-record tables are small by construction (one row per user for
  // consent / preferences / content language, a handful of playlists), so one
  // `.in()` per table stays inside PostgREST's 1000-row response and needs no
  // paging. The high-volume tables (track_plays, user_likes,
  // user_playlist_tracks) are deliberately NOT scanned here: a single page could
  // exceed 1000 rows and silently hide a user.
  const recordTables = ['user_consent', 'user_content_preferences', 'user_preferences', 'user_playlists']
  const [recordRows, playPurchaseRows, bindLogRows] = await Promise.all([
    Promise.all(recordTables.map((table) => grab(table, 'user_id', 'user_id'))),
    // rail is a column of referral_purchases (migration 047).
    (async () => {
      try {
        const { data, error } = await supabase
          .from('referral_purchases')
          .select('referred_user_id, rail')
          .in('referred_user_id', ids)
        if (error) return []
        return Array.isArray(data) ? data : []
      } catch (_) {
        return []
      }
    })(),
    // Diagnostic table from migration 041; absent in some environments, which the
    // try/catch (and the missing-table error) turns into "no evidence".
    grab('referral_bind_log', 'user_id', 'user_id'),
  ])
  const appRecords = new Set()
  for (const rows of recordRows) {
    for (const row of rows) if (row && row.user_id) appRecords.add(row.user_id)
  }
  for (const row of bindLogRows) if (row && row.user_id) appRecords.add(row.user_id)
  for (const row of playPurchaseRows) {
    if (row && row.referred_user_id && row.rail === 'play') appRecords.add(row.referred_user_id)
  }
  for (const row of directoryRows) {
    if (row && row.user_id && String(row.source || '').toLowerCase().startsWith('superwall')) {
      appRecords.add(row.user_id)
    }
  }

  // Positive Play evidence from Clerk (OkHttp = the Android app's native SDK).
  // For the Signed-up users tab we fetch every page user's session summary
  // once (for the login column AND the Store evidence); for other callers only
  // users with no Play evidence yet are queried, as before.
  const playUserIds = new Set(playRows.map((r) => r.user_id))
  const unclassified = ids.filter((id) => !playUserIds.has(id) && !appRecords.has(id))
  const sessionIds = withLogins ? ids : unclassified
  const sessionSummaries = sessionIds.length
    ? await loadClerkSessionSummaries(sessionIds)
    : new Map()
  const clerkAppSessions = new Set()
  for (const [id, summary] of sessionSummaries) {
    if (summary && summary.play > 0) clerkAppSessions.add(id)
  }

  return {
    subs,
    attributions: new Map(attributionRows.map((r) => [r.referred_user_id, r])),
    commissions: new Map(commissionRows.map((r) => [r.referred_user_id, r])),
    directory: new Map(directoryRows.map((r) => [r.user_id, r])),
    phones: new Map(
      (phoneRows || [])
        .filter((r) => r && r.user_id && r.phone)
        .map((r) => [r.user_id, { country_code: r.country_code || null, phone: r.phone }]),
    ),
    playUsers: playUserIds,
    webUsers: new Set(webRows.map((r) => r.user_id)),
    appRecords,
    clerkAppSessions,
    logins: withLogins ? sessionSummaries : new Map(),
  }
}

/** Primary email/name of a Clerk user object. */
function clerkUserFields(user) {
  const emails = Array.isArray(user?.emailAddresses) ? user.emailAddresses : []
  const primary = emails.find((e) => e?.id === user?.primaryEmailAddressId) || emails[0]
  const name = [user?.firstName, user?.lastName].filter(Boolean).join(' ')
  return {
    email: primary?.emailAddress || null,
    name: name || user?.username || null,
  }
}

// ----- Test users (marked from the admin Signed-up users tab) -----
// Stored as a JSON array of Clerk user ids in app_settings under one key, so
// marking someone is a data change with no schema change and nothing on the
// Clerk account itself is touched. The list is admin-only state: the users tab
// filters on it and nothing else in the product reads it.
const TEST_USERS_SETTING_KEY = 'test_users'

async function loadTestUserIds() {
  try {
    const { data, error } = await supabase
      .from('app_settings')
      .select('value')
      .eq('key', TEST_USERS_SETTING_KEY)
      .maybeSingle()
    if (error) return new Set()
    let parsed = []
    try {
      parsed = JSON.parse(String((data && data.value) || '[]'))
    } catch (_) {
      parsed = []
    }
    return new Set(Array.isArray(parsed) ? parsed.filter((x) => typeof x === 'string' && x) : [])
  } catch (_) {
    return new Set()
  }
}

async function saveTestUserIds(ids) {
  const value = JSON.stringify([...ids].sort())
  const { error } = await supabase
    .from('app_settings')
    .upsert({ key: TEST_USERS_SETTING_KEY, value, updated_at: new Date().toISOString() }, { onConflict: 'key' })
  if (error) throw new Error(error.message)
}

// Marks / unmarks one Clerk user as a Test user.
app.post('/api/admin/test-users', requireAdmin, async (req, res, next) => {
  try {
    const userId = String(req.body?.user_id || '').trim()
    const raw = req.body?.is_test
    const isTest = raw === true || raw === 'true' || raw === 1 || raw === '1'
    if (!/^user_[A-Za-z0-9]+$/.test(userId)) {
      return res.status(400).json({ error: 'a Clerk user id (user_...) is required' })
    }
    const ids = await loadTestUserIds()
    if (isTest) ids.add(userId)
    else ids.delete(userId)
    await saveTestUserIds(ids)
    res.set('Cache-Control', 'no-store')
    res.json({ user_id: userId, is_test: isTest, total_test_users: ids.size })
  } catch (err) { next(err) }
})

app.get('/api/admin/users', requireAdmin, async (req, res, next) => {
  if (!clerkClient) return res.status(503).json({ error: 'Clerk is not configured' })
  const limit = Math.min(Math.max(Number(req.query.limit) || 50, 1), 100)
  const offset = Math.max(Number(req.query.offset) || 0, 0)
  const search = String(req.query.search || '').trim()
  const plan = String(req.query.plan || '').trim() // '' | 'paid' | 'free'
  // 'real' (default) hides the users marked Test; 'test' shows only those.
  const kind = String(req.query.kind || 'real').trim().toLowerCase() === 'test' ? 'test' : 'real'
  // The admin table asks for logins=1 so the per-user Clerk login summary is
  // included. Other API callers keep the lighter response (logins: null).
  const withLogins = String(req.query.logins || '') === '1' || String(req.query.logins || '').toLowerCase() === 'true'
  try {
    const testIds = await loadTestUserIds()

    let users = []
    let totalCount = 0
    if (kind === 'test') {
      // The test list is small and is not a Clerk page, so the users are read
      // one by one by id - that way every test user is found no matter how many
      // pages of real users exist above them.
      const found = []
      for (const id of testIds) {
        try {
          const u = await clerkClient.users.getUser(id)
          if (u) found.push(u)
        } catch (_) { /* a deleted Clerk account is simply skipped */ }
      }
      found.sort((a, b) => new Date(b.createdAt || 0).getTime() - new Date(a.createdAt || 0).getTime())
      const needle = search.toLowerCase()
      const visible = needle
        ? found.filter((u) => {
            const { email, name } = clerkUserFields(u)
            const hay = [u.id, email, name, ...(u.emailAddresses || []).map((e) => e.emailAddress)]
              .filter(Boolean).join(' ').toLowerCase()
            return hay.includes(needle)
          })
        : found
      totalCount = visible.length
      users = visible.slice(offset, offset + limit)
    } else {
      const params = { limit, offset, orderBy: '-created_at' }
      if (search) params.query = search
      const raw = await clerkClient.users.getUserList(params)
      users = Array.isArray(raw) ? raw : raw?.data || []
      totalCount = Array.isArray(raw) ? users.length : Number(raw?.totalCount ?? users.length)
      // Hide Test users from the Real view. Pagination still advances over the
      // Clerk page; a page can therefore show fewer than `limit` real users.
      users = users.filter((u) => !testIds.has(u.id))
    }

    // The referrer emails come from the same directory table.
    const enrichment = await loadUserEnrichment(users.map((u) => u.id), { withLogins })
    const referrerIds = [...enrichment.attributions.values()]
      .map((a) => a.referrer_user_id)
      .filter(Boolean)
    let referrerEmails = new Map()
    if (referrerIds.length) {
      const refs = await loadUserEnrichment(referrerIds)
      referrerEmails = new Map(
        [...refs.directory.entries()].map(([id, row]) => [id, row.email]),
      )
      // Fall back to a Clerk lookup for a referrer who has no directory row.
      for (const id of referrerIds) {
        if (referrerEmails.get(id)) continue
        const found = await lookupClerkEmail(id)
        if (found?.email) referrerEmails.set(id, found.email)
      }
    }

    const rows = users.map((user) => {
      const { email, name } = clerkUserFields(user)
      const dir = enrichment.directory.get(user.id)
      const sub = enrichment.subs.get(user.id) || null
      const attribution = enrichment.attributions.get(user.id) || null
      const commission = enrichment.commissions.get(user.id) || null
      // Which store this account belongs to, and which evidence decided it.
      const storeInfo = resolveUserStore({
        hasPlaySubscription: enrichment.playUsers.has(user.id),
        hasWebSubscription: enrichment.webUsers.has(user.id),
        hasAppRecord: enrichment.appRecords.has(user.id),
        hasClerkAppSession: enrichment.clerkAppSessions.has(user.id),
      })
      return {
        user_id: user.id,
        is_test: testIds.has(user.id),
        // Mob. no. from user_phone (migration 064); null when the user never
        // saved one.
        phone: enrichment.phones.get(user.id)?.phone || null,
        phone_country_code: enrichment.phones.get(user.id)?.country_code || null,
        email: email || dir?.email || null,
        name: name || dir?.name || null,
        signed_up_at: user.createdAt ? new Date(user.createdAt).toISOString() : null,
        last_sign_in_at: user.lastSignInAt ? new Date(user.lastSignInAt).toISOString() : null,
        // Clerk retained login sessions (when the admin asked for logins=1):
        // retained count, Web/Play/Unknown split and every retained login time,
        // newest first. Clerk cleans up old/inactive sessions (see
        // user_sessions.mjs), so zero retained sessions is not zero lifetime
        // logins; the UI combines this with last_sign_in_at. null means Clerk's
        // session list could not be read for this row (never a false zero).
        logins: withLogins ? (enrichment.logins.get(user.id) || null) : null,
        paid: Boolean(sub?.active),
        rail: sub?.rail || null,
        store: storeInfo.store,
        store_evidence: storeInfo.evidence,
        product: sub?.product || null,
        subscription_status: sub?.status || null,
        subscription_end: sub?.current_end || null,
        store_ref: sub?.store_ref || null,
        referred_by_user_id: attribution?.referrer_user_id || null,
        referred_by_email: attribution
          ? referrerEmails.get(attribution.referrer_user_id) || null
          : null,
        referral_code: attribution?.code || null,
        commission_amount: commission?.commission_amount ?? null,
        commission_status: commission?.status ?? null,
      }
    })

    const filtered =
      plan === 'paid' ? rows.filter((r) => r.paid) : plan === 'free' ? rows.filter((r) => !r.paid) : rows

    res.set('Cache-Control', 'no-store')
    res.json({
      users: filtered,
      page: { limit, offset, total_count: totalCount, returned: rows.length },
      counts: {
        on_page_paid: rows.filter((r) => r.paid).length,
        on_page_free: rows.filter((r) => !r.paid).length,
      },
    })
  } catch (err) {
    console.error('[admin] user list failed:', err.message)
    res.status(502).json({ error: 'could not load users from Clerk' })
  }
})

// The Clerk sessions of ONE account (admin diagnostic).
//
// Answers "which client signed this account in" - the evidence the Signed-up
// users Store column uses. Measured: the web app's sessions carry browser names
// (Chrome/Safari/Firefox) and the Android app's native Clerk SDK reports
// browserName "OkHttp"; a session with no browserName is left Unknown.
app.get('/api/admin/users/:userId/sessions', requireAdmin, async (req, res, next) => {
  if (!clerkClient) return res.status(503).json({ error: 'Clerk is not configured' })
  const userId = String(req.params.userId || '').trim()
  if (!/^user_[A-Za-z0-9]+$/.test(userId)) return res.status(400).json({ error: 'user_id required' })
  try {
    const raw = await clerkClient.sessions.getSessionList({ userId, limit: 20 })
    const list = Array.isArray(raw) ? raw : raw?.data || []
    const sessions = list.map((s) => ({
      id: s.id,
      status: s.status,
      created_at: s.createdAt ? new Date(s.createdAt).toISOString() : null,
      last_active_at: s.lastActiveAt ? new Date(s.lastActiveAt).toISOString() : null,
      activity: s.latestActivity
        ? {
            browser_name: s.latestActivity.browserName || null,
            browser_version: s.latestActivity.browserVersion || null,
            device_type: s.latestActivity.deviceType || null,
            is_mobile: s.latestActivity.isMobile ?? null,
          }
        : null,
    }))
    res.set('Cache-Control', 'no-store')
    res.json({ user_id: userId, sessions })
  } catch (err) {
    console.error('[admin] session list failed:', err.message)
    res.status(502).json({ error: 'could not read sessions from Clerk' })
  }
})

// The content language stored on ONE account (admin diagnostic).
//
// Reads `user_content_preferences` with the service role, so support can answer
// "which catalogue language is this account on?" without database access - and
// so the save path can be verified end to end (the app never displays the stored
// value). Keyed by the Clerk user id (text), which is why this is not
// `user_profiles` (uuid) - see migrations 061/062.
app.get('/api/admin/users/:userId/content-language', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('user_content_preferences')
      .select('content_language, updated_at')
      .eq('user_id', req.params.userId)
      .maybeSingle()
    if (error) {
      const message = String(error.message || '')
      // Migration 062 not applied yet: say so by name instead of leaking a
      // PostgREST error. PostgREST reports a missing table as
      // `PGRST205` / "Could not find the table 'public.…' in the schema cache"
      // (NOT as 42P01, which is what a raw Postgres error looks like), so all
      // three shapes are matched.
      if (
        error.code === '42P01' ||
        error.code === 'PGRST205' ||
        message.includes('schema cache') ||
        message.includes('does not exist')
      ) {
        return res.status(503).json({
          error: 'run server/migrations/062_user_content_preferences.sql in Supabase once',
        })
      }
      return res.status(500).json({ error: message })
    }
    res.set('Cache-Control', 'no-store')
    res.json({
      userId: req.params.userId,
      contentLanguage: data?.content_language ?? null,
      updatedAt: data?.updated_at ?? null,
    })
  } catch (err) { next(err) }
})

app.get('/api/admin/referrals', requireAdmin, async (req, res, next) => {
  try {
    // v2 adds the per-rail split (Play vs web). A commission's rail is decided by
    // the product it was earned on, so the Play count must reconcile with the
    // Play orders and the web count with the Razorpay subscriptions.
    const { data, error } = await supabase.rpc('admin_affiliate_summary_v2', {
      p_search: String(req.query.search || '').trim() || null,
      p_status: String(req.query.status || '').trim() || null,
      p_rail: String(req.query.rail || '').trim() || null,
      p_limit: Math.min(Math.max(Number(req.query.limit) || 200, 1), 500),
    })
    if (error) return res.status(500).json({ error: error.message })
    res.set('Cache-Control', 'no-store')
    res.json({ affiliates: data || [] })
  } catch (err) { next(err) }
})

app.get('/api/admin/referrals/:referrerId', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase.rpc('admin_affiliate_referrals', {
      p_referrer: String(req.params.referrerId || ''),
    })
    if (error) return res.status(500).json({ error: error.message })
    res.set('Cache-Control', 'no-store')
    res.json({ referrals: data || [] })
  } catch (err) { next(err) }
})

app.post('/api/admin/referrals/sync-directory', requireAdmin, async (req, res, next) => {
  try {
    const limit = Math.min(Math.max(Number(req.body?.limit) || 25, 1), 50)
    res.json(await syncReferralDirectory({ limit }))
  } catch (err) { next(err) }
})

// Records an order discovered outside the webhook (Play Developer API or the
// Play Console), so older purchases appear in the affiliate view too.
app.post('/api/admin/referrals/order', requireAdmin, async (req, res, next) => {
  const {
    referred_user_id: referredUserId,
    order_id: orderId,
    product_id: productId,
    rail,
    amount,
    occurred_at: occurredAt,
    status,
  } = req.body || {}
  if (!referredUserId || !orderId || !productId) {
    return res.status(400).json({ error: 'referred_user_id, order_id and product_id are required' })
  }
  if (!['play', 'web', 'other'].includes(String(rail || ''))) {
    return res.status(400).json({ error: 'rail must be play, web or other' })
  }
  try {
    const { data, error } = await supabase.rpc('admin_order_backfill', {
      p_referred_user_id: String(referredUserId),
      p_order_id: String(orderId),
      p_product_id: String(productId),
      p_rail: String(rail),
      p_amount: Number.isFinite(Number(amount)) ? Number(amount) : null,
      p_occurred_at: occurredAt ? String(occurredAt) : new Date().toISOString(),
      p_status: String(status || 'processed'),
    })
    if (error) return res.status(500).json({ error: error.message })
    res.json({ ok: Boolean(data) })
  } catch (err) { next(err) }
})

app.get('/api/admin/commissions', requireAdmin, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('affiliate_commissions')
      .select('*, affiliate:affiliates(name)')
      .order('created_at', { ascending: false })
      .limit(500)
    if (error) return res.status(500).json({ error: error.message })
    res.json(data || [])
  } catch (err) { next(err) }
})

// ----- Playlist Routes -----
app.get('/api/playlists', async (req, res, next) => {
  try {
    const { data, error } = await supabase.from('playlists').select('*').eq('visibility', 'public').order('created_at', { ascending: false })
    if (error && error.message.includes('relation') && error.message.includes('does not exist')) return res.json([])
    if (error) return res.status(500).json({ error: error.message })
    res.json(data || [])
  } catch (err) { next(err) }
})

app.get('/api/playlists/:id', async (req, res, next) => {
  try {
    const { data: playlist, error } = await supabase.from('playlists').select('*').eq('id', req.params.id).single()
    if (error) return res.status(404).json({ error: 'Playlist not found' })
    const { data: songs } = await supabase.from('playlist_songs').select('track_id, position').eq('playlist_id', req.params.id).order('position')
    const trackIds = (songs || []).map(s => s.track_id)
    const tracks = trackIds.length ? (await supabase.from('tracks').select('*').in('id', trackIds)).data || [] : []
    res.json({ ...playlist, tracks })
  } catch (err) { next(err) }
})

app.post('/api/playlists', async (req, res, next) => {
  try {
    const { user_id, title, description, visibility } = req.body
    if (!user_id || !title) return res.status(400).json({ error: 'user_id and title required' })
    const { data, error } = await supabase.from('playlists').insert({
      user_id, title,
      description: description || null,
      visibility: visibility || 'public',
    }).select().single()
    if (error) return res.status(500).json({ error: error.message })
    res.status(201).json(data)
  } catch (err) { next(err) }
})

app.put('/api/playlists/:id', async (req, res, next) => {
  try {
    const { title, description, visibility } = req.body
    const updates = {}
    if (title !== undefined) updates.title = title
    if (description !== undefined) updates.description = description
    if (visibility !== undefined) updates.visibility = visibility
    const { data, error } = await supabase.from('playlists').update(updates).eq('id', req.params.id).select().single()
    if (error) return res.status(500).json({ error: error.message })
    res.json(data)
  } catch (err) { next(err) }
})

app.post('/api/playlists/:id/songs', async (req, res, next) => {
  try {
    const { track_id } = req.body
    if (!track_id) return res.status(400).json({ error: 'track_id required' })
    const { data: existing } = await supabase.from('playlist_songs').select('max_position').eq('playlist_id', req.params.id).limit(1)
    const maxPos = existing?.[0]?.max_position ?? -1
    const { error } = await supabase.from('playlist_songs').insert({
      playlist_id: req.params.id, track_id, position: maxPos + 1,
    })
    if (error && error.message.includes('duplicate')) return res.status(409).json({ error: 'Song already in playlist' })
    if (error) return res.status(500).json({ error: error.message })
    res.status(201).json({ success: true })
  } catch (err) { next(err) }
})

app.delete('/api/playlists/:playlistId/songs/:trackId', async (req, res, next) => {
  try {
    const { error } = await supabase.from('playlist_songs').delete()
      .eq('playlist_id', req.params.playlistId).eq('track_id', req.params.trackId)
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: true })
  } catch (err) { next(err) }
})

app.delete('/api/playlists/:id', async (req, res, next) => {
  try {
    await supabase.from('playlist_songs').delete().eq('playlist_id', req.params.id)
    const { error } = await supabase.from('playlists').delete().eq('id', req.params.id)
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: true })
  } catch (err) { next(err) }
})

// ----- Liked Songs -----
app.get('/api/liked-songs/:userId', async (req, res, next) => {
  try {
    const { data, error } = await supabase.from('liked_songs').select('track_id').eq('user_id', req.params.userId)
    if (error && error.message.includes('relation') && error.message.includes('does not exist')) return res.json([])
    if (error) return res.status(500).json({ error: error.message })
    const trackIds = (data || []).map(l => l.track_id)
    const tracks = trackIds.length ? (await supabase.from('tracks').select('*').in('id', trackIds)).data || [] : []
    res.json(tracks)
  } catch (err) { next(err) }
})

app.post('/api/liked-songs', async (req, res, next) => {
  try {
    const { user_id, track_id } = req.body
    if (!user_id || !track_id) return res.status(400).json({ error: 'user_id and track_id required' })
    const { error } = await supabase.from('liked_songs').insert({ user_id, track_id })
    if (error && error.message.includes('duplicate')) return res.json({ success: true })
    if (error) return res.status(500).json({ error: error.message })
    res.status(201).json({ success: true })
  } catch (err) { next(err) }
})

app.delete('/api/liked-songs/:userId/:trackId', async (req, res, next) => {
  try {
    const { error } = await supabase.from('liked_songs').delete()
      .eq('user_id', req.params.userId).eq('track_id', req.params.trackId)
    if (error) return res.status(500).json({ error: error.message })
    res.json({ success: true })
  } catch (err) { next(err) }
})

// ----- Storage Usage (matches getStorageUsageAction.ts) -----
app.get('/api/storage-usage', async (req, res, next) => {
  try {
    const { data, error } = await supabase.from('tracks').select('storage_path')
    if (error) return res.status(500).json({ error: error.message })
    res.json({ total_tracks: (data || []).length })
  } catch (err) { next(err) }
})

// ----- User Profiles -----
app.get('/api/user-profile/:userId', async (req, res, next) => {
  try {
    const { data, error } = await supabase.from('user_profiles').select('*').eq('id', req.params.userId).single()
    if (error && error.message.includes('relation') && error.message.includes('does not exist')) return res.json({ id: req.params.userId })
    if (error && error.code === 'PGRST116') return res.json({ id: req.params.userId })
    if (error) return res.status(500).json({ error: error.message })
    res.json(data)
  } catch (err) { next(err) }
})

app.post('/api/user-profile', async (req, res, next) => {
  try {
    const { id, full_name, avatar_url } = req.body
    if (!id) return res.status(400).json({ error: 'id required' })
    const { data, error } = await supabase.from('user_profiles').upsert({ id, full_name, avatar_url }).select().single()
    if (error) return res.status(500).json({ error: error.message })
    res.json(data)
  } catch (err) { next(err) }
})

// ---------------------------------------------------------------------------
// Zoho CRM Plus (website integration) - see docs/ZOHO-CRM-INTEGRATION.md
// ---------------------------------------------------------------------------
//
// Both routes are OFF unless ZOHO_CRM_ENABLED=1 and the credentials are
// present, so a deployment that has not opted in behaves exactly as before.
//
// THE WEBHOOK IS THE TRUST BOUNDARY. Zoho signs nothing, so the ONLY thing
// that proves a callback came from Zoho is the shared `token` that Zoho was
// told to echo back on every notification (see registerWebhook in
// libs/zohoCrm.mjs). It is compared in constant time, and a request without
// the right token changes nothing.

// The CRM -> website rules live in libs/zohoCrm.mjs (decideFromCrmLeadStatus),
// where they are unit tested. In short: a CRM Lead_Status maps onto a website
// decision, EXCEPT when it is the value this integration would have written
// itself - our own write echoing back through the webhook must not move the
// application, and a `needs_info` application must keep its meaning.

function zohoTokenMatches(received) {
  const expected = String(secrets.zoho_webhook_token || '')
  const got = String(received || '')
  if (!expected || !got) return false
  const a = Buffer.from(got)
  const b = Buffer.from(expected)
  if (a.length !== b.length) return false
  return crypto.timingSafeEqual(a, b)
}

// A paid web subscription becomes a CRM Deal.
//
// Fire-and-forget and never awaited by the request that triggered it: a CRM
// round trip must not delay a buyer who has just paid. Never throws.
async function pushSubscriptionToCrm({ userId, subscriptionId, planId, amount }) {
  try {
    if (!zohoCrm.isEnabled()) return
    const clerk = await lookupClerkEmail(userId)
    const slug = planSlugForPlanId(razorpayPlans, planId)
    const deal = zohoCrm.subscriptionToDeal({
      plan: slug || 'Subscription',
      email: clerk?.email || '',
      customer_name: clerk?.name || '',
      user_id: userId,
      subscription_id: subscriptionId,
      amount: Number(amount) || 0,
    })
    if (!deal) return
    const res = await zohoCrm.upsertDeal(deal)
    if (res.ok) {
      console.log(`[zoho] deal ${res.action} for subscription ${subscriptionId}`)
    } else {
      console.warn(`[zoho] deal sync failed for subscription ${subscriptionId}: ${res.code}`)
    }
  } catch (err) {
    console.warn('[zoho] subscription sync failed:', err && err.message)
  }
}

// Zoho POSTs the changed record ids here. We answer 200 immediately and do
// the work afterwards, because a slow handler would make Zoho retry and could
// look like a failure.
app.post('/api/zoho/webhook', async (req, res) => {
  if (!zohoCrm.isEnabled()) return res.status(404).json({ error: 'not found' })
  const body = req.body || {}
  if (!zohoTokenMatches(body.token)) {
    console.warn('[zoho] webhook rejected: token mismatch')
    return res.status(401).json({ error: 'unauthorized' })
  }
  res.status(200).json({ ok: true })
  void handleZohoWebhook(body)
})

async function handleZohoWebhook(body) {
  try {
    const module = String(body.module || '')
    const operation = String(body.operation || '')
    const ids = Array.isArray(body.ids) ? body.ids : []
    if (module !== 'Leads') {
      // Only Leads map back to a website object today. Deals are created FROM
      // the website, so a CRM-side Deal edit has no website counterpart.
      return
    }
    if (operation === 'delete') return
    for (const rawId of ids.slice(0, 20)) {
      const id = String(rawId || '')
      if (!/^[0-9a-f-]{36}$/i.test(id)) continue
      // eslint-disable-next-line no-await-in-loop
      await applyZohoLeadChange(id)
    }
  } catch (err) {
    console.warn('[zoho] webhook handling failed:', err && err.message)
  }
}

async function applyZohoLeadChange(leadId) {
  const crm = zohoCrm
  const res = await crm.apiRequest('GET', `/Leads/${leadId}`, {
    query: { fields: 'id,Lead_Status,Description' },
  })
  if (!res.ok || !res.data || !res.data.data) return
  const lead = Array.isArray(res.data.data) ? res.data.data[0] : res.data.data
  if (!lead) return

  const partnerId = extractPartnerId(lead.Description)
  if (!partnerId) return // not one of our applications

  const { data: row, error } = await supabase
    .from('partners')
    .select('id, status')
    .eq('id', partnerId)
    .maybeSingle()
  if (error || !row) return

  // The rules (and the echo guard) live in the tested module.
  const decision = decideFromCrmLeadStatus({
    websiteStatus: String(row.status || ''),
    crmLeadStatus: String(lead.Lead_Status || ''),
  })
  if (!decision) return

  // Reuse the sanctioned state machine so the change is validated, audited and
  // scheduled for purging exactly like an admin decision. It also refuses to
  // touch an approved application.
  const { data, error: decideErr } = await supabase.rpc('partner_decide', {
    p_partner_id: partnerId,
    p_admin: 'zoho-crm',
    p_decision: decision,
    p_note: `Status set to "${lead.Lead_Status}" in Zoho CRM`,
    p_purge_days: 90,
  })
  if (decideErr) {
    console.warn('[zoho] could not apply the CRM status:', decideErr.message)
    return
  }
  const outcome = Array.isArray(data) ? data[0] : data
  if (outcome && outcome.ok) {
    console.log(`[zoho] partner ${partnerId} moved to ${outcome.status} from the CRM`)
  }
}

// ---------------------------------------------------------------------------
// Website contact form -> a CRM Lead
// ---------------------------------------------------------------------------
//
// The website forwards a contact submission here, together with the raw
// Turnstile token. THIS is where the human check happens, because a Turnstile
// token is redeemed exactly once and this service is the trust boundary for
// the CRM write.
//
// The order below is deliberate:
//   1. the CRM integration must be switched on      (fail closed)
//   2. the Turnstile secret must exist              (fail closed)
//   3. the payload is validated against an ALLOWLIST
//   4. the Turnstile token is verified, and its hostname checked
//   5. only then is a Lead written
//
// The IP limit is a COARSE ABUSE FLOOR, not the security boundary: the key is
// the visitor address forwarded by the website, which a caller could forge.
// The real boundary is the single-use Turnstile token.
const contactLimiter = rateLimit({
  windowMs: 60 * 60 * 1000,
  limit: 8,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  ipv6Subnet: 56,
  keyGenerator: (req) => String(req.headers['x-sb-client-ip'] || req.ip || 'unknown'),
  message: { error: 'Too many messages sent. Please try again later.' },
})

app.post('/api/zoho/contact', contactLimiter, async (req, res) => {
  const unavailable = {
    error: 'The contact form is temporarily unavailable. Please email support@soulfulbhakti.com.',
  }

  // 1. the integration must be on
  if (!zohoCrm.isEnabled()) return res.status(503).json(unavailable)

  // 2. the Turnstile secret must exist. Without it nothing is verified, so
  //    nothing is written: fail closed rather than accept unverified input.
  const turnstileSecret = String(secrets.turnstile_secret_key || '')
  if (!turnstileSecret) {
    console.warn('[contact] TURNSTILE_SECRET_KEY is not configured - refusing the submission')
    return res.status(503).json(unavailable)
  }

  const body = req.body && typeof req.body === 'object' ? req.body : {}

  // 3. validate BEFORE anything is built for the CRM
  const validated = validateContactPayload(body)
  if (!validated.ok) {
    return res.status(400).json({ error: validated.error, field: validated.field })
  }

  // 4. verify the human check. One redemption only, so this is the ONLY
  //    place the token is checked.
  const verification = await verifyTurnstileToken({
    token: body.turnstileToken,
    secret: turnstileSecret,
    idempotencyKey: crypto.randomUUID(),
  })
  if (!verification.ok) {
    console.warn(`[contact] Turnstile verification failed: ${(verification.errorCodes || []).join(',')}`)
    return res.status(400).json({
      error: 'Please complete the verification and try again.',
      codes: verification.errorCodes,
    })
  }

  const allowedHosts = String(secrets.contact_allowed_hostnames || '')
    .split(',')
    .map((h) => h.trim())
    .filter(Boolean)
  if (!isAllowedTurnstileHostname(verification.hostname, allowedHosts)) {
    console.warn(`[contact] Turnstile token from an unexpected hostname: ${verification.hostname}`)
    return res.status(400).json({ error: 'Please complete the verification and try again.' })
  }

  // 5. write the Lead
  const lead = zohoCrm.contactToLead(validated.contact, {
    leadSource: secrets.zoho_contact_lead_source,
    receivedAt: new Date().toISOString(),
  })
  const written = await zohoCrm.upsertLead(lead)
  if (!written.ok) {
    console.warn(`[contact] CRM write failed: ${written.code}`)
    return res.status(502).json({
      error: 'We could not send your message just now. Please email support@soulfulbhakti.com.',
    })
  }

  console.log(`[contact] enquiry ${written.action} in the CRM (topic ${validated.contact.topic})`)
  res.json({ ok: true })
})

// The OAuth redirect target. Zoho sends the browser here after the operator
// clicks "Allow" on the consent screen. The route exists so the redirect lands
// on a real page instead of a 404.
//
// It does NOT exchange the code: the exchange needs the client secret, and a
// code that is exchanged here could not then be stored in the secret store.
// The one-shot script (tools/zoho_get_refresh_token.ps1) does the exchange and
// the store in one step, so the token never has to travel through a browser.
app.get('/api/zoho/oauth/callback', (req, res) => {
  const enabled = zohoCrm.isEnabled()
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Zoho CRM - Soulful Bhakti</title>
<style>body{font:16px/1.6 system-ui,sans-serif;max-width:40rem;margin:4rem auto;padding:0 1.5rem;color:#1a1a1a}
code{background:#f4f4f5;padding:.15rem .35rem;border-radius:.25rem}</style></head><body>
<h1>Zoho CRM connection</h1>
<p>${
  enabled
    ? 'This server is connected to Zoho CRM.'
    : 'This server is not connected to Zoho CRM yet (ZOHO_CRM_ENABLED is not set).'
}</p>
<p>You can close this tab. To finish, run the one-shot script on the machine that holds the credentials:</p>
<pre><code>powershell -NoProfile -ExecutionPolicy Bypass -File "D:\\Soulful Bhakti\\_tools\\zoho_get_refresh_token.ps1"</code></pre>
</body></html>`
  res.status(200).type('html').send(html)
})

app.use((err, req, res, next) => {
  // Multer rejects oversized/over-count uploads by throwing before any route
  // handler runs. Left to the generic handler these surface as a 500 with a
  // stack trace, which is both wrong (the client's request was the problem)
  // and unhelpful. Map them to a clear 4xx instead.
  if (err && err.name === 'MulterError') {
    const messages = {
      LIMIT_FILE_SIZE: 'That file is too large. Please upload a file under 5 MB.',
      LIMIT_FILE_COUNT: 'Please upload one file at a time.',
      LIMIT_FIELD_COUNT: 'Too many form fields in that request.',
      LIMIT_UNEXPECTED_FILE: 'Unexpected file field in that request.',
    }
    // Log the code without the request body: an upload body can contain KYC.
    console.warn(`[upload] rejected: ${err.code} on ${req.method} ${req.path}`)
    return res.status(err.code === 'LIMIT_FILE_SIZE' ? 413 : 400).json({
      error: messages[err.code] || 'That upload could not be accepted.',
    })
  }

  console.error(err)
  res.status(500).json({ error: 'Internal Server Error' })
})

// ---------------------------------------------------------------------------
// Startup (shared by both entrypoints)
//
// The Express app is fully built at import time, but the credential loads and
// client initialisations below must happen ONCE, before the first request:
// secrets come from Supabase Vault and optionally AWS, and Clerk / R2 / Razorpay
// are constructed from whatever those loads produced.
//
// On a long-lived host this runs once at boot. On a serverless host it runs
// once per instance, memoised here so concurrent requests cannot start it
// twice and a cold start pays for it a single time.
// ---------------------------------------------------------------------------
let bootstrapPromise = null

export function bootstrap() {
  if (!bootstrapPromise) {
    bootstrapPromise = (async () => {
      await loadSecretsFromVault()
      // Optional second source. No-op unless AWS_SECRETS_ENABLED=1.
      await loadSecretsFromAws()
      initClerkClient()
      initR2Client()
      // Built after the vault/AWS loads so a vault-stored key secret takes effect
      // without a code change (same reason initClerkClient is re-run here).
      initRazorpay()
      // Same reason again for the Zoho CRM credentials.
      initZohoCrm()
    })().catch((err) => {
      // Do not memoise a failure: the next request retries instead of being
      // permanently broken by one bad cold start.
      bootstrapPromise = null
      throw err
    })
  }
  return bootstrapPromise
}

// Reported at boot by both entrypoints, so a log line always says which secrets
// actually loaded.
export function startupSummary() {
  return `[auth] clerkEnabled=${clerkEnabled()} publishableKey=${secrets.clerk_publishable_key ? 'set' : 'missing'}`
}

export default app
