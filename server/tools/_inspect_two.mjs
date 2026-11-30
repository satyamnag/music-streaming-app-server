import fs from 'node:fs'
import { splitLyricLines, classifyLine } from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY
const H = { apikey: KEY, Authorization: `Bearer ${KEY}` }
const titles = process.argv.slice(2)

for (const title of titles) {
  const rows = await (await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?select=id,title,album,duration,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr&title=eq.${encodeURIComponent(title)}`, { headers: H })).json()
  if (!rows.length) { console.log(`!! not found: ${title}`); continue }
  const r = rows[0]
  console.log(`\n${'='.repeat(100)}\n${r.title}   [${r.album}]  ${r.duration}s  id=${r.id}`)

  const te = splitLyricLines(r.plain_lyrics || '')
  const en = splitLyricLines(r.plain_lyrics_en || '')
  const tr = splitLyricLines(r.plain_lyrics_en_tr || '')
  console.log(`lines: te ${te.length} | en ${en.length} | en_tr ${tr.length}`)
  console.log(`sung (classifyLine=lyric): ${te.filter((l) => classifyLine(String(l)) === 'lyric').length}`)

  const max = Math.max(te.length, en.length, tr.length)
  console.log('\n  idx | TE                                      | EN                                      | EN_TR')
  for (let i = 0; i < max; i++) {
    const t = String(te[i] ?? '').trim().slice(0, 38)
    const e = String(en[i] ?? '').trim().slice(0, 38)
    const x = String(tr[i] ?? '').trim().slice(0, 38)
    console.log(`  ${String(i).padStart(3)} | ${t.padEnd(39)} | ${e.padEnd(39)} | ${x}`)
  }

  const cues = (r.synced_lyrics || '').split(/\r?\n\r?\n/).filter(Boolean).length
  const cuesEn = (r.synced_lyrics_en || '').split(/\r?\n\r?\n/).filter(Boolean).length
  const cuesTr = (r.synced_lyrics_en_tr || '').split(/\r?\n\r?\n/).filter(Boolean).length
  console.log(`\nstored sync: te ${cues} cues | en ${cuesEn} | en_tr ${cuesTr}`)
}
