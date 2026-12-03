/**
 * HTTP contract for the consented listening-data API (migrations 057/058).
 *
 * These endpoints persist personal data, so the only thing this file asserts is
 * that they are CLOSED: without a Clerk session every one of them must refuse.
 * The consent gate and the SQL behaviour are covered separately (user_data.test.sql
 * runs against a real PostgreSQL).
 *
 * Run: node test/partner-stub-register.mjs test/user-data.e2e.mjs
 */

process.env.SUPABASE_URL = 'https://stub.supabase.co'
process.env.SUPABASE_SERVICE_KEY = 'stub-service-key'
process.env.PORT = '0'

import { resetStub } from './supabase-stub.mjs'

resetStub()

await import('../server.js')

await (async () => {
  for (let i = 0; i < 120; i++) {
    if (global.__SERVER_PORT) return
    await new Promise((r) => setTimeout(r, 50))
  }
  throw new Error('server did not start listening in time')
})()

const BASE = `http://127.0.0.1:${global.__SERVER_PORT}`

let pass = 0
let fail = 0
function check(name, cond) {
  if (cond) {
    pass++
    console.log('  PASS ' + name)
  } else {
    fail++
    console.log('  FAIL ' + name)
  }
}

async function status(method, path, body) {
  const res = await fetch(BASE + path, {
    method,
    headers: { 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  return res.status
}

// Every route, including the consent pair, must refuse an anonymous caller.
// 401 = no/invalid session, 503 = this deployment has no Clerk key. Both mean
// "closed", which is the property under test.
const closed = (code) => code === 401 || code === 503

const cases = [
  ['POST /api/me/consent', 'POST', '/api/me/consent', { analytics: true }],
  ['GET  /api/me/consent', 'GET', '/api/me/consent'],
  ['POST /api/me/plays', 'POST', '/api/me/plays', { events: [{ trackId: 't1' }] }],
  ['POST /api/me/likes', 'POST', '/api/me/likes', { trackId: 't1', liked: true }],
  ['GET  /api/me/likes', 'GET', '/api/me/likes'],
  ['PUT  /api/me/playlists', 'PUT', '/api/me/playlists', { playlists: [] }],
  ['GET  /api/me/playlists', 'GET', '/api/me/playlists'],
  ['PUT  /api/me/preferences', 'PUT', '/api/me/preferences', { data: {} }],
  ['POST /api/me/play-counts', 'POST', '/api/me/play-counts', { trackIds: ['t1'] }],
  ['GET  /api/me/stats', 'GET', '/api/me/stats'],
]

for (const [label, method, path, body] of cases) {
  const code = await status(method, path, body)
  check(`${label} refuses an unauthenticated caller (${code})`, closed(code))
}

console.log(`\n${pass} passed, ${fail} failed\n`)
process.exit(fail === 0 ? 0 : 1)
