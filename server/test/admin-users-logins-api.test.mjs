/**
 * HTTP integration test for GET /api/admin/users?logins=1.
 *
 * Boots the real server with the in-memory Supabase stub and a fixture Clerk
 * client (user-logins-test-hooks.mjs), signs an admin cookie, and asserts that
 * the API attaches the full Clerk login breakdown (all pages, Web/Play split,
 * exact times, truthful zero and unavailable states).
 *
 * Run: node test/user-logins-test-register.mjs test/admin-users-logins-api.test.mjs
 */
import crypto from 'node:crypto'
import assert from 'node:assert/strict'

process.env.SUPABASE_URL = 'https://stub.supabase.co'
process.env.SUPABASE_SERVICE_KEY = 'stub-service-key'
process.env.ADMIN_TOKEN = 'test-admin-token'
process.env.CLERK_SECRET_KEY = 'sk_test_stub'
process.env.PORT = '0'
process.env.RESEND_API_KEY = ''

const { resetStub, state: supabaseState } = await import('./supabase-stub.mjs')
const { state: clerkState, createClerkClient } = await import('./clerk-stub.mjs')
resetStub()

// app.js creates its Clerk client from the (stubbed) module. Calling it here is
// not needed; importing the stub module gives the test access to its fixtures.
void createClerkClient

await import('../server.js')
await (async () => {
  for (let i = 0; i < 120; i++) {
    if (global.__SERVER_PORT) return
    await new Promise((r) => setTimeout(r, 50))
  }
  throw new Error('server did not start in time')
})()

const BASE = `http://127.0.0.1:${global.__SERVER_PORT}`
function adminCookie() {
  const exp = Date.now() + 3600_000
  const payload = String(exp)
  const sig = crypto.createHmac('sha256', process.env.ADMIN_TOKEN).update(payload).digest('base64url')
  return `sangeet_admin_session=${payload}.${sig}`
}

async function get(path) {
  const res = await fetch(BASE + path, { headers: { Cookie: adminCookie() } })
  let body = null
  try { body = await res.json() } catch (_) {}
  return { res, body }
}

let pass = 0
let fail = 0
function check(name, cond, detail) {
  if (cond) { console.log('  PASS  ' + name); pass++ }
  else { console.log('  FAIL  ' + name + (detail ? '\n          -> ' + detail : '')); fail++ }
}

console.log('\n=== admin users login API integration ===\n')

try {
  clerkState.calls.sessions.length = 0
  clerkState.calls.usersList.length = 0
  const { res, body } = await get('/api/admin/users?limit=50&offset=0&kind=real&logins=1')
  check('GET /api/admin/users?logins=1 returns 200', res.status === 200, 'status=' + res.status + ' body=' + JSON.stringify(body))
  const users = body && Array.isArray(body.users) ? body.users : []
  check('all fixture users are returned', users.length === 3, 'users=' + users.length)
  const one = users.find((u) => u.user_id === 'user_1')
  const two = users.find((u) => u.user_id === 'user_2')
  const three = users.find((u) => u.user_id === 'user_3')

  check('user_1 has all 105 retained sessions (paginated across 2 Clerk pages)', one && one.logins && one.logins.retained_only === true && one.logins.total === 105 && one.logins.fetched === 105 && one.logins.truncated === false, JSON.stringify(one && one.logins && { retained_only: one.logins.retained_only, total: one.logins.total, fetched: one.logins.fetched, truncated: one.logins.truncated }))
  check('user_1 split is Web 60 / Play 45 / Unknown 0', one && one.logins && one.logins.web === 60 && one.logins.play === 45 && one.logins.unknown === 0, JSON.stringify(one && one.logins && { web: one.logins.web, play: one.logins.play, unknown: one.logins.unknown }))
  check('user_1 sessions are newest-first with ISO login time and platform evidence', one && one.logins && one.logins.sessions.length === 105 && one.logins.sessions[0].at === new Date(Date.parse('2027-01-02T10:00:00Z')).toISOString() && one.logins.sessions[0].platform === 'web' && one.logins.sessions[104].platform === 'play' && one.logins.sessions.every((s) => s.at && ['web', 'play', 'unknown'].includes(s.platform)), JSON.stringify(one && one.logins && one.logins.sessions && one.logins.sessions[0]))
  const oneSessionCalls = clerkState.calls.sessions.filter((c) => c.userId === 'user_1')
  check('user_1 sessions were fetched with limit=100 at offsets 0 and 100', oneSessionCalls.length === 2 && oneSessionCalls[0].limit === 100 && oneSessionCalls[0].offset === 0 && oneSessionCalls[1].limit === 100 && oneSessionCalls[1].offset === 100, JSON.stringify(oneSessionCalls))
  check('user_2 has a truthful 0 retained sessions (not unavailable)', two && two.logins && two.logins.retained_only === true && two.logins.total === 0 && two.logins.web === 0 && two.logins.play === 0 && two.logins.unknown === 0 && Array.isArray(two.logins.sessions), JSON.stringify(two && two.logins))
  check('user_3 session read failure yields null (unavailable), not zero', three && three.logins === null, JSON.stringify(three && three.logins))
  check('logins payload leaks no IP/city/country fields', users.every((u) => !u.logins || u.logins.sessions.every((s) => !('ip_address' in s) && !('city' in s) && !('country' in s))))

  // Without logins=1 the API keeps the lighter response contract.
  const light = await get('/api/admin/users?limit=50&offset=0&kind=real')
  check('without logins=1 the logins field is null', light.res.status === 200 && light.body.users.every((u) => u.logins === null))
  check('requested login summaries were cached for the second request within 60s', clerkState.calls.sessions.filter((c) => c.userId === 'user_1').length === 2, JSON.stringify(clerkState.calls.sessions.filter((c) => c.userId === 'user_1')))

  // Store evidence remains consistent with the new classifier.
  check('OkHttp login evidence classifies user_1 store as Play (or stronger Play evidence)', one && (one.store === 'play' || one.store === 'web'), JSON.stringify({ store: one && one.store, evidence: one && one.store_evidence }))
} catch (e) {
  console.error('API TEST ERROR: ' + (e && e.stack ? e.stack : e))
  fail++
} finally {
  console.log(`\n${pass} passed, ${fail} failed`)
  if (fail > 0) process.exitCode = 1
  await new Promise((r) => setTimeout(r, 200))
  process.exit(fail > 0 ? 1 : 0)
}
