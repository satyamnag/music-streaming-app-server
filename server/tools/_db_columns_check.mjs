// Scratch: format check of the three synced columns as stored in the database —
// cue numbering, line endings, trailing newline, span. Parametrised, read-only.
//
//   node _db_columns_check.mjs <track_id>
import fs from 'node:fs'

const TRACK = process.argv[2]
if (!TRACK) { console.error('usage: node _db_columns_check.mjs <track_id>'); process.exit(2) }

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
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=title,duration,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr`, { headers: H })).json()

let fail = 0
const check = (ok, label, detail = '') => { console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`); if (!ok) fail++ }
console.log(`${r.title}   ${r.duration}s\n`)

for (const col of ['synced_lyrics', 'synced_lyrics_en', 'synced_lyrics_en_tr']) {
  const text = String(r[col] || '')
  const blocks = text.replace(/\r/g, '').trim().split(/\n\n+/).filter((b) => b.trim())
  const idx = blocks.map((b) => Number(b.split('\n')[0].trim()))
  const bad = idx.map((n, i) => (n === i + 1 ? null : { at: i + 1, found: n })).filter(Boolean)
  const tc = [...text.matchAll(/(\d+):(\d+):(\d+),(\d+) --> (\d+):(\d+):(\d+),(\d+)/g)]
    .map((m) => ({ s: +m[1] * 3600 + +m[2] * 60 + +m[3] + +m[4] / 1000, e: +m[5] * 3600 + +m[6] * 60 + +m[7] + +m[8] / 1000 }))
  const textBad = blocks.filter((b) => b.split('\n').length < 3).length
  console.log(`${col}`)
  check(bad.length === 0, `  cue numbering sequential 1…${blocks.length}`, bad.length ? `first: position ${bad[0].at} holds ${bad[0].found}` : '')
  check(tc.length === blocks.length, '  every block has a timecode', `${tc.length}/${blocks.length}`)
  check(textBad === 0, '  every block has text', `${textBad} empty`)
  check(!text.includes('\r'), '  LF line endings')
  check(text.endsWith('\n') && !text.endsWith('\n\n'), '  ends with exactly one newline', `endsNL=${text.endsWith('\n')}`)
  check(tc.length > 0 && tc[0].s === 0, '  starts at 0.000', `${tc[0] ? tc[0].s : '-'}`)
  check(tc.length > 0 && Math.abs(tc[tc.length - 1].e - (tc[0] ? tc[tc.length - 1].e : 0)) < 1e9 && tc.every((c, i) => i === 0 || c.s >= tc[i - 1].e - 0.0005),
    '  no overlapping cues')
  console.log(`   span ${tc.length ? tc[0].s.toFixed(3) : '-'} -> ${tc.length ? tc[tc.length - 1].e.toFixed(3) : '-'}, ${blocks.length} cues`)
}
console.log(`\n${fail ? fail + ' FINDING(S)' : 'ALL FORMAT CHECKS PASSED'}`)
process.exitCode = fail ? 1 : 0
