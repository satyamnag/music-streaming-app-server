import fs from 'node:fs'
const KEY = process.env.SUPABASE_ANON_KEY
const H = { apikey: KEY, Authorization: `Bearer ${KEY}` }
const [r] = await (await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?select=title,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr&title=eq.${encodeURIComponent('Ganesh Gayatri Mantra')}`, { headers: H })).json()

const raw = (s) => String(s || '').replace(/\r\n/g, '\n').split('\n')
const te = raw(r.plain_lyrics), en = raw(r.plain_lyrics_en), tr = raw(r.plain_lyrics_en_tr)
console.log(`${r.title}: raw lines te ${te.length}, en ${en.length}, en_tr ${tr.length}\n`)
const max = Math.max(te.length, en.length, tr.length)
for (let i = 0; i < max; i++) {
  console.log(`${String(i).padStart(2)} | TE ${(te[i] ?? '<none>').padEnd(34)} | EN ${(en[i] ?? '<none>').padEnd(58)} | TR ${(tr[i] ?? '<none>')}`)
}
