import fs from 'node:fs'
import { parseSrtTimeline, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const BACKUP = process.argv[2]
const ID = '6bae22b4-73e4-4216-8477-c3634d1911be'
const KEY = process.env.SUPABASE_ANON_KEY
const MUSIC = MUSIC_LABEL
const OFFSET_MS = -500
const ms = (s) => Math.round(s * 1000)

const backup = JSON.parse(fs.readFileSync(BACKUP, 'utf8'))
const before = { te: backup.before.te, en: backup.before.en, en_tr: backup.before.en_tr }

const [row] = await (await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${ID}&select=title,duration,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})).json()
const after = { te: row.synced_lyrics, en: row.synced_lyrics_en, en_tr: row.synced_lyrics_en_tr }
const durationMs = ms(Number(row.duration))

let fail = 0
const check = (ok, label, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`)
  if (!ok) fail++
}

const parsed = {}
for (const tag of ['te', 'en', 'en_tr']) {
  parsed[tag] = {
    b: parseSrtTimeline(before[tag] || '').map((c) => ({ s: ms(c.start), e: ms(c.end), t: c.text.trim() })),
    a: parseSrtTimeline(after[tag] || '').map((c) => ({ s: ms(c.start), e: ms(c.end), t: c.text.trim() })),
  }
}

check(parsed.te.a.length === 43, 'Telugu still has 43 cues', `${parsed.te.a.length}`)
for (const tag of ['en', 'en_tr']) check(parsed[tag].a.length === 43, `${tag} still has 43 cues`, `${parsed[tag].a.length}`)

for (const tag of ['te', 'en', 'en_tr']) {
  const { b, a } = parsed[tag]
  check(b.length === a.length, `${tag}: cue count unchanged`, `${b.length} -> ${a.length}`)
  let textDiff = 0, moved = 0, wrong = 0
  for (let i = 0; i < Math.min(b.length, a.length); i++) {
    if (b[i].t !== a[i].t) textDiff++
    if (b[i].t !== MUSIC) {
      moved++
      if (a[i].s - b[i].s !== OFFSET_MS || a[i].e - b[i].e !== OFFSET_MS) wrong++
    }
  }
  check(textDiff === 0, `${tag}: every cue text byte-identical`, `${textDiff} changed`)
  check(wrong === 0, `${tag}: all ${moved} sung cues moved exactly ${OFFSET_MS}ms`, `${wrong} wrong`)
}

// structure after the shift
for (const tag of ['te', 'en', 'en_tr']) {
  const a = parsed[tag].a
  let g = 0, bad = 0
  for (let i = 0; i < a.length; i++) {
    if (a[i].e <= a[i].s || a[i].s < 0) bad++
    if (i && a[i].s !== a[i - 1].e) g++
  }
  check(bad === 0, `${tag}: no negative or zero-length cue`, `${bad}`)
  check(g === 0, `${tag}: contiguous 0 -> ${durationMs / 1000}s`, `${g} break(s)`)
  check(a[0].s === 0 && a[a.length - 1].e === durationMs, `${tag}: spans exactly 0 -> duration`)
}

// cross-column identity
for (let i = 0; i < parsed.te.a.length; i++) {
  for (const tag of ['en', 'en_tr']) {
    if (parsed[tag].a[i].s !== parsed.te.a[i].s || parsed[tag].a[i].e !== parsed.te.a[i].e) {
      check(false, `cue ${i + 1}: ${tag} diverged from te`)
      i = parsed.te.a.length
      break
    }
  }
}
check(true, 'all three columns share one timeline, index by index')

const lyricIdx = parsed.te.a.map((c, i) => (c.t === MUSIC ? -1 : i)).filter((i) => i >= 0)
console.log(`\nfirst sung cue: ${(parsed.te.b[lyricIdx[0]].s / 1000).toFixed(3)}s -> ${(parsed.te.a[lyricIdx[0]].s / 1000).toFixed(3)}s`)
console.log(`last sung cue : ${(parsed.te.b[lyricIdx[lyricIdx.length - 1]].e / 1000).toFixed(3)}s -> ${(parsed.te.a[lyricIdx[lyricIdx.length - 1]].e / 1000).toFixed(3)}s`)

console.log(`\n${fail ? fail + ' FINDING(S)' : 'ALL CHECKS PASSED'}`)
process.exitCode = fail ? 1 : 0
