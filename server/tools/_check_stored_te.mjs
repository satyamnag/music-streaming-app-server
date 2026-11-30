import crypto from 'node:crypto'
import fs from 'node:fs'
import { parseSrtTimeline, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY
const r = await fetch('https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?select=synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr,created_at&title=eq.' + encodeURIComponent('Peru Teliyakunna'), {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const j = await r.json()
if (!Array.isArray(j)) { console.error(JSON.stringify(j).slice(0, 300)); process.exit(1) }
const row = j[0]
const s = row.synced_lyrics || ''
const local = fs.readFileSync('D:/albums/soulful-bhakti-apk/Peru Teliyakunna.fixed.srt', 'utf8')
const sha = (x) => crypto.createHash('sha256').update(x).digest('hex')

console.log('db synced_lyrics  len', s.length, 'sha256', sha(s))
console.log('local fixed file  len', local.length, 'sha256', sha(local))
console.log('identical:', sha(s) === sha(local))
console.log('db en len', (row.synced_lyrics_en || '').length, '| db en_tr len', (row.synced_lyrics_en_tr || '').length)
console.log('\nfirst 240 chars of db synced_lyrics:')
console.log(JSON.stringify(s.slice(0, 240)))
const cues = parseSrtTimeline(s)
console.log('\ncues in db:', cues.length, '| sung:', cues.filter((c) => c.text.trim() !== MUSIC_LABEL).length)
console.log('first 3 cues:')
cues.slice(0, 3).forEach((c) => console.log('  ', c.start.toFixed(3), '-', c.end.toFixed(3), c.text.slice(0, 40)))
