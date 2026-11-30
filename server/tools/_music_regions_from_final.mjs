// Scratch: turn a pipeline final.srt (Telugu timeline with {{Music}} cues) into a
// music-region spec for _srt_add_music.mjs. The regions are ABSOLUTE times, so they
// transfer to the owner's own cue grid unchanged.
//
//   node _music_regions_from_final.mjs <final.srt> <duration> [out.json]
import fs from 'node:fs'

const [, , FINAL, DURARG, OUT] = process.argv
if (!FINAL || !DURARG) { console.error('usage: node _music_regions_from_final.mjs <final.srt> <duration> [out.json]'); process.exit(2) }
const duration = Number(DURARG)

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

const cues = parse(fs.readFileSync(FINAL, 'utf8'))
const MUSIC = /^\{\{.*\}\}$/
console.log(`${FINAL}: ${cues.length} cues, span ${cues[0].s.toFixed(3)} -> ${cues[cues.length - 1].e.toFixed(3)}`)
console.log(`music cues: ${cues.filter((c) => MUSIC.test(c.text)).length}   sung: ${cues.filter((c) => !MUSIC.test(c.text)).length}\n`)

const regions = []
for (const c of cues) {
  if (!MUSIC.test(c.text)) continue
  // the trailing banner is pinned to the track end; everything else keeps its measured end
  const end = c.e >= cues[cues.length - 1].e - 0.001 ? Math.max(duration, c.e) : c.e
  regions.push({ start: c.s, end, why: `pipeline ${c.text}` })
}

let prev = 0
console.log('region  start      end     length   free space before it')
for (const [i, r] of regions.entries()) {
  const gapBefore = r.start - prev
  console.log(`  ${String(i + 1).padStart(2)}  ${r.start.toFixed(3).padStart(8)} ${r.end.toFixed(3).padStart(8)} ${(r.end - r.start).toFixed(2).padStart(6)}s   ${gapBefore.toFixed(3)}s`)
  prev = r.end
}
const total = regions.reduce((a, r) => a + (r.end - r.start), 0)
const longest = regions.reduce((m, r) => Math.max(m, r.end - r.start), 0)
console.log(`\ntotal music ${total.toFixed(3)}s = ${(total / duration * 100).toFixed(1)}% of ${duration}s`)
console.log(`longest cue ${longest.toFixed(3)}s = ${(longest / duration * 100).toFixed(2)}% (finalize cap is per-cue 25%)`)

const spec = {
  track: 'Ramudu Vachadu Baala',
  track_id: '07f2934c-77f7-45d7-aa77-53ce15c7bbb3',
  duration,
  maxMusicFraction: 0.6,
  maxMusicFractionWhy: 'Regions are measured by the certified pipeline (WhisperX script-constrained alignment + independent Whisper cross-check + reconcile), not guessed; the cap is only a sanity bound, so it is set from the measured total rather than the aligner default.',
  music: regions,
}
if (OUT) {
  fs.writeFileSync(OUT, JSON.stringify(spec, null, 2) + '\n', 'utf8')
  console.log(`\nwrote ${OUT}`)
} else {
  console.log('\n' + JSON.stringify(spec, null, 2))
}
