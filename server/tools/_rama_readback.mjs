// Scratch: read the variant columns back from the database and prove the write was
// correct and nothing else moved. Read-only. Prints no secrets.
import crypto from 'node:crypto'
import fs from 'node:fs'

const TRACK = process.argv[2] || '2bdf7163-f40a-4c6e-83cb-d5da2c101d76'
const LOCAL = process.argv[3] || '_rama_variants/payload.json'
const BACKUP = process.argv[4] || '_rama_variants/artifact/variants-backup.json'

const src = fs.readFileSync('lib/collections/env.g.dart', 'utf8')
function arrays(name) {
  const re = new RegExp(`_envied(key|data)(${name})\\s*=\\s*<int>\\[([^\\]]*)\\]`, 'g')
  const o = {}
  let m
  while ((m = re.exec(src))) o[m[1]] = m[3].split(',').map((s) => s.trim()).filter(Boolean).map(Number)
  return o
}
const names = new Set()
for (const m of src.matchAll(/_envied(?:key|data)([A-Za-z0-9_]+)/g)) names.add(m[1])
let url = null, key = null
for (const n of names) {
  const a = arrays(n)
  if (!a.key || !a.data) continue
  const k = Math.min(a.key.length, a.data.length)
  let v = Buffer.from(Array.from({ length: k }, (_, i) => a.key[i] ^ a.data[i])).toString('utf8')
  try { if (/^[A-Za-z0-9+/=]+$/.test(v)) v = Buffer.from(v, 'base64').toString('utf8') } catch { /* raw */ }
  if (/^https?:\/\/[a-z0-9]+\.supabase\.co$/i.test(v)) url = v
  else if (/^eyJ[\w-]+\.[\w-]+\.[\w-]+$/.test(v)) key = v
}
const H = { apikey: key, Authorization: `Bearer ${key}` }
const sel = 'title,duration,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr'
const [row] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=${sel}`, { headers: H })).json()
const before = fs.existsSync(BACKUP) ? JSON.parse(fs.readFileSync(BACKUP, 'utf8')) : null

const sha = (s) => crypto.createHash('sha256').update(String(s || '')).digest('hex')
const parse = (srt) => {
  const out = []
  for (const block of String(srt || '').replace(/\r/g, '').trim().split(/\n\n+/)) {
    const l = block.split('\n').filter((x) => x !== '')
    if (l.length < 2) continue
    const m = /^(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)/.exec(l[1])
    if (!m) continue
    const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000
    out.push({ s: t(1), e: t(5), text: l.slice(2).join(' ').trim() })
  }
  return out
}

let fail = 0
const check = (ok, label, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`)
  if (!ok) fail++
}

const te = parse(row.synced_lyrics)
const en = parse(row.synced_lyrics_en)
const tr = parse(row.synced_lyrics_en_tr)
const MUSIC = /^\{\{.*\}\}$/
const TELUGU = /[\u0C00-\u0C7F]/

console.log(`${row.title}  (${row.duration}s)`)
console.log(`stored cues: te ${te.length} | en ${en.length} | en_tr ${tr.length}\n`)

check(te.length === 54, 'Telugu timeline is the owner\'s 54-cue version', `${te.length} cues`)
check(en.length === 54 && tr.length === 54, 'both variant columns now carry 54 cues', `en ${en.length}, en_tr ${tr.length}`)

let drift = 0, mask = 0, leak = 0, empty = 0
for (let i = 0; i < te.length; i++) {
  for (const o of [en[i], tr[i]]) {
    if (!o) { drift++; continue }
    if (Math.abs(o.s - te[i].s) > 1e-6 || Math.abs(o.e - te[i].e) > 1e-6) drift++
    if (MUSIC.test(o.text) !== MUSIC.test(te[i].text)) mask++
    if (TELUGU.test(o.text)) leak++
    if (!o.text.trim()) empty++
    if (MUSIC.test(te[i].text) && o.text !== te[i].text) mask++
  }
}
check(drift === 0, 'start/end identical to the Telugu column at every index', `${drift} mismatch`)
check(mask === 0, 'music mask identical at every index (banner mirrored)', `${mask} mismatch`)
check(leak === 0, 'no Telugu script left in either variant column', `${leak} cue(s)`)
check(empty === 0, 'every sung cue has both a translation and a transliteration', `${empty} empty`)

// the stored text must be exactly what the validated renderer produced
const local = JSON.parse(fs.readFileSync(LOCAL, 'utf8'))
for (const [col, field] of [['en', 'synced_lyrics_en'], ['en_tr', 'synced_lyrics_en_tr']]) {
  const same = sha(String(row[field]).trim()) === sha(String(local[field]).trim())
  check(same, `stored ${col} is byte-identical to the validated render`, `${sha(row[field]).slice(0, 12)}… vs ${sha(local[field]).slice(0, 12)}…`)
}

// the Telugu column and the plain columns must not have moved
if (before) {
  check(sha(row.synced_lyrics) === sha(before.synced_lyrics), 'Telugu synced_lyrics NOT touched by this write', `${sha(row.synced_lyrics).slice(0, 12)}…`)
  check(sha(row.synced_lyrics_en) !== sha(before.synced_lyrics_en), 'en actually changed (was the old 48-cue timeline)')
  check(sha(row.synced_lyrics_en_tr) !== sha(before.synced_lyrics_en_tr), 'en_tr actually changed (was the old 48-cue timeline)')
  console.log(`      before: en ${(before.synced_lyrics_en.match(/-->/g) || []).length} cues, en_tr ${(before.synced_lyrics_en_tr.match(/-->/g) || []).length} cues`)
} else {
  console.log('      (no backup artifact found - skipping before/after comparison)')
}

const lines = (s) => String(s || '').replace(/\r/g, '').split('\n').filter((x) => x.trim() && !/^\{.*\}$/.test(x.trim())).length
check(lines(row.plain_lyrics) === 20 && lines(row.plain_lyrics_en) === 20 && lines(row.plain_lyrics_en_tr) === 20,
  'plain lyric columns untouched and line-parallel', `${lines(row.plain_lyrics)}/${lines(row.plain_lyrics_en)}/${lines(row.plain_lyrics_en_tr)}`)

const span = (c) => `${c[0].s.toFixed(3)} -> ${c[c.length - 1].e.toFixed(3)}`
check(span(te) === span(en) && span(te) === span(tr), 'all three columns span the same interval', span(te))

console.log(`\n${fail ? fail + ' FINDING(S)' : 'ALL CHECKS PASSED'}`)
process.exitCode = fail ? 1 : 0
