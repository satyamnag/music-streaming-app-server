// Parse the SRT with the PROJECT's own parser and report what the apps will see.
import fs from 'node:fs'
import { parseSrtTimeline, classifyLine, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const P = process.argv[2]
const raw = fs.readFileSync(P, 'utf8')
const cues = parseSrtTimeline(raw)

console.log(`project parser (server/libs/autoSyncLyrics.mjs parseSrtTimeline)`)
console.log(`  cues parsed: ${cues.length}`)
const arrows = (raw.match(/-->/g) || []).length
console.log(`  timecode lines in the file: ${arrows}   -> ${cues.length === arrows ? 'every one parsed' : 'MISMATCH'}`)

const kinds = {}
for (const c of cues) kinds[classifyLine(c.text)] = (kinds[classifyLine(c.text)] || 0) + 1
console.log(`  classifyLine: ` + Object.entries(kinds).map(([k, v]) => `${k} ${v}`).join(', '))

const music = cues.filter((c) => c.text.trim() === MUSIC_LABEL)
const banners = cues.filter((c) => classifyLine(c.text) === 'music')
console.log(`  banners by classifyLine: ${banners.length}`)
console.log(`  banners equal to MUSIC_LABEL (${JSON.stringify(MUSIC_LABEL)}): ${music.length}`)
const spaced = banners.filter((c) => c.text.trim() !== MUSIC_LABEL)
if (spaced.length) console.log(`  banner text as written: ${JSON.stringify(spaced[0].text)}  (x${spaced.length})`)

// round-trip: render back to SRT and compare cue count + times
const rendered = cues.map((c, i) => `${i + 1}\n${fmt(c.start)} --> ${fmt(c.end)}\n${c.text.trim()}`).join('\n\n') + '\n'
function fmt(t) {
  const ms = Math.round(t * 1000)
  const p = (n, w = 2) => String(n).padStart(w, '0')
  return `${p(Math.floor(ms / 3600000))}:${p(Math.floor((ms % 3600000) / 60000))}:${p(Math.floor((ms % 60000) / 1000))},${p(ms % 1000, 3)}`
}
let drift = 0
for (const [i, c] of cues.entries()) {
  if (fmt(c.start) !== raw.trim().split(/\n\n+/)[i].split('\n')[1].trim().split(' --> ')[0]) drift++
}
console.log(`  start timecodes preserved through a parse+render round trip: ${drift === 0 ? 'yes' : drift + ' drifted'}`)
console.log(`  rendered length ${rendered.length} bytes`)
