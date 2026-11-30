// Audit one track's LIVE sync lyrics against the measured Whisper words.
// Usage: node _audit_track.mjs <trackId>
import fs from 'node:fs'
import { parseSrtTimeline, splitLyricLines, classifyLine, normaliseWord, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY
const ID = process.argv[2]
const SUPA = 'https://ngemrcsdfxufxnazeqke.supabase.co'

function lev(a, b) {
  if (!a || !b) return 0
  if (a === b) return 1
  let prev = Array.from({ length: b.length + 1 }, (_, j) => j)
  for (let i = 1; i <= a.length; i++) {
    const cur = [i]
    for (let j = 1; j <= b.length; j++) cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1))
    prev = cur
  }
  return 1 - prev[b.length] / Math.max(a.length, b.length)
}

/** best agreement between a line and any contiguous run of words in a span */
function bestRun(text, ws) {
  const keys = String(text).split(/\s+/).map(normaliseWord).filter(Boolean)
  if (!keys.length || !ws.length) return 0
  const k = keys.join('')
  const minLen = Math.max(1, Math.ceil(keys.length * 0.4))
  let best = 0
  for (let a = 0; a < ws.length; a++) {
    for (let len = minLen; len <= keys.length + 2 && a + len <= ws.length; len++) {
      const run = ws.slice(a, a + len).map((x) => normaliseWord(x.word)).join('')
      const s = lev(k, run)
      if (s > best) best = s
    }
  }
  return best
}

const r = await fetch(`${SUPA}/rest/v1/tracks?id=eq.${ID}&select=title,duration,plain_lyrics,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [t] = await r.json()
const dur = Number(t.duration)
const w = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((x) => x.id === ID)
if (!w) { console.error('no whisper words for this track'); process.exit(2) }
const words = w.words
console.log(`track: ${t.title}  ${dur}s   whisper words: ${words.length}`)

const cues = parseSrtTimeline(t.synced_lyrics)
console.log(`cues: ${cues.length}  lyric: ${cues.filter((c) => c.text.trim() !== MUSIC_LABEL).length}  music: ${cues.filter((c) => c.text.trim() === MUSIC_LABEL).length}`)

// structure
let overlap = 0, zero = 0, oor = 0
const starts = new Set()
for (let i = 0; i < cues.length; i++) {
  if (cues[i].end <= cues[i].start) zero++
  if (i > 0 && cues[i].start < cues[i - 1].end - 1e-6) overlap++
  if (cues[i].start < 0 || cues[i].end > dur + 0.5) oor++
  starts.add(cues[i].start)
}
console.log(`structure: overlap=${overlap} zero=${zero} oor=${oor} dup=${cues.length - starts.size} first=${cues[0].start} last=${cues[cues.length - 1].end}`)

// coverage
const lyricLines = splitLyricLines(t.plain_lyrics).filter((l) => classifyLine(l) === 'lyric').map((l) => String(l).trim())
const present = new Set(cues.filter((c) => c.text.trim() !== MUSIC_LABEL).map((c) => c.text.trim()))
const missing = lyricLines.filter((l) => !present.has(l))
console.log(`plain lyric lines: ${lyricLines.length}   untimed: ${missing.length}`)
missing.forEach((m) => console.log('   UNTIMED:', m))

// audio truth
const cAt = (x) => cues.findIndex((c) => x >= c.start - 0.001 && x < c.end)
const orphans = words.filter((x) => x.start >= 0 && x.start < dur && cAt(x.start) === -1)
console.log(`\nwords outside every cue: ${orphans.length}`)

const weak = []
let hiddenMusic = []
for (const c of cues) {
  const inside = words.filter((x) => x.start >= c.start - 0.001 && x.start < c.end)
  if (!inside.length) continue
  if (c.text.trim() === MUSIC_LABEL) {
    hiddenMusic.push({ c, words: inside })
    continue
  }
  const s = bestRun(c.text, inside)
  if (s < 0.55) weak.push({ c, s, heard: inside.map((x) => x.word).join(' ') })
}
console.log(`music banners containing words: ${hiddenMusic.length}`)
for (const h of hiddenMusic) {
  console.log(`   MUSIC ${h.c.start.toFixed(1)}-${h.c.end.toFixed(1)} (${(h.c.end - h.c.start).toFixed(1)}s, ${h.words.length}w): ${h.words.slice(0, 10).map((x) => x.word).join(' ')}`)
}
console.log(`\nlyric cues whose text does not match the words sung: ${weak.length}`)
for (const x of weak.sort((a, b) => a.s - b.s).slice(0, 12)) {
  console.log(`   ${x.c.start.toFixed(1)}-${x.c.end.toFixed(1)}  score ${x.s.toFixed(2)}`)
  console.log(`      text : ${x.c.text.slice(0, 56)}`)
  console.log(`      heard: ${x.heard.slice(0, 64)}`)
}
