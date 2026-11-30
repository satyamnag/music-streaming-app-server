const fs = await import('node:fs')
const { parseSrtTimeline } = await import('../libs/autoSyncLyrics.mjs')
const ID = process.argv[2]
const cues = parseSrtTimeline(fs.readFileSync(`sync-out/${ID}.te.srt`, 'utf8'))
const w = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).find((x) => x.id === ID)
console.log('cues:', cues.length, 'first', cues[0].start, '->', cues[0].end, '| last', cues[cues.length - 1].start, '->', cues[cues.length - 1].end)
const cueAt = (t) => cues.findIndex((c) => t >= c.start - 0.001 && t < c.end)
const orphans = w.words.filter((x) => cueAt(x.start) === -1)
console.log('orphans:', orphans.length)
for (const o of orphans.slice(0, 10)) console.log(`   ${o.word} @ ${o.start}`)
// check contiguity
let gaps = 0
for (let i = 1; i < cues.length; i++) if (cues[i].start > cues[i - 1].end + 1e-6) { gaps++; if (gaps <= 3) console.log(`   GAP ${cues[i - 1].end} -> ${cues[i].start}`) }
console.log('gaps between cues:', gaps)
console.log('duration of track:', w.duration)
