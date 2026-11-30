// Scratch: show exactly where the stored English column text diverges from the render.
import crypto from 'node:crypto'
import fs from 'node:fs'

const TRACK = '2fff9edc-611a-4d35-8cac-829f4ac5fb85'
const LOCAL = '_ramuniki_variants3/payload.json'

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
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=synced_lyrics_en,synced_lyrics_en_tr`, { headers: H })).json()
const local = JSON.parse(fs.readFileSync(LOCAL, 'utf8'))
const show = (s) => JSON.stringify(String(s).slice(0, 160))
const sha = (s) => crypto.createHash('sha256').update(String(s || '')).digest('hex')

for (const [label, dbText, locText] of [
  ['en', r.synced_lyrics_en, local.synced_lyrics_en],
  ['en_tr', r.synced_lyrics_en_tr, local.synced_lyrics_en_tr],
]) {
  console.log(`\n=== ${label} ===`)
  console.log(`db   length ${dbText.length}  CRLF ${dbText.includes('\r\n')}  endsNL ${dbText.endsWith('\n')}`)
  console.log(`rend length ${locText.length}  CRLF ${locText.includes('\r\n')}  endsNL ${locText.endsWith('\n')}`)
  const a = dbText.replace(/\r\n/g, '\n').trim()
  const b = locText.replace(/\r\n/g, '\n').trim()
  console.log(`identical after normalising line endings + trimming: ${a === b}`)
  if (a !== b) {
    let i = 0
    while (i < Math.min(a.length, b.length) && a[i] === b[i]) i++
    console.log(`first difference at char ${i}`)
    console.log(`  db   …${show(a.slice(Math.max(0, i - 40), i + 60))}`)
    console.log(`  rend …${show(b.slice(Math.max(0, i - 40), i + 60))}`)
  }
  console.log(`db   head ${show(dbText)}`)
  console.log(`rend head ${show(locText)}`)
}
