// Unit tests for server/user_sessions.mjs (Signed-up users login history).
//
// Run: node --test server/test/user-sessions.test.mjs
import assert from 'node:assert/strict'
import test from 'node:test'

import {
  LOGIN_PLATFORM,
  classifyClerkSession,
  fetchClerkSessionSummary,
  summarizeClerkSessions,
} from '../user_sessions.mjs'

const session = (createdAt, browserName, status = 'active', extra = {}) => ({
  id: 'sess_' + createdAt,
  status,
  createdAt: new Date(createdAt).getTime(),
  lastActiveAt: new Date(createdAt).getTime() + 60_000,
  latestActivity: browserName === null ? null : { browserName, browserVersion: '1', deviceType: 'desktop', isMobile: false },
  ...extra,
})

test('OkHttp is the Android Play app; browser names are Web; missing activity is Unknown', () => {
  assert.equal(classifyClerkSession(session('2027-01-02T10:00:00Z', 'OkHttp')), LOGIN_PLATFORM.PLAY)
  assert.equal(classifyClerkSession(session('2027-01-02T10:00:00Z', 'okhttp')), LOGIN_PLATFORM.PLAY)
  assert.equal(classifyClerkSession(session('2027-01-02T10:00:00Z', 'Chrome')), LOGIN_PLATFORM.WEB)
  assert.equal(classifyClerkSession(session('2027-01-02T10:00:00Z', 'Safari')), LOGIN_PLATFORM.WEB)
  assert.equal(classifyClerkSession(session('2027-01-02T10:00:00Z', null)), LOGIN_PLATFORM.UNKNOWN)
  assert.equal(classifyClerkSession(null), LOGIN_PLATFORM.UNKNOWN)
  assert.equal(classifyClerkSession({}), LOGIN_PLATFORM.UNKNOWN)
})

test('summary counts every session by platform and sorts login times newest first', () => {
  const out = summarizeClerkSessions([
    session('2027-01-01T10:00:00Z', 'Chrome'),
    session('2027-01-02T10:00:00Z', 'OkHttp'),
    session('2027-01-03T10:00:00Z', 'Safari', 'expired'),
    session('2027-01-04T10:00:00Z', null, 'revoked'),
  ])
  assert.equal(out.retained_only, true)
  assert.equal(out.total, 4)
  assert.equal(out.fetched, 4)
  assert.equal(out.web, 2)
  assert.equal(out.play, 1)
  assert.equal(out.unknown, 1)
  assert.equal(out.truncated, false)
  assert.deepEqual(out.sessions.map((s) => s.at), [
    '2027-01-04T10:00:00.000Z',
    '2027-01-03T10:00:00.000Z',
    '2027-01-02T10:00:00.000Z',
    '2027-01-01T10:00:00.000Z',
  ])
  assert.equal(out.sessions[0].platform, 'unknown')
  assert.equal(out.sessions[1].platform, 'web')
  assert.equal(out.sessions[2].platform, 'play')
  assert.equal(out.sessions[1].status, 'expired')
  assert.equal(out.sessions[2].browser, 'OkHttp')
  assert.equal(out.sessions[2].device_type, 'desktop')
})

test('session created time is converted to ISO and used as the login time', () => {
  const out = summarizeClerkSessions([session('2027-01-02T10:15:30Z', 'Chrome')])
  assert.equal(out.sessions[0].at, '2027-01-02T10:15:30.000Z')
  assert.equal(out.sessions[0].last_active_at, '2027-01-02T10:16:30.000Z')
})

test('total count / truncation are honest and never hide partial data', () => {
  const all = summarizeClerkSessions([session('2027-01-01T10:00:00Z', 'Chrome')], { totalCount: 1 })
  assert.equal(all.total, 1)
  assert.equal(all.truncated, false)

  const partial = summarizeClerkSessions(
    [session('2027-01-01T10:00:00Z', 'Chrome'), session('2027-01-02T10:00:00Z', 'OkHttp')],
    { totalCount: 250, truncated: true },
  )
  assert.equal(partial.total, 250)
  assert.equal(partial.fetched, 2)
  assert.equal(partial.truncated, true)
  assert.equal(partial.web, 1)
  assert.equal(partial.play, 1)
})

test('malformed rows, invalid timestamps and non-array input are safe', () => {
  for (const value of [null, undefined, 'nope', 42, {}]) {
    const out = summarizeClerkSessions(value)
    assert.deepEqual(out, {
      retained_only: true,
      total: 0, fetched: 0, total_count: 0, truncated: false,
      web: 0, play: 0, unknown: 0, sessions: [],
    })
  }
  const out = summarizeClerkSessions([
    null,
    { createdAt: 'not-a-date', status: '', latestActivity: { browserName: 'Chrome' } },
    { createdAt: 0, status: 'active', latestActivity: { browserName: 'OkHttp' } },
  ])
  assert.equal(out.total, 3)
  assert.equal(out.web, 1)
  assert.equal(out.play, 1)
  assert.equal(out.sessions[0].at, null)
})

test('a browserName with different casing is still Web, and OkHttp never leaks to Web', () => {
  const out = summarizeClerkSessions([
    session('2027-01-01T10:00:00Z', 'Google Chrome'),
    session('2027-01-02T10:00:00Z', 'OKHTTP'),
  ])
  assert.equal(out.web, 1)
  assert.equal(out.play, 1)
})

test('paginated fetch walks limit/offset until Clerk total is complete', async () => {
  const calls = []
  const fakeList = async (params) => {
    calls.push(params)
    if (params.offset === 0) {
      return {
        data: [session('2027-01-02T10:00:00Z', 'Chrome'), session('2027-01-01T10:00:00Z', 'OkHttp')],
        totalCount: 3,
      }
    }
    return { data: [session('2026-12-31T10:00:00Z', 'Safari')], totalCount: 3 }
  }
  const out = await fetchClerkSessionSummary(fakeList, 'user_abc', { pageSize: 2, maxPages: 5 })
  assert.deepEqual(calls, [
    { userId: 'user_abc', limit: 2, offset: 0 },
    { userId: 'user_abc', limit: 2, offset: 2 },
  ])
  assert.equal(out.total, 3)
  assert.equal(out.fetched, 3)
  assert.equal(out.truncated, false)
  assert.equal(out.web, 2)
  assert.equal(out.play, 1)
  assert.deepEqual(out.sessions.map((s) => s.at), [
    '2027-01-02T10:00:00.000Z',
    '2027-01-01T10:00:00.000Z',
    '2026-12-31T10:00:00.000Z',
  ])
})

test('an exact final full page stops when Clerk totalCount is reached', async () => {
  let calls = 0
  const out = await fetchClerkSessionSummary(async () => {
    calls += 1
    return { data: [session('2027-01-01T10:00:00Z', 'Chrome'), session('2027-01-02T10:00:00Z', 'OkHttp')], totalCount: 2 }
  }, 'user_abc', { pageSize: 2, maxPages: 5 })
  assert.equal(calls, 1)
  assert.equal(out.total, 2)
  assert.equal(out.truncated, false)
})

test('bare-array Clerk responses stop on an empty/short page', async () => {
  const calls = []
  const out = await fetchClerkSessionSummary(async (params) => {
    calls.push(params.offset)
    if (params.offset === 0) return [session('2027-01-01T10:00:00Z', 'Chrome'), session('2027-01-02T10:00:00Z', 'Chrome')]
    return []
  }, 'user_abc', { pageSize: 2, maxPages: 5 })
  assert.deepEqual(calls, [0, 2])
  assert.equal(out.total, 2)
  assert.equal(out.truncated, false)
})

test('hitting the page cap is returned as truncated with the known total', async () => {
  const calls = []
  const out = await fetchClerkSessionSummary(async (params) => {
    calls.push(params)
    return { data: [session('2027-01-01T10:00:00Z', 'Chrome'), session('2027-01-02T10:00:00Z', 'OkHttp')], totalCount: 5 }
  }, 'user_abc', { pageSize: 2, maxPages: 1 })
  assert.equal(calls.length, 1)
  assert.equal(out.total, 5)
  assert.equal(out.fetched, 2)
  assert.equal(out.truncated, true)
})

test('a Clerk read error rejects so the caller can show unavailable, not zero', async () => {
  await assert.rejects(
    fetchClerkSessionSummary(async () => { throw new Error('clerk down') }, 'user_abc'),
    /clerk down/,
  )
})
