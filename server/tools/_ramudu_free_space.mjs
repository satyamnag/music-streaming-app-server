// Scratch: every stretch with no placed lyric line, from the RAW aligned timeline
// (before reconcile absorbed sub-threshold gaps into neighbouring lines), compared
// with the music regions already in the spec.
import fs from 'node:fs'

const ALIGNED = process.argv[2] || '_ramudu_run/out/script.aligned.srt'
const SPEC = process.argv[3] || 'server/tools/_ramudu_music_spans.json'

const parse = (srt) => {
  const out = []
  for (const b of String(srt || '').replace(/\r/g, '').trim().split(/\n\n+/)) {
    const l = b.split('\n').filter((x) => x !== '')
    if (l.length < 2) continue
    const m = /^(\d+):(\d+):(\d+)[,.](\d+)\s*-->\s*(\d+):(\d+):(\d+)[,.](\d+)/.exec(l[1])
    if (!m) continue
    const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000
    out.push({ s: t(1), e: t(5), text: l.slice(2).join(' ').trim() })
  }
  return out
}
const MUSIC = /^\{\{.*\}\}$/
const cues = parse(fs.readFileSync(ALIGNED, 'utf8'))
const spec = JSON.parse(fs.readFileSync(SPEC, 'utf8'))
const duration = spec.duration
const regions = spec.music

console.log(`${ALIGNED}: ${cues.length} cues, span ${cues[0].s.toFixed(3)} -> ${cues[cues.length - 1].e.toFixed(3)}`)
console.log(`spec regions: ${regions.length}\n`)

// free space = the complement of every placed (sung) cue
const sung = cues.filter((c) => !MUSIC.test(c.text)).sort((a, b) => a.s - b.s)
const free = []
let cursor = 0
for (const c of sung) {
  if (c.s > cursor + 1e-6) free.push({ s: cursor, e: c.s })
  cursor = Math.max(cursor, c.e)
}
if (duration > cursor + 1e-6) free.push({ s: cursor, e: duration })

console.log('every stretch with no placed lyric line (>= 1.0 s):')
for (const f of free) {
  const len = f.e - f.s
  if (len < 1.0) continue
  const covered = regions.filter((r) => r.start < f.e - 1e-6 && r.end > f.s + 1e-6)
  const fully = covered.some((r) => r.start <= f.s + 1e-3 && r.end >= f.e - 1e-3)
  const status = fully ? 'in spec' : covered.length ? 'PARTIALLY in spec' : '*** NOT IN SPEC ***'
  console.log(`  ${f.s.toFixed(3).padStart(8)} -> ${f.e.toFixed(3).padStart(8)}  ${len.toFixed(2).padStart(6)}s  ${status}`)
  if (!fully) for (const r of covered) console.log(`        spec has ${r.start.toFixed(3)}-${r.end.toFixed(3)}`)
}

console.log('\nspec regions vs free space (is any region NOT free?):')
for (const [i, r] of regions.entries()) {
  const overlap = sung.filter((c) => c.s < r.end - 1e-6 && c.e > r.start + 1e-6)
  console.log(`  ${String(i + 1).padStart(2)} ${r.start.toFixed(3).padStart(8)}-${r.end.toFixed(3).padStart(8)}  ${overlap.length ? 'OVERLAPS placed lines: ' + overlap.map((c) => `${c.text.slice(0, 14)}[${c.s.toFixed(2)}-${c.e.toFixed(2)}]`).join(' ') : 'free'}`)
}
