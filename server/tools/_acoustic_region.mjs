// Scratch (uncommitted): how many sung phrases does the vocal-energy structure show in
// a region, and where do they start? Reads the acoustic-repeat-detect JSON.
//   node _acoustic_region.mjs <json> <from> <to>
import fs from 'node:fs'

const [file, from, to] = process.argv.slice(2)
const rep = JSON.parse(fs.readFileSync(file, 'utf8'))
const a = Number(from), b = Number(to)
const onsets = rep.onsets.filter((o) => o.end > a && o.start < b)

console.log(`onsets in ${a}-${b}: ${onsets.length}`)
for (const o of onsets) {
  console.log(`  ${o.start.toFixed(2).padStart(7)} - ${o.end.toFixed(2).padStart(7)}  ` +
    `(${(o.end - o.start).toFixed(2).padStart(5)}s)  energy ${o.energy.toFixed(3)}`)
}

const PHRASE_GAP = 1.2
const phrases = []
let cur = null
for (const o of onsets) {
  if (!cur || o.start - cur.end > PHRASE_GAP) {
    if (cur) phrases.push(cur)
    cur = { start: o.start, end: o.end, n: 1 }
  } else {
    cur.end = o.end
    cur.n += 1
  }
}
if (cur) phrases.push(cur)

console.log(`\nphrases (silence > ${PHRASE_GAP}s ends a phrase): ${phrases.length}`)
for (const p of phrases) {
  console.log(`  ${p.start.toFixed(2).padStart(7)} - ${p.end.toFixed(2).padStart(7)}  ` +
    `(${(p.end - p.start).toFixed(2).padStart(5)}s, ${p.n} onset(s))`)
}
const gaps = []
for (let i = 1; i < phrases.length; i++) gaps.push(+(phrases[i].start - phrases[i - 1].end).toFixed(2))
console.log(`\ngaps between phrases: ${gaps.join(', ')}`)
