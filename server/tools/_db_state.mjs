// Scratch (uncommitted): prove what the database currently holds for the tracks rebuilt
// today. Read-only; prints no secrets.
import crypto from 'node:crypto'
import fs from 'node:fs'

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

const IDS = [
  ['Pattabhi Raamuni', '50320a38-84ed-4da5-afe2-95dab5ab2b61'],
  ['Rama Naamamu Madhuramu', '2bdf7163-f40a-4c6e-83cb-d5da2c101d76'],
  ['Darshanamu Neeyara', '72029c9c-9ed0-43c5-a0c0-f0744a98c61d'],
]
const MUSIC = '{{Music}}'
const sha = (s) => crypto.createHash('sha256').update(String(s || '').trim()).digest('hex').slice(0, 16)
const cuesOf = (srt) => (String(srt || '').match(/-->/g) || []).length

const H = { apikey: key, Authorization: `Bearer ${key}` }
for (const [label, id] of IDS) {
  const q = `id=eq.${id}&select=id,title,duration,plain_lyrics,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr`
  const [r] = await (await fetch(`${url}/rest/v1/tracks?${q}`, { headers: H })).json()
  const te = String(r.synced_lyrics || '')
  const en = String(r.synced_lyrics_en || '')
  const tr = String(r.synced_lyrics_en_tr || '')
  const texts = [...te.matchAll(/-->\s*[\d:,]+\n([\s\S]*?)(?=\n\n|$)/g)].map((m) => m[1].trim())
  const sung = texts.filter((t) => t && t !== MUSIC).length
  const music = texts.filter((t) => t === MUSIC).length
  const plain = String(r.plain_lyrics || '').split('\n').map((x) => x.trim())
    .filter((x) => x && !/^\{.*\}$/.test(x))
  const missing = plain.filter((p) => !texts.includes(p))
  console.log(`${label}  (${r.id})`)
  console.log(`  duration ${r.duration}s   cues te ${cuesOf(te)} / en ${cuesOf(en)} / en_tr ${cuesOf(tr)}` +
    `   sung ${sung}   music ${music}`)
  console.log(`  plain lines ${plain.length}   lines with NO cue: ${missing.length}`)
  console.log(`  stored sha256 (16): te ${sha(te)}  en ${sha(en)}  en_tr ${sha(tr)}`)
  const idx = texts.map((t, i) => (t === MUSIC ? -1 : i)).filter((i) => i >= 0)
  const first = idx.length ? texts[idx[0]] : '-'
  const last = idx.length ? texts[idx[idx.length - 1]] : '-'
  console.log(`  first sung: ${first.slice(0, 34)}`)
  console.log(`  last sung : ${last.slice(0, 34)}`)
  console.log('')
}
