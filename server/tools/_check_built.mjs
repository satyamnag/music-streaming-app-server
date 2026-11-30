import fs from 'node:fs'
import { parseSrtTimeline, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const TITLE = process.argv[2]
const KEY = process.env.SUPABASE_ANON_KEY
const H = { apikey: KEY, Authorization: `Bearer ${KEY}` }
const [row] = await (await fetch(
  `https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?select=id,title,duration,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr&title=eq.${encodeURIComponent(TITLE)}`,
  { headers: H })).json()
if (!row) { console.error('track not found: ' + TITLE); process.exit(1) }

const te = parseSrtTimeline(row.synced_lyrics || '')
const en = parseSrtTimeline(row.synced_lyrics_en || '')
const tr = parseSrtTimeline(row.synced_lyrics_en_tr || '')
const dur = Number(row.duration)
let fail = 0
const check = (ok, label, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`)
  if (!ok) fail++
}
const sung = (c) => c.filter((x) => x.text.trim() !== MUSIC_LABEL)
const music = (c) => c.filter((x) => x.text.trim() === MUSIC_LABEL)

console.log(`${row.title}  ${dur}s`)
console.log(`cues: te ${te.length} / en ${en.length} / en_tr ${tr.length}   sung ${sung(te).length}   music ${music(te).length}\n`)
check(te.length > 0, 'Telugu timeline present')
check(te.length === en.length && te.length === tr.length, 'identical cue count across the three columns')
let drift = 0, mask = 0, empty = 0, gaps = 0
for (let i = 0; i < te.length; i++) {
  for (const o of [en[i], tr[i]]) {
    if (Math.abs(o.start - te[i].start) > 1e-6 || Math.abs(o.end - te[i].end) > 1e-6) drift++
    if ((o.text.trim() === MUSIC_LABEL) !== (te[i].text.trim() === MUSIC_LABEL)) mask++
    if (te[i].text.trim() !== MUSIC_LABEL && !o.text.trim()) empty++
  }
  if (i) for (const c of [te, en, tr]) if (Math.abs(c[i].start - c[i - 1].end) > 1e-3) gaps++
}
check(drift === 0, 'start/end identical at every index', `${drift}`)
check(mask === 0, 'music mask identical at every index', `${mask}`)
check(empty === 0, 'every sung cue has both translations', `${empty}`)
check(gaps === 0, 'no gap/overlap inside any column', `${gaps}`)
check(te[0]?.start === 0, 'starts at 0', te[0]?.start)
check(Math.abs(te[te.length - 1].end - dur) < 0.05, 'ends at the track duration', `${te[te.length - 1].end} vs ${dur}`)
const tooShort = sung(te).filter((c) => c.end - c.start < 0.5)
check(tooShort.length === 0, 'no implausibly short sung cue', `${tooShort.length}`)
const longest = sung(te).reduce((a, b) => (b.end - b.start > a.end - a.start ? b : a), { end: 0, start: 0, text: '' })
check(longest.end - longest.start < 30, 'no implausibly long sung cue', `longest ${(longest.end - longest.start).toFixed(1)}s`)

console.log('\nmusic cues: ' + music(te).map((c) => `${c.start.toFixed(2)}-${c.end.toFixed(2)}`).join(', '))
console.log('\nfirst 4 sung cues:')
sung(te).slice(0, 4).forEach((c) => console.log(`  ${c.start.toFixed(2)}-${c.end.toFixed(2)}  ${c.text.slice(0, 34)}`))
console.log('\n' + (fail ? fail + ' FINDING(S)' : 'ALL CHECKS PASSED'))
process.exitCode = fail ? 1 : 0
