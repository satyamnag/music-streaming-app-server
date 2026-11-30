// Scratch: print a track's plain lyric columns in full (no truncation), line-parallel.
import fs from 'node:fs'

const TRACK = process.argv[2]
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
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=title,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr`, { headers: H })).json()
const rows = (s) => String(s || '').replace(/\r/g, '').split('\n')
const te = rows(r.plain_lyrics), en = rows(r.plain_lyrics_en), tr = rows(r.plain_lyrics_en_tr)
console.log(`${r.title}   rows te ${te.length} | en ${en.length} | en_tr ${tr.length}\n`)
for (let i = 0; i < Math.max(te.length, en.length); i++) {
  console.log(`${String(i + 1).padStart(2)}  te    ${te[i] ?? '—'}`)
  console.log(`    en    ${en[i] ?? '—'}`)
  console.log(`    en_tr ${tr[i] ?? '—'}`)
}
