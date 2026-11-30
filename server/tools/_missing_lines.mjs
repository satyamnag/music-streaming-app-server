// Read-only: for each written track, find the plain-lyric lines that have NO cue
// and show what the audio actually contains where that line should be sung.
//
// A line can be uncued because (a) the singer does not sing it in this recording,
// (b) Whisper transcribed it too garbled to clear the 0.45 bar, or (c) its words
// were absorbed into a neighbouring cue's span. This tells the three apart.
import fs from 'node:fs'
import {
  splitLyricLines,
  classifyLine,
  normaliseWord,
  wordSimilarity,
  parseSrtTimeline,
  MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY
const report = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'))
const whisper = new Map(JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).map((w) => [w.id, w]))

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

for (const d of report.detail.filter((x) => x.status === 'would_write')) {
  const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${d.id}&select=plain_lyrics,synced_lyrics`, {
    headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
  })
  const [row] = await r.json()
  const wrec = whisper.get(d.id)
  const words = wrec.words.map((w) => ({ n: normaliseWord(w.word), w: w.word.trim(), start: w.start, end: w.end }))
  const cues = parseSrtTimeline(row.synced_lyrics)
  const lyricTexts = new Set(cues.filter((c) => c.text.trim() !== MUSIC_LABEL).map((c) => c.text.trim()))
  const lines = splitLyricLines(row.plain_lyrics).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
  const missing = lines.filter((l) => !lyricTexts.has(l))
  if (!missing.length) continue

  console.log(`\n### ${d.title}  (${missing.length} uncued line(s))`)
  for (const line of missing) {
    const keys = line.split(/\s+/).map(normaliseWord).filter(Boolean)
    // where in the plain-lyric ORDER does it sit, and what surrounds it on screen?
    const idx = lines.indexOf(line)
    const before = lines.slice(0, idx).reverse().find((l) => lyricTexts.has(l))
    const after = lines.slice(idx + 1).find((l) => lyricTexts.has(l))
    const cueBefore = cues.find((c) => c.text.trim() === before)
    const cueAfter = cues.find((c) => c.text.trim() === after)
    const from = cueBefore ? cueBefore.end : 0
    const to = cueAfter ? cueAfter.start : (cues[cues.length - 1].end)
    const inside = words.filter((w) => w.start >= from - 0.01 && w.start < to)
    // best possible fit anywhere in the WHOLE track
    let global = { score: 0 }
    for (let a = 0; a < words.length; a++) {
      for (let len = 1; len <= keys.length + 2 && a + len <= words.length; len++) {
        const s = scoreWindow(keys, words.slice(a, a + len))
        if (s > global.score) global = { score: s, start: words[a].start, end: words[a + len - 1].end, run: words.slice(a, a + len) }
      }
    }
    console.log(`  LINE  ${line}`)
    console.log(`        window ${from.toFixed(1)}-${to.toFixed(1)}s  (after "${(before || '').slice(0, 18)}" / before "${(after || '').slice(0, 18)}")`)
    console.log(`        words in window: ${inside.length ? inside.map((w) => w.w).join(' ').slice(0, 100) : '(NONE - no transcription at all)'}`)
    console.log(`        best fit anywhere: ${global.score.toFixed(3)} at ${global.start?.toFixed(1)}-${global.end?.toFixed(1)}s  sung "${(global.run || []).map((w) => w.w).join(' ').slice(0, 70)}"`)
  }
}
