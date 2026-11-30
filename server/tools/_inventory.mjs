// Inventory: which tracks have plain lyrics (and EN columns), audio, duration.
const SUPA = 'https://ngemrcsdfxufxnazeqke.supabase.co'
const KEY = process.env.KEY
const CDN = 'https://music.soulfulbhakti.com'

const rows = []
for (let from = 0; ; from += 500) {
  const r = await fetch(
    `${SUPA}/rest/v1/tracks?select=id,title,storage_path,duration,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr&order=title.asc`,
    { headers: { apikey: KEY, Authorization: `Bearer ${KEY}`, Range: `${from}-${from + 499}`, 'Range-Unit': 'items' } },
  )
  if (!r.ok) { console.error(r.status, (await r.text()).slice(0, 200)); process.exit(2) }
  const page = await r.json()
  rows.push(...page)
  if (page.length < 500) break
}

const has = (s) => String(s || '').trim().length > 0
const cand = rows.filter((t) => has(t.plain_lyrics) && has(t.storage_path))
const withEn = cand.filter((t) => has(t.plain_lyrics_en) || has(t.plain_lyrics_en_tr))

console.log(`tracks total            : ${rows.length}`)
console.log(`with plain+audio        : ${cand.length}`)
console.log(`  of which have EN cols : ${withEn.length}`)
console.log(`  EN only               : ${cand.filter((t) => has(t.plain_lyrics_en) && !has(t.plain_lyrics_en_tr)).length}`)
console.log(`  EN_TR only            : ${cand.filter((t) => !has(t.plain_lyrics_en) && has(t.plain_lyrics_en_tr)).length}`)
console.log(`  neither               : ${cand.filter((t) => !has(t.plain_lyrics_en) && !has(t.plain_lyrics_en_tr)).length}`)
console.log(`with existing synced_lyrics: ${cand.filter((t) => has(t.synced_lyrics)).length}`)
const totalDur = cand.reduce((a, t) => a + (Number(t.duration) || 0), 0)
console.log(`total audio duration    : ${(totalDur / 60).toFixed(1)} minutes`)

const fs = await import('node:fs')
const list = cand.map((t) => ({
  id: t.id,
  title: t.title,
  duration: Number(t.duration) || null,
  url: `${CDN}/${String(t.storage_path).split('/').map(encodeURIComponent).join('/')}`,
}))
fs.writeFileSync('track-list.json', JSON.stringify(list, null, 2), 'utf8')
console.log(`\nwrote track-list.json (${list.length} tracks)`)
console.log('\nfirst 5:')
for (const t of list.slice(0, 5)) console.log(`  ${t.title}  ${t.duration}s`)
