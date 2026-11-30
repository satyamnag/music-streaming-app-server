// Read-only: per-cue agreement using the project's EXACT gate formula
// (sync-all-tracks.mjs bestRunAgreement: max(concatenated sim, per-key mean)),
// listing each lyric cue next to the Whisper words actually sung in its span so
// a human can judge the weakest ones.
import fs from 'node:fs'
import {
  normaliseWord,
  wordSimilarity,
  parseSrtTimeline,
  MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const TITLE = process.argv[2]
const KEY = process.env.SUPABASE_ANON_KEY
const wrec = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((x) => x.title === TITLE)
const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${wrec.id}&select=synced_lyrics`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [row] = await r.json()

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
const sim = (a, b) => (a === b ? 1 : Math.max(wordSimilarity(a, b), lev(a, b)))

function agreement(text, span) {
  const keys = String(text).split(/\s+/).map(normaliseWord).filter(Boolean)
  if (!keys.length || !span.length) return 0
  const keyStr = keys.join('')
  let best = 0
  for (let a = 0; a < span.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= span.length; len++) {
      const s = lev(keyStr, span.slice(a, a + len).map((w) => normaliseWord(w.word)).join(''))
      if (s > best) best = s
    }
  }
  let perKeyBest = 0
  for (let a = 0; a < span.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= span.length; len++) {
      const run = span.slice(a, a + len)
      let total = 0
      for (const k of keys) { let s = 0; for (const w of run) { const v = sim(k, normaliseWord(w.word)); if (v > s) s = v } total += s }
      const s = total / keys.length
      if (s > perKeyBest) perKeyBest = s
    }
  }
  return Math.max(best, perKeyBest)
}

const cues = parseSrtTimeline(row.synced_lyrics).filter((c) => c.text.trim() !== MUSIC_LABEL)
const words = wrec.words
const rows = cues.map((c) => {
  const span = words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end)
  return { c, a: agreement(c.text, span), span }
})
rows.sort((x, y) => x.a - y.a)
const weak = rows.filter((x) => x.a < 0.5)
console.log(`${rows.length} lyric cues | worst ${rows[0].a.toFixed(3)} | <0.5: ${weak.length} | <0.55: ${rows.filter((x) => x.a < 0.55).length}\n`)
for (const x of rows.slice(0, 12)) {
  console.log(`  ${x.a.toFixed(3)}  ${x.c.start.toFixed(1).padStart(6)}-${x.c.end.toFixed(1).padStart(6)}  ${x.c.text.trim().slice(0, 44)}`)
  console.log(`         sung: ${x.span.map((w) => w.word.trim()).join(' ').slice(0, 90)}`)
}
console.log('\n--- strongest for contrast ---')
for (const x of rows.slice(-3)) console.log(`  ${x.a.toFixed(3)}  ${x.c.start.toFixed(1)}  ${x.c.text.trim().slice(0, 40)}`)
