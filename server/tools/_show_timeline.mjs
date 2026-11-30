// Scratch (uncommitted): print a track's stored Telugu timeline with the ASR evidence
// only where it matters. Read-only.
import fs from 'node:fs'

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

const [trackId, from = '0', to = '9999'] = process.argv.slice(2)
const H = { apikey: key, Authorization: `Bearer ${key}` }
const [t] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${encodeURIComponent(trackId)}&select=title,duration,plain_lyrics,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr`, { headers: H })).json()

const MUSIC = '{{Music}}'
const TIME = /(\d+):(\d+):(\d+),(\d+) --> (\d+):(\d+):(\d+),(\d+)/
function parseSrt(text) {
  const out = []
  for (const b of String(text || '').replace(/\r\n/g, '\n').trim().split(/\n\n+/)) {
    const ls = b.split('\n').filter((x) => x.trim())
    const ti = ls.findIndex((x) => x.indexOf('-->') >= 0)
    if (ti < 0) continue
    const m = TIME.exec(ls[ti])
    if (!m) continue
    out.push({
      start: +m[1] * 3600 + +m[2] * 60 + +m[3] + +m[4] / 1000,
      end: +m[5] * 3600 + +m[6] * 60 + +m[7] + +m[8] / 1000,
      text: ls.slice(ti + 1).join(' ').trim(),
    })
  }
  return out
}

const cues = parseSrt(t.synced_lyrics)
const en = parseSrt(t.synced_lyrics_en)
const tr = parseSrt(t.synced_lyrics_en_tr)
console.log(`${t.title}  ${t.duration}s   cues te ${cues.length} / en ${en.length} / en_tr ${tr.length}`)
const plain = String(t.plain_lyrics || '').split('\n').map((x) => x.trim()).filter((x) => x && !/^\{.*\}$/.test(x))
const lyric = cues.filter((c) => c.text !== MUSIC)
const counts = new Map()
for (const c of lyric) counts.set(c.text, (counts.get(c.text) || 0) + 1)
console.log(`sung ${lyric.length}, music ${cues.length - lyric.length}`)
console.log('\noccurrence counts:')
for (const [txt, n] of [...counts].sort((a, b) => b[1] - a[1])) {
  const idx = plain.indexOf(txt)
  console.log(`  ${String(n).padStart(2)}x  P${String(idx + 1).padStart(2)}  ${txt.slice(0, 34)}`)
}
const unused = plain.filter((p) => !counts.has(p))
console.log(`\nplain lines with NO cue: ${unused.length}`)
for (const u of unused) console.log(`  ${u}`)

const lo = Number(from), hi = Number(to)
console.log(`\ncues between ${lo}s and ${hi}s:`)
for (const c of cues) {
  if (c.end < lo || c.start > hi) continue
  const flag = c.text === MUSIC ? 'MUSIC' : ''
  console.log(`  ${c.start.toFixed(2).padStart(7)} - ${c.end.toFixed(2).padStart(7)}  (${(c.end - c.start).toFixed(2).padStart(5)}s) ${flag.padEnd(5)} ${c.text.slice(0, 34)}`)
}
