// Read-only: exact line counts for every track whose translation columns are not
// line-parallel, so the content fix is unambiguous.
import fs from 'node:fs'
import { splitLyricLines, classifyLine } from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY
const whisper = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8'))
const ids = whisper.map((w) => w.id)

const rows = []
for (let i = 0; i < ids.length; i += 25) {
  const chunk = ids.slice(i, i + 25)
  const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=in.(${chunk.join(',')})&select=title,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr`, {
    headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
  })
  rows.push(...(await r.json()))
}

const bad = []
for (const row of rows) {
  const te = splitLyricLines(row.plain_lyrics || '')
  const en = splitLyricLines(row.plain_lyrics_en || '')
  const tr = splitLyricLines(row.plain_lyrics_en_tr || '')
  const teSung = te.filter((l) => classifyLine(String(l)) === 'lyric')
  const emptyEn = teSung.filter((l, i) => {
    const idx = te.indexOf(l)
    return !String(en[idx] || '').trim()
  }).length
  const emptyTr = teSung.filter((l) => {
    const idx = te.indexOf(l)
    return !String(tr[idx] || '').trim()
  }).length
  const problems = []
  if (en.length && en.length !== te.length) problems.push(`en ${en.length} vs te ${te.length} (${en.length > te.length ? '+' : ''}${en.length - te.length})`)
  if (tr.length && tr.length !== te.length) problems.push(`en_tr ${tr.length} vs te ${te.length} (${tr.length > te.length ? '+' : ''}${tr.length - te.length})`)
  if (en.length === te.length && emptyEn) problems.push(`en has ${emptyEn} empty line(s)`)
  if (tr.length === te.length && emptyTr) problems.push(`en_tr has ${emptyTr} empty line(s)`)
  if (problems.length) bad.push({ title: row.title, te: te.length, en: en.length, tr: tr.length, problems })
}

bad.sort((a, b) => a.title.localeCompare(b.title))
console.log(`tracks needing a translation fix: ${bad.length} of ${rows.length}\n`)
console.log('track'.padEnd(34) + 'te   en   en_tr   what to change')
for (const b of bad) {
  console.log(String(b.title).slice(0, 32).padEnd(34) + String(b.te).padStart(2) + String(b.en).padStart(5) + String(b.tr).padStart(7) + '   ' + b.problems.join('; '))
}
