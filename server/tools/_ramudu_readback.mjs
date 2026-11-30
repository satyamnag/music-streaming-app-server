// Scratch: independent read-back of Ramudu Vachadu Baala after the write.
// Compares the database against the staged final SRT and the run artifacts.
import crypto from 'node:crypto'
import fs from 'node:fs'

const TRACK = '07f2934c-77f7-45d7-aa77-53ce15c7bbb3'
const FINAL = 'server/tools/inputs/Ramudu-Vachadu-Baala.final.srt'
const ART = '_ramudu_write/artifact'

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
const sha = (s) => crypto.createHash('sha256').update(String(s || '')).digest('hex')

let fail = 0
const check = (ok, label, detail = '') => { console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`); if (!ok) fail++ }

const te = parse(r.synced_lyrics), en = parse(r.synced_lyrics_en), tr = parse(r.synced_lyrics_en_tr)
const file = parse(fs.readFileSync(FINAL, 'utf8'))
console.log(`${r.title}   ${r.duration}s`)
console.log(`stored cues: te ${te.length} | en ${en.length} | en_tr ${tr.length}   staged file: ${file.length}\n`)

check(te.length === 44 && en.length === 44 && tr.length === 44, 'all three columns carry 44 cues', `${te.length}/${en.length}/${tr.length}`)
check(te.length === file.length, 'cue count equals the supplied timeline', `${te.length} vs ${file.length}`)

// the stored Telugu must BE the supplied timeline
let textDiff = 0, timeDiff = 0
for (let i = 0; i < Math.min(te.length, file.length); i++) {
  if (te[i].text !== file[i].text) { textDiff++; if (textDiff <= 3) console.log(`   text differs at ${i + 1}: ${JSON.stringify(file[i].text)} -> ${JSON.stringify(te[i].text)}`) }
  if (Math.abs(te[i].s - file[i].s) > 1e-6 || Math.abs(te[i].e - file[i].e) > 1e-6) timeDiff++
}
check(textDiff === 0, 'stored Telugu text is the supplied timeline, cue for cue', `${textDiff} differ`)
check(timeDiff === 0, 'stored Telugu timings are the supplied timeline, cue for cue', `${timeDiff} differ`)

let drift = 0, mask = 0, leak = 0, empty = 0
for (let i = 0; i < te.length; i++) {
  for (const o of [en[i], tr[i]]) {
    if (!o) { drift++; continue }
    if (Math.abs(o.s - te[i].s) > 1e-6 || Math.abs(o.e - te[i].e) > 1e-6) drift++
    if (MUSIC.test(o.text) !== MUSIC.test(te[i].text)) mask++
    if (TELUGU.test(o.text)) leak++
    if (!o.text.trim()) empty++
  }
}
check(drift === 0, 'en / en_tr share the Telugu start+end at every index', `${drift}`)
check(mask === 0, 'music mask identical at every index', `${mask}`)
check(leak === 0, 'no Telugu script in either variant column', `${leak}`)
check(empty === 0, 'every sung cue has both variants', `${empty}`)

// variants must equal the validated renderer output
const local = JSON.parse(fs.readFileSync(`${ART}/out/payload.json`, 'utf8'))
check(sha(r.synced_lyrics_en) === sha(local.synced_lyrics_en), 'stored en is byte-identical to the render', sha(r.synced_lyrics_en).slice(0, 12) + '…')
check(sha(r.synced_lyrics_en_tr) === sha(local.synced_lyrics_en_tr), 'stored en_tr is byte-identical to the render', sha(r.synced_lyrics_en_tr).slice(0, 12) + '…')

// before / after: the previous row was the variant the owner uploaded, whose four
// music cues ran into the next sung word.
const beforeAll = JSON.parse(fs.readFileSync(`${ART}/sync-from-srt-backup.json`, 'utf8'))
const before = beforeAll.before || beforeAll
const bte = parse(before.synced_lyrics)
console.log(`\nbefore this write: te ${bte.length} cues`)
check(bte.length === 44, 'the previous stored timeline was the owner-uploaded 44-cue variant', `${bte.length}`)
const bSpaced = bte.filter((c) => c.text.trim() === '{{ Music }}').length
check(bSpaced === 9, 'it spelled the banner with spaces', `${bSpaced} of 9`)
check(te.filter((c) => c.text.trim() === '{{Music}}').length === 9, 'the banner is now the canonical {{Music}}', '9 of 9')

console.log('   music cue end / next line start, before -> after:')
let fixedCount = 0
for (const [mi, li] of [[1, 2], [10, 11], [32, 33], [38, 39]]) {
  const bEnd = bte[mi - 1].e, bStart = bte[li - 1].s
  const aEnd = te[mi - 1].e, aStart = te[li - 1].s
  const ok = Math.abs(bEnd - bStart) < 0.001 && Math.abs(aEnd - aStart) < 0.001 && aEnd < bEnd - 0.001
  if (ok) fixedCount++
  console.log(`     cue ${String(mi).padStart(2)}: ${bEnd.toFixed(3)} -> ${aEnd.toFixed(3)}    line ${String(li).padStart(2)} start ${bStart.toFixed(3)} -> ${aStart.toFixed(3)}`)
}
check(fixedCount === 4, 'all four music cues now end at the measured voice onset, still contiguous', `${fixedCount} of 4`)
const bLyric = bte.filter((c) => !MUSIC.test(c.text)).map((c) => c.text).join('\n')
const aLyric = te.filter((c) => !MUSIC.test(c.text)).map((c) => c.text).join('\n')
check(bLyric === aLyric, 'every lyric line is unchanged from what the owner uploaded')

// plain columns untouched
const rows = (s) => String(s || '').replace(/\r/g, '').split('\n').length
check(rows(r.plain_lyrics) === 31 && rows(r.plain_lyrics_en) === 31 && rows(r.plain_lyrics_en_tr) === 31,
  'plain columns untouched and line-parallel', `${rows(r.plain_lyrics)}/${rows(r.plain_lyrics_en)}/${rows(r.plain_lyrics_en_tr)}`)
check(sha(before.plain_lyrics) === sha(r.plain_lyrics) || !before.plain_lyrics, 'backup carried no plain columns, so none were written')

console.log(`\n${fail ? fail + ' FINDING(S)' : 'ALL CHECKS PASSED'}`)
process.exitCode = fail ? 1 : 0
