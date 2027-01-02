/**
 * Real-browser E2E for the Signed-up users "Logins (Web / Play)" column.
 *
 * Serves the actual server/admin.html, stubs /api/admin/users with login
 * summaries that the server now supplies (logins=1), and drives the real nav
 * and table in headless Edge/Chrome via CDP.
 *
 * Run: node test/admin-users-logins.e2e.cjs
 */
const http = require('http');
const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');

const ADMIN_HTML = path.join(__dirname, '..', 'admin.html');
const PORT = 8793;
const BROWSERS = [
  'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
  'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
  'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
  'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
];
const browserPath = BROWSERS.find((p) => fs.existsSync(p));
if (!browserPath) { console.error('No Chromium browser found'); process.exit(2); }

const iso = (s) => new Date(s).toISOString();
const baseUser = (id, email, logins, lastSignIn = iso('2027-01-02T10:00:00Z')) => ({
  user_id: id,
  email,
  name: null,
  phone: null,
  phone_country_code: null,
  signed_up_at: iso('2026-11-01T10:00:00Z'),
  last_sign_in_at: lastSignIn,
  is_test: false,
  paid: false,
  rail: null,
  store: 'web',
  store_evidence: 'no_app_record',
  product: null,
  subscription_status: null,
  subscription_end: null,
  store_ref: null,
  referred_by_user_id: null,
  referred_by_email: null,
  referral_code: null,
  commission_amount: null,
  commission_status: null,
  logins,
});
const loginItem = (at, platform, status, browser) => ({
  at: iso(at), last_active_at: iso(at), status, platform, browser, device_type: 'desktop',
});
const USERS = [
  baseUser('user_login_fixture', 'login-fixture@example.com', {
    total: 3, fetched: 3, total_count: 3, truncated: false,
    web: 2, play: 1, unknown: 0,
    sessions: [
      loginItem('2027-01-02T10:15:30Z', 'play', 'active', 'OkHttp'),
      loginItem('2027-01-01T09:05:00Z', 'web', 'expired', 'Chrome'),
      loginItem('2026-12-30T22:45:10Z', 'web', 'ended', 'Safari'),
    ],
  }),
  baseUser('user_zero_fixture', 'zero-logins@example.com', {
    total: 0, fetched: 0, total_count: 0, truncated: false,
    web: 0, play: 0, unknown: 0, sessions: [],
  }, null),
  baseUser('user_cleaned_fixture', 'cleaned-sessions@example.com', {
    total: 0, fetched: 0, total_count: 0, truncated: false,
    web: 0, play: 0, unknown: 0, sessions: [],
  }),
  baseUser('user_unavailable_fixture', 'unavailable-logins@example.com', null),
];

const server = http.createServer((req, res) => {
  const url = new URL(req.url, `http://localhost:${PORT}`);
  if (url.pathname === '/admin' || url.pathname === '/admin.html') {
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    return res.end(fs.readFileSync(ADMIN_HTML));
  }
  res.writeHead(404);
  res.end('stub serves HTML only; APIs are intercepted in the browser');
});

function cdp(wsUrl) {
  const ws = new WebSocket(wsUrl);
  let id = 0;
  const pending = new Map();
  ws.addEventListener('message', (event) => {
    const msg = JSON.parse(event.data);
    if (msg.id && pending.has(msg.id)) { pending.get(msg.id)(msg); pending.delete(msg.id); }
  });
  const ready = new Promise((resolve, reject) => {
    ws.addEventListener('open', resolve);
    ws.addEventListener('error', reject);
  });
  return {
    ready,
    send: (method, params) => new Promise((resolve, reject) => {
      const mid = ++id;
      pending.set(mid, (m) => (m.error ? reject(new Error(method + ': ' + m.error.message)) : resolve(m.result)));
      ws.send(JSON.stringify({ id: mid, method, params }));
    }),
    close: () => ws.close(),
  };
}

async function getWsUrl(port) {
  for (let i = 0; i < 40; i++) {
    try {
      const r = await fetch(`http://127.0.0.1:${port}/json/list`);
      const list = await r.json();
      const page = list.find((t) => t.type === 'page');
      if (page) return page.webSocketDebuggerUrl;
    } catch (_) {}
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error('devtools endpoint never came up');
}

let pass = 0, fail = 0;
function check(name, cond, detail) {
  if (cond) { console.log('  PASS  ' + name); pass++; }
  else { console.log('  FAIL  ' + name + (detail ? '\n          -> ' + detail : '')); fail++; }
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  await new Promise((r) => server.listen(PORT, r));
  const debugPort = 9225;
  const proc = spawn(browserPath, [
    '--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check',
    `--remote-debugging-port=${debugPort}`, `--user-data-dir=${path.join(require('os').tmpdir(), 'sb-users-logins-e2e-' + Date.now())}`,
    'about:blank',
  ], { stdio: 'ignore' });
  try {
    const client = cdp(await getWsUrl(debugPort));
    await client.ready;
    await client.send('Page.enable');
    await client.send('Runtime.enable');
    await client.send('Page.addScriptToEvaluateOnNewDocument', {
      source: `
        (function () {
          const USERS = ${JSON.stringify(USERS)};
          const ok = (o) => Promise.resolve(new Response(JSON.stringify(o), {
            status: 200, headers: { 'Content-Type': 'application/json' } }));
          window.__lastUsersUrl = null;
          window.fetch = function (u) {
            const s = String(u);
            if (s.includes('/api/admin/session')) return ok({ authenticated: true });
            if (s.includes('/api/admin/users')) {
              window.__lastUsersUrl = s;
              return ok({
                users: USERS,
                page: { limit: 50, offset: 0, total_count: USERS.length, returned: USERS.length },
                counts: { on_page_paid: 0, on_page_free: USERS.length },
              });
            }
            return ok([]);
          };
        })();
      `,
    });

    await client.send('Page.navigate', { url: `http://localhost:${PORT}/admin` });
    await sleep(2200);
    const evalJs = async (expr) => {
      const r = await client.send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true });
      if (r.exceptionDetails) throw new Error(r.exceptionDetails.text + ' ' + (r.exceptionDetails.exception?.description || ''));
      return r.result.value;
    };

    console.log('\n=== admin Signed-up users login column E2E (real browser) ===\n');

    await evalJs(`document.getElementById('nav-users').click(); true`);
    await sleep(700);
    check('loadUsers asked the server for logins (logins=1)', (await evalJs(`window.__lastUsersUrl || ''`)).includes('logins=1'));
    const headers = await evalJs(`[...document.querySelectorAll('#userTableWrap thead th')].map(th => th.textContent.trim())`);
    const signedIdx = headers.indexOf('Signed up');
    const loginsIdx = headers.indexOf('Login sessions (Web / Play)');
    const lastIdx = headers.indexOf('Last sign-in');
    check('Login sessions column sits between Signed up and Last sign-in', signedIdx >= 0 && loginsIdx === signedIdx + 1 && lastIdx === loginsIdx + 1, JSON.stringify(headers));

    const rows = await evalJs(`[...document.querySelectorAll('#userTableWrap tbody tr')].map(tr => [...tr.children].map(td => td.innerText.trim()))`);
    check('four fixture users rendered', rows.length === 4, 'rows=' + rows.length);
    const firstLoginCell = rows[0][loginsIdx];
    check('login user shows 3 retained sessions and Web 2 · Play 1 split', /3\s+retained sessions/.test(firstLoginCell) && /Web 2\s*·\s*Play 1/.test(firstLoginCell), firstLoginCell);
    const expectedTime = await evalJs(`new Date(${JSON.stringify(iso('2027-01-02T10:15:30Z'))}).toLocaleString('en-GB', { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false })`);
    const sessionLines = await evalJs(`[...document.querySelectorAll('#userTableWrap tbody tr:first-child td:nth-child(${loginsIdx + 1}) div[title]')].map(d => d.innerText.trim())`);
    check('login list shows Play and both Web session times newest-first', sessionLines.length === 3 && sessionLines[0].includes('Play') && sessionLines[1].includes('Web') && sessionLines[2].includes('Web') && sessionLines[0].includes(expectedTime), JSON.stringify(sessionLines));
    check('every login time includes exact local date + time (to the second)', firstLoginCell.includes(expectedTime), `expected ${expectedTime} in ${firstLoginCell}`);
    check('never-signed-in user shows 0 retained sessions, Web 0 · Play 0 and no sessions on record', /0\s+retained sessions/.test(rows[1][loginsIdx]) && /Web 0\s*·\s*Play 0/.test(rows[1][loginsIdx]) && rows[1][loginsIdx].includes('No retained sessions on record'), rows[1][loginsIdx]);
    const cleanedCell = rows[2][loginsIdx];
    check('cleaned-up user says No retained sessions instead of claiming zero logins', cleanedCell.includes('No retained sessions') && cleanedCell.includes('Clerk cleaned up old/inactive sessions') && cleanedCell.includes('Last sign-in on record:') && !cleanedCell.includes('0 logins') && !cleanedCell.includes('Web 0'), cleanedCell);
    check('unavailable session history shows — (never a false zero)', rows[3][loginsIdx] === '—', rows[3][loginsIdx]);

    // The CSV carries the retained-login fields and the cleanup note.
    check('CSV export header includes retained login fields and login_note', await evalJs(`(() => { const s = exportUsersCsv.toString(); return ['login_retained_total','login_retained_web','login_retained_play','login_retained_unknown','login_retained_truncated','login_retained_sessions','login_note'].every(k => s.includes(k)); })()`));

    console.log('\n----------------------------------------');
    console.log(`PASS ${pass}   FAIL ${fail}`);
    console.log('----------------------------------------\n');
    client.close();
    if (fail > 0) process.exitCode = 1;
  } catch (e) {
    console.error('E2E ERROR: ' + e.message);
    process.exitCode = 1;
  } finally {
    proc.kill();
    server.close();
  }
})();
