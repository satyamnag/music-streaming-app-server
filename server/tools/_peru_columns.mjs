import fs from 'node:fs'
import { splitLyricLines, classifyLine, parseSrtTimeline, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY
const H = { apikey: KEY, Authorization: `Bearer ${KEY}` }
const [row] = await (await fetch(
  'https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?select=id,title,duration,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr&title=eq.' + encodeURIComponent('Peru Teliyakunna'),
  { headers: H })).json()

const raw = (s) => String(s || '').replace(/\r\n/g, '\n').split('\n')
const te = raw(row.plain_lyrics)
const en = raw(row.plain_lyrics_en)
const tr = raw(row.plain_lyrics_en_tr)
console.log(`${row.title}  ${row.duration}s  id=${row.id}`)
console.log(`raw line counts: te ${te.length} | en ${en.length} | en_tr ${tr.length}`)
console.log(`plain_lyrics_en    empty? ${!String(row.plain_lyrics_en || '').trim()}`)
console.log(`plain_lyrics_en_tr empty? ${!String(row.plain_lyrics_en_tr || '').trim()}`)
console.log(`stored synced: te ${parseSrtTimeline(row.synced_lyrics || '').length} | en ${parseSrtTimeline(row.synced_lyrics_en || '').length} | en_tr ${parseSrtTimeline(row.synced_lyrics_en_tr || '').length}`)

const teLyric = te.filter((l) => classifyLine(String(l)) === 'lyric')
console.log(`\ntelugu sung lines: ${teLyric.length}`)
console.log('\n idx | TE                                      | EN                                      | EN_TR')
for (let i = 0; i < te.length; i++) {
  console.log(` ${String(i).padStart(3)} | ${String(te[i] ?? '').trim().slice(0, 39).padEnd(40) } | ${String(en[i] ?? '<none>').trim().slice(0, 39).padEnd(40)} | ${String(tr[i] ?? '<none>').trim().slice(0, 40)}`)
}

// does the fixed SRT's text map onto these lines?
const fixed = parseSrtTimeline(fs.readFileSync('inputs/Peru-Teliyakunna.fixed.srt', 'utf8'))
const sung = fixed.filter((c) => c.text.trim() !== MUSIC_LABEL)
const teTrim = te.map((l) => String(l).trim())
const unmapped = sung.filter((c) => !teTrim.includes(c.text.trim()))
console.log(`\nfixed SRT: ${fixed.length} cues, ${sung.length} sung`)
console.log(`sung cues that map to an exact plain_lyrics line: ${sung.length - unmapped.length}/${sung.length}`)
for (const u of unmapped.slice(0, 5)) console.log(`  UNMAPPED: ${JSON.stringify(u.text)}`)
