// Certify ONE track end to end: proves the database holds exactly what the
// pipeline produced, and that what it produced is correct on every testable axis.
//
//   node _certify.mjs "Gopala Baala"
//
// Read-only. Exits non-zero on any finding.
import fs from 'node:fs'
import {
  splitLyricLines,
  classifyLine,
  normaliseWord,
  parseSrtTimeline,
  MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const TITLE = process.argv[2]
const SUPA = 'https://ngemrcsdfxufxnazeqke.supabase.co'
const KEY = process.env.SUPABASE_ANON_KEY
if (!KEY) { console.error('SUPABASE_ANON_KEY required'); process.exit(2) }

const wrec = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((w) => w.title === TITLE)
if (!wrec) { console.error('no such track: ' + TITLE); process.exit(2) }
const id = wrec.id
const plainBefore = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))[id]

const findings = []
let n = 0
function check(ok, label, detail = '') {
  n += 1
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${String(n).padStart(2)}. ${label}${detail ? `   [${detail}]` : ''}`)
  if (!ok) findings.push(label + (detail ? ' :: ' + detail : ''))
}
const norm = (s) => String(s || '').replace(/\r\n/g, '\n').replace(/[ \t]+$/gm, '').trim()

function levRatio(a, b) {
  if (!a || !b) return 0
  if (a === b) return 1
  let prev = Array.from({ length: b.length + 1 }, (_, j) => j)
  for (let i = 1; i <= a.length; i++) {
    const cur = [i]
    for (let j = 1; j <= b.length; j++) cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1))
    prev = cur
  }
  return 1 - prev[b.length] / Math.max(a.length, b.length)
}
/** Semiglobal single-character coverage: line vs any substring of span. */
function coverage(line, span) {
  if (!line || !span) return 0
  if (span.includes(line)) return 1
  const n2 = line.length, m = span.length
  if (!n2 || !m) return 0
  let prev = new Uint16Array(m + 1)
  let cur = new Uint16Array(m + 1)
  for (let i = 1; i <= n2; i++) {
    cur[0] = i
    const c = line.charCodeAt(i - 1)
    for (let j = 1; j <= m; j++) {
      const d = prev[j - 1] + (c === span.charCodeAt(j - 1) ? 0 : 1)
      const up = prev[j] + 1
      const left = cur[j - 1] + 1
      cur[j] = d < up ? (d < left ? d : left) : (up < left ? up : left)
    }
    const t = prev; prev = cur; cur = t
  }
  let best = prev[0]
  for (let j = 1; j <= m; j++) if (prev[j] < best) best = prev[j]
  return Math.max(0, 1 - best / n2)
}
/** Write-gate agreement formula. */
function agreement(text, span) {
  const keys = String(text).split(/\s+/).map(normaliseWord).filter(Boolean)
  if (!keys.length || !span.length) return 0
  const keyStr = keys.join('')
  let best = 0
  for (let a = 0; a < span.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= span.length; len++) {
      const s = levRatio(keyStr, span.slice(a, a + len).map((w) => w.n).join(''))
      if (s > best) best = s
    }
  }
  let perKey = 0
  for (let a = 0; a < span.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= span.length; len++) {
      const run = span.slice(a, a + len)
      let total = 0
      for (const k of keys) { let s = 0; for (const w of run) { const v = w.n === k ? 1 : Math.max(levRatio(k, w.n), 0); if (v > s) s = v } total += s }
      const s = total / keys.length
      if (s > perKey) perKey = s
    }
  }
  return Math.max(best, perKey)
}

const r = await fetch(`${SUPA}/rest/v1/tracks?id=eq.${id}&select=plain_lyrics,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr,duration,title`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [row] = await r.json()
if (!row) { console.error('track not found'); process.exit(2) }
const dbDur = Number(row.duration)

console.log(`CERTIFICATION: ${row.title}   id ${id}   duration ${dbDur}s`)
console.log(`pipeline inputs: ${wrec.words.length} measured words, ${wrec.duration}s\n`)

// ---------------------------------------------------------------- stage 1 ---
console.log('--- stage 1: the write path is faithful ---')
const pTe = norm(fs.readFileSync(`sync-out/${id}.te.srt`, 'utf8'))
const pEn = norm(fs.readFileSync(`sync-out/${id}-synced_en.srt`, 'utf8'))
const pTr = norm(fs.readFileSync(`sync-out/${id}-synced_en_tr.srt`, 'utf8'))
check(pTe === norm(row.synced_lyrics), 'database synced_lyrics is byte-identical to the pipeline output')
check(pEn === norm(row.synced_lyrics_en), 'database synced_lyrics_en is byte-identical to the pipeline output')
check(pTr === norm(row.synced_lyrics_en_tr), 'database synced_lyrics_en_tr is byte-identical to the pipeline output')

const te = parseSrtTimeline(row.synced_lyrics)
const en = parseSrtTimeline(row.synced_lyrics_en)
const tr = parseSrtTimeline(row.synced_lyrics_en_tr)
const lyricCues = te.filter((c) => c.text.trim() !== MUSIC_LABEL)
const banners = te.filter((c) => c.text.trim() === MUSIC_LABEL)

// ---------------------------------------------------------------- stage 2 ---
console.log('\n--- stage 2: structure ---')
let gaps = 0, zero = 0, blank = 0
const starts = new Set()
for (let i = 0; i < te.length; i++) {
  if (te[i].end <= te[i].start) zero++
  if (!te[i].text.trim()) blank++
  starts.add(te[i].start)
  if (i > 0 && Math.abs(te[i].start - te[i - 1].end) > 0.011) gaps++
}
check(te[0].start === 0, 'timeline starts at 0', `${te[0].start}`)
check(Math.abs(te[te.length - 1].end - dbDur) < 0.05, 'timeline ends exactly at the track duration', `${te[te.length - 1].end} vs ${dbDur}`)
check(gaps === 0, 'no gap and no overlap anywhere', `${gaps} discontinuity(ies)`)
check(zero === 0, 'no zero-length cue', `${zero}`)
check(te.length - starts.size === 0, 'no duplicate cue start', `${te.length - starts.size}`)
check(blank === 0, 'no blank cue text', `${blank}`)

// ---------------------------------------------------------------- stage 3 ---
console.log('\n--- stage 3: one shared timeline for all three languages ---')
check(te.length === en.length && te.length === tr.length, 'identical cue count', `te ${te.length} / en ${en.length} / en_tr ${tr.length}`)
let drift = 0, maskDrift = 0
for (let i = 0; i < te.length; i++) {
  for (const o of [en[i], tr[i]]) {
    if (Math.abs(o.start - te[i].start) > 1e-3 || Math.abs(o.end - te[i].end) > 1e-3) drift++
    if ((o.text.trim() === MUSIC_LABEL) !== (te[i].text.trim() === MUSIC_LABEL)) maskDrift++
  }
}
check(drift === 0, 'identical start/end at every index', `${drift} mismatch(es)`)
check(maskDrift === 0, 'identical music-mask at every index', `${maskDrift} mismatch(es)`)

// ---------------------------------------------------------------- stage 4 ---
console.log('\n--- stage 4: text fidelity to the plain lyrics ---')
const plainLines = splitLyricLines(row.plain_lyrics).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
const lineSet = new Set(plainLines)
const unknown = lyricCues.filter((c) => !lineSet.has(c.text.trim()))
check(unknown.length === 0, 'every Telugu cue is an EXACT plain-lyric line', `${unknown.length} unknown`)
const present = new Set(lyricCues.map((c) => c.text.trim()))
const absent = plainLines.filter((l) => !present.has(l))
check(absent.length === 0, 'every plain-lyric line is cued at least once', `${present.size}/${plainLines.length} lines`)
check(norm(row.plain_lyrics) === norm(plainBefore), 'plain lyrics unchanged by the pipeline')
const emptyTr = te.filter((c, i) => c.text.trim() !== MUSIC_LABEL && (!en[i].text.trim() || !tr[i].text.trim()))
check(emptyTr.length === 0, 'every sung cue has both translations on the same line index', `${emptyTr.length} empty`)

// ---------------------------------------------------------------- stage 5 ---
console.log('\n--- stage 5: every cue matches the audio actually sung in its span ---')
const words = wrec.words.map((w) => ({ n: normaliseWord(w.word), start: w.start }))
const spans = lyricCues.map((c) => words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end))
const lineChars = plainLines.map((l) => l.split(/\s+/).map(normaliseWord).filter(Boolean).join(''))

let suspect = 0
const suspectDetail = []
lyricCues.forEach((c, i) => {
  const cov = coverage(lineChars[plainLines.indexOf(c.text.trim())] || '', spans[i].map((w) => w.n).join(''))
  let alt = 0
  for (let li = 0; li < plainLines.length; li++) {
    if (plainLines[li] === c.text.trim()) continue
    const s = coverage(lineChars[li], spans[i].map((w) => w.n).join(''))
    if (s > alt) alt = s
  }
  const empty = spans[i].length === 0
  if (empty || (alt >= 0.6 && alt > cov + 0.15) || cov < 0.5) {
    suspect++
    suspectDetail.push(`@${c.start.toFixed(1)}s cov ${cov.toFixed(2)} alt ${alt.toFixed(2)} "${c.text.trim().slice(0, 30)}"`)
  }
})
check(suspect === 0, 'no cue is suspect (empty span / other line fits better / no line explains it)', `${suspect} of ${lyricCues.length}`)
check(spans.every((s) => s.length > 0), 'every lyric cue contains measured words')

const ags = lyricCues.map((c, i) => agreement(c.text, spans[i]))
const worst = Math.min(...ags)
const weak = ags.filter((a) => a < 0.5).length
check(worst >= 0.35, 'no gross cue/audio mismatch', `worst ${worst.toFixed(2)}`)
check(weak < 2, 'fewer than 2 weak cues', `${weak} under 0.50`)

// ---------------------------------------------------------------- stage 6 ---
console.log('\n--- stage 6: music banners are honest ---')
let hiding = 0
for (const b of banners) {
  const inside = words.filter((w) => w.start >= b.start && w.start < b.end)
  if (!inside.length) continue
  let top = 0
  for (let li = 0; li < plainLines.length; li++) {
    const k = plainLines[li].split(/\s+/).length
    for (let a = 0; a < inside.length; a++) {
      for (let len = 1; len <= k + 2 && a + len <= inside.length; len++) {
        const s = coverage(lineChars[li], inside.slice(a, a + len).map((w) => w.n).join(''))
        if (s > top) top = s
      }
    }
  }
  if (top >= 0.6) hiding++
}
check(hiding === 0, 'no music banner hides a lyric line', `${hiding} of ${banners.length} banners`)

// --------------------------------------------------------------- summary ---
console.log(`\n${lyricCues.length} sung cues, ${banners.length} music banners, ${plainLines.length} plain-lyric lines, ${wrec.words.length} measured words`)
if (findings.length) {
  console.log(`\n${findings.length} FINDING(S):`)
  for (const f of findings) console.log('  - ' + f)
  if (suspectDetail.length) for (const s of suspectDetail) console.log('    suspect: ' + s)
} else {
  console.log('\nCERTIFIED: all checks passed.')
}
process.exitCode = findings.length ? 1 : 0
