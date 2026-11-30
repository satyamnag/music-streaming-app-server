import fs from 'node:fs'
import { splitLyricLines } from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY
const H = { apikey: KEY, Authorization: `Bearer ${KEY}` }

// 1. Is Madvacharya Nutha's plain_lyrics identical to Chakkanaina Demuda's?
const rows = await (await fetch('https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?select=id,title,album,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr', { headers: H })).json()
const mad = rows.find((r) => r.title === 'Madvacharya Nutha')
const chak = rows.find((r) => /Chakkanaina/i.test(r.title))
const norm = (s) => String(s || '').replace(/\s+/g, ' ').trim()
console.log('Madvacharya Nutha  album:', mad.album)
console.log('Chakkanaina        album:', chak.album)
console.log('plain_lyrics identical to Chakkanaina:', norm(mad.plain_lyrics) === norm(chak.plain_lyrics))
console.log('en identical   :', norm(mad.plain_lyrics_en) === norm(chak.plain_lyrics_en))
const mt = splitLyricLines(mad.plain_lyrics)
const ct = splitLyricLines(chak.plain_lyrics)
console.log(`line counts: madvacharya ${mt.length}, chakkanaina ${ct.length}`)
const same = mt.filter((l) => norm(l) && ct.some((c) => norm(c) === norm(l))).length
console.log(`madvacharya lines that also appear in Chakkanaina: ${same} / ${mt.filter((l) => norm(l)).length}`)

// 2. Ganesh: full English text, untruncated
const g = rows.find((r) => r.title === 'Ganesh Gayatri Mantra')
console.log('\n=== Ganesh Gayatri Mantra, full columns ===')
const te = splitLyricLines(g.plain_lyrics)
const en = splitLyricLines(g.plain_lyrics_en)
const tr = splitLyricLines(g.plain_lyrics_en_tr)
for (let i = 0; i < te.length; i++) {
  console.log(`\n[${i}] TE   ${String(te[i] ?? '').trim() || '(blank)'}`)
  console.log(`    TR   ${String(tr[i] ?? '').trim() || '(blank)'}`)
  console.log(`    EN   ${String(en[i] ?? '').trim() || '(MISSING)'}`)
}
