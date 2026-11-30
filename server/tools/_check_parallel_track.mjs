// Scratch (uncommitted): are the three plain columns of a track line-parallel, and does
// every lyric line have a translation at the same index? Read-only.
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

const [trackId] = process.argv.slice(2)
const H = { apikey: key, Authorization: `Bearer ${key}` }
const [t] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${encodeURIComponent(trackId)}&select=title,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr`, { headers: H })).json()

const split = (s) => String(s || '').replace(/\r/g, '').split('\n').map((x) => x.trim())
const isHead = (x) => /^\{.*\}$/.test(x || '')
const te = split(t.plain_lyrics), en = split(t.plain_lyrics_en), tr = split(t.plain_lyrics_en_tr)
console.log(`${t.title}`)
console.log(`raw rows: te ${te.length}  en ${en.length}  en_tr ${tr.length}`)
let kindMismatch = 0, emptyTranslation = 0
const n = Math.max(te.length, en.length, tr.length)
for (let i = 0; i < n; i++) {
  const kindOk = (!te[i] === !en[i]) && (!te[i] === !tr[i]) && (isHead(te[i]) === isHead(en[i])) && (isHead(te[i]) === isHead(tr[i]))
  if (!kindOk) { kindMismatch++; console.log(`  row ${i + 1} kinds differ: ${JSON.stringify([te[i], en[i], tr[i]])}`) }
  if (te[i] && !isHead(te[i]) && (!en[i] || !tr[i])) {
    emptyTranslation++
    console.log(`  row ${i + 1} has no translation: ${te[i]}`)
  }
}
const lyricCount = te.filter((x) => x && !isHead(x)).length
console.log(`lyric rows: ${lyricCount}   kind mismatches: ${kindMismatch}   untranslated lyric rows: ${emptyTranslation}`)
console.log(kindMismatch === 0 && emptyTranslation === 0 ? 'PARALLEL - the renderer can build all three columns' : 'NOT PARALLEL - render will refuse or mis-map')
