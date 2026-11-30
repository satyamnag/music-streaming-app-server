// Read-only: why do some tracks still have untimed lines?
//
// For every catalogue track, measure how well the MEASURED words match the plain
// lyrics at their single best position anywhere in the track:
//   * words/min and mean whisper confidence  -> is the transcription usable at all?
//   * best line fit over the WHOLE track     -> does ANY lyric line appear in the audio?
// A track whose best fit is tiny (<0.40) means the audio and the lyrics do not
// correspond, which is a data problem, not a segmentation problem.
import fs from 'node:fs'
import {
  splitLyricLines,
  classifyLine,
  normaliseWord,
  wordSimilarity,
} from '../libs/autoSyncLyrics.mjs'

const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))
const whisper = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8'))
const srt = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'))
const statusById = new Map(srt.detail.map((d) => [d.id, d]))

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

const rows = []
for (const tr of whisper) {
  const plain = plainCache[tr.id]
  if (!plain) continue
  const words = tr.words.map((w) => ({ n: normaliseWord(w.word), start: w.start, conf: w.confidence ?? 0 }))
  const lines = splitLyricLines(plain).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
  let bestAny = 0, bestLine = ''
  for (const line of lines) {
    const keys = line.split(/\s+/).map(normaliseWord).filter(Boolean)
    if (!keys.length) continue
    let local = 0
    for (let a = 0; a < words.length; a++) {
      for (let len = 1; len <= keys.length + 2 && a + len <= words.length; len++) {
        const s = scoreWindow(keys, words.slice(a, a + len))
        if (s > local) local = s
      }
    }
    if (local > bestAny) { bestAny = local; bestLine = line }
  }
  const d = statusById.get(tr.id)
  rows.push({
    title: tr.title,
    duration: tr.duration,
    nWords: words.length,
    wpm: +(words.length / (tr.duration / 60)).toFixed(0),
    meanConf: +(words.reduce((a, w) => a + w.conf, 0) / Math.max(1, words.length)).toFixed(2),
    lowConf: +(words.filter((w) => w.conf < 0.4).length / Math.max(1, words.length)).toFixed(2),
    bestFit: +bestAny.toFixed(3),
    bestLine: bestLine.slice(0, 26),
    status: d?.status ?? '?',
    missing: d?.missing_lines ?? null,
    sample: tr.words.slice(0, 12).map((w) => w.word.trim()).join(' ').slice(0, 70),
  })
}

rows.sort((a, b) => a.bestFit - b.bestFit)
console.log('worst 20 tracks by best lyric fit anywhere in the track:\n')
console.log('  best fit  wpm  conf lowC  track                          dur  status      miss  sample words')
for (const r of rows.slice(0, 20)) {
  console.log(`  ${r.bestFit.toFixed(3)}    ${String(r.wpm).padStart(3)}  ${r.meanConf.toFixed(2)} ${r.lowConf.toFixed(2)}  ${r.title.slice(0, 28).padEnd(30)} ${String(r.duration).padStart(4)}  ${String(r.status).padEnd(10)} ${String(r.missing ?? '-').padStart(3)}  ${r.sample}`)
}
const bad = rows.filter((r) => r.bestFit < 0.55)
console.log(`\ntracks whose BEST lyric line still fits under 0.55 anywhere: ${bad.length}`)
for (const r of bad) console.log(`  ${r.title.padEnd(32)} best ${r.bestFit.toFixed(3)} "${r.bestLine}"  (${r.nWords} words, ${r.wpm}/min, conf ${r.meanConf})`)
fs.writeFileSync('_quality-audit.json', JSON.stringify(rows, null, 1), 'utf8')
console.log('\nwrote _quality-audit.json')
