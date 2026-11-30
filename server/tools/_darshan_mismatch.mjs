// Scratch: why do the sync cues no longer match plain_lyrics? For each distinct
// sync text that is not an exact plain line, find the closest plain line and show a
// character-level diff, plus whether the difference is spacing or letters.
import fs from 'node:fs'

const TRACK = process.argv[2] || '72029c9c-9ed0-43c5-a0c0-f0744a98c61d'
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
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=title,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr,synced_lyrics`, { headers: H })).json()

const parse = (srt) => {
  const out = []
  for (const b of String(srt || '').replace(/\r/g, '').trim().split(/\n\n+/)) {
    const l = b.split('\n').filter((x) => x !== '')
    if (l.length < 2) continue
    const m = /^(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)/.exec(l[1])
    if (!m) continue
    out.push({ text: l.slice(2).join(' ').trim() })
  }
  return out
}
const MUSIC = /^\{\{.*\}\}$/
const plain = (s) => String(s || '').replace(/\r/g, '').split('\n').map((x) => x.trim())

const te = parse(r.synced_lyrics).filter((c) => !MUSIC.test(c.text))
const plainTe = plain(r.plain_lyrics)
const plainEn = plain(r.plain_lyrics_en)
const plainTr = plain(r.plain_lyrics_en_tr)
const plainRows = plainTe.map((t, i) => ({ t, i })).filter((x) => x.t && !/^\{.*\}$/.test(x.t))
const plainSet = new Set(plainRows.map((x) => x.t))

const lev = (a, b) => {
  const m = a.length, n = b.length
  let prev = Array.from({ length: n + 1 }, (_, j) => j)
  for (let i = 1; i <= m; i++) {
    const cur = [i]
    for (let j = 1; j <= n; j++) cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1))
    prev = cur
  }
  return prev[n]
}
// naive char diff: longest common prefix / suffix, then show the middle
const show = (a, b) => {
  let p = 0
  while (p < a.length && p < b.length && a[p] === b[p]) p++
  let s = 0
  while (s < a.length - p && s < b.length - p && a[a.length - 1 - s] === b[b.length - 1 - s]) s++
  const ax = a.slice(p, a.length - s), bx = b.slice(p, b.length - s)
  return { p, ax, bx, ctx: a.slice(Math.max(0, p - 6), Math.min(a.length, p + ax.length + 6)) }
}

const distinct = [...new Set(te.map((c) => c.text))]
const missing = distinct.filter((t) => !plainSet.has(t))
console.log(`${r.title}: ${te.length} sung cues, ${distinct.length} distinct texts`)
console.log(`distinct texts that are NOT exact plain lines: ${missing.length}\n`)

for (const t of missing) {
  let best = null
  for (const p of plainRows) {
    const d = lev(t, p.t)
    if (!best || d < best.d) best = { d, ...p }
  }
  if (!best) continue
  const { ax, bx, ctx } = show(best.t, t)
  const before = ax.replace(/\s/g, '␠')
  const after = bx.replace(/\s/g, '␠')
  console.log(`sync   ${t}`)
  console.log(`plain  ${best.t}    (row ${best.i + 1}, distance ${best.d})`)
  console.log(`diff   plain has "${before}"  ->  sync has "${after}"   near: …${ctx}…`)
  console.log(`english now : ${plainEn[best.i]}`)
  console.log(`translit now: ${plainTr[best.i]}\n`)
}
const occ = (t) => te.filter((c) => c.text === t).length
console.log('occurrences in the timeline:')
for (const t of missing) console.log(`  ${occ(t)}x  ${t}`)
