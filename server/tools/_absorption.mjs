// Read-only: for each uncued plain-lyric line, find its best-fitting run in the
// measured word stream and report WHICH existing occurrence covers those words.
// If a different line's run absorbed them, that is the absorption defect: the
// singer sings line B while the app shows line A.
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
  const lyricCues = cues.filter((c) => c.text.trim() !== MUSIC_LABEL)
  const cued = new Set(lyricCues.map((c) => c.text.trim()))
  const lines = splitLyricLines(row.plain_lyrics).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
  const missing = lines.filter((l) => !cued.has(l))
  if (!missing.length) continue

  console.log(`\n### ${d.title}`)
  for (const line of missing) {
    const keys = line.split(/\s+/).map(normaliseWord).filter(Boolean)
    let best = { score: 0 }
    for (let a = 0; a < words.length; a++) {
      for (let len = 1; len <= keys.length + 2 && a + len <= words.length; len++) {
        const s = scoreWindow(keys, words.slice(a, a + len))
        if (s > best.score) best = { score: s, a, len, start: words[a].start, end: words[a + len - 1].end }
      }
    }
    console.log(`\n  LINE  ${line}`)
    console.log(`        keys=${keys.length}  best fit ${best.score.toFixed(3)} at ${best.start.toFixed(1)}-${best.end.toFixed(1)}s over ${best.len} word(s)`)
    console.log(`        sung: "${words.slice(best.a, best.a + best.len).map((w) => w.w).join(' ')}"`)
    // which cue covers that span?
    const covering = lyricCues.find((c) => best.start < c.end - 0.05 && best.end > c.start + 0.05)
    if (covering) {
      const ck = covering.text.trim().split(/\s+/).length
      console.log(`        COVERED by cue ${covering.start.toFixed(1)}-${covering.end.toFixed(1)} "${covering.text.trim().slice(0, 40)}" (${ck} words in text)`)
    } else {
      const banner = cues.find((c) => best.start < c.end - 0.05 && best.end > c.start + 0.05)
      console.log(`        NOT covered by any lyric cue${banner ? ` (inside banner ${banner.start.toFixed(1)}-${banner.end.toFixed(1)})` : ''}`)
    }
    // is the same audio already assigned to a differently-spelled line?
    const twin = lines.find((l) => l !== line && l.includes(line.split(' ')[0]) && cued.has(l))
    if (twin) console.log(`        possible duplicate of cued line: "${twin.slice(0, 50)}"`)
  }
}
