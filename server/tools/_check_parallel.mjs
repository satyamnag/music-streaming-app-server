import { splitLyricLines } from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY
const ids = process.argv.slice(2)
console.log('title'.padEnd(34), 'te   en   tr   parallel')
for (const id of ids) {
  const r = await fetch(
    `https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${id}&select=title,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr`,
    { headers: { apikey: KEY, Authorization: `Bearer ${KEY}` } },
  )
  const [t] = await r.json()
  const te = splitLyricLines(t.plain_lyrics).length
  const en = splitLyricLines(t.plain_lyrics_en || '').length
  const tr = splitLyricLines(t.plain_lyrics_en_tr || '').length
  console.log((t.title || '').slice(0, 34).padEnd(34), String(te).padEnd(4), String(en).padEnd(4), String(tr).padEnd(4), te === en && te === tr ? 'PARALLEL' : 'MISMATCH')
}
