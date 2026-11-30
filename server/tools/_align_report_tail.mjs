// Scratch: per-line posteriors + word spans for the lines near a time of interest,
// straight from the aligner's own report.
import fs from 'node:fs'

const RUN = process.argv[2] || '_ramudu_run/out'
const FROM = Number(process.argv[3] || 200)
const TO = Number(process.argv[4] || 234)

const rep = JSON.parse(fs.readFileSync(`${RUN}/whisperx-align-report.json`, 'utf8'))
const lines = rep.lines || rep.timeline || rep.cues || []
if (!lines.length) {
  console.log('report keys: ' + Object.keys(rep).join(', '))
  console.log(JSON.stringify(rep).slice(0, 1200))
  process.exit(0)
}
console.log('line-level fields: ' + Object.keys(lines[0]).join(', ') + '\n')
for (const l of lines) {
  const s = l.start ?? l.s
  const e = l.end ?? l.e
  if (e < FROM || s > TO) continue
  const score = l.score ?? l.posterior ?? l.meanScore
  const words = l.words || l.tokens || []
  console.log(`${String(l.index ?? l.i ?? '?').padStart(2)} ${s.toFixed(3).padStart(8)}-${e.toFixed(3).padStart(8)}  score ${Number(score).toFixed(3)}  ${String(l.source || '').padEnd(8)} ${String(l.text || '').slice(0, 34)}`)
  if (words.length) {
    const ws = words.map((w) => `${w.word || w.text}[${(w.start ?? 0).toFixed(2)}-${(w.end ?? 0).toFixed(2)}${w.score !== undefined ? ' ' + Number(w.score).toFixed(2) : ''}]`)
    console.log('     ' + ws.join(' '))
  }
}
