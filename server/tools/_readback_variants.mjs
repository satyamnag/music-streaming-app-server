import crypto from 'node:crypto'
import fs from 'node:fs'
import { parseSrtTimeline, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const ID = '6bae22b4-73e4-4216-8477-c3634d1911be'
const KEY = process.env.SUPABASE_ANON_KEY
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex')

const [row] = await (await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${ID}&select=title,plain_lyrics,plain_lyrics_en,plain_lyrics_en_tr,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})).json()

let fail = 0
const check = (ok, label, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`)
  if (!ok) fail++
}

const te = parseSrtTimeline(row.synced_lyrics || '')
const en = parseSrtTimeline(row.synced_lyrics_en || '')
const tr = parseSrtTimeline(row.synced_lyrics_en_tr || '')
console.log(`${row.title}: stored cues te ${te.length} | en ${en.length} | en_tr ${tr.length}`)
check(te.length === 43, 'Telugu timeline untouched (43 cues)', `${te.length}`)
check(en.length === 43 && tr.length === 43, 'both new columns have 43 cues')

let drift = 0, mask = 0, empty = 0, gaps = 0
for (let i = 0; i < te.length; i++) {
  for (const o of [en[i], tr[i]]) {
    if (Math.abs(o.start - te[i].start) > 1e-6 || Math.abs(o.end - te[i].end) > 1e-6) drift++
    if ((o.text.trim() === MUSIC_LABEL) !== (te[i].text.trim() === MUSIC_LABEL)) mask++
  }
  if (te[i].text.trim() !== MUSIC_LABEL && (!en[i].text.trim() || !tr[i].text.trim())) empty++
  if (i > 0) for (const col of [te, en, tr]) if (Math.abs(col[i].start - col[i - 1].end) > 1e-3) gaps++
}
check(drift === 0, 'start/end identical to the Telugu column at every index', `${drift}`)
check(mask === 0, 'music mask identical at every index', `${mask}`)
check(empty === 0, 'every sung cue has both translations', `${empty}`)
check(gaps === 0, 'no gap/overlap inside any column', `${gaps}`)
check(te[0].start === 0 && Math.abs(te[te.length - 1].end - 291) < 1e-3, 'timeline spans 0 -> 291s')
check(Math.abs(en[0].start) < 1e-9 && Math.abs(en[en.length - 1].end - 291) < 1e-3, 'en column spans the same 0 -> 291s')

// the stored values must equal what the renderer produced locally
for (const [col, file] of [['en', `${ID}-synced_en.srt`], ['en_tr', `${ID}-synced_en_tr.srt`]]) {
  const db = String(row[col === 'en' ? 'synced_lyrics_en' : 'synced_lyrics_en_tr'] || '')
  const local = fs.readFileSync(file, 'utf8')
  const same = sha(db.trim()) === sha(local.trim())
  check(same, `stored ${col} equals the validated renderer output`, `db ${sha(db).slice(0, 12)}… local ${sha(local).slice(0, 12)}…`)
}

// plain lyric columns must be untouched
const rawCount = (s) => String(s || '').replace(/\r\n/g, '\n').split('\n').length
check(rawCount(row.plain_lyrics) === 37 && rawCount(row.plain_lyrics_en) === 37 && rawCount(row.plain_lyrics_en_tr) === 37,
  'plain lyric columns still line-parallel (37/37/37)')

console.log(`\n${fail ? fail + ' FINDING(S)' : 'ALL CHECKS PASSED'}`)
process.exitCode = fail ? 1 : 0
