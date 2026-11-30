import fs from 'node:fs'
import { normaliseWord, wordSimilarity } from '../libs/autoSyncLyrics.mjs'

const ID = '9f2a7923-142f-49e5-bd3b-bff886b8d7a5'
const KEY = process.env.SUPABASE_ANON_KEY
const words = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((x) => x.id === ID).words
const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${ID}&select=plain_lyrics`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [t] = await r.json()
const { splitLyricLines, classifyLine } = await import('../libs/autoSyncLyrics.mjs')
const lines = splitLyricLines(t.plain_lyrics).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')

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
function scoreWindow(keys, run) {
  let total = 0
  for (const key of keys) { let s = 0; for (const wd of run) { const v = wd.n === key ? 1 : Math.max(wordSimilarity(key, wd.n), lev(key, wd.n)); if (v > s) s = v } total += s }
  const perKey = total / keys.length
  const concat = lev(keys.join(''), run.map((x) => x.n).join(''))
  const extra = Math.max(0, run.length - keys.length)
  return { perKey, concat, final: Math.max(perKey, concat) - 0.05 * extra }
}

for (const lineText of lines) {
  const keys = lineText.split(/\s+/).map(normaliseWord).filter(Boolean)
  // best window anywhere
  let best = null
  for (let a = 0; a < words.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= words.length; len++) {
      const run = words.slice(a, a + len).map((w) => ({ n: normaliseWord(w.word), start: w.start }))
      const sc = scoreWindow(keys, run)
      if (!best || sc.final > best.sc.final) best = { sc, start: run[0].start, len }
    }
  }
  console.log(`${lineText.slice(0, 40).padEnd(42)} best=${best.sc.final.toFixed(3)} at ${best.start}s len=${best.len} (perKey ${best.sc.perKey.toFixed(2)} concat ${best.sc.concat.toFixed(2)})`)
}
