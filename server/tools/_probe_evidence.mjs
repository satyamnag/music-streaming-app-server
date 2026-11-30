// Scratch (uncommitted): per-second singing evidence around a region.
//   node _probe_evidence.mjs <out-dir or report.json> <from> <to>
import fs from 'node:fs'

const arg0 = process.argv[2]
const from = Number(process.argv[3] || 148)
const to = Number(process.argv[4] || 215)
const base = arg0.endsWith('.json') ? arg0 : `${arg0}/whisperx-align-report.json`
const wordsFile = arg0.endsWith('.json')
  ? arg0.replace('whisperx-align-report.json', 'whisper-words.json')
  : `${arg0}/whisper-words.json`
const rep = JSON.parse(fs.readFileSync(base, 'utf8'))
const ev = rep.singing_evidence_per_second
const words = fs.existsSync(wordsFile) ? JSON.parse(fs.readFileSync(wordsFile, 'utf8')) : []

console.log(`singing evidence (1 - p(blank)) ${from}-${to}:`)
let row = []
for (let s = from; s < to; s++) row.push(`${s}:${ev[s].toFixed(2)}`)
for (let i = 0; i < row.length; i += 10) console.log('  ' + row.slice(i, i + 10).join('  '))

const low = []
for (let s = from; s < to; s++) if (ev[s] < 0.05) low.push(s)
console.log(`\nseconds under 0.05: ${low.length}`)
console.log('  runs:')
let runStart = null
for (let s = from; s <= to; s++) {
  const quiet = s < to && ev[s] < 0.05
  if (quiet && runStart === null) runStart = s
  if (!quiet && runStart !== null) {
    console.log(`    ${runStart}-${s} (${s - runStart}s, mean ${(ev.slice(runStart, s).reduce((a, b) => a + b, 0) / (s - runStart)).toFixed(3)})`)
    runStart = null
  }
}

console.log('\nASR words 148-215:')
for (const w of words.filter((w) => w.start >= from && w.start < to)) {
  console.log(`  ${w.start.toFixed(2)}-${w.end.toFixed(2)}  p=${w.p.toFixed(2)}  ${w.word}`)
}
