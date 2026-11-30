// Show per-cue audio match for a track's proposed SRT.
const SUPA = 'https://ngemrcsdfxufxnazeqke.supabase.co'
const KEY = process.env.SUPABASE_ANON_KEY
const ID = process.argv[2]
const fs = await import('node:fs')
const { parseSrtTimeline, normaliseWord, MUSIC_LABEL } = await import('../libs/autoSyncLyrics.mjs')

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

const w = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((x) => x.id === ID)
const cues = parseSrtTimeline(fs.readFileSync(`sync-out/${ID}.te.srt`, 'utf8'))
const rows = []
for (let i = 0; i < cues.length; i++) {
  const c = cues[i]
  const inside = w.words.filter((x) => x.start >= c.start - 0.001 && x.start < c.end)
  if (!inside.length) continue
  if (c.text.trim() === MUSIC_LABEL) { rows.push({ i, score: -1, c, heard: inside.map((x) => x.word).join(' ') }); continue }
  const keys = c.text.split(/\s+/).map(normaliseWord).filter(Boolean).join('')
  const heard = inside.map((x) => normaliseWord(x.word)).join('')
  rows.push({ i, score: lev(keys, heard), c, heard: inside.map((x) => x.word).join(' ') })
}
rows.sort((a, b) => a.score - b.score)
console.log(`cues with audio: ${rows.length}`)
console.log('\nWORST 8:')
for (const r of rows.slice(0, 8)) {
  console.log(`  cue ${r.i + 1}  ${r.c.start.toFixed(1)}-${r.c.end.toFixed(1)}  score ${r.score === -1 ? 'MUSIC' : r.score.toFixed(2)}`)
  console.log(`     text : ${r.c.text.slice(0, 60)}`)
  console.log(`     heard: ${r.heard.slice(0, 70)}`)
}
