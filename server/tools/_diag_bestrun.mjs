import fs from 'node:fs'
import { parseSrtTimeline, normaliseWord, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const ID = process.argv[2]
const KEY = process.env.SUPABASE_ANON_KEY
const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${ID}&select=duration`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [t] = await r.json()
const dur = Number(t.duration)
const words = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((x) => x.id === ID).words
const cues = parseSrtTimeline(fs.readFileSync(`sync-out/${ID}.te.srt`, 'utf8'))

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
function bestRun(text, ws) {
  const keys = String(text).split(/\s+/).map(normaliseWord).filter(Boolean)
  if (!keys.length || !ws.length) return 0
  const k = keys.join('')
  let best = 0
  for (let a = 0; a < ws.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= ws.length; len++) {
      const run = ws.slice(a, a + len).map((x) => normaliseWord(x.word)).join('')
      const s = lev(k, run)
      if (s > best) best = s
    }
  }
  return best
}

const rows = []
for (const c of cues) {
  const inside = words.filter((x) => x.start >= c.start - 0.001 && x.start < c.end)
  if (c.text.trim() === MUSIC_LABEL) { if (inside.length) rows.push({ c, s: -1, n: inside.length, heard: inside.map((x) => x.word).join(' ') }); continue }
  if (!inside.length) continue
  rows.push({ c, s: bestRun(c.text, inside), n: inside.length, heard: inside.map((x) => x.word).join(' ') })
}
rows.sort((a, b) => a.s - b.s)
console.log(`cues: ${cues.length}   lyric: ${cues.filter((c) => c.text.trim() !== MUSIC_LABEL).length}`)
console.log('\nWORST 10 (score -1 = MUSIC banner with words):')
for (const x of rows.slice(0, 10)) {
  console.log(`  ${x.c.start.toFixed(1)}-${x.c.end.toFixed(1)}  score ${x.s === -1 ? 'MUSIC' : x.s.toFixed(2)}  words=${x.n}`)
  console.log(`     text : ${x.c.text.slice(0, 54)}`)
  console.log(`     heard: ${x.heard.slice(0, 62)}`)
}
