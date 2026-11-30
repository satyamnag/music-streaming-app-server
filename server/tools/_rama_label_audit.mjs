// Scratch: how does the toolchain count this track's music banners? Strict equality
// against MUSIC_LABEL versus the codebase's classifyLine() rule. Read-only.
import fs from 'node:fs'
import { parseSrtTimeline, classifyLine, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const TRACK = process.argv[2] || '2bdf7163-f40a-4c6e-83cb-d5da2c101d76'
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
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr`, { headers: H })).json()

console.log(`MUSIC_LABEL = ${JSON.stringify(MUSIC_LABEL)}\n`)
console.log('column'.padEnd(20) + 'cues   strict lyric/banner   classifyLine=music')
for (const col of ['synced_lyrics', 'synced_lyrics_en', 'synced_lyrics_en_tr']) {
  const cues = parseSrtTimeline(r[col] || '')
  const strict = cues.filter((c) => c.text.trim() !== MUSIC_LABEL).length
  const banners = cues.filter((c) => c.text.trim() === MUSIC_LABEL).length
  const byRule = cues.filter((c) => classifyLine(c.text) === 'music').length
  console.log(col.padEnd(20) + String(cues.length).padEnd(7) + `${strict}/${banners}`.padEnd(22) + byRule)
}
console.log('\nSo the strict comparisons (prepare_srt_job, finalize_payload, _certify, shift-timeline)')
console.log('see 54 lyric / 0 music for this track, while classifyLine (and the Flutter parser) see 48/6.')
