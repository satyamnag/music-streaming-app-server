// Scratch (uncommitted): where does each cue lack ASR support, and how fast is the
// line actually sung? Prints the raw evidence so the fix is chosen, not guessed.
import fs from 'node:fs'

const d = 'D:/Soulful Bhakti/_gh_darsh/sync-from-srt/out/'
const words = JSON.parse(fs.readFileSync(d + 'whisper-words.json', 'utf8'))
const MUSIC = '{{Music}}'

const TIME = /(\d+):(\d+):(\d+),(\d+) --> (\d+):(\d+):(\d+),(\d+)/
function parseSrt(text) {
  const out = []
  for (const b of text.replace(/\r\n/g, '\n').trim().split(/\n\n+/)) {
    const ls = b.split('\n').filter((x) => x.trim())
    const ti = ls.findIndex((x) => x.indexOf('-->') >= 0)
    if (ti < 0) continue
    const m = TIME.exec(ls[ti])
    if (!m) continue
    out.push({
      start: +m[1] * 3600 + +m[2] * 60 + +m[3] + +m[4] / 1000,
      end: +m[5] * 3600 + +m[6] * 60 + +m[7] + +m[8] / 1000,
      text: ls.slice(ti + 1).join(' ').trim(),
    })
  }
  return out
}

const cues = parseSrt(fs.readFileSync(d + 'final.srt', 'utf8'))
const lyric = cues.filter((c) => c.text !== MUSIC)
console.log(`cues ${cues.length}, lyric ${lyric.length}, words ${words.length}`)

const pct = (a, p) => {
  const s = [...a].sort((x, y) => x - y)
  return s[Math.min(s.length - 1, Math.max(0, Math.round((p / 100) * (s.length - 1))))]
}

const rows = lyric.map((c, i) => {
  const w = words.filter((x) => x.start >= c.start - 0.05 && x.start < c.end)
  const chars = c.text.replace(/\s+/g, '').length
  const span = c.end - c.start
  return {
    i: i + 1,
    start: c.start,
    end: c.end,
    span,
    chars,
    rate: chars / span,
    head: w.length ? w[0].start - c.start : null,
    tail: w.length ? c.end - w[w.length - 1].end : null,
    nw: w.length,
    text: c.text,
  }
})

console.log('\n  #   start     end   span  chars  c/s   words  headGap  tailGap')
for (const r of rows) {
  console.log(`  ${String(r.i).padStart(2)} ${r.start.toFixed(2).padStart(7)} ${r.end.toFixed(2).padStart(7)} ` +
    `${r.span.toFixed(2).padStart(6)} ${String(r.chars).padStart(5)} ${r.rate.toFixed(2).padStart(5)} ` +
    `${String(r.nw).padStart(6)} ${(r.head === null ? '-' : r.head.toFixed(2)).padStart(8)} ` +
    `${(r.tail === null ? '-' : r.tail.toFixed(2)).padStart(8)}   ${r.text.slice(0, 28)}`)
}

const heads = rows.map((r) => r.head).filter((x) => x !== null)
const tails = rows.map((r) => r.tail).filter((x) => x !== null)
const rates = rows.map((r) => r.rate)
console.log(`\nheadGap: median ${pct(heads, 50).toFixed(2)}  p90 ${pct(heads, 90).toFixed(2)}  ` +
  `p99 ${pct(heads, 99).toFixed(2)}  max ${Math.max(...heads).toFixed(2)}`)
console.log(`tailGap: median ${pct(tails, 50).toFixed(2)}  p90 ${pct(tails, 90).toFixed(2)}  ` +
  `max ${Math.max(...tails).toFixed(2)}`)
console.log(`rate c/s: median ${pct(rates, 50).toFixed(2)}  p10 ${pct(rates, 10).toFixed(2)}  min ${Math.min(...rates).toFixed(2)}`)

console.log('\noutliers (headGap > 3, tailGap > 3, or rate < 2.5):')
for (const r of rows.filter((r) => (r.head !== null && r.head > 3) || (r.tail !== null && r.tail > 3) || r.rate < 2.5)) {
  console.log(`  #${String(r.i).padStart(2)} ${r.start.toFixed(2)}-${r.end.toFixed(2)} span ${r.span.toFixed(1)} ` +
    `rate ${r.rate.toFixed(2)} head ${r.head === null ? '-' : r.head.toFixed(1)} ` +
    `tail ${r.tail === null ? '-' : r.tail.toFixed(1)}  ${r.text.slice(0, 30)}`)
}
