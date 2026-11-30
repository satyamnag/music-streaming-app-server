// Scratch: build the final timeline for Darshanamu Neeyara from the stored Telugu.
// Text of record = plain_lyrics (owner's rule); timings of record = synced_lyrics.
// A cue whose text is not an exact plain line is re-spelled to the single nearest
// plain line; nothing else is touched. No Telugu is typed by hand: every
// substitution is derived from the database and asserted.
//
//   node _darshan_build_final.mjs <track_id> <out.srt>
import fs from 'node:fs'

const [, , TRACK, OUT] = process.argv
if (!TRACK || !OUT) { console.error('usage: node _darshan_build_final.mjs <track_id> <out.srt>'); process.exit(2) }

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
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=title,duration,plain_lyrics,synced_lyrics`, { headers: H })).json()

const fail = (m) => { console.error('FAIL: ' + m); process.exit(1) }
const parse = (srt) => {
  const out = []
  for (const b of String(srt || '').replace(/\r/g, '').trim().split(/\n\n+/)) {
    const l = b.split('\n').filter((x) => x !== '')
    if (l.length < 2) continue
    const m = /^(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)/.exec(l[1])
    if (!m) continue
    const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000
    out.push({ s: t(1), e: t(5), text: l.slice(2).join('\n').trim() })
  }
  return out
}
const lev = (a, b) => {
  const m = a.length, n = b.length
  let prev = Array.from({ length: n + 1 }, (_, j) => j)
  for (let i = 1; i <= m; i++) {
    const cur = [i]
    for (let j = 1; j <= n; j++) cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1))
    prev = cur
  }
  return prev[n]
}
const MUSIC = /^\{\{.*\}\}$/

const cues = parse(r.synced_lyrics)
const before = cues.map((c) => ({ ...c }))
const plainRows = String(r.plain_lyrics || '').replace(/\r/g, '').split('\n').map((x) => x.trim())
  .filter((x) => x && !/^\{.*\}$/.test(x))
const plainSet = new Set(plainRows)
if (!cues.length) fail('no cues parsed')
if (!plainSet.size) fail('no plain lyric lines')

// ---- re-spell any cue that is not an exact plain line ------------------------
const subs = new Map()
for (const c of cues) {
  const t = c.text.trim()
  if (MUSIC.test(t) || plainSet.has(t)) continue
  const scored = plainRows.map((p) => ({ p, d: lev(t, p) })).sort((a, b) => a.d - b.d)
  if (scored.length > 1 && scored[0].d === scored[1].d) fail(`ambiguous nearest plain line for ${JSON.stringify(t)}`)
  if (scored[0].d > 3) fail(`no close plain line for ${JSON.stringify(t)} (nearest distance ${scored[0].d})`)
  subs.set(t, scored[0].p)
  c.text = scored[0].p
}
for (const c of cues) if (!MUSIC.test(c.text.trim()) && !plainSet.has(c.text.trim())) fail(`still not a plain line: ${JSON.stringify(c.text)}`)

// ---- assertions --------------------------------------------------------------
if (subs.size !== 4) fail(`expected 4 re-spelled distinct lines, got ${subs.size}`)
for (const [i, c] of cues.entries()) {
  const b = before[i]
  if (b.s !== c.s || b.e !== c.e) fail(`cue ${i + 1} timing changed`)
  if (b.text.trim() !== c.text.trim() && !subs.has(b.text.trim())) fail(`cue ${i + 1} text changed unexpectedly`)
  if (c.e <= c.s) fail(`cue ${i + 1} non-positive duration`)
}
const first = cues[0], last = cues[cues.length - 1]
if (first.s !== 0) fail(`timeline starts at ${first.s}, not 0`)
const music = cues.filter((c) => MUSIC.test(c.text.trim())).length
const sung = cues.length - music
if (sung !== 48) fail(`expected 48 sung cues, got ${sung}`)
if (music !== 5) fail(`expected 5 banners, got ${music}`)

// ---- report ------------------------------------------------------------------
console.log(`${r.title}   ${cues.length} cues (${sung} sung, ${music} banners)   span ${first.s} -> ${last.e}   track duration ${r.duration}`)
console.log(`\nre-spelled to the plain spelling (timings untouched):`)
const count = new Map()
for (const b of before) {
  const t = b.text.trim()
  if (subs.has(t)) count.set(t, (count.get(t) || 0) + 1)
}
for (const [from, to] of subs) console.log(`  ${String(count.get(from)).padStart(2)}x\n    sync  ${from}\n    plain ${to}`)
console.log('\nevery sung cue is now an exact plain line; every timestamp is exactly as the owner set it')

const fmt = (t) => {
  const ms = Math.round(t * 1000)
  const p = (n, w = 2) => String(n).padStart(w, '0')
  return `${p(Math.floor(ms / 3600000))}:${p(Math.floor((ms % 3600000) / 60000))}:${p(Math.floor((ms % 60000) / 1000))},${p(ms % 1000, 3)}`
}
const out = cues.map((c, i) => `${i + 1}\n${fmt(c.s)} --> ${fmt(c.e)}\n${c.text.trim()}`).join('\n\n') + '\n'
fs.writeFileSync(OUT, out, 'utf8')
console.log(`\nwrote ${OUT}  (${Buffer.byteLength(out)} bytes)`)
