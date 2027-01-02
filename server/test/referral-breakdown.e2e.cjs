/**
 * Real-browser E2E for the admin Referrals -> View Day/Week/Month breakdown.
 *
 * Serves the actual server/admin.html and stubs only the admin API responses
 * with the screenshot's affiliate data. Drives the real View button and the
 * real Day/Week/Month tabs in headless Edge/Chrome via CDP.
 *
 * Run: node test/referral-breakdown.e2e.cjs
 */
const http = require('http');
const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');

const ADMIN_HTML = path.join(__dirname, '..', 'admin.html');
const PORT = 8792;
const BROWSERS = [
  'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
  'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
  'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
  'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
];
const browserPath = BROWSERS.find((p) => fs.existsSync(p));
if (!browserPath) { console.error('No Chromium browser found'); process.exit(2); }

const REF_ID = 'user_3HoaHfzD3XI1SvToCUfjM6vAil';
const AFFILIATES = [{
  referrer_user_id: REF_ID,
  code: 'SB42A4AFCf29',
  email: 'satyamnag642@gmail.com',
  name: null,
  is_active: true,
  friends_joined: 10,
  paid_friends: 2,
  paid_play: 1,
  paid_web: 1,
  pending_amount: 102,
  pending_play: 51,
  pending_web: 51,
  total_amount: 102,
  last_credit_at: '2026-11-23T12:00:00.000Z',
}];

const mid = (month, day) => new Date(Date.UTC(2026, month, day, 12, 0, 0)).toISOString();
const detailRow = (id, name, attributedAt, commissionAmount, status, creditedAt) => ({
  referred_user_id: id,
  email: name + '@example.com',
  name,
  attributed_at: attributedAt,
  order_id: commissionAmount != null ? 'order_' + id : null,
  product_id: commissionAmount != null ? 'soulful_yearly' : null,
  rail: commissionAmount != null ? 'play' : null,
  amount: commissionAmount != null ? 120 : null,
  purchased_at: creditedAt,
  commission_amount: commissionAmount,
  commission_status: status,
  credited_at: creditedAt,
  subscription_status: 'active',
  subscription_end: '2027-11-01T00:00:00.000Z',
});
const DETAIL = {
  [REF_ID]: [
    ...Array.from({ length: 8 }, (_, i) => detailRow(
      'friend_18_' + i,
      'Friend Eighteen ' + i,
      mid(10, 18),
      i === 0 ? 51 : null,
      i === 0 ? 'pending' : null,
      i === 0 ? mid(10, 23) : null,
    )),
    detailRow('friend_19', 'Friend Nineteen', mid(10, 19), null, null, null),
    detailRow('friend_16', 'Friend Sixteen', mid(10, 16), 51, 'pending', mid(10, 16)),
  ],
};

// -------------------------------------------------------------- test server -
const server = http.createServer((req, res) => {
  const url = new URL(req.url, `http://localhost:${PORT}`);
  if (url.pathname === '/admin' || url.pathname === '/admin.html') {
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    return res.end(fs.readFileSync(ADMIN_HTML));
  }
  res.writeHead(404);
  res.end('stub serves HTML only; APIs are intercepted in the browser');
});

// ------------------------------------------------------------------- CDP ----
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
  const debugPort = 9224;
  const proc = spawn(browserPath, [
    '--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check',
    `--remote-debugging-port=${debugPort}`, `--user-data-dir=${path.join(require('os').tmpdir(), 'sb-ref-e2e-' + Date.now())}`,
    'about:blank',
  ], { stdio: 'ignore' });
  let exceptions = 0;
  try {
    const client = cdp(await getWsUrl(debugPort));
    await client.ready;
    await client.send('Page.enable');
    await client.send('Runtime.enable');

    await client.send('Page.addScriptToEvaluateOnNewDocument', {
      source: `
        (function () {
          const AFFILIATES = ${JSON.stringify(AFFILIATES)};
          const DETAIL = ${JSON.stringify(DETAIL)};
          const ok = (o) => Promise.resolve(new Response(JSON.stringify(o), {
            status: 200, headers: { 'Content-Type': 'application/json' } }));
          window.fetch = function (u) {
            const s = String(u);
            if (s.includes('/api/admin/session')) return ok({ authenticated: true });
            if (s.includes('/api/admin/referrals/')) {
              const id = decodeURIComponent(s.split('/api/admin/referrals/')[1].split('?')[0]);
              return ok({ referrals: DETAIL[id] || [] });
            }
            if (s.includes('/api/admin/referrals')) return ok({ affiliates: AFFILIATES });
            return ok([]);
          };
        })();
      `,
    });

    await client.send('Page.navigate', { url: `http://localhost:${PORT}/admin` });
    await sleep(2500);

    const evalJs = async (expr) => {
      const r = await client.send('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true });
      if (r.exceptionDetails) throw new Error(r.exceptionDetails.text + ' ' + (r.exceptionDetails.exception?.description || ''));
      return r.result.value;
    };

    console.log('\n=== admin Referrals View breakdown E2E (real browser) ===\n');

    // Open the Referrals view via its real nav button (does not bypass auth/view wiring).
    await evalJs(`document.getElementById('nav-referrals').click(); true`);
    await sleep(900);
    check('affiliates table loaded from /api/admin/referrals', (await evalJs(`document.querySelectorAll('#refTableWrap tbody tr').length`)) === 1);
    check('View button present for the affiliate', (await evalJs(`!!document.querySelector('#refTableWrap button')`)));

    await evalJs(`document.querySelector('#refTableWrap button').click(); true`);
    await sleep(900);
    check('clicking View opens drill-down with Breakdown section', await evalJs(`!!document.querySelector('#refDetailWrap .ref-breakdown')`));
    check('all three tabs exist', (await evalJs(`[...document.querySelectorAll('#refDetailWrap .ref-breakdown-tab')].map(b => b.textContent).join(',')`)) === 'Day,Week,Month');

    const stateExpr = `(() => {
      const rows = [...document.querySelectorAll('#refDetailWrap .ref-breakdown-table tbody tr')].map(tr => [...tr.children].map(td => td.textContent.trim()));
      const heads = [...document.querySelectorAll('#refDetailWrap .ref-breakdown-table thead th')].map(th => th.textContent.trim());
      const activeTab = [...document.querySelectorAll('#refDetailWrap .ref-breakdown-tab')].find(b => b.getAttribute('aria-pressed') === 'true')?.textContent;
      return { heads, rows, activeTab, note: document.querySelector('#refDetailWrap .ref-breakdown-note')?.textContent.trim() || '' };
    })()`;

    const dayState = await evalJs(stateExpr);
    console.log('DAY ' + JSON.stringify(dayState, null, 2));
    const dayByDate = Object.fromEntries(dayState.rows.map((r) => [r[0], r.slice(1)]));
    const todayLabel = await evalJs(`new Date().toLocaleDateString('en-GB', { weekday: 'short', day: '2-digit', month: 'short', year: 'numeric' })`);
    check('Day tab is selected by default', dayState.activeTab === 'Day');
    check('current day row is present with zeros', JSON.stringify(dayByDate[todayLabel]) === JSON.stringify(['0', '₹0', '₹0']));
    check('active days are newest-first and match screenshot data', (
      JSON.stringify(dayState.rows.slice(1).map((r) => r[0]).filter((d) => d.includes('Nov 2026'))) ===
      JSON.stringify(['Mon, 23 Nov 2026', 'Thu, 19 Nov 2026', 'Wed, 18 Nov 2026', 'Mon, 16 Nov 2026'])
    ));
    check('23 Nov: 0 friends, ₹51 total, ₹51 awaiting', JSON.stringify(dayByDate['Mon, 23 Nov 2026']) === JSON.stringify(['0', '₹51', '₹51']));
    check('19 Nov: 1 friend, ₹0/₹0', JSON.stringify(dayByDate['Thu, 19 Nov 2026']) === JSON.stringify(['1', '₹0', '₹0']));
    check('18 Nov: 8 friends, ₹0/₹0', JSON.stringify(dayByDate['Wed, 18 Nov 2026']) === JSON.stringify(['8', '₹0', '₹0']));
    check('16 Nov: 1 friend, ₹51/₹51', JSON.stringify(dayByDate['Mon, 16 Nov 2026']) === JSON.stringify(['1', '₹51', '₹51']));
    check('Day totals reconcile to 10 friends / ₹102 / ₹102', dayState.rows.reduce((a, r) => [a[0] + Number(r[1]), a[1] + Number(String(r[2]).replace(/[^0-9.]/g, '')), a[2] + Number(String(r[3]).replace(/[^0-9.]/g, ''))], [0, 0, 0]).join('|') === '10|102|102');

    // Week tab
    await evalJs(`document.querySelector('#refDetailWrap .ref-breakdown-tab:nth-child(2)').click(); true`);
    await sleep(250);
    const weekState = await evalJs(stateExpr);
    const weekByDate = Object.fromEntries(weekState.rows.map((r) => [r[0], r.slice(1)]));
    console.log('WEEK ' + JSON.stringify(weekState, null, 2));
    check('Week tab becomes active', weekState.activeTab === 'Week');
    check('Week header says Week', weekState.heads[0] === 'Week');
    const week16 = Object.keys(weekByDate).find((k) => k.includes('16 Nov 2026') && k.includes('22 Nov 2026'));
    const week23 = Object.keys(weekByDate).find((k) => k.includes('23 Nov 2026') && k.includes('29 Nov 2026'));
    check('week of 16 Nov has 10 friends / ₹51 / ₹51', !!week16 && JSON.stringify(weekByDate[week16]) === JSON.stringify(['10', '₹51', '₹51']));
    check('week of 23 Nov has 0 friends / ₹51 / ₹51', !!week23 && JSON.stringify(weekByDate[week23]) === JSON.stringify(['0', '₹51', '₹51']));
    check('current week row exists with zeros', weekState.rows.some((r) => r[0].includes(new Date().getFullYear().toString()) && !r[0].includes('Nov 2026') && JSON.stringify(r.slice(1)) === JSON.stringify(['0', '₹0', '₹0'])));

    // Month tab
    await evalJs(`document.querySelector('#refDetailWrap .ref-breakdown-tab:nth-child(3)').click(); true`);
    await sleep(250);
    const monthState = await evalJs(stateExpr);
    const monthByDate = Object.fromEntries(monthState.rows.map((r) => [r[0], r.slice(1)]));
    console.log('MONTH ' + JSON.stringify(monthState, null, 2));
    check('Month tab becomes active', monthState.activeTab === 'Month');
    check('Month header says Month', monthState.heads[0] === 'Month');
    check('November 2026 has 10 friends / ₹102 / ₹102', JSON.stringify(monthByDate['November 2026']) === JSON.stringify(['10', '₹102', '₹102']));
    check('current month row exists with zeros', monthState.rows.length >= 2 && monthState.rows.some((r) => JSON.stringify(r.slice(1)) === JSON.stringify(['0', '₹0', '₹0'])));

    // Close clears the drill-down and its breakdown.
    await evalJs(`[...document.querySelectorAll('#refDetailWrap button')].find(b => b.textContent.trim() === 'Close').click(); true`);
    await sleep(150);
    check('Close clears the drill-down', (await evalJs(`document.getElementById('refDetailWrap').innerHTML.trim()`)) === '');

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
