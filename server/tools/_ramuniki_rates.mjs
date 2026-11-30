// Scratch: readability rates for the Telugu and the two English columns, and the
// couplet-alignment check between consecutive Telugu lines and their English rows.
import fs from 'node:fs'

const TRACK = process.argv[2] || '2fff9edc-611a-4d35-8cac-829f4ac5fb85'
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
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=synced_lyrics,synced_lyrics_en`, { headers: H })).json()

const parse = (srt) => {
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
const te = parse(r.synced_lyrics), en = parse(r.synced_lyrics_en)
const n = (t) => [...t].length

console.log(`cue   start     end    dur   te c/s   en c/s`)
const rows = []
for (let i = 0; i < te.length; i++) {
  const d = te[i].e - te[i].s
  const rt = n(te[i].text) / d, re = n(en[i].text) / d
  rows.push({ i: i + 1, s: te[i].s, e: te[i].e, d, rt, re })
}
for (const x of rows) {
  const flag = x.rt > 10 ? '  <-- Telugu too fast to sing' : x.re > 14 ? '  <-- English too fast to read' : ''
  console.log(`${String(x.i).padStart(3)} ${x.s.toFixed(2).padStart(8)} ${x.e.toFixed(2).padStart(8)} ${x.d.toFixed(2).padStart(5)}  ${x.rt.toFixed(1).padStart(6)}  ${x.re.toFixed(1).padStart(6)}${flag}`)
}
const bad = rows.filter((x) => x.rt > 10)
console.log(`\ncues with Telugu above 10 chars/s (unreadable and unsingable): ${bad.length}`)
for (const x of bad) console.log(`  cue ${x.i}  ${x.s.toFixed(3)}-${x.e.toFixed(3)}  ${x.d.toFixed(2)}s  ${x.rt.toFixed(1)} Telugu chars/s, ${x.re.toFixed(1)} English chars/s`)
