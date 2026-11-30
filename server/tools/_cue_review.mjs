// Read-only per-cue review, comparing the STORED timeline with the PROPOSED one.
//
// The write gate rejects a track when 2+ cues score under 0.5 against the
// transcription. That metric compares the line's text to the span's text word by
// word, so a mantra where whisper merges heavily scores low even when the cue is
// CORRECT. This separates the two cases with a stricter test:
//
//   coverage  semiglobal (free start/end) character alignment of a line against a
//             span. Merging inside/between words still scores high because word
//             boundaries are irrelevant; a different line does not.
//   suspect   a cue is SUSPECT only when its span is empty, when ANOTHER lyric
//             line explains the span clearly better (the wrong line would be
//             displayed while that audio plays), or when no line explains it.
//
//   node _cue_review.mjs <report.json> <filesDir>
import fs from 'node:fs'
import {
  splitLyricLines,
  classifyLine,
  normaliseWord,
  parseSrtTimeline,
  MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY || process.env.KEY
const REPORT = process.argv[2]
const FILES_DIR = process.argv[3]

/** Semiglobal character coverage: line vs any substring of span. */
function coverage(line, span) {
  if (!line || !span) return 0
  if (span.includes(line)) return 1
  const n = line.length, m = span.length
  if (!n || !m) return 0
  let prev = new Uint16Array(m + 1)
  let cur = new Uint16Array(m + 1)
  for (let i = 1; i <= n; i++) {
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
  return Math.max(0, 1 - best / n)
}

const median = (a) => {
  if (!a.length) return 0
  const s = a.slice().sort((x, y) => x - y)
  return s[Math.floor((s.length - 1) / 2)]
}

function analyse(srtText, plain, words, lines) {
  const cues = parseSrtTimeline(srtText)
  const lyricCues = cues.filter((c) => c.text.trim() !== MUSIC_LABEL)
  const lineChars = lines.map((l) => l.split(/\s+/).map(normaliseWord).filter(Boolean).join(''))
  const spans = lyricCues.map((c) => words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end).map((w) => w.n).join(''))
  const self = lyricCues.map((c, i) => {
    const idx = lines.indexOf(c.text.trim())
    return coverage(idx >= 0 ? lineChars[idx] : c.text.trim().split(/\s+/).filter(Boolean).join(''), spans[i])
  })
  const suspects = []
  lyricCues.forEach((c, i) => {
    let alt = { score: 0, line: null }
    for (let li = 0; li < lines.length; li++) {
      if (lines[li] === c.text.trim()) continue
      const s = coverage(lineChars[li], spans[i])
      if (s > alt.score) alt = { score: s, line: lines[li] }
    }
    if (!spans[i]) { suspects.push({ at: c.start, kind: 'empty span', cov: self[i], alt: alt.score, text: c.text.trim() }); return }
    if (alt.score >= 0.6 && alt.score > self[i] + 0.15) {
      suspects.push({ at: c.start, kind: 'other line fits better', cov: self[i], alt: alt.score, text: c.text.trim(), other: alt.line })
    } else if (self[i] < 0.5) {
      suspects.push({ at: c.start, kind: 'no line explains this span', cov: self[i], alt: alt.score, text: c.text.trim() })
    }
  })
  return { cues: lyricCues.length, suspects, median: median(self), lowAgree: self.filter((s) => s < 0.5).length }
}

const report = JSON.parse(fs.readFileSync(REPORT, 'utf8'))
const whisper = new Map(JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).map((w) => [w.id, w]))
const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))

const rows = []
for (const d of report.detail.filter((x) => x.status === 'skip')) {
  const wrec = whisper.get(d.id)
  const plain = plainCache[d.id]
  const file = `${FILES_DIR}/${d.id}.srt`
  if (!wrec || !plain || !fs.existsSync(file)) continue
  const words = wrec.words.map((w) => ({ n: normaliseWord(w.word), start: w.start }))
  const lines = splitLyricLines(plain).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')

  const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${d.id}&select=synced_lyrics`, {
    headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
  })
  const [row] = await r.json()
  const oldR = analyse(row.synced_lyrics || '', plain, words, lines)
  const newR = analyse(fs.readFileSync(file, 'utf8'), plain, words, lines)
  rows.push({ title: wrec.title, old: oldR, new: newR, reason: d.reason || '' })
}

rows.sort((a, b) => (b.old.suspects.length - b.new.suspects.length))
console.log('  old suspect  new suspect   cues old->new   median cov old->new   track')
for (const r of rows) {
  console.log(`  ${String(r.old.suspects.length).padStart(11)}  ${String(r.new.suspects.length).padStart(11)}   ${String(r.old.cues).padStart(3)} -> ${String(r.new.cues).padStart(3)}      ${r.old.median.toFixed(2)} -> ${r.new.median.toFixed(2)}        ${r.title.slice(0, 30)}`)
}
const totOld = rows.reduce((a, r) => a + r.old.suspects.length, 0)
const totNew = rows.reduce((a, r) => a + r.new.suspects.length, 0)
console.log(`\nTOTAL suspect cues: stored ${totOld}  ->  proposed ${totNew}`)
const cleanNew = rows.filter((r) => r.new.suspects.length === 0)
console.log(`tracks whose PROPOSED timeline has zero suspect cues: ${cleanNew.length}`)
for (const r of cleanNew) console.log(`  ${r.title}  (stored had ${r.old.suspects.length})`)

console.log('\n--- detail: proposed suspects, per track ---')
for (const r of rows.filter((x) => x.new.suspects.length)) {
  console.log(`\n${r.title}  (${r.new.suspects.length} suspect of ${r.new.cues} cues)  reason: ${r.reason}`)
  for (const s of r.new.suspects.slice(0, 8)) {
    console.log(`   @${s.at.toFixed(1)} ${s.kind}  cov ${s.cov.toFixed(2)} alt ${s.alt.toFixed(2)}  "${s.text.slice(0, 36)}"${s.other ? `  other: "${s.other.slice(0, 26)}"` : ''}`)
  }
}
fs.writeFileSync('_cue-review-compare.json', JSON.stringify(rows, null, 1), 'utf8')
