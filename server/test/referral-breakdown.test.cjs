/**
 * Tests the admin Referrals -> View day/week/month breakdown against the real
 * functions embedded in server/admin.html.
 *
 * Run: node test/referral-breakdown.test.cjs
 */
const fs = require('fs')
const path = require('path')
const vm = require('vm')

const html = fs.readFileSync(path.join(__dirname, '..', 'admin.html'), 'utf8')
const scriptMatch = /<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/i.exec(html)
if (!scriptMatch) throw new Error('no inline script block found')
const pageScript = scriptMatch[1]

const ids = [...new Set(Array.from(html.matchAll(/\sid="([^"]+)"/g), (m) => m[1]))]
const el = (id) => ({
  id, value: '', textContent: '', innerHTML: '', style: {}, disabled: false,
  classList: { add() {}, remove() {}, toggle() {} },
  addEventListener() {}, removeEventListener() {}, setAttribute() {}, appendChild() {},
})
const els = {}
for (const id of ids) els[id] = el(id)
const document = {
  getElementById: (id) => (id in els ? els[id] : null),
  querySelectorAll: () => [],
  createElement: (tag) => ({ ...el(''), tagName: tag }),
  body: { appendChild() {}, removeChild() {} },
  documentElement: el(''),
  addEventListener() {},
}
const sandbox = {
  document,
  window: {},
  console,
  fetch: async () => { throw new Error('fetch not stubbed') },
  setTimeout, clearTimeout, setInterval, clearInterval,
  Date, Intl, Number, Math, JSON, String, Array, Object, RegExp, Error, Boolean,
  parseInt, parseFloat, isNaN,
  URLSearchParams,
}
sandbox.globalThis = sandbox
vm.createContext(sandbox)
vm.runInContext(pageScript, sandbox, { filename: 'admin.html:inline' })

const run = (rows, grouping, now) => {
  sandbox.__rows = rows
  sandbox.__grouping = grouping
  sandbox.__now = now
  return vm.runInContext('buildReferralBreakdown(__rows, __grouping, __now)', sandbox)
}

const localIso = (year, monthIndex, day, hour = 12, minute = 0, second = 0, ms = 0) =>
  new Date(year, monthIndex, day, hour, minute, second, ms).toISOString()
const row = (referred, attributedAt, commissionAmount, commissionStatus, creditedAt) => ({
  referred_user_id: referred,
  attributed_at: attributedAt,
  commission_amount: commissionAmount,
  commission_status: commissionStatus,
  credited_at: creditedAt,
})

let pass = 0
let fail = 0
function check(name, fn) {
  try { fn(); console.log('  PASS  ' + name); pass++ }
  catch (e) { console.log('  FAIL  ' + name + '\n          -> ' + e.message); fail++ }
}
function assert(cond, msg) { if (!cond) throw new Error(msg || 'assertion failed') }

console.log('\n=== admin affiliate breakdown tests ===\n')

// The screenshot's affiliate: 10 friends (8 on 18 Nov, 1 on 19 Nov, 1 on 16
// Nov), two pending ₹51 commissions on 16 and 23 Nov; current day 2 Jan 2027.
const screenshotRows = [
  ...Array.from({ length: 8 }, (_, i) => row(
    'friend_18_' + i,
    localIso(2026, 10, 18),
    i === 0 ? 51 : null,
    i === 0 ? 'pending' : null,
    i === 0 ? localIso(2026, 10, 23) : null,
  )),
  row('friend_19', localIso(2026, 10, 19), null, null, null),
  row('friend_16', localIso(2026, 10, 16), 51, 'pending', localIso(2026, 10, 16)),
]
const NOW = new Date(2027, 0, 2, 12, 0, 0)

check('day view reproduces the screenshot: current row + dated active days, newest first', () => {
  const rows = run(screenshotRows, 'day', NOW)
  assert(rows.length === 5, 'expected current day + 4 active days, got ' + rows.length)
  assert(rows[0].label === 'Sat, 02 Jan 2027', 'current label: ' + rows[0].label)
  assert(rows[0].friendsJoined === 0 && rows[0].totalEarned === 0 && rows[0].awaitingSettlement === 0, 'current period must be zero')
  assert(rows[1].label === 'Mon, 23 Nov 2026', 'second label: ' + rows[1].label)
  assert(rows[1].friendsJoined === 0 && rows[1].totalEarned === 51 && rows[1].awaitingSettlement === 51, '23 Nov totals')
  assert(rows[2].label === 'Thu, 19 Nov 2026' && rows[2].friendsJoined === 1 && rows[2].totalEarned === 0, '19 Nov')
  assert(rows[3].label === 'Wed, 18 Nov 2026' && rows[3].friendsJoined === 8 && rows[3].totalEarned === 0, '18 Nov')
  assert(rows[4].label === 'Mon, 16 Nov 2026' && rows[4].friendsJoined === 1 && rows[4].totalEarned === 51 && rows[4].awaitingSettlement === 51, '16 Nov')
  const sum = rows.reduce((a, r) => ({ f: a.f + r.friendsJoined, t: a.t + r.totalEarned, w: a.w + r.awaitingSettlement }), { f: 0, t: 0, w: 0 })
  assert(sum.f === 10 && sum.t === 102 && sum.w === 102, 'totals must reconcile: ' + JSON.stringify(sum))
})

check('week view groups Monday-Sunday and keeps exact date ranges', () => {
  const rows = run(screenshotRows, 'week', NOW)
  const current = rows.find((r) => r.label.includes('28 Dec 2026') && r.label.includes('03 Jan 2027'))
  assert(current, 'current week row missing')
  assert(current.friendsJoined === 0 && current.totalEarned === 0, 'current week should be zero')
  const week16 = rows.find((r) => r.label.includes('16 Nov 2026') && r.label.includes('22 Nov 2026'))
  assert(week16, 'week of 16 Nov missing')
  assert(week16.friendsJoined === 10, '16 Nov week friends: ' + week16.friendsJoined)
  assert(week16.totalEarned === 51 && week16.awaitingSettlement === 51, '16 Nov week commissions')
  const week23 = rows.find((r) => r.label.includes('23 Nov 2026') && r.label.includes('29 Nov 2026'))
  assert(week23, 'week of 23 Nov missing')
  assert(week23.friendsJoined === 0 && week23.totalEarned === 51 && week23.awaitingSettlement === 51, '23 Nov week')
  assert(rows[0].startMs > rows[1].startMs, 'newest first')
})

check('month view groups calendar months and keeps current month', () => {
  const rows = run(screenshotRows, 'month', NOW)
  assert(rows[0].label === 'January 2027' && rows[0].totalEarned === 0, 'current month')
  const nov = rows.find((r) => r.label === 'November 2026')
  assert(nov, 'November missing')
  assert(nov.friendsJoined === 10 && nov.totalEarned === 102 && nov.awaitingSettlement === 102, 'November totals: ' + JSON.stringify(nov))
})

check('a friend with multiple commission rows counts once but all commissions count', () => {
  const rows = run([
    row('friend_x', localIso(2026, 10, 16), 51, 'pending', localIso(2026, 10, 16)),
    row('friend_x', localIso(2026, 10, 16), 51, 'credited', localIso(2026, 10, 23)),
  ], 'day', NOW)
  const day16 = rows.find((r) => r.label.includes('16 Nov 2026'))
  const day23 = rows.find((r) => r.label.includes('23 Nov 2026'))
  assert(day16 && day16.friendsJoined === 1 && day16.totalEarned === 51 && day16.awaitingSettlement === 51, '16 Nov duplicate friend')
  assert(day23 && day23.friendsJoined === 0 && day23.totalEarned === 51 && day23.awaitingSettlement === 0, '23 Nov credited')
})

check('empty/invalid rows still render the current period with honest zeros', () => {
  for (const grouping of ['day', 'week', 'month']) {
    const rows = run([null, {}, { referred_user_id: 'bad', attributed_at: 'not-a-date', commission_amount: 51, credited_at: 'not-a-date' }], grouping, NOW)
    assert(rows.length === 1, grouping + ' should have only current period')
    assert(rows[0].friendsJoined === 0 && rows[0].totalEarned === 0 && rows[0].awaitingSettlement === 0, grouping + ' zeros')
  }
})

check('local midnight boundaries use the event instant, not UTC string prefixes', () => {
  const rows = run([
    row('f1', localIso(2026, 11, 31, 0, 0, 0, 0), 10, 'pending', localIso(2026, 11, 31, 0, 0, 0, 0)),
    row('f2', localIso(2026, 11, 31, 23, 59, 59, 999), 20, 'paid', localIso(2026, 11, 31, 23, 59, 59, 999)),
    row('f3', localIso(2027, 0, 1, 0, 0, 0, 0), 30, 'pending', localIso(2027, 0, 1, 0, 0, 0, 0)),
  ], 'day', new Date(2026, 11, 31, 12, 0, 0))
  const dec31 = rows.find((r) => r.label.includes('31 Dec 2026'))
  const jan1 = rows.find((r) => r.label.includes('01 Jan 2027'))
  assert(dec31 && dec31.friendsJoined === 2 && dec31.totalEarned === 30 && dec31.awaitingSettlement === 10, 'Dec 31 row')
  assert(jan1 && jan1.friendsJoined === 1 && jan1.totalEarned === 30 && jan1.awaitingSettlement === 30, 'Jan 1 row')
})

check('period tabs and tables are wired in the served admin page', () => {
  assert(/class="ref-breakdown-tabs"/.test(html), 'tabs markup present')
  assert(/setReferralBreakdownGrouping/.test(html), 'tab click handler present')
  assert(/\['day', 'Day'\], \['week', 'Week'\], \['month', 'Month'\]/.test(html), 'all three grouping tabs present')
  assert(/class="ref-breakdown-table"/.test(html), 'breakdown table class present')
  assert(/referralBreakdownHtml\(rows, referralBreakdownGrouping\)/.test(html), 'open detail renders breakdown')
})

console.log('\n----------------------------------------')
console.log('PASS ' + pass + '   FAIL ' + fail)
process.exit(fail > 0 ? 1 : 0)
