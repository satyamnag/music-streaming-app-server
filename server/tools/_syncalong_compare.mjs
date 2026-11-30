// Read-only: measure syncalong's single-timestamp-per-line output against the
// certified timeline, using the same coverage / suspect tests as certification.
//
// syncalong emits LRC: one START time per lyric line. A player renders cue i as
// [t_i, t_{i+1}), so that is the span this comparison scores.
import fs from 'node:fs'
import {
  splitLyricLines, classifyLine, normaliseWord, parseSrtTimeline, MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const JSON_FILE = process.argv[2]
const ID = process.argv[3]
const KEY = process.env.SUPABASE_ANON_KEY

function onsetCoverage(line, span) {
  if (!line || !span) return 0
  if (span.startsWith(line)) return 1
  const n = line.length, m = span.length
  if (!n || !m) return 0
  let prev = new Uint16Array(m + 1), cur = new Uint16Array(m + 1)
  for (let j = 0; j <= m; j++) prev[j] = j
  for (let i = 1; i <= n; i++) {
    cur[0] = i
    const c = line.charCodeAt(i - 1)
    for (let j = 1; j <= m; j++) {
      const d = prev[j - 1] + (c === span.charCodeAt(j - 1) ? 0 : 1)
      const up = prev[j] + 1, left = cur[j - 1] + 1
      cur[j] = d < up ? (d < left ? d : left) : (up < left ? up : left)
    }
    const t = prev; prev = cur; cur = t
  }
  let best = prev[m]
  for (let j = 1; j <= m; j++) if (prev[j] < best) best = prev[j]
  return Math.max(0, 1 - best / n)
}

const plain = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))[ID]
const wrec = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((w) => w.id === ID)
const words = wrec.words.map((w) => ({ n: normaliseWord(w.word), start: w.start }))
const lines = splitLyricLines(plain).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
const lineChars = lines.map((l) => l.split(/\s+/).map(normaliseWord).filter(Boolean).join(''))

const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${ID}&select=synced_lyrics,duration`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [row] = await r.json()
const dur = Number(row.duration)

const sl = JSON.parse(fs.readFileSync(JSON_FILE, 'utf8'))
const stamps = sl.timestamps
// LRC semantics: cue i occupies [t_i, t_{i+1}); the last runs to the end.
const slCues = lines.map((text, i) => ({
  text,
  start: stamps[i],
  end: i + 1 < lines.length ? stamps[i + 1] : dur,
}))

function stats(cues, label) {
  let empty = 0, suspect = 0, onsetSum = 0
  const detail = []
  for (const c of cues) {
    const spanWords = words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end)
    const span = spanWords.map((w) => w.n).join('')
    const li = lines.indexOf(c.text.trim())
    const cov = li >= 0 ? onsetCoverage(lineChars[li], span) : 0
    onsetSum += cov
    let alt = 0
    for (let k = 0; k < lineChars.length; k++) { if (k === li) continue; const s = onsetCoverage(lineChars[k], span); if (s > alt) alt = s }
    const bad = !spanWords.length || (alt >= 0.6 && alt > cov + 0.15) || cov < 0.5
    if (!spanWords.length) empty++
    if (bad) {
      suspect++
      if (detail.length < 8) detail.push(`@"${c.text.slice(0, 22)}" ${c.start.toFixed(1)}-${c.end.toFixed(1)}s cov ${cov.toFixed(2)} words ${spanWords.length}`)
    }
  }
  const meanOnset = cues.length ? onsetSum / cues.length : 0
  console.log(`\n${label}`)
  console.log(`  cues ${cues.length}   cues with NO sung words ${empty}   suspect ${suspect}`)
  console.log(`  mean anchored-onset coverage ${meanOnset.toFixed(4)}`)
  for (const d of detail) console.log('    ' + d)
  return { cues: cues.length, empty, suspect, meanOnset }
}

const a = stats(slCues, "SYNCALONG (one timestamp per lyric line; best transcript injected)")
const certified = parseSrtTimeline(row.synced_lyrics).filter((c) => c.text.trim() !== MUSIC_LABEL)
const b = stats(certified, 'CERTIFIED PIPELINE (shipped)')

console.log('\nsung cues:  syncalong %d  vs certified %d   (the refrain is sung 8 times)', a.cues, b.cues)
console.log('suspect:    syncalong %d  vs certified %d', a.suspect, b.suspect)
console.log('onset cov:  syncalong %s  vs certified %s', a.meanOnset.toFixed(4), b.meanOnset.toFixed(4))

console.log('\nline-by-line, first occurrence comparison:')
const firstOf = new Map()
for (const c of certified) {
  const t = c.text.trim()
  if (!firstOf.has(t)) firstOf.set(t, c.start)
}
lines.forEach((text, i) => {
  const ours = firstOf.get(text)
  const d = ours != null ? slCues[i].start - ours : NaN
  console.log(`  L${String(i).padStart(2)} syncalong ${String(slCues[i].start.toFixed(2)).padStart(7)}s   ours(first) ${String(ours ?? '-').padStart(7)}s   delta ${Number.isNaN(d) ? '  n/a' : (d >= 0 ? '+' : '') + d.toFixed(2)}  ${text.slice(0, 26)}`)
})
