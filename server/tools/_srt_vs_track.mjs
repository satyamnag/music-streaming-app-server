// Scratch: compare a supplied SRT against a catalogue track's plain lyric columns.
// Read-only. Prints no secrets.
import fs from 'node:fs'

const TRACK = process.argv[2] || '07f2934c-77f7-45d7-aa77-53ce15c7bbb3'
const SRT = process.argv[3] || 'D:/albums/Ramudu Vachadu Baala.srt'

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
const sel = 'id,title,duration,storage_path,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr,synced_lyrics'
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=${sel}`, { headers: H })).json()
if (!r) { console.error('track not found'); process.exit(1) }

const rawLines = (s) => String(s || '').replace(/\r/g, '').split('\n')
const cues = (srt) => {
  const out = []
  for (const b of String(srt || '').replace(/\r/g, '').trim().split(/\n\n+/)) {
    const l = b.split('\n').filter((x) => x !== '')
    if (l.length < 2) continue
    const m = /^(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)/.exec(l[1])
    if (!m) continue
    const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000
    out.push({ s: t(1), e: t(5), text: l.slice(2).join(' ').trim() })
  }
  return out
}

console.log(`${r.title}   ${r.id}   duration ${r.duration}s`)
console.log(`storage: ${r.storage_path}`)
const te = rawLines(r.plain_lyrics)
console.log(`\n=== plain_lyrics: ${te.length} raw lines ===`)
te.forEach((l, i) => console.log(`  ${String(i + 1).padStart(2)} ${l === '' ? '<blank>' : l}`))

const supplied = cues(fs.readFileSync(SRT, 'utf8'))
const plainSet = new Set(te.map((l) => l.trim()).filter(Boolean))
const missing = supplied.filter((c) => !plainSet.has(c.text))
console.log(`\n=== supplied SRT: ${supplied.length} cues, ${new Set(supplied.map((c) => c.text)).size} distinct ===`)
console.log(`cues that are NOT exact plain lines: ${missing.length}`)
for (const c of missing) console.log(`  ${c.s.toFixed(3)}-${c.e.toFixed(3)}  ${JSON.stringify(c.text)}`)

const usedSet = new Set(supplied.map((c) => c.text))
const unused = [...plainSet].filter((l) => !usedSet.has(l))
console.log(`\nplain lines with NO cue in the supplied SRT: ${unused.length}`)
for (const u of unused) console.log(`  ${JSON.stringify(u)}`)

const stored = cues(r.synced_lyrics)
console.log(`\n=== currently stored synced_lyrics: ${stored.length} cues ===`)
stored.forEach((c, i) => console.log(`  ${String(i + 1).padStart(2)} ${c.s.toFixed(3).padStart(8)} -> ${c.e.toFixed(3).padStart(8)}  ${c.text.slice(0, 40)}`))
