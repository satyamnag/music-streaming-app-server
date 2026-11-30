// Scratch: every Telugu string quoted in the new doc section must appear verbatim in
// the track's plain lyrics (or in its timeline). Catches a mistyped glyph.
import fs from 'node:fs'

const DOC = 'docs/SYNC-LYRICS-CERTIFICATION.md'
const TRACK = '07f2934c-77f7-45d7-aa77-53ce15c7bbb3'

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
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=plain_lyrics,synced_lyrics`, { headers: H })).json()
const haystack = String(r.plain_lyrics) + '\n' + String(r.synced_lyrics)

const doc = fs.readFileSync(DOC, 'utf8')
const start = doc.indexOf('## Written track: Ramudu Vachadu Baala')
const end = doc.indexOf('## Certified track: Ramya Guna Dhama')
const section = doc.slice(start, end)
console.log(`section length ${section.length} chars`)

// every backticked or bare Telugu run in the section
const runs = new Set()
for (const m of section.matchAll(/[\u0C00-\u0C7F][\u0C00-\u0C7F\s,.\u200c\u200d]*/g)) {
  const t = m[0].trim().replace(/\s+/g, ' ')
  if (t.length > 3) runs.add(t)
}
console.log(`telugu runs quoted: ${runs.size}\n`)
let bad = 0
for (const t of runs) {
  const ok = haystack.includes(t) || haystack.includes(t.replace(/,$/, ''))
  console.log(`${ok ? 'ok  ' : 'FAIL'}  ${JSON.stringify(t)}`)
  if (!ok) bad++
}
console.log(bad ? `\n${bad} quoted string(s) are not in the database` : '\nevery quoted Telugu string matches the database verbatim')
process.exitCode = bad ? 1 : 0
