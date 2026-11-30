// Scratch: compare the stored English columns with a fresh render, and report the
// shape of the current Telugu timeline (banners, gaps, span, readability).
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
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=title,duration,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr`, { headers: H })).json()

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
const sha = (s) => crypto.createHash('sha256').update(String(s || '')).digest('hex')
const MUSIC = /^\{\{.*\}\}$/

const local = JSON.parse(fs.readFileSync(LOCAL, 'utf8'))
console.log(`${r.title}   ${r.duration}s\n`)
console.log(`stored en  sha ${sha(r.synced_lyrics_en).slice(0, 16)}…`)
console.log(`render en  sha ${sha(local.synced_lyrics_en).slice(0, 16)}…   identical: ${sha(r.synced_lyrics_en) === sha(local.synced_lyrics_en)}`)
console.log(`stored tr  sha ${sha(r.synced_lyrics_en_tr).slice(0, 16)}…`)
console.log(`render tr  sha ${sha(local.synced_lyrics_en_tr).slice(0, 16)}…   identical: ${sha(r.synced_lyrics_en_tr) === sha(local.synced_lyrics_en_tr)}`)

const te = parse(r.synced_lyrics)
const banners = te.filter((c) => MUSIC.test(c.text))
console.log(`\ntimeline: ${te.length} cues (${te.length - banners.length} sung, ${banners.length} banners)  span ${te[0].s.toFixed(3)} -> ${te[te.length - 1].e.toFixed(3)}`)
let gaps = 0
for (let i = 1; i < te.length; i++) if (Math.abs(te[i].s - te[i - 1].e) > 0.0005) gaps++
console.log(`gaps between cues: ${gaps}`)
console.log('\nmusic banners:')
for (const b of banners) {
  const i = te.indexOf(b) + 1
  const d = b.e - b.s
  console.log(`  cue ${String(i).padStart(2)}  ${b.s.toFixed(3).padStart(8)} -> ${b.e.toFixed(3).padStart(8)}  ${d.toFixed(2).padStart(6)}s${d < 1 ? '   <-- very short' : ''}`)
}
const fast = te.filter((c) => !MUSIC.test(c.text) && [...c.text].length / (c.e - c.s) > 10)
console.log(`\ncues above 10 Telugu chars/s: ${fast.length}`)
for (const c of fast) console.log(`  cue ${te.indexOf(c) + 1}  ${[...c.text].length / (c.e - c.s)} chars/s  ${c.text.slice(0, 40)}`)
