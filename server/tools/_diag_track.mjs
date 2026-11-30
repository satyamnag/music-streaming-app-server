// Diagnose which plain lyric lines the segmenter fails to place, for one track.
const SUPA = 'https://ngemrcsdfxufxnazeqke.supabase.co'
const KEY = process.env.SUPABASE_ANON_KEY
const ID = process.argv[2]
const fs = await import('node:fs')
const { splitLyricLines, classifyLine, parseSrtTimeline, MUSIC_LABEL } = await import('../libs/autoSyncLyrics.mjs')

const r = await fetch(`${SUPA}/rest/v1/tracks?id=eq.${ID}&select=title,duration,plain_lyrics`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [t] = await r.json()
console.log(`${t.title}  ${t.duration}s`)

const lines = splitLyricLines(t.plain_lyrics)
const lyric = lines.filter((l) => classifyLine(l) === 'lyric').map((l) => String(l).trim())
console.log(`plain lyric lines: ${lyric.length}`)

const srtPath = `sync-out/${ID}.te.srt`
const cues = parseSrtTimeline(fs.readFileSync(srtPath, 'utf8'))
const present = new Set(cues.filter((c) => c.text.trim() !== MUSIC_LABEL).map((c) => c.text.trim()))
const missing = lyric.filter((l) => !present.has(l))
console.log(`placed: ${lyric.length - missing.length}/${lyric.length}`)
console.log('\nMISSING lines:')
for (const m of missing) console.log(`  ${m}`)

const w = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((x) => x.id === ID)
console.log(`\nwhisper words: ${w.words.length}`)
const musicCues = cues.filter((c) => c.text.trim() === MUSIC_LABEL)
console.log(`music banners: ${musicCues.length}`)
for (const c of musicCues) {
  const inside = w.words.filter((x) => x.start >= c.start && x.start < c.end)
  console.log(`  ${c.start.toFixed(1)}-${c.end.toFixed(1)} (${(c.end - c.start).toFixed(1)}s) words=${inside.length} ${inside.slice(0, 8).map((x) => x.word).join(' ')}`)
}
