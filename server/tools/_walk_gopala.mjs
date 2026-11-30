// Read-only diagnostic: replicate the exact greedy walk of whisper-segment-sync.mjs
// and log every decision, so we can see WHY a sung occurrence is not cued.
import fs from 'node:fs'
import {
  splitLyricLines,
  classifyLine,
  normaliseWord,
  wordSimilarity,
} from '../libs/autoSyncLyrics.mjs'

const ID = '9f2a7923-142f-49e5-bd3b-bff886b8d7a5'
const plain = fs.readFileSync('_gopala-plain.txt', 'utf8')
const words = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8'))
  .find((x) => x.id === ID)
  .words.map((w) => ({ word: w.word, n: normaliseWord(w.word), start: w.start, end: w.end, conf: w.confidence }))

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
  for (const key of keys) {
    let s = 0
    for (const wd of run) { const v = sim(key, wd.n); if (v > s) s = v }
    total += s
  }
  const perKey = total / keys.length
  const concat = levRatio(keys.join(''), run.map((x) => x.n).join(''))
  const extra = Math.max(0, run.length - keys.length)
  return { perKey, concat, final: Math.max(perKey, concat) - 0.05 * extra }
}

const lyric = []
splitLyricLines(plain).forEach((text, i) => {
  if (classifyLine(text) !== 'lyric') return
  const keys = String(text).split(/\s+/).map(normaliseWord).filter(Boolean)
  if (keys.length) lyric.push({ lineIndex: i, text: String(text).trim(), keys })
})

const MIN_SCORE = 0.45
const MAX_SKIP = 4
const SKIP_PENALTY = 0.06
const FOCUS = process.argv.slice(2).map(Number)

function bestAt(w, maxSkip = MAX_SKIP) {
  let best = null
  for (let s = w; s <= Math.min(w + maxSkip, words.length - 1); s++) {
    const skipCost = SKIP_PENALTY * (s - w)
    for (const L of lyric) {
      const k = L.keys.length
      const maxEnd = Math.min(words.length, s + k + 2)
      for (let end = s + 1; end <= maxEnd; end++) {
        const run = words.slice(s, end)
        const sc = scoreWindow(L.keys, run)
        const score = sc.final - skipCost
        if (score < MIN_SCORE) continue
        const span = run[run.length - 1].end - run[0].start
        const better = !best
          || score > best.score + 1e-9
          || (Math.abs(score - best.score) < 1e-9 && run.length < best.runLen)
          || (Math.abs(score - best.score) < 1e-9 && run.length === best.runLen && span < best.span)
        if (better) best = { L, s, score, end, runLen: run.length, span, start: run[0].start, stop: run[run.length - 1].end }
      }
    }
  }
  return best
}

// --- verbose trace when w lands near a focus time -------------------------
const near = (t) => FOCUS.some((f) => Math.abs(t - f) <= 6)
const occ = []
let w = 0
while (w < words.length) {
  const t = words[w].start
  const trace = near(t)
  if (trace) console.log(`\n@w=${w} t=${t.toFixed(2)} ${JSON.stringify(words[w].word)}`)
  const b0 = bestAt(w)
  let b = b0
  let refused = false
  if (b && b.s > w) {
    const here = bestAt(w, 0)
    if (here && here.L.lineIndex !== b.L.lineIndex) { b = here; refused = true }
  }
  if (trace) {
    console.log(`    => ${b ? b.score.toFixed(3) + ' ' + b.L.text.slice(0, 34) + ' ' + b.start.toFixed(2) + '-' + b.stop.toFixed(2) : 'NO MATCH (advance 1 word)'}${refused ? '   [DISTINCT-LINE SKIP REFUSED]' : ''}`)
  }
  if (!b) { w += 1; continue }
  occ.push({ text: b.L.text, start: b.start, end: b.stop, score: b.score })
  w = b.end
}
console.log('\n=== occurrences per line (greedy pass) ===')
const byLine = new Map()
for (const o of occ) byLine.set(o.text, (byLine.get(o.text) || 0) + 1)
for (const L of lyric) {
  const n = byLine.get(L.text) || 0
  const times = occ.filter((o) => o.text === L.text).map((o) => o.start.toFixed(1)).join(', ')
  console.log(`${String(n).padStart(2)}x ${L.text.slice(0, 40).padEnd(42)} ${times}`)
}
