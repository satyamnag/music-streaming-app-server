// Read-only diagnostic: does any {{Music}} banner contain words that match a
// lyric line? A banner must only cover instrumental / non-lyric audio.
//
//   node _banner_check.mjs <title> [srtFile]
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
const SRT = process.argv[3]
const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))
const tr = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((x) => x.title === TITLE)
if (!tr) { console.error('no such track ' + TITLE); process.exit(2) }
const words = tr.words.map((w) => ({ n: normaliseWord(w.word), start: w.start, end: w.end }))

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
function scoreWindow(keys, run) {
  let total = 0
  for (const key of keys) { let s = 0; for (const wd of run) { const v = sim(key, wd.n); if (v > s) s = v } total += s }
  const perKey = total / keys.length
  const concat = levRatio(keys.join(''), run.map((x) => x.n).join(''))
  return Math.max(perKey, concat) - 0.05 * Math.max(0, run.length - keys.length)
}

const lyric = []
splitLyricLines(plainCache[tr.id]).forEach((text, i) => {
  if (classifyLine(text) !== 'lyric') return
  const keys = String(text).split(/\s+/).map(normaliseWord).filter(Boolean)
  if (keys.length) lyric.push({ lineIndex: i, text: String(text).trim(), keys })
})

const cues = parseSrtTimeline(fs.readFileSync(SRT, 'utf8'))
const banners = cues.filter((c) => c.text.trim() === MUSIC_LABEL)
console.log(`cues: ${cues.length}  lyric: ${cues.length - banners.length}  music banners: ${banners.length}\n`)

let findings = 0
for (const b of banners) {
  const inside = words.filter((w) => w.start >= b.start - 1e-6 && w.start < b.end)
  if (!inside.length) {
    console.log(`  banner ${b.start.toFixed(1)}-${b.end.toFixed(1)}  no sung words  (${(b.end - b.start).toFixed(1)}s instrumental)`)
    continue
  }
  let top = null
  for (const L of lyric) {
    const k = L.keys.length
    for (let a = 0; a < inside.length; a++) {
      for (let len = 1; len <= k + 2 && a + len <= inside.length; len++) {
        const run = inside.slice(a, a + len)
        const score = scoreWindow(L.keys, run)
        if (!top || score > top.score) top = { score, text: L.text, start: run[0].start, end: run[run.length - 1].end }
      }
    }
    // single-word check too: one merged token can BE a whole line
    for (const w of inside) {
      const score = scoreWindow(L.keys, [w])
      if (!top || score > top.score) top = { score, text: L.text, start: w.start, end: w.end }
    }
  }
  const flag = top.score >= 0.45 ? '  <-- SUSPECT: a lyric line fits here' : ''
  if (top.score >= 0.45) findings++
  console.log(`  banner ${b.start.toFixed(1)}-${b.end.toFixed(1)}  ${inside.length} word(s), best line fit ${top.score.toFixed(3)} "${top.text.slice(0, 30)}"${flag}`)
}
console.log(`\n${findings} banner(s) still hide a matching lyric line`)
