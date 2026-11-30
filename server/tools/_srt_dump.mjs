// Scratch: dump an SRT with durations and flag anything structurally odd.
import fs from 'node:fs'

const P = process.argv[2]
const raw = fs.readFileSync(P, 'utf8')
const eol = raw.includes('\r\n') ? '\r\n' : '\n'
const blocks = raw.trim().split(/\r?\n\r?\n/).filter((b) => b.trim())
const cues = blocks.map((b, i) => {
  const l = b.split(/\r?\n/)
  const m = /^(\d+):(\d+):(\d+),(\d+)\s*-->\s*(\d+):(\d+):(\d+),(\d+)$/.exec((l[1] || '').trim())
  if (!m) throw new Error(`bad timecode in block ${i + 1}: ${l[1]}`)
  const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000
  return { s: t(1), e: t(5), text: l.slice(2).join(' ') }
})
const chars = (t) => [...t.replace(/\s+/g, ' ').trim()].length
console.log(`${P}`)
console.log(`cues ${cues.length}   ${eol === '\r\n' ? 'CRLF' : 'LF'}   span ${cues[0].s.toFixed(3)} -> ${cues[cues.length - 1].e.toFixed(3)}\n`)
cues.forEach((c, i) => {
  const d = c.e - c.s
  const r = chars(c.text) / d
  const flag = r > 8 ? '  <-- fast' : d > 12 ? '  <-- long (music swallowed?)' : ''
  console.log(`  ${String(i + 1).padStart(2)} ${c.s.toFixed(3).padStart(8)} -> ${c.e.toFixed(3).padStart(8)}  ${d.toFixed(2).padStart(6)}s  ${r.toFixed(1).padStart(4)}c/s  ${c.text}${flag}`)
})
console.log('\ngaps between cues:')
let maxGap = 0
for (let i = 1; i < cues.length; i++) {
  const g = cues[i].s - cues[i - 1].e
  if (Math.abs(g) > 0.001) {
    maxGap = Math.max(maxGap, g)
    console.log(`  after ${String(i).padStart(2)}: ${g.toFixed(3)}s  (${cues[i - 1].e.toFixed(3)} -> ${cues[i].s.toFixed(3)})`)
  }
}
console.log(`  max gap ${maxGap.toFixed(3)}s`)
const distinct = new Set(cues.map((c) => c.text.trim()))
console.log(`\ndistinct lines: ${distinct.size}`)
