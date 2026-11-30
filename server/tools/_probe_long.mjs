// Scratch (uncommitted): are the other long cues really sung end to end?
import fs from 'node:fs'

const d = 'D:/Soulful Bhakti/_gh_darsh/sync-from-srt/out/'
const words = JSON.parse(fs.readFileSync(d + 'whisper-words.json', 'utf8'))
const rep = JSON.parse(fs.readFileSync(d + 'whisperx-align-report.json', 'utf8'))
const ev = rep.singing_evidence_per_second

for (const [from, to] of [[68, 100], [228, 258]]) {
  console.log(`\n=== ${from}-${to}: ASR words ===`)
  for (const w of words.filter((w) => w.start >= from && w.start < to)) {
    console.log(`  ${w.start.toFixed(2)}-${w.end.toFixed(2)}  p=${w.p.toFixed(2)}  ${w.word}`)
  }
  console.log(`  evidence: ${ev.slice(from, to).map((v, i) => `${from + i}:${v.toFixed(2)}`).join('  ')}`)
  const gaps = []
  const inRange = words.filter((w) => w.start >= from && w.start < to)
  for (let i = 1; i < inRange.length; i++) {
    const g = inRange[i].start - inRange[i - 1].end
    if (g >= 2) gaps.push(`${inRange[i - 1].end.toFixed(2)}->${inRange[i].start.toFixed(2)} (${g.toFixed(1)}s)`)
  }
  console.log(`  wordless runs >=2s: ${gaps.length ? gaps.join(', ') : 'none'}`)
}
