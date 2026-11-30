// Scratch: dump the three plain lyric columns of a track side by side, line-parallel.
import fs from 'node:fs'

const TRACK = process.argv[2] || '07f2934c-77f7-45d7-aa77-53ce15c7bbb3'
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
console.log(`${r.title}\nrows: te ${te.length} | en ${en.length} | en_tr ${tr.length}\n`)
console.log('row  telugu                              | english translation                        | transliteration')
const n = Math.max(te.length, en.length, tr.length)
for (let i = 0; i < n; i++) {
  console.log(`${String(i + 1).padStart(3)}  ${(te[i] ?? '—').slice(0, 34).padEnd(34)} | ${(en[i] ?? '—').slice(0, 42).padEnd(42)} | ${(tr[i] ?? '—').slice(0, 34)}`)
}
// the duplicate Telugu row: are its English rows identical too?
const counts = new Map()
te.forEach((l, i) => { const k = l.trim(); if (!k) return; counts.set(k, [...(counts.get(k) || []), i]) })
console.log('\nduplicated telugu rows and their parallel english rows:')
for (const [k, idx] of counts) {
  if (idx.length < 2) continue
  console.log(`  ${JSON.stringify(k)} at rows ${idx.map((i) => i + 1).join(', ')}`)
  for (const i of idx) console.log(`     row ${i + 1}: en ${JSON.stringify(en[i])}  |  en_tr ${JSON.stringify(tr[i])}`)
  const sameEn = new Set(idx.map((i) => (en[i] || '').trim())).size === 1
  console.log(`     english rows identical: ${sameEn}`)
}
