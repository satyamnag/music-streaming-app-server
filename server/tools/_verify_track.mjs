// Read-back verification for one track: proves the STORED sync lyrics are correct.
// Read-only. Exits non-zero on any finding.
//
//   node _verify_track.mjs "Gopala Baala"
import fs from 'node:fs'
import {
  splitLyricLines,
  classifyLine,
  normaliseWord,
  wordSimilarity,
  parseSrtTimeline,
  MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const TITLE = process.argv[2]
const SUPA = 'https://ngemrcsdfxufxnazeqke.supabase.co'
const KEY = process.env.SUPABASE_ANON_KEY
if (!KEY) { console.error('SUPABASE_ANON_KEY required'); process.exit(2) }

const wrec = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((x) => x.title === TITLE)
if (!wrec) { console.error('no whisper words for ' + TITLE); process.exit(2) }
const words = wrec.words.map((w) => ({ n: normaliseWord(w.word), start: w.start, end: w.end }))
const cachedPlain = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))[wrec.id]

const r = await fetch(`${SUPA}/rest/v1/tracks?id=eq.${wrec.id}&select=plain_lyrics,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr,duration`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [row] = await r.json()
if (!row) { console.error('track not found'); process.exit(2) }

const findings = []
const note = (ok, label, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '  ' + detail : ''}`)
  if (!ok) findings.push(label + (detail ? ': ' + detail : ''))
}

// --- 1. plain lyrics untouched --------------------------------------------
note(row.plain_lyrics === cachedPlain, 'plain lyrics unchanged (source of truth)',
  row.plain_lyrics === cachedPlain ? '' : 'stored plain_lyrics differs from the pre-write copy')

// --- 2. the three columns share one timeline ------------------------------
const te = parseSrtTimeline(row.synced_lyrics || '')
const en = parseSrtTimeline(row.synced_lyrics_en || '')
const tr = parseSrtTimeline(row.synced_lyrics_en_tr || '')
console.log(`\ncue counts: te=${te.length} en=${en.length} en_tr=${tr.length}`)
note(te.length === en.length && te.length === tr.length, 'all three columns have the same cue count')
let drift = 0
const n = Math.min(te.length, en.length, tr.length)
for (let i = 0; i < n; i++) {
  for (const o of [en[i], tr[i]]) {
    if (Math.abs(o.start - te[i].start) > 1e-3 || Math.abs(o.end - te[i].end) > 1e-3) drift++
    if ((o.text.trim() === MUSIC_LABEL) !== (te[i].text.trim() === MUSIC_LABEL)) drift++
  }
}
note(drift === 0, 'identical start/end per index across columns', drift ? `${drift} mismatch(es)` : '')

// --- 3. structure ---------------------------------------------------------
const lyricCues = te.filter((c) => c.text.trim() !== MUSIC_LABEL)
let gaps = 0, zero = 0, dup = 0, blank = 0
for (let i = 0; i < te.length; i++) {
  if (te[i].end <= te[i].start) zero++
  if (!te[i].text.trim()) blank++
  if (i > 0) {
    const d = te[i].start - te[i - 1].end
    if (Math.abs(d) > 0.011) gaps++
    if (Math.abs(te[i].start - te[i - 1].start) < 1e-6) dup++
  }
}
const dur = row.duration
note(te[0].start === 0, 'timeline starts at 0', `first=${te[0].start}`)
note(Math.abs(te[te.length - 1].end - dur) < 0.05, 'timeline ends at the track duration', `last=${te[te.length - 1].end} dur=${dur}`)
note(gaps === 0, 'no gaps or overlaps', gaps ? `${gaps} discontinuit(ies)` : '')
note(zero === 0, 'no zero-length cue', zero ? `${zero} cue(s)` : '')
note(dup === 0, 'no duplicate cue start', dup ? `${dup} cue(s)` : '')
note(blank === 0, 'no blank cue text', blank ? `${blank} cue(s)` : '')
note(lyricCues.length > 0, 'has lyric cues', `${lyricCues.length} lyric / ${te.length - lyricCues.length} music`)

// --- 4. Telugu text is the author's exact text ----------------------------
const plainLines = splitLyricLines(row.plain_lyrics)
  .map((l) => String(l).trim())
  .filter((l) => classifyLine(l) === 'lyric')
const lineSet = new Set(plainLines)
const unknown = lyricCues.filter((c) => !lineSet.has(c.text.trim()))
note(unknown.length === 0, "every Telugu cue is an exact plain-lyric line",
  unknown.length ? unknown.slice(0, 3).map((c) => JSON.stringify(c.text)).join(', ') : '')
const present = new Set(lyricCues.map((c) => c.text.trim()))
const absent = plainLines.filter((l) => !present.has(l))
note(absent.length === 0, 'every plain-lyric line is cued at least once',
  absent.length ? absent.map((l) => l.slice(0, 24)).join(' | ') : `${present.size}/${plainLines.length} lines`)

// --- 5. cue text agrees with the audio actually sung in its span ----------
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
const sim = (a, b) => (a === b ? 1 : Math.max(wordSimilarity(a, b), levRatio(a, b)))
// Same formula and same thresholds as the write gate in sync-all-tracks.mjs:
// agreement = max(concatenated character similarity, per-key mean) over any
// contiguous run of measured words inside the cue's span.
function bestRunAgreement(text, span) {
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
  let perKeyBest = 0
  for (let a = 0; a < span.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= span.length; len++) {
      const run = span.slice(a, a + len)
      let total = 0
      for (const k of keys) { let s = 0; for (const w of run) { const v = sim(k, w.n); if (v > s) s = v } total += s }
      const s = total / keys.length
      if (s > perKeyBest) perKeyBest = s
    }
  }
  return Math.max(best, perKeyBest)
}
const scored = lyricCues.map((c) => {
  const span = words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end)
  return { cue: c, agreement: bestRunAgreement(c.text, span), words: span.length }
})
const worst = scored.reduce((a, b) => (b.agreement < a.agreement ? b : a))
const weak = scored.filter((s) => s.agreement < 0.5)
note(worst.agreement >= 0.35, 'no gross cue/audio mismatch anywhere', `worst ${worst.agreement.toFixed(2)} at ${worst.cue.start.toFixed(1)}s "${worst.cue.text.slice(0, 26)}"`)
note(weak.length < 2, 'fewer than 2 weak cues (gate rule)', `${weak.length} cue(s) under 0.50`)
const empty = scored.filter((s) => s.words === 0)
note(empty.length === 0, 'every lyric cue contains measured words', empty.length ? empty.map((s) => s.cue.start.toFixed(1)).join(', ') : '')

// --- 6. no music banner hides sung lyric words ----------------------------
const banners = te.filter((c) => c.text.trim() === MUSIC_LABEL)
let hiding = 0
for (const b of banners) {
  const inside = words.filter((w) => w.start >= b.start && w.start < b.end)
  if (!inside.length) continue
  let top = 0
  for (const L of plainLines) {
    const k = L.split(/\s+/).filter(Boolean).length
    for (let a = 0; a < inside.length; a++) {
      for (let len = 1; len <= k + 2 && a + len <= inside.length; len++) {
        const s = bestRunAgreement(L, inside.slice(a, a + len))
        if (s > top) top = s
      }
    }
  }
  if (top >= 0.45) { hiding++; console.log(`   banner ${b.start.toFixed(1)}-${b.end.toFixed(1)} hides a line (fit ${top.toFixed(2)})`) }
}
note(hiding === 0, 'no music banner hides a lyric line', `${banners.length} banner(s) checked`)

console.log(`\n${findings.length ? findings.length + ' FINDING(S)' : 'ALL CHECKS PASSED'}`)
process.exitCode = findings.length ? 1 : 0
