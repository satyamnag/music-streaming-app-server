// Read-only: classify every remaining untimed line by cause, so it is clear which
// ones tooling can still fix and which need a content edit.
//
// For each uncued plain-lyric line:
//   best      best fit of the line anywhere in the measured word stream
//   covered   is that run already inside an existing cue's span?
//   variant   is the line a near-duplicate of a line that IS cued?
// then one verdict:
//   RECOVERABLE_NOT_PLACED   fits >=0.45, sits in free space -> the gap pass missed it
//   RECOVERABLE_STRADDLE     fits >=0.45, partly covered -> its window can't be formed
//   BLOCKED_OVERLAP          fits >=0.45 but fully inside another cue's span
//   VARIANT_CONTENT          a cued line already covers this audio with a different wording
//   NOT_IN_AUDIO             nothing >=0.45 anywhere -> the text is not what is sung
import fs from 'node:fs'
import {
  splitLyricLines, classifyLine, normaliseWord, parseSrtTimeline, MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY

function lev(a, b) {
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
const sim = (a, b) => (a === b ? 1 : lev(a, b))
function scoreWindow(keys, run) {
  let total = 0
  for (const key of keys) { let s = 0; for (const wd of run) { const v = sim(key, wd.n); if (v > s) s = v } total += s }
  const perKey = (total / keys.length) * (run.length > keys.length ? keys.length / run.length : 1)
  const concat = lev(keys.join(''), run.map((x) => x.n).join(''))
  return Math.max(perKey, concat) - 0.05 * Math.max(0, run.length - keys.length)
}

const whisper = new Map(JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).map((w) => [w.id, w]))
const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))
const report = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'))
const ids = report.detail.filter((d) => (d.missing_lines ?? 0) > 0).map((d) => d.id)

const tally = {}
const rows = []
for (const id of ids) {
  const wrec = whisper.get(id)
  const plain = plainCache[id]
  if (!wrec || !plain) continue
  const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${id}&select=title,synced_lyrics`, {
    headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
  })
  const [row] = await r.json()
  const words = wrec.words.map((w) => ({ n: normaliseWord(w.word), start: w.start, end: w.end }))
  const cues = parseSrtTimeline(row.synced_lyrics).filter((c) => c.text.trim() !== MUSIC_LABEL)
  const cued = new Set(cues.map((c) => c.text.trim()))
  const lines = splitLyricLines(plain).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
  const missing = lines.filter((l) => !cued.has(l))

  for (const line of missing) {
    const keys = line.split(/\s+/).map(normaliseWord).filter(Boolean)
    let best = { score: 0 }
    for (let a = 0; a < words.length; a++) {
      for (let len = 1; len <= keys.length + 2 && a + len <= words.length; len++) {
        const run = words.slice(a, a + len)
        const s = scoreWindow(keys, run)
        if (s > best.score) best = { score: s, a, len, start: run[0].start, end: run[len - 1].end }
      }
    }
    const cov = cues.find((c) => best.start != null && best.start < c.end - 0.05 && best.end > c.start + 0.05)
    const overlapFrac = cov ? (Math.min(best.end, cov.end) - Math.max(best.start, cov.start)) / Math.max(0.01, best.end - best.start) : 0
    // is another CUED line a near-duplicate of this one?
    let twin = null
    for (const c of cued) {
      const l = lev(line.split(/\s+/).map(normaliseWord).join(''), c.split(/\s+/).map(normaliseWord).join(''))
      if (l >= 0.5 && (!twin || l > twin.sim)) twin = { text: c, sim: l }
    }
    let verdict
    if (best.score < 0.45) verdict = twin ? 'VARIANT_CONTENT' : 'NOT_IN_AUDIO'
    else if (!cov) verdict = 'RECOVERABLE_NOT_PLACED'
    else if (overlapFrac > 0.85) verdict = twin ? 'VARIANT_CONTENT' : 'BLOCKED_OVERLAP'
    else verdict = 'RECOVERABLE_STRADDLE'
    tally[verdict] = (tally[verdict] || 0) + 1
    rows.push({ title: row.title, line, verdict, score: best.score, start: best.start, end: best.end, overlapFrac, twin })
  }
}

console.log(`untimed lines analysed: ${rows.length} across ${ids.length} tracks\n`)
for (const [k, v] of Object.entries(tally).sort((a, b) => b[1] - a[1])) console.log(`  ${String(v).padStart(3)}  ${k}`)
for (const v of ['RECOVERABLE_NOT_PLACED', 'RECOVERABLE_STRADDLE', 'BLOCKED_OVERLAP', 'VARIANT_CONTENT', 'NOT_IN_AUDIO']) {
  const g = rows.filter((r) => r.verdict === v)
  if (!g.length) continue
  console.log(`\n=== ${v} (${g.length}) ===`)
  for (const r of g) {
    console.log(`  ${r.title.slice(0, 26).padEnd(28)} fit ${r.score.toFixed(2)} @${r.start?.toFixed(1)}-${r.end?.toFixed(1)}s ov ${(r.overlapFrac * 100).toFixed(0)}%  "${r.line.slice(0, 34)}"${r.twin ? `  ~ "${r.twin.text.slice(0, 26)}" (${r.twin.sim.toFixed(2)})` : ''}`)
  }
}
fs.writeFileSync('_untimed-classification.json', JSON.stringify(rows, null, 1), 'utf8')
