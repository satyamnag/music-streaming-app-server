// Scratch: check the SRT cue-index numbering of all three stored columns.
import fs from 'node:fs'

const TRACK = '2fff9edc-611a-4d35-8cac-829f4ac5fb85'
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

const blocks = (srt) => String(srt || '').replace(/\r/g, '').trim().split(/\n\n+/).filter((b) => b.trim())
for (const col of ['synced_lyrics', 'synced_lyrics_en', 'synced_lyrics_en_tr']) {
  const bs = blocks(r[col])
  const idx = bs.map((b) => Number(b.split('\n')[0].trim()))
  const bad = []
  for (const [i, n] of idx.entries()) if (n !== i + 1) bad.push({ at: i + 1, found: n })
  const dups = idx.filter((n, i) => idx.indexOf(n) !== i)
  console.log(`${col.padEnd(20)} blocks ${bs.length}  sequential 1..${bs.length}? ${bad.length === 0 ? 'yes' : 'NO'}`)
  if (bad.length) console.log(`   first anomalies: ` + bad.slice(0, 6).map((x) => `position ${x.at} holds ${x.found}`).join(', '))
  if (dups.length) console.log(`   duplicated numbers: ${[...new Set(dups)].join(', ')}`)
}
