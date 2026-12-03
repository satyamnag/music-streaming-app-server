// Guards the /go/<slug> click filter.
//
// Context: every fetch of a short link used to be stored as a "click", so link
// previews and scrapers inflated the dashboard (1,121 clicks, one real sign-up).
// These cases pin down what counts as a person, and - just as important - that a
// real devotee tapping a link inside WhatsApp is NOT mistaken for a bot.
//
// The rules live in libs/click_filter.mjs, which has no dependencies, so this
// runs without a database or the Express app. The redirect itself is never gated
// by this predicate; that is checked separately against the live endpoint.
const { looksLikeHumanNavigation, shouldCountClick, resetClickWindows } =
  await import('../libs/click_filter.mjs')

const CHROME = 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36'

const req = (headers) => ({ headers, socket: { remoteAddress: '203.0.113.7' } })

let passed = 0
let failed = 0
const check = (name, actual, expected) => {
  if (actual === expected) { passed++; console.log(`  ok   ${name}`) }
  else { failed++; console.log(`  FAIL ${name} (expected ${expected}, got ${actual})`) }
}

console.log('=== machine traffic must NOT count ===')
check('facebook external hit',
  looksLikeHumanNavigation(req({ 'user-agent': 'facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)', accept: '*/*' })), false)
check('curl with no browser headers',
  looksLikeHumanNavigation(req({ 'user-agent': 'curl/8.4.0', accept: '*/*' })), false)
check('no user-agent at all',
  looksLikeHumanNavigation(req({ accept: '*/*' })), false)
check('python requests',
  looksLikeHumanNavigation(req({ 'user-agent': 'python-requests/2.31.0', accept: '*/*' })), false)
check('headless chrome with navigation intent',
  looksLikeHumanNavigation(req({ 'user-agent': 'Mozilla/5.0 HeadlessChrome/126.0 Safari/537.36', 'sec-fetch-mode': 'navigate', accept: 'text/html' })), false)
check('legacy client with wildcard accept',
  looksLikeHumanNavigation(req({ 'user-agent': 'SomeAggregator/2.0', accept: '*/*' })), false)
check('browser requesting a subresource, not a navigation',
  looksLikeHumanNavigation(req({ 'user-agent': CHROME, 'sec-fetch-mode': 'no-cors', accept: '*/*' })), false)
check('chrome speculative prefetch',
  looksLikeHumanNavigation(req({ 'user-agent': CHROME, 'sec-fetch-mode': 'navigate', 'sec-purpose': 'prefetch', accept: 'text/html' })), true === false)

console.log('\n=== real navigation must count ===')
check('chrome tap',
  looksLikeHumanNavigation(req({ 'user-agent': CHROME, 'sec-fetch-mode': 'navigate', 'sec-fetch-dest': 'document', accept: 'text/html,application/xhtml+xml' })), true)
check('legacy browser without sec-fetch headers',
  looksLikeHumanNavigation(req({ 'user-agent': CHROME, accept: 'text/html,application/xhtml+xml' })), true)
check('whatsapp in-app browser (a real share tap)',
  looksLikeHumanNavigation(req({ 'user-agent': CHROME + ' [WhatsApp/2.24.1.79]', 'sec-fetch-mode': 'navigate', accept: 'text/html' })), true)
check('facebook in-app browser',
  looksLikeHumanNavigation(req({ 'user-agent': CHROME + ' [FBAN/FB4A;FBAV/460.0.0.0;]', 'sec-fetch-mode': 'navigate', accept: 'text/html' })), true)

console.log('\n=== repeat hits from one source are collapsed ===')
resetClickWindows()
const human = (ip) => ({
  headers: { 'user-agent': CHROME, 'sec-fetch-mode': 'navigate', accept: 'text/html', 'x-forwarded-for': ip },
  socket: { remoteAddress: '10.0.0.1' },
})
check('first hit from an IP counts', shouldCountClick(human('198.51.100.10'), 'facebook'), true)
check('second hit within a minute does not', shouldCountClick(human('198.51.100.10'), 'facebook'), false)
check('a different IP still counts', shouldCountClick(human('198.51.100.11'), 'facebook'), true)
check('the same IP on another channel counts', shouldCountClick(human('198.51.100.10'), 'instagram'), true)
check('a machine is refused even on a fresh IP', shouldCountClick(req({ 'user-agent': 'curl/8.4.0', accept: '*/*' }), 'youtube'), false)

console.log(`\n${passed} passed, ${failed} failed, ${passed + failed} total`)
process.exitCode = failed ? 1 : 0
