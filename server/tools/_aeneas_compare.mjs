// Read-only: measure aeneas' SRT against the certified timeline, with the same
// coverage / suspect tests used for certification.
import fs from 'node:fs'
import {
  splitLyricLines, classifyLine, normaliseWord, parseSrtTimeline, MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const AENEAS = process.argv[2]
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

const id = ID
const plain = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))[id]
const wrec = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((w) => w.id === id)
const words = wrec.words.map((w) => ({ n: normaliseWord(w.word), start: w.start }))
const lines = splitLyricLines(plain).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
const lineChars = lines.map((l) => l.split(/\s+/).map(normaliseWord).filter(Boolean).join(''))

const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${id}&select=synced_lyrics,duration`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [row] = await r.json()
const dur = Number(row.duration)

function stats(srtText, label) {
  const cues = parseSrtTimeline(srtText)
  const sung = cues.filter((c) => c.text.trim() !== MUSIC_LABEL)
  let empty = 0, suspect = 0, onsetSum = 0
  const detail = []
  for (const c of sung) {
    const spanWords = words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end)
    const span = spanWords.map((w) => w.n).join('')
    const li = lines.findIndex((l) => l === c.text.trim())
    const cov = li >= 0 ? onsetCoverage(lineChars[li], span) : 0
    onsetSum += cov
    let alt = 0
    for (let k = 0; k < lineChars.length; k++) { if (k === li) continue; const s = onsetCoverage(lineChars[k], span); if (s > alt) alt = s }
    const bad = !spanWords.length || (alt >= 0.6 && alt > cov + 0.15) || cov < 0.5
    if (!spanWords.length) empty++
    if (bad) { suspect++; if (detail.length < 6) detail.push(`@${c.start.toFixed(1)}s cov ${cov.toFixed(2)} words ${spanWords.length}`) }
  }
  const meanOnset = sung.length ? onsetSum / sung.length : 0
  let gaps = 0
  for (let i = 1; i < cues.length; i++) if (Math.abs(cues[i].start - cues[i - 1].end) > 0.011) gaps++
  console.log(`\n${label}`)
  console.log(`  cues ${cues.length}  sung ${sung.length}  spans exactly 0..${dur}: ${cues[0].start === 0 && Math.abs(cues[cues.length - 1].end - dur) < 0.05}`)
  console.log(`  gaps/overlaps ${gaps}   cues with NO sung words ${empty}   suspect ${suspect}`)
  console.log(`  mean anchored-onset coverage ${meanOnset.toFixed(4)}`)
  for (const d of detail) console.log('    ' + d)
  return { cues: cues.length, sung: sung.length, empty, suspect, meanOnset }
}

const bytes = fs.readFileSync(AENEAS)
let utf8ok = true
try { new TextDecoder('utf-8', { fatal: true }).decode(bytes) } catch { utf8ok = false }
console.log(`aeneas srt: ${bytes.length} bytes, valid UTF-8: ${utf8ok}`)

const a = stats(bytes.toString('utf8'), 'AENEAS (task_language=eng over Telugu text)')
const c = stats(row.synced_lyrics, 'CERTIFIED PIPELINE (shipped)')
console.log('\nsung cues: aeneas %d vs certified %d  (the refrain is sung 8 times)', a.sung, c.sung)
console.log('suspect:   aeneas %d vs certified %d', a.suspect, c.suspect)
console.log('onset cov: aeneas %s vs certified %s', a.meanOnset.toFixed(4), c.meanOnset.toFixed(4))
