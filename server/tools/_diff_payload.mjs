import fs from 'node:fs'
const id = process.argv[2]
const p = fs.readFileSync(`sync-out/${id}.te.srt`, 'utf8')
const k = process.env.SUPABASE_ANON_KEY
const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${id}&select=synced_lyrics`, {
  headers: { apikey: k, Authorization: `Bearer ${k}` },
})
const j = await r.json()
if (!Array.isArray(j)) { console.error('bad response', JSON.stringify(j).slice(0, 200)); process.exit(1) }
const d = j[0].synced_lyrics
console.log('db len', d.length, '| pipe len', p.length)
console.log('db CRLF?', d.includes('\r\n'), '| pipe CRLF?', p.includes('\r\n'))
console.log('db tail', JSON.stringify(d.slice(-10)))
console.log('pipe tail', JSON.stringify(p.slice(-10)))
for (let i = 0; i < Math.max(d.length, p.length); i++) {
  if (d[i] !== p[i]) {
    console.log('\nfirst difference at char', i)
    console.log('db   ', JSON.stringify(d.slice(Math.max(0, i - 70), i + 70)))
    console.log('pipe ', JSON.stringify(p.slice(Math.max(0, i - 70), i + 70)))
    process.exit(0)
  }
}
console.log('\nno difference found')
