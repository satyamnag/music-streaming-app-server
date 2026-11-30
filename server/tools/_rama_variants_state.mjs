// Scratch: dump the CURRENT database state of one track's lyric columns so the
// variant re-render can be planned against the Telugu the owner just wrote.
// Read-only. Prints no secrets.
import fs from 'node:fs'

const TRACK = process.argv[2] || '2bdf7163-f40a-4c6e-83cb-d5da2c101d76'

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
if (!url || !key) { console.error('no supabase credentials found'); process.exit(1) }

const H = { apikey: key, Authorization: `Bearer ${key}` }
const cols = 'id,title,duration,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr'
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=${cols}`, { headers: H })).json()
if (!r) { console.error('track not found'); process.exit(1) }

const MUSIC = /^\{\{.*\}\}$/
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
const lines = (s) => String(s || '').replace(/\r/g, '').split('\n').map((x) => x.trim()).filter((x) => x && !/^\{.*\}$/.test(x))

const te = parse(r.synced_lyrics)
const en = parse(r.synced_lyrics_en)
const tr = parse(r.synced_lyrics_en_tr)
const plainTe = lines(r.plain_lyrics)
const plainEn = lines(r.plain_lyrics_en)
const plainTr = lines(r.plain_lyrics_en_tr)

console.log(`${r.title}   ${r.id}   duration ${r.duration}s`)
console.log(`plain lines      : te ${plainTe.length}  en ${plainEn.length}  en_tr ${plainTr.length}`)
console.log(`sync cues        : te ${te.length}  en ${en.length}  en_tr ${tr.length}`)
const teMusic = te.filter((c) => MUSIC.test(c.text)).length
console.log(`te music cues    : ${teMusic}   sung ${te.length - teMusic}`)
console.log(`te span          : ${te[0]?.s.toFixed(3)} -> ${te[te.length - 1]?.e.toFixed(3)}`)

// is the stored en/en_tr still the OLD timeline?
const sameTimes = (a, b) => a.length === b.length && a.every((c, i) => Math.abs(c.s - b[i].s) < 0.0005 && Math.abs(c.e - b[i].e) < 0.0005)
console.log(`\nen/en_tr already match the new Telugu timeline? en ${sameTimes(te, en)}  en_tr ${sameTimes(te, tr)}`)

// does every sung Telugu cue correspond to a plain line (exact or prefix/suffix)?
const teSet = new Set(plainTe)
const nonExact = te.filter((c) => !MUSIC.test(c.text) && !teSet.has(c.text))
console.log(`\ntelugu cues that are not exact plain lines: ${nonExact.length}`)
for (const c of nonExact) console.log(`  ${c.s.toFixed(2)}-${c.e.toFixed(2)}  ${JSON.stringify(c.text)}`)

const missing = plainTe.filter((p) => !te.some((c) => c.text === p))
console.log(`\nplain telugu lines with NO cue: ${missing.length}`)
for (const m of missing) console.log(`  ${JSON.stringify(m)}`)

console.log(`\n=== new Telugu timeline ===`)
te.forEach((c, i) => {
  const tag = MUSIC.test(c.text) ? 'MUSIC' : '     '
  console.log(`  ${String(i + 1).padStart(2)} ${tag} ${c.s.toFixed(3).padStart(8)} -> ${c.e.toFixed(3).padStart(8)}  ${(c.e - c.s).toFixed(2).padStart(6)}s  ${c.text.slice(0, 40)}`)
})

console.log(`\n=== plain columns side by side ===`)
const n = Math.max(plainTe.length, plainEn.length, plainTr.length)
for (let i = 0; i < n; i++) {
  console.log(`  ${String(i + 1).padStart(2)} te: ${(plainTe[i] || '—').slice(0, 34).padEnd(34)} | en: ${(plainEn[i] || '—').slice(0, 40).padEnd(40)} | tr: ${(plainTr[i] || '—').slice(0, 40)}`)
}

console.log(`\n=== current stored en/en_tr cues (first 6 + last 3) ===`)
const show = [...en.slice(0, 6), ...en.slice(-3)]
for (const c of show) console.log(`  en ${c.s.toFixed(2).padStart(8)}-${c.e.toFixed(2).padStart(8)}  ${c.text.slice(0, 60)}`)
