import fs from 'node:fs'
import { parseSrtTimeline } from '../libs/autoSyncLyrics.mjs'

const ID = '6bae22b4-73e4-4216-8477-c3634d1911be'
const KEY = process.env.SUPABASE_ANON_KEY
const [row] = await (await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${ID}&select=synced_lyrics`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})).json()

const te = parseSrtTimeline(row.synced_lyrics || '')
const en = parseSrtTimeline(fs.readFileSync(`${ID}-synced_en.srt`, 'utf8'))
const tr = parseSrtTimeline(fs.readFileSync(`${ID}-synced_en_tr.srt`, 'utf8'))
const MUSIC = '{{Music}}'

let fail = 0
const check = (ok, label, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`)
  if (!ok) fail++
}
check(te.length === en.length && te.length === tr.length, 'identical cue count', `te ${te.length} / en ${en.length} / en_tr ${tr.length}`)
let timeDrift = 0, maskDrift = 0, emptySung = 0
for (let i = 0; i < te.length; i++) {
  for (const o of [en[i], tr[i]]) {
    if (Math.abs(o.start - te[i].start) > 1e-6 || Math.abs(o.end - te[i].end) > 1e-6) timeDrift++
    if ((o.text.trim() === MUSIC) !== (te[i].text.trim() === MUSIC)) maskDrift++
  }
  if (te[i].text.trim() !== MUSIC && (!en[i].text.trim() || !tr[i].text.trim())) emptySung++
}
check(timeDrift === 0, 'start/end identical at every index', `${timeDrift} drift`)
check(maskDrift === 0, 'music mask identical at every index', `${maskDrift} drift`)
check(emptySung === 0, 'every sung cue has both translations', `${emptySung} empty`)

// every refrain occurrence must carry the same translation as its first occurrence
const byTe = new Map()
for (let i = 0; i < te.length; i++) {
  const t = te[i].text.trim()
  if (t === MUSIC) continue
  const pair = `${en[i].text.trim()}\u0000${tr[i].text.trim()}`
  if (!byTe.has(t)) byTe.set(t, pair)
  else if (byTe.get(t) !== pair) { console.log(`FAIL  inconsistent translation for repeated line: ${t}`); fail++ }
}
check(byTe.size === 24, 'all 24 distinct lines translated consistently', `${byTe.size} distinct`)

console.log('\n  #   time                  TE                                   EN (translation)                     EN_TR (transliteration)')
for (let i = 0; i < te.length; i++) {
  const t = `${te[i].start.toFixed(2)}-${te[i].end.toFixed(2)}`.padStart(18)
  console.log(`${String(i + 1).padStart(3)} ${t}  ${te[i].text.trim().slice(0, 30).padEnd(32)} ${en[i].text.trim().slice(0, 36).padEnd(37)} ${tr[i].text.trim().slice(0, 34)}`)
}
console.log(`\n${fail ? fail + ' FINDING(S)' : 'ALL CHECKS PASSED'}`)
process.exitCode = fail ? 1 : 0
