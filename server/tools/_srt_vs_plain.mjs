#!/usr/bin/env node
// Scratch (uncommitted): compare a supplied SRT against a track's plain_lyrics.
// Read-only GET with the app's public anon key; prints no secrets.
//
//   node server/tools/_srt_vs_plain.mjs <track_id> <srt path>
import fs from 'node:fs'

const [trackId, srtPath] = process.argv.slice(2)
if (!trackId || !srtPath) { console.error('usage: _srt_vs_plain.mjs <track_id> <srt>'); process.exit(2) }

const src = fs.readFileSync('lib/collections/env.g.dart', 'utf8')
function arrays(name) {
  const re = new RegExp(`_envied(key|data)(${name})\\s*=\\s*<int>\\[([^\\]]*)\\]`, 'g')
  const out = {}
  let m
  while ((m = re.exec(src))) out[m[1]] = m[3].split(',').map((s) => s.trim()).filter(Boolean).map(Number)
  return out
}
const names = new Set()
for (const m of src.matchAll(/_envied(?:key|data)([A-Za-z0-9_]+)/g)) names.add(m[1])
let url = null, key = null
for (const name of names) {
  const a = arrays(name)
  if (!a.key || !a.data) continue
  const n = Math.min(a.key.length, a.data.length)
  let v = Buffer.from(Array.from({ length: n }, (_, i) => a.key[i] ^ a.data[i])).toString('utf8')
  try { if (/^[A-Za-z0-9+/=]+$/.test(v)) v = Buffer.from(v, 'base64').toString('utf8') } catch { /* raw */ }
  if (/^https?:\/\/[a-z0-9]+\.supabase\.co$/i.test(v)) url = v
  else if (/^eyJ[\w-]+\.[\w-]+\.[\w-]+$/.test(v)) key = v
}
const H = { apikey: key, Authorization: `Bearer ${key}` }
const rows = await (await fetch(`${url}/rest/v1/tracks?id=eq.${encodeURIComponent(trackId)}&select=id,title,duration,storage_path,plain_lyrics,synced_lyrics`, { headers: H })).json()
if (!rows[0]) { console.error('track not found'); process.exit(1) }
const t = rows[0]

const MUSIC = '{{Music}}'
function parseSrt(text) {
  return text.replace(/\r\n/g, '\n').trim().split(/\n\n+/).map((b) => {
    const lines = b.split('\n').filter((l) => l.trim())
    const ti = lines.findIndex((l) => l.includes('-->'))
    if (ti === -1) return null
    const m = /(\d+):(\d+):(\d+),(\d+) --> (\d+):(\d+):(\d+),(\d+)/.exec(lines[ti])
    const s = +m[1] * 3600 + +m[2] * 60 + +m[3] + +m[4] / 1000
    const e = +m[5] * 3600 + +m[6] * 60 + +m[7] + +m[8] / 1000
    return { start: s, end: e, text: lines.slice(ti + 1).join(' ').trim() }
  }).filter(Boolean)
}

const cues = parseSrt(fs.readFileSync(srtPath, 'utf8'))
const plainRaw = String(t.plain_lyrics || '').replace(/\r\n/g, '\n')
const plainAll = plainRaw.split('\n').map((l) => l.trim()).filter(Boolean)
const plainLines = plainAll.filter((l) => !/^\{.*\}$/.test(l))

console.log(`track: ${t.title}  id ${t.id}`)
console.log(`duration: ${t.duration}s   storage_path: ${t.storage_path}`)
console.log(`synced_lyrics currently: ${String(t.synced_lyrics || '').trim() ? 'NON-EMPTY' : 'EMPTY'}`)
console.log(`\nplain_lyrics: ${plainAll.length} non-empty lines, ${plainLines.length} lyric lines (${plainAll.length - plainLines.length} section headings)\n`)
plainAll.forEach((l, i) => console.log(`  P${String(i + 1).padStart(2)} ${/^\{.*\}$/.test(l) ? '[heading] ' : '        '}${l}`))

console.log(`\nsupplied SRT: ${cues.length} cues, span ${cues[0].start.toFixed(3)} -> ${cues[cues.length - 1].end.toFixed(3)}`)
const bad = cues.filter((c) => c.text !== MUSIC && !plainLines.includes(c.text))
console.log(`\ncues not an exact plain-lyric line: ${bad.length}`)
for (const b of bad) console.log(`  ${b.start.toFixed(2)} ${JSON.stringify(b.text)}`)

const plainSet = new Set(plainLines)
const counts = new Map()
for (const c of cues) if (c.text !== MUSIC) counts.set(c.text, (counts.get(c.text) || 0) + 1)
console.log('\nplain lines never used by the SRT:')
let unused = 0
for (const l of plainSet) if (!counts.has(l)) { unused++; console.log(`  ${l}`) }
if (!unused) console.log('  (none)')

console.log('\noccurrence counts (SRT) vs plain index:')
for (const [l, n] of [...counts].sort((a, b) => b[1] - a[1])) {
  console.log(`  ${String(n).padStart(2)}x  P${String(plainLines.indexOf(l) + 1).padStart(2)}  ${l}`)
}

// gaps the music rule would create
const GAP = 3.0
console.log(`\nhead music: 0 -> ${cues[0].start.toFixed(3)}`)
let interior = 0
for (let i = 1; i < cues.length; i++) {
  const g = cues[i].start - cues[i - 1].end
  if (g >= GAP) { interior++; console.log(`  interior gap ${cues[i - 1].end.toFixed(3)} -> ${cues[i].start.toFixed(3)} (${g.toFixed(3)}s)`) }
}
console.log(`tail music: ${cues[cues.length - 1].end.toFixed(3)} -> ${t.duration} (${(t.duration - cues[cues.length - 1].end).toFixed(3)}s)`)
console.log(`longest music share: ${(((t.duration - cues[cues.length - 1].end) / t.duration) * 100).toFixed(1)}% of the track`)
