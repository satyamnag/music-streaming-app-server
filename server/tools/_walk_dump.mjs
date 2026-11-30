// Read-only: replay the segmenter's greedy walk for one track and dump every
// occurrence with its WORD INDICES and the exact tokens it consumed. This shows
// whether a line's words were absorbed into a neighbour's run (mis-anchored
// match) or merely covered by a stretched cue boundary.
//
//   node _walk_dump.mjs "Niluvadu Manasu" [fromSec] [toSec]
import fs from 'node:fs'
import {
  splitLyricLines,
  classifyLine,
  normaliseWord,
  wordSimilarity,
} from '../libs/autoSyncLyrics.mjs'

const TITLE = process.argv[2]
const FROM = Number(process.argv[3] ?? 0)
const TO = Number(process.argv[4] ?? 1e9)
const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))
const tr = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((x) => x.title === TITLE)
if (!tr) { console.error('no track ' + TITLE); process.exit(2) }
const words = tr.words.map((w) => ({ word: w.word.trim(), n: normaliseWord(w.word), start: w.start, end: w.end }))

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

const MIN_SCORE = 0.45, MAX_SKIP = 4, SKIP_PENALTY = 0.06
function bestAt(w) {
  let best = null
  for (let s = w; s <= Math.min(w + MAX_SKIP, words.length - 1); s++) {
    const skipCost = SKIP_PENALTY * (s - w)
    for (const L of lyric) {
      const k = L.keys.length
      for (let end = s + 1; end <= Math.min(words.length, s + k + 2); end++) {
        const run = words.slice(s, end)
        const score = scoreWindow(L.keys, run) - skipCost
        if (score < MIN_SCORE) continue
        const span = run[run.length - 1].end - run[0].start
        const better = !best
          || score > best.score + 1e-9
          || (Math.abs(score - best.score) < 1e-9 && run.length < best.runLen)
          || (Math.abs(score - best.score) < 1e-9 && run.length === best.runLen && span < best.span)
        if (better) best = { L, s, score, end, runLen: run.length, start: run[0].start, stop: run[run.length - 1].end }
      }
    }
  }
  return best
}

let w = 0
const occ = []
while (w < words.length) {
  const b = bestAt(w)
  if (!b) { w += 1; continue }
  occ.push(b)
  w = b.end
}

console.log(`${TITLE}: ${words.length} words, ${occ.length} occurrences\n`)
occ.forEach((o, i) => {
  if (o.stop < FROM || o.start > TO) return
  const keys = o.L.keys.length
  const extra = o.runLen - keys
  const flag = extra > 0 ? `  <-- absorbed ${extra} extra word(s)` : ''
  console.log(`  [${String(i + 1).padStart(2)}] idx ${String(o.s).padStart(3)}..${String(o.end - 1).padStart(3)}  ${o.start.toFixed(1)}-${o.stop.toFixed(1)}s  score ${o.score.toFixed(3)}  ${keys}k/${o.runLen}w${flag}`)
  console.log(`       TEXT  ${o.L.text.slice(0, 60)}`)
  console.log(`       SUNG  ${words.slice(o.s, o.end).map((x) => x.word).join(' ').slice(0, 90)}`)
})
const absorbed = occ.filter((o) => o.runLen > o.L.keys.length).length
console.log(`\n${absorbed} of ${occ.length} occurrences consumed MORE words than the line has`)
const short = occ.filter((o) => o.runLen < o.L.keys.length).length
console.log(`${short} of ${occ.length} occurrences consumed FEWER words than the line has (whisper merged tokens)`)
