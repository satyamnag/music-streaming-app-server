// Scratch (uncommitted): what the independent ASR actually heard in a region.
//   node _words_between.mjs <whisper-words.json> <from> <to>
import fs from 'node:fs'

const [file, from, to] = process.argv.slice(2)
const words = JSON.parse(fs.readFileSync(file, 'utf8'))
const a = Number(from), b = Number(to)
const sel = words.filter((w) => w.start >= a && w.start < b)
console.log(`words ${a}-${b}: ${sel.length}`)
for (const w of sel) console.log(`  ${w.start.toFixed(2)}-${w.end.toFixed(2)}  p=${(w.p ?? 0).toFixed(2)}  ${w.word}`)
const gaps = []
for (let i = 1; i < sel.length; i++) {
  const g = sel[i].start - sel[i - 1].end
  if (g >= 1.5) gaps.push(`${sel[i - 1].end.toFixed(2)}->${sel[i].start.toFixed(2)} (${g.toFixed(1)}s)`)
}
console.log(`wordless runs >=1.5s: ${gaps.length ? gaps.join(', ') : 'none'}`)
