import fs from 'node:fs'
import { parseSrtTimeline, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY
const ID = '6bae22b4-73e4-4216-8477-c3634d1911be'
const [row] = await (await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${ID}&select=title,synced_lyrics`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})).json()

const db = parseSrtTimeline(row.synced_lyrics)          // current, owner-confirmed (already -0.5s)
const auto = parseSrtTimeline(fs.readFileSync('wx3/reconciled.srt', 'utf8')) // pipeline output (not shifted)
const MUSIC = MUSIC_LABEL

console.log(`${row.title}`)
console.log(`db cues ${db.length} (${db.filter((c) => c.text.trim() !== MUSIC).length} sung) | pipeline cues ${auto.length} (${auto.filter((c) => c.text.trim() !== MUSIC).length} sung)`)

const dbSung = db.filter((c) => c.text.trim() !== MUSIC)
const autoSung = auto.filter((c) => c.text.trim() !== MUSIC)
if (dbSung.length !== autoSung.length) { console.log('CUE COUNT MISMATCH'); process.exit(1) }

let sameText = 0
const deltas = []
for (let i = 0; i < dbSung.length; i++) {
  if (dbSung[i].text.trim() === autoSung[i].text.trim()) sameText++
  deltas.push({ i: i + 1, dStart: autoSung[i].start - dbSung[i].start, dEnd: autoSung[i].end - dbSung[i].end })
}
const abs = deltas.map((x) => Math.abs(x.dStart)).sort((a, b) => a - b)
const med = abs[Math.floor((abs.length - 1) / 2)]
const max = abs[abs.length - 1]
console.log(`same order + identical text: ${sameText}/${dbSung.length}`)
console.log(`pipeline minus database (database is already shifted -0.5s):`)
console.log(`  median |dStart| ${med.toFixed(3)}s   max ${max.toFixed(3)}s`)

// correcting for the known 0.5s shift: expected difference is +0.5 if identical
const corrected = deltas.map((x) => Math.abs(x.dStart - 0.5))
const cMed = corrected.slice().sort((a, b) => a - b)[Math.floor((corrected.length - 1) / 2)]
const cMax = Math.max(...corrected)
console.log(`  after removing the known 0.5s shift: median ${cMed.toFixed(3)}s   max ${cMax.toFixed(3)}s`)

console.log('\n  #   db (shifted)          pipeline             dStart')
for (const x of deltas) {
  const a = dbSung[x.i - 1], b = autoSung[x.i - 1]
  const mark = Math.abs(x.dStart - 0.5) > 0.5 ? '  <-- differs' : ''
  console.log(`${String(x.i).padStart(3)}  ${(a.start.toFixed(3) + '-' + a.end.toFixed(3)).padEnd(21)} ${(b.start.toFixed(3) + '-' + b.end.toFixed(3)).padEnd(20)} ${(x.dStart >= 0 ? '+' : '') + x.dStart.toFixed(3)}${mark}`)
}
