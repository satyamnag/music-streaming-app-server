// Assemble whisper-words.json from the Modal volume downloads + Kavalini's
// existing transcript (so Kavalini is re-checked for stability).
import fs from 'node:fs'
import path from 'node:path'

const DIR = 'whisper-out'
const KAV = '72e585fd-7a6e-42ff-a8e6-d56a9a836f33'

const out = []
const files = fs.readdirSync(DIR).filter((f) => f.endsWith('.json'))
for (const f of files) {
  const rec = JSON.parse(fs.readFileSync(path.join(DIR, f), 'utf8'))
  if (rec && rec.id) out.push(rec)
}

// Kavalini: parse the captured transcript text into the same shape.
const txt = fs.readFileSync('Kavalini-Eleti-whisper-output.txt', 'utf8')
const words = []
for (const raw of txt.split('\n')) {
  const m = raw.replace(/\r$/, '').match(/^\s*(\d+\.\d+)\s*->\s*(\d+\.\d+)\s+(.+?)\s*\(p=([\d.]+)\)\s*$/)
  if (m) words.push({ word: m[3].trim(), start: +m[1], end: +m[2], confidence: +m[4] })
}
if (!out.some((r) => r.id === KAV)) {
  out.push({ id: KAV, title: 'Kavalini Eleti', duration: 311, language: 'te', language_probability: 1.0, words, error: null })
}

fs.writeFileSync('whisper-words.json', JSON.stringify(out, null, 1), 'utf8')

const withWords = out.filter((r) => (r.words || []).length > 0)
const sparse = out.filter((r) => (r.words || []).length > 0 && r.words.length < 50)
const empty = out.filter((r) => !(r.words || []).length)
console.log(`tracks assembled : ${out.length}`)
console.log(`  with words     : ${withWords.length}`)
console.log(`  sparse (<50w)  : ${sparse.length}`)
console.log(`  empty          : ${empty.length}`)
const totalWords = out.reduce((a, r) => a + (r.words || []).length, 0)
console.log(`total words      : ${totalWords}`)
console.log(`file size        : ${(fs.statSync('whisper-words.json').size / 1024).toFixed(0)} KB`)
for (const e of empty) console.log(`  EMPTY: ${e.title} ${e.error || ''}`)
