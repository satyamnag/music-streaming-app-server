// Scratch: review rendered en / en_tr cues against the STORED Telugu timeline and the
// plain columns, side by side. Read-only: fetches the Telugu column, reads the rendered
// payload, prints nothing secret and writes nothing.
import fs from 'node:fs'

const TRACK = process.argv[2] || '2bdf7163-f40a-4c6e-83cb-d5da2c101d76'
const PAYLOAD = process.argv[3] || '_rama_variants/payload.json'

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
const sel = 'plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr,synced_lyrics'
const [row] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=${sel}`, { headers: H })).json()

const parse = (srt) => {
  const out = []
  for (const block of String(srt || '').replace(/\r/g, '').trim().split(/\n\n+/)) {
    const l = block.split('\n').filter((x) => x !== '')
    if (l.length < 2) continue
    const m = /^(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)/.exec(l[1])
    if (!m) continue
    const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000
    out.push({ s: t(1), e: t(5), text: l.slice(2).join(' ').trim() })
  }
  return out
}
const plain = (s) => String(s || '').replace(/\r/g, '').split('\n').map((x) => x.trim()).filter((x) => x && !/^\{.*\}$/.test(x))

const te = parse(row.synced_lyrics)
const P = JSON.parse(fs.readFileSync(PAYLOAD, 'utf8'))
const en = parse(P.synced_lyrics_en)
const tr = parse(P.synced_lyrics_en_tr)
const plainEn = plain(row.plain_lyrics_en)
const plainTr = plain(row.plain_lyrics_en_tr)
const plainTe = plain(row.plain_lyrics)

const MUSIC = /^\{\{.*\}\}$/
const TELUGU = /[\u0C00-\u0C7F]/
let problems = 0
const bad = (m) => { problems++; console.log('  PROBLEM: ' + m) }

console.log(`te ${te.length} cues | en ${en.length} | en_tr ${tr.length}   (plain lines te ${plainTe.length} en ${plainEn.length} en_tr ${plainTr.length})`)
console.log('\n  #    start      end  kind   telugu                        | english translation                      | transliteration')
te.forEach((c, i) => {
  const kind = MUSIC.test(c.text) ? 'MUSIC' : '     '
  console.log(`${String(i + 1).padStart(3)} ${c.s.toFixed(2).padStart(7)} ${c.e.toFixed(2).padStart(9)}  ${kind}  ${c.text.slice(0, 28).padEnd(28)} | ${(en[i]?.text || '<none>').slice(0, 40).padEnd(40)} | ${(tr[i]?.text || '<none>').slice(0, 36)}`)
})

console.log('\n=== checks ===')
if (en.length !== te.length) bad(`en has ${en.length} cues, te has ${te.length}`)
if (tr.length !== te.length) bad(`en_tr has ${tr.length} cues, te has ${te.length}`)
for (let i = 0; i < te.length; i++) {
  for (const [k, col] of [['en', en], ['en_tr', tr]]) {
    const c = col[i]
    if (!c) { bad(`${k} missing cue ${i + 1}`); continue }
    if (Math.abs(c.s - te[i].s) > 0.0005 || Math.abs(c.e - te[i].e) > 0.0005) bad(`${k} cue ${i + 1} time ${c.s}-${c.e} vs te ${te[i].s}-${te[i].e}`)
    if (MUSIC.test(c.text) !== MUSIC.test(te[i].text)) bad(`${k} cue ${i + 1} music mask differs`)
    if (TELUGU.test(c.text)) bad(`${k} cue ${i + 1} leaks Telugu: ${c.text}`)
    if (!c.text.trim()) bad(`${k} cue ${i + 1} empty`)
    if (MUSIC.test(te[i].text) && c.text !== te[i].text) bad(`${k} cue ${i + 1} banner not mirrored: ${JSON.stringify(c.text)}`)
  }
}
// each distinct sung variant text must be exactly one of the plain lines of its column
for (const [k, col, pl] of [['en', en, plainEn], ['en_tr', tr, plainTr]]) {
  const set = [...new Set(col.filter((c) => !MUSIC.test(c.text)).map((c) => c.text))]
  const foreign = set.filter((s) => !pl.includes(s))
  console.log(`  ${k}: ${set.length} distinct sung texts; not verbatim plain lines: ${foreign.length}`)
  for (const f of foreign) bad(`${k} cue text not in its plain column: ${JSON.stringify(f)}`)
}
const musicTe = te.filter((c) => MUSIC.test(c.text)).length
console.log(`  music cues: te ${musicTe}  en ${en.filter((c) => MUSIC.test(c.text)).length}  en_tr ${tr.filter((c) => MUSIC.test(c.text)).length}`)
console.log(problems ? `\n${problems} PROBLEM(S)` : '\nNO PROBLEMS: identical timeline, identical music mask, banners mirrored, no Telugu leak, nothing empty, every text a verbatim plain line.')
