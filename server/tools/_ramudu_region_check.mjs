// Scratch: corroborate the pipeline's music regions with the independent Whisper ASR
// words, and show how each region meets the owner's supplied cue grid.
import fs from 'node:fs'

const RUN = process.argv[2] || '_ramudu_run/out'
const SRT = process.argv[3] || 'D:/albums/Ramudu Vachadu Baala.srt'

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
const final = parse(fs.readFileSync(`${RUN}/final.srt`, 'utf8'))
const supplied = parse(fs.readFileSync(SRT, 'utf8'))
const words = Object.values(JSON.parse(fs.readFileSync(`${RUN}/whisper-words.json`, 'utf8'))).sort((a, b) => a.start - b.start)
const regions = final.filter((c) => MUSIC.test(c.text))

console.log(`ASR words: ${words.length}   first ${words[0].start.toFixed(2)}   last ${words[words.length - 1].end.toFixed(2)}`)
console.log(`regions: ${regions.length}   supplied cues: ${supplied.length}\n`)

console.log('region            length   ASR words intersecting            what the owner\'s grid does there')
for (const [i, r] of regions.entries()) {
  const hit = words.filter((w) => w.end > r.s + 0.05 && w.start < r.e - 0.05)
  const covering = supplied.filter((c) => c.s < r.e - 0.001 && c.e > r.s + 0.001)
  const shape = covering.map((c) => {
    const idx = supplied.indexOf(c) + 1
    const tailCarve = c.s < r.s && c.e > r.s && c.e <= r.e + 0.001
    const headCarve = c.s < r.e && c.s >= r.s
    if (tailCarve) return `cue ${idx} swallows it at its TAIL (${(c.e - r.s).toFixed(2)}s of music inside)`
    if (headCarve) return `cue ${idx} swallows it at its HEAD (${(r.e - c.s).toFixed(2)}s of music inside)`
    return `cue ${idx} spans it`
  })
  console.log(`${String(i + 1).padStart(2)} ${r.s.toFixed(2).padStart(8)}-${r.e.toFixed(2).padStart(8)} ${(r.e - r.s).toFixed(2).padStart(6)}s  ${String(hit.length).padStart(2)} words${hit.length ? ' (' + hit.slice(0, 2).map((w) => w.word).join(' ') + ')' : '        '}   ${shape.join('; ') || 'free space'}`)
}

// the reverse check: does any ASR word sit inside a music region and belong to a lyric line?
console.log('\nASR words inside music regions (each must be noise, not a lyric line):')
let any = false
for (const r of regions) {
  for (const w of words.filter((x) => x.end > r.s + 0.05 && x.start < r.e - 0.05)) {
    any = true
    console.log(`  ${w.start.toFixed(2)}-${w.end.toFixed(2)}  p=${w.p.toFixed(2)}  ${w.word}   (region ${r.s.toFixed(2)}-${r.e.toFixed(2)})`)
  }
}
if (!any) console.log('  none')
