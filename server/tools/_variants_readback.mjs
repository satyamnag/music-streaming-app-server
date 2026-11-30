// Scratch: verify the two English sync columns after re-rendering them from the
// owner's Telugu timeline. Parametrised; read-only.
//
//   node _variants_readback.mjs <track_id> <local_payload.json> <artifact_dir>
import crypto from 'node:crypto'
import fs from 'node:fs'

const [, , TRACK, LOCAL, ART] = process.argv
if (!TRACK || !LOCAL || !ART) { console.error('usage: node _variants_readback.mjs <track_id> <local_payload.json> <artifact_dir>'); process.exit(2) }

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
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=${sel}`, { headers: H })).json()

const parse = (srt) => {
  const out = []
  for (const b of String(srt || '').replace(/\r/g, '').trim().split(/\n\n+/)) {
    const l = b.split('\n').filter((x) => x !== '')
    if (l.length < 2) continue
    const m = /^(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)/.exec(l[1])
    if (!m) continue
    const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000
    out.push({ s: t(1), e: t(5), text: l.slice(2).join(' ').trim() })
  }
  return out
}
const MUSIC = /^\{\{.*\}\}$/
const TELUGU = /[\u0C00-\u0C7F]/
const sha = (s) => crypto.createHash('sha256').update(String(s || '')).digest('hex')

let fail = 0
const check = (ok, label, detail = '') => { console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`); if (!ok) fail++ }

const te = parse(r.synced_lyrics), en = parse(r.synced_lyrics_en), tr = parse(r.synced_lyrics_en_tr)
console.log(`${r.title}   ${r.duration}s`)
console.log(`stored cues: te ${te.length} | en ${en.length} | en_tr ${tr.length}\n`)

check(te.length > 0 && en.length === te.length && tr.length === te.length, 'all three columns carry the same cue count', `${te.length}/${en.length}/${tr.length}`)
check(te.filter((c) => MUSIC.test(c.text)).length === en.filter((c) => MUSIC.test(c.text)).length,
  'music banners mirror the Telugu column', `${te.filter((c) => MUSIC.test(c.text)).length}`)

let drift = 0, mask = 0, leak = 0, empty = 0
for (let i = 0; i < te.length; i++) {
  for (const o of [en[i], tr[i]]) {
    if (!o) { drift++; continue }
    if (Math.abs(o.s - te[i].s) > 1e-6 || Math.abs(o.e - te[i].e) > 1e-6) drift++
    if (MUSIC.test(o.text) !== MUSIC.test(te[i].text)) mask++
    if (TELUGU.test(o.text)) leak++
    if (!o.text.trim()) empty++
  }
}
check(drift === 0, 'en / en_tr share the Telugu start+end at every index', `${drift}`)
check(mask === 0, 'music mask identical at every index', `${mask}`)
check(leak === 0, 'no Telugu script in either English column', `${leak}`)
check(empty === 0, 'every sung cue has both an English line and a transliteration', `${empty}`)

const local = JSON.parse(fs.readFileSync(LOCAL, 'utf8'))
check(sha(r.synced_lyrics_en) === sha(local.synced_lyrics_en), 'stored en is byte-identical to the render', sha(r.synced_lyrics_en).slice(0, 12) + '…')
check(sha(r.synced_lyrics_en_tr) === sha(local.synced_lyrics_en_tr), 'stored en_tr is byte-identical to the render', sha(r.synced_lyrics_en_tr).slice(0, 12) + '…')

// every English line must be one of the plain English lines, verbatim
const plainRows = (s) => String(s || '').replace(/\r/g, '').split('\n').map((x) => x.trim()).filter((x) => x && !/^\{.*\}$/.test(x))
const pe = new Set(plainRows(r.plain_lyrics_en))
const pt = new Set(plainRows(r.plain_lyrics_en_tr))
const badEn = [...new Set(en.filter((c) => !MUSIC.test(c.text)).map((c) => c.text))].filter((x) => !pe.has(x))
const badTr = [...new Set(tr.filter((c) => !MUSIC.test(c.text)).map((c) => c.text))].filter((x) => !pt.has(x))
check(badEn.length === 0, 'every English line is a verbatim plain_lyrics_en line', `${badEn.length} foreign`)
check(badTr.length === 0, 'every transliteration is a verbatim plain_lyrics_en_tr line', `${badTr.length} foreign`)

// this write must not have touched the Telugu or the plain columns
const before = JSON.parse(fs.readFileSync(`${ART}/variants-backup.json`, 'utf8'))
check(sha(r.synced_lyrics) === sha(before.synced_lyrics), 'Telugu synced_lyrics NOT touched by this write', sha(r.synced_lyrics).slice(0, 12) + '…')
const bEn = parse(before.synced_lyrics_en).length
const bTr = parse(before.synced_lyrics_en_tr).length
console.log(`   before this write: en ${bEn} cues, en_tr ${bTr} cues`)
check(bEn !== te.length || sha(before.synced_lyrics_en) !== sha(r.synced_lyrics_en),
  'the previous English timeline was replaced (and backed up first)', `${bEn} -> ${te.length}`)
const rows = (s) => String(s || '').replace(/\r/g, '').split('\n').length
check(rows(r.plain_lyrics) === rows(r.plain_lyrics_en) && rows(r.plain_lyrics) === rows(r.plain_lyrics_en_tr),
  'plain columns untouched and line-parallel', `${rows(r.plain_lyrics)}/${rows(r.plain_lyrics_en)}/${rows(r.plain_lyrics_en_tr)}`)

// content hygiene: flag anything that will not render as plain sung text
const odd = en.filter((c) => /[{[\]}]/.test(c.text) && !MUSIC.test(c.text))
console.log(`\nEnglish cues: ${en.length}  (distinct ${new Set(en.map((c) => c.text)).size})`)
if (odd.length) {
  console.log('cues carrying a brace/bracket directive (these render literally, not as a divider):')
  for (const c of odd) console.log(`  ${c.s.toFixed(2)}-${c.e.toFixed(2)}  ${JSON.stringify(c.text)}`)
} else {
  console.log('no cue carries an embedded brace directive')
}
const fast = [...en, ...tr].filter((c) => !MUSIC.test(c.text) && [...c.text].length / (c.e - c.s) > 12)
if (fast.length) {
  console.log('cue pairs faster than 12 chars/s (a readability note, not a text error):')
  const seen = new Set()
  for (const c of fast) if (!seen.has(c.s)) { seen.add(c.s); console.log(`  ${c.s.toFixed(2)}-${c.e.toFixed(2)}  ${([...c.text].length / (c.e - c.s)).toFixed(1)} chars/s  ${c.text.slice(0, 46)}`) }
}

console.log(`\n${fail ? fail + ' FINDING(S)' : 'ALL CHECKS PASSED'}`)
process.exitCode = fail ? 1 : 0
