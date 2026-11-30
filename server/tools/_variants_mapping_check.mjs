// Scratch: is each English cue the translation of ITS OWN Telugu cue?
// For cue i: plain_lyrics index of te[i] -> plain_lyrics_en[k] must equal en[i].
// This is a stricter test than "every line is a verbatim plain line", because it
// catches text that is right but attached to the wrong cue.
import fs from 'node:fs'

const TRACK = process.argv[2]
if (!TRACK) { console.error('usage: node _variants_mapping_check.mjs <track_id>'); process.exit(2) }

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
const sel = 'title,duration,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr'
const [r] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${TRACK}&select=${sel}`, { headers: H })).json()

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
const MUSIC = /^\{\{.*\}\}$/
const TELUGU = /[\u0C00-\u0C7F]/
const rows = (s) => String(s || '').replace(/\r/g, '').split('\n').map((x) => x.trim())

const te = parse(r.synced_lyrics), en = parse(r.synced_lyrics_en), tr = parse(r.synced_lyrics_en_tr)
const rawTe = rows(r.plain_lyrics), rawEn = rows(r.plain_lyrics_en), rawTr = rows(r.plain_lyrics_en_tr)
// line-parallel index of every lyric row (skips blanks and {Section} headings)
const index = new Map()
rawTe.forEach((t, i) => {
  if (!t || /^\{.*\}$/.test(t)) return
  if (!index.has(t)) index.set(t, i)
})

console.log(`${r.title}   ${r.duration}s   te ${te.length} | en ${en.length} | en_tr ${tr.length}`)
console.log(`plain rows te ${rawTe.length} | en ${rawEn.length} | en_tr ${rawTr.length}   lyric index entries ${index.size}\n`)

let fail = 0
const check = (ok, label, detail = '') => { console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`); if (!ok) fail++ }

check(te.length === en.length && te.length === tr.length, 'all three columns carry the same cue count', `${te.length}/${en.length}/${tr.length}`)

let timeDrift = 0, maskDrift = 0, leak = 0, empty = 0, wrongEn = [], wrongTr = [], bannerDrift = []
for (let i = 0; i < te.length; i++) {
  const a = en[i], b = tr[i]
  if (!a || !b) { timeDrift++; continue }
  if (Math.abs(a.s - te[i].s) > 1e-6 || Math.abs(a.e - te[i].e) > 1e-6) timeDrift++
  if (Math.abs(b.s - te[i].s) > 1e-6 || Math.abs(b.e - te[i].e) > 1e-6) timeDrift++
  if (MUSIC.test(a.text) !== MUSIC.test(te[i].text) || MUSIC.test(b.text) !== MUSIC.test(te[i].text)) maskDrift++
  if (TELUGU.test(a.text) || TELUGU.test(b.text)) leak++
  if (!a.text.trim() || !b.text.trim()) empty++
  if (MUSIC.test(te[i].text)) {
    if (a.text !== te[i].text || b.text !== te[i].text) bannerDrift.push({ i: i + 1, te: te[i].text, en: a.text, tr: b.text })
    continue
  }
  const k = index.get(te[i].text)
  if (k === undefined) { wrongEn.push({ i: i + 1, why: 'telugu cue is not a plain line', te: te[i].text }); continue }
  const wantEn = (rawEn[k] || '').trim()
  const wantTr = (rawTr[k] || '').trim()
  if (a.text.trim() !== wantEn) wrongEn.push({ i: i + 1, te: te[i].text, got: a.text, want: wantEn })
  if (b.text.trim() !== wantTr) wrongTr.push({ i: i + 1, te: te[i].text, got: b.text, want: wantTr })
}

check(timeDrift === 0, 'start+end identical to the Telugu column at every index', `${timeDrift}`)
check(maskDrift === 0, 'music mask identical at every index', `${maskDrift}`)
check(leak === 0, 'no Telugu script in either English column', `${leak}`)
check(empty === 0, 'no empty cue in either English column', `${empty}`)
check(bannerDrift.length === 0, 'every music banner carries the same text in all three columns', `${bannerDrift.length} differ`)
check(wrongEn.length === 0, 'every English cue is the translation of ITS OWN Telugu cue', `${wrongEn.length} wrong`)
check(wrongTr.length === 0, 'every transliteration is the transliteration of ITS OWN Telugu cue', `${wrongTr.length} wrong`)

for (const w of wrongEn.slice(0, 12)) console.log(`   row ${w.i}: te ${JSON.stringify((w.te || '').slice(0, 22))}\n      got  ${JSON.stringify((w.got || '').slice(0, 60))}\n      want ${JSON.stringify((w.want || w.why || '').slice(0, 60))}`)
for (const w of wrongTr.slice(0, 6)) console.log(`   row ${w.i} transliteration:\n      got  ${JSON.stringify((w.got || '').slice(0, 60))}\n      want ${JSON.stringify((w.want || '').slice(0, 60))}`)
for (const w of bannerDrift.slice(0, 4)) console.log(`   row ${w.i} banner: te ${JSON.stringify(w.te)} en ${JSON.stringify(w.en)} tr ${JSON.stringify(w.tr)}`)

const musicCount = te.filter((c) => MUSIC.test(c.text)).length
console.log(`\nmusic banners ${musicCount}   sung ${te.length - musicCount}`)
console.log(`${fail ? fail + ' FINDING(S)' : 'ALL CHECKS PASSED'}`)
process.exitCode = fail ? 1 : 0
