// Read-only: prove the refinement did not lose a lyric line, by comparing the
// set of cued lines BEFORE (from sync-all-backup.json) and AFTER (live database).
import fs from 'node:fs'
import {
  splitLyricLines, classifyLine, parseSrtTimeline, MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const BACKUP = process.argv[2]
const KEY = process.env.SUPABASE_ANON_KEY
const backup = JSON.parse(fs.readFileSync(BACKUP, 'utf8'))
const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))

let bad = 0
for (const [id, before] of Object.entries(backup)) {
  const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${id}&select=title,plain_lyrics,synced_lyrics`, {
    headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
  })
  const [row] = await r.json()
  const lines = splitLyricLines(row.plain_lyrics).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
  const cued = (srt) => new Set(parseSrtTimeline(srt || '').filter((c) => c.text.trim() !== MUSIC_LABEL).map((c) => c.text.trim()))

  const a = cued(before.synced_lyrics)
  const b = cued(row.synced_lyrics)
  const lost = lines.filter((l) => a.has(l) && !b.has(l))
  const gained = lines.filter((l) => !a.has(l) && b.has(l))
  const missingBefore = lines.filter((l) => !a.has(l))
  const missingAfter = lines.filter((l) => !b.has(l))
  const ok = lost.length === 0
  if (!ok) bad++
  console.log(`${ok ? 'OK  ' : 'LOST'} ${row.title.slice(0, 28).padEnd(30)} lines cued ${a.size} -> ${b.size}   untimed ${missingBefore.length} -> ${missingAfter.length}   lost ${lost.length} gained ${gained.length}`)
  for (const l of lost) console.log(`        LOST: ${l}`)
  for (const l of gained) console.log(`        gained: ${l}`)
  if (missingAfter.length) for (const l of missingAfter) console.log(`        still untimed: ${l.slice(0, 40)}`)
}
console.log(`\n${bad === 0 ? 'NO LINE WAS LOST by the refinement' : bad + ' track(s) LOST a line'}`)
process.exitCode = bad ? 1 : 0
