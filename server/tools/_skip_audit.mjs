// Read-only diagnostic: audit EVERY greedy skip decision across the catalogue.
//
// For each step where the greedy walk chose a match that starts AFTER the current
// word (s > w), record what it abandoned at s = w. A skip is only legitimate when
// the current words are a Whisper hallucination burst (nothing matches there). When
// the abandoned current-position match is strong, the skip is hiding a real sung
// line inside a {{Music}} banner - the Gopala Baala defect.
//
// Memoised so it finishes in a sensible time; behaviour is identical to the
// segmenter because every cached function is pure.
import fs from 'node:fs'
import {
  splitLyricLines,
  classifyLine,
  normaliseWord,
  wordSimilarity,
} from '../libs/autoSyncLyrics.mjs'

const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))
const whisper = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8'))
const ONLY = process.env.ONLY_TITLE || null

let LEV_CALLS = 0
const levCache = new Map()
function levRatio(a, b) {
  if (!a || !b) return 0
  if (a === b) return 1
  const key = a + '\u0000' + b
  const hit = levCache.get(key)
  if (hit !== undefined) return hit
  LEV_CALLS++
  const n = a.length, m = b.length
  let prev = new Uint16Array(m + 1)
  let cur = new Uint16Array(m + 1)
  for (let j = 0; j <= m; j++) prev[j] = j
  for (let i = 1; i <= n; i++) {
    cur[0] = i
    const ca = a.charCodeAt(i - 1)
    for (let j = 1; j <= m; j++) {
      const c = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca === b.charCodeAt(j - 1) ? 0 : 1))
      cur[j] = c
    }
    const t = prev; prev = cur; cur = t
  }
  const v = 1 - prev[m] / Math.max(n, m)
  levCache.set(key, v)
  return v
}
const simCache = new Map()
const sim = (a, b) => {
  if (a === b) return 1
  const key = a + '\u0000' + b
  const hit = simCache.get(key)
  if (hit !== undefined) return hit
  const v = Math.max(wordSimilarity(a, b), levRatio(a, b))
  simCache.set(key, v)
  return v
}
const scoreCache = new Map()
function scoreWindow(keys, kJoined, run) {
  const rJoined = run.map((x) => x.n).join('')
  const key = kJoined + '\u0001' + rJoined
  const hit = scoreCache.get(key)
  if (hit !== undefined) return hit
  let total = 0
  for (const key1 of keys) {
    let s = 0
    for (const wd of run) { const v = sim(key1, wd.n); if (v > s) s = v }
    total += s
  }
  const perKey = total / keys.length
  const concat = levRatio(kJoined, rJoined)
  const extra = Math.max(0, run.length - keys.length)
  const v = Math.max(perKey, concat) - 0.05 * extra
  scoreCache.set(key, v)
  return v
}

const MIN_SCORE = 0.45
const MAX_SKIP = 4
const SKIP_PENALTY = 0.06

function analyse(id, title, words, plain) {
  const lyric = []
  splitLyricLines(plain).forEach((text, i) => {
    if (classifyLine(text) !== 'lyric') return
    const keys = String(text).split(/\s+/).map(normaliseWord).filter(Boolean)
    if (keys.length) lyric.push({ text: String(text).trim(), keys, joined: keys.join('') })
  })
  if (!lyric.length) return []

  const atCache = new Map()
  const at = (s) => {
    if (atCache.has(s)) return atCache.get(s)
    let best = null
    for (const L of lyric) {
      const k = L.keys.length
      for (let end = s + 1; end <= Math.min(words.length, s + k + 2); end++) {
        const run = words.slice(s, end)
        const score = scoreWindow(L.keys, L.joined, run)
        if (score < MIN_SCORE) continue
        const span = run[run.length - 1].end - run[0].start
        if (!best || score > best.score + 1e-9
          || (Math.abs(score - best.score) < 1e-9 && run.length < best.runLen)
          || (Math.abs(score - best.score) < 1e-9 && run.length === best.runLen && span < best.span)) {
          best = { L, score, end, runLen: run.length, start: run[0].start, stop: run[run.length - 1].end }
        }
      }
    }
    atCache.set(s, best)
    return best
  }

  const skips = []
  let w = 0
  while (w < words.length) {
    let best = null, bestS = w
    for (let s = w; s <= Math.min(w + MAX_SKIP, words.length - 1); s++) {
      const b = at(s)
      if (!b) continue
      const score = b.score - SKIP_PENALTY * (s - w)
      if (score < MIN_SCORE) continue
      if (!best || score > best.score + 1e-9) { best = { ...b, score, s }; bestS = s }
    }
    if (!best) { w += 1; continue }
    if (bestS > w) {
      const m0 = at(w)
      skips.push({
        id, title,
        wTime: words[w].start,
        skipWords: bestS - w,
        gapSec: +(words[bestS].start - words[w].start).toFixed(2),
        chosenScore: +best.score.toFixed(3),
        chosenText: best.L.text.slice(0, 34),
        currScore: m0 ? +m0.score.toFixed(3) : null,
        currText: m0 ? m0.L.text.slice(0, 34) : '(nothing)',
        currEnd: m0 ? m0.end : null,
        currStop: m0 ? m0.stop : null,
      })
    }
    w = best.end
  }
  return skips
}

const all = []
let n = 0
for (const tr of whisper) {
  const plain = plainCache[tr.id]
  if (!plain) { console.log(`  ! no plain lyrics for ${tr.title}`); continue }
  if (ONLY && tr.title !== ONLY) continue
  n++
  const words = tr.words.map((x) => ({ word: x.word, n: normaliseWord(x.word), start: x.start, end: x.end }))
  const sk = analyse(tr.id, tr.title, words, plain)
  all.push(...sk)
  console.log(`[${n}/${whisper.length}] ${tr.title.slice(0, 32).padEnd(34)} skips=${sk.length}`)
}

console.log(`\ntotal skip decisions: ${all.length}   (lev calls: ${LEV_CALLS})\n`)

const withCurr = all.filter((x) => x.currScore !== null)
const abandoned = withCurr.filter((x) => x.chosenScore - x.currScore < 0.15)
console.log(`skips where a current-position match existed: ${withCurr.length}`)
console.log(`  chosen beat it by < 0.15  : ${abandoned.length}   <-- risky population`)
console.log(`  chosen beat it by >= 0.15 : ${withCurr.length - abandoned.length}`)
console.log(`  skips over pure noise     : ${all.length - withCurr.length}`)

console.log('\n--- risky skips, closest first ---')
for (const x of abandoned.sort((a, b) => (a.chosenScore - a.currScore) - (b.chosenScore - b.currScore))) {
  console.log(`  d=${(x.chosenScore - x.currScore).toFixed(2)} gap=${String(x.gapSec).padStart(6)}s ${x.skipWords}w ${x.title.slice(0, 24).padEnd(26)} @${x.wTime.toFixed(1)} chose "${x.chosenText}" over "${x.currText}"`)
}

console.log('\n--- skips over pure noise (legitimate by design) ---')
for (const x of all.filter((y) => y.currScore === null)) {
  console.log(`  gap=${String(x.gapSec).padStart(6)}s ${x.skipWords}w ${x.title.slice(0, 24).padEnd(26)} @${x.wTime.toFixed(1)} -> "${x.chosenText}"`)
}

fs.writeFileSync('_skip-audit.json', JSON.stringify(all, null, 2), 'utf8')
console.log('\nwrote _skip-audit.json')
