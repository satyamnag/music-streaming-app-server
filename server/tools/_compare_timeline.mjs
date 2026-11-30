import fs from 'node:fs'
import {
  splitLyricLines, classifyLine, normaliseWord, parseSrtTimeline, MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const id = process.argv[2]
const KEY = process.env.SUPABASE_ANON_KEY
const wrec = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((w) => w.id === id)
const plain = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))[id]

/** Anchored-start coverage: the span must be consumed from its FIRST character,
 *  so leading tokens that do not belong to the line are penalised. The free end
 *  still allows the cue to stop early. This is what catches a cue that starts
 *  before its own first word - the defect the free-start measure forgives. */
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

function coverage(line, span) {
  if (!line || !span) return 0
  if (span.includes(line)) return 1
  const n = line.length, m = span.length
  if (!n || !m) return 0
  let prev = new Uint16Array(m + 1), cur = new Uint16Array(m + 1)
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
  let best = prev[0]
  for (let j = 1; j <= m; j++) if (prev[j] < best) best = prev[j]
  return Math.max(0, 1 - best / n)
}

const lines = splitLyricLines(plain).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
const lineChars = lines.map((l) => l.split(/\s+/).map(normaliseWord).filter(Boolean).join(''))
const words = wrec.words.map((w) => ({ n: normaliseWord(w.word), w: w.word.trim(), start: w.start }))

function audit(srtText, label) {
  const cues = parseSrtTimeline(srtText).filter((c) => c.text.trim() !== MUSIC_LABEL)
  const cov = cues.map((c) => {
    const span = words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end).map((w) => w.n).join('')
    const li = lines.indexOf(c.text.trim())
    return coverage(li >= 0 ? lineChars[li] : '', span)
  })
  const suspect = []
  cues.forEach((c, i) => {
    const span = words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end)
    let alt = 0
    for (let li = 0; li < lines.length; li++) {
      if (lines[li] === c.text.trim()) continue
      const s = coverage(lineChars[li], span.map((w) => w.n).join(''))
      if (s > alt) alt = s
    }
    if (!span.length || (alt >= 0.6 && alt > cov[i] + 0.15) || cov[i] < 0.5) suspect.push({ at: c.start, cov: cov[i], alt })
  })
  const mean = cov.reduce((a, b) => a + b, 0) / Math.max(1, cov.length)
  const min = Math.min(...cov)
  const onset = cues.map((c, i) => {
    const span = words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end).map((w) => w.n).join('')
    const li = lines.indexOf(c.text.trim())
    return onsetCoverage(li >= 0 ? lineChars[li] : '', span)
  })
  const meanOnset = onset.reduce((a, b) => a + b, 0) / Math.max(1, onset.length)
  console.log(`${label.padEnd(10)} cues ${String(cues.length).padStart(3)}  mean cov ${mean.toFixed(4)}  min ${min.toFixed(3)}  mean ONSET cov ${meanOnset.toFixed(4)}  suspect ${suspect.length}`)
  return { cues, mean, min, meanOnset, suspect, cov, onset }
}

const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${id}&select=synced_lyrics`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [row] = await r.json()
const stored = audit(row.synced_lyrics || '', 'stored')
const fresh = audit(fs.readFileSync(`sync-out/${id}.te.srt`, 'utf8'), 'pipeline')
console.log(`\nmean coverage delta ${(fresh.mean - stored.mean).toFixed(4)}   min delta ${(fresh.min - stored.min).toFixed(4)}`)

const a = parseSrtTimeline(row.synced_lyrics || '')
const b = parseSrtTimeline(fs.readFileSync(`sync-out/${id}.te.srt`, 'utf8'))
console.log('\ncue boundaries that differ:')
for (let i = 0; i < Math.min(a.length, b.length); i++) {
  if (Math.abs(a[i].start - b[i].start) > 0.01 || Math.abs(a[i].end - b[i].end) > 0.01) {
    console.log(`  #${i + 1} stored ${a[i].start.toFixed(2)}-${a[i].end.toFixed(2)}  pipeline ${b[i].start.toFixed(2)}-${b[i].end.toFixed(2)}   "${b[i].text.trim().slice(0, 30)}"`)
    const from = Math.min(a[i].start, b[i].start) - 1, to = Math.max(a[i].end, b[i].end) + 1
    console.log(`       words here: ${words.filter((w) => w.start >= from && w.start < to).map((w) => `${w.w}@${w.start.toFixed(2)}`).join('  ')}`)
  }
}
