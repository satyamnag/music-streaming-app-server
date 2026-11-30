// Scratch: every Telugu string quoted in one doc section must appear verbatim in the DB.
//   node _doc_telugu_check_for.mjs <track_id> "<section heading>"
import fs from 'node:fs'

const TRACK = process.argv[2]
const HEADING = process.argv[3]
const DOC = 'docs/SYNC-LYRICS-CERTIFICATION.md'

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
const start = doc.indexOf(HEADING)
if (start < 0) { console.error('heading not found: ' + HEADING); process.exit(2) }
const next = doc.indexOf('\n## ', start + HEADING.length)
const section = doc.slice(start, next < 0 ? doc.length : next)
console.log(`section ${section.length} chars`)

const runs = new Set()
for (const m of section.matchAll(/[\u0C00-\u0C7F][\u0C00-\u0C7F\s,.;!\u200c\u200d]*/g)) {
  const t = m[0].trim().replace(/\s+/g, ' ')
  if (t.length > 3) runs.add(t)
}
let bad = 0
for (const t of runs) {
  const ok = haystack.includes(t) || haystack.includes(t.replace(/[,.;!]+$/, ''))
  console.log(`${ok ? 'ok  ' : 'FAIL'}  ${JSON.stringify(t)}`)
  if (!ok) bad++
}
console.log(bad ? `\n${bad} quoted string(s) are not in the database` : `\nall ${runs.size} quoted Telugu strings match the database verbatim`)
process.exitCode = bad ? 1 : 0
