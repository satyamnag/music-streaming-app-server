// Scratch (uncommitted): review a rendered variant against the Telugu timeline it came
// from, cue by cue. Read-only.
//   node _review_variants.mjs <te.srt> <en.srt> <en_tr.srt>
import fs from 'node:fs'

const [tePath, enPath, trPath] = process.argv.slice(2)
const TIME = /(\d+):(\d+):(\d+),(\d+) --> (\d+):(\d+):(\d+),(\d+)/
function parseSrt(text) {
  const out = []
  for (const b of text.replace(/\r\n/g, '\n').trim().split(/\n\n+/)) {
    const ls = b.split('\n').filter((x) => x.trim())
    const ti = ls.findIndex((x) => x.indexOf('-->') >= 0)
    if (ti < 0) continue
    const m = TIME.exec(ls[ti])
    out.push({
      t: `${(+m[1] * 3600 + +m[2] * 60 + +m[3] + +m[4] / 1000).toFixed(2)}-${(+m[5] * 3600 + +m[6] * 60 + +m[7] + +m[8] / 1000).toFixed(2)}`,
      text: ls.slice(ti + 1).join(' ').trim(),
    })
  }
  return out
}
const te = parseSrt(fs.readFileSync(tePath, 'utf8'))
const en = parseSrt(fs.readFileSync(enPath, 'utf8'))
const tr = parseSrt(fs.readFileSync(trPath, 'utf8'))
console.log(`cues te ${te.length} / en ${en.length} / en_tr ${tr.length}\n`)
const tel = /[\u0C00-\u0C7F]/
for (let i = 0; i < te.length; i++) {
  const e = en[i] || { text: '—' }
  const t = tr[i] || { text: '—' }
  const flag = tel.test(e.text) || tel.test(t.text) ? '  <== TELUGU LEAK' : ''
  console.log(`${String(i + 1).padStart(2)} ${te[i].t.padStart(16)}  ${te[i].text}`)
  console.log(`                        tr: ${t.text}${flag}`)
  console.log(`                        en: ${e.text}${flag}`)
}
