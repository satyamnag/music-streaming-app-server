// Read-only: certify EVERY track against the full check set, so we know exactly how
// many are perfect rather than "probably fine".
//
// Per track:
//   1  timeline starts at 0 and ends at the duration, no gap/overlap/zero/dup/blank
//   2  the three language columns share one timeline (count, times, music mask)
//   3  every sung cue is an EXACT plain-lyric line
//   4  every plain-lyric line is cued at least once
//   5  no cue is suspect (empty span / another line fits clearly better / unexplained)
//   6  no music banner hides a lyric line
//   7  no gross cue/audio mismatch and fewer than 2 weak cues (the write gate)
import fs from 'node:fs'
import {
  splitLyricLines, classifyLine, normaliseWord, parseSrtTimeline, MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const KEY = process.env.SUPABASE_ANON_KEY
const whisper = new Map(JSON.parse(fs.readFileSync('whisper-words.json', 'utf8')).map((w) => [w.id, w]))
const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))

function lev(a, b) {
  if (!a || !b) return 0
  if (a === b) return 1
  let prev = Array.from({ length: b.length + 1 }, (_, j) => j)
  for (let i = 1; i <= a.length; i++) {
    const cur = [i]
    for (let j = 1; j <= b.length; j++) cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1))
    prev = cur
  }
  return 1 - prev[b.length] / Math.max(a.length, b.length)
}
function onsetCov(line, span) {
  if (!line || !span) return 0
  if (span.startsWith(line)) return 1
  const n = line.length, m = span.length
  if (!n || !m) return 0
  let prev = new Uint16Array(m + 1), cur = new Uint16Array(m + 1)
  for (let j = 0; j <= m; j++) prev[j] = j
  for (let i = 1; i <= n; i++) {
    cur[0] = i
    const c = line.charCodeAt(i - 1)
    for (let j = 1; j <= m; j++) {
      const d = prev[j - 1] + (c === span.charCodeAt(j - 1) ? 0 : 1)
      const up = prev[j] + 1, left = cur[j - 1] + 1
      cur[j] = d < up ? (d < left ? d : left) : (up < left ? up : left)
    }
    const t = prev; prev = cur; cur = t
  }
  let best = prev[m]
  for (let j = 1; j <= m; j++) if (prev[j] < best) best = prev[j]
  return Math.max(0, 1 - best / n)
}
const covCache = new Map()
const cov = (line, span) => {
  const k = line + '\u0000' + span
  let v = covCache.get(k)
  if (v === undefined) { v = onsetCov(line, span); covCache.set(k, v) }
  return v
}
function agreement(text, span) {
  const keys = String(text).split(/\s+/).map(normaliseWord).filter(Boolean)
  if (!keys.length || !span.length) return 0
  const keyStr = keys.join('')
  let best = 0
  for (let a = 0; a < span.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= span.length; len++) {
      const s = lev(keyStr, span.slice(a, a + len).map((w) => w.n).join(''))
      if (s > best) best = s
    }
  }
  let perKey = 0
  for (let a = 0; a < span.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= span.length; len++) {
      const run = span.slice(a, a + len)
      let total = 0
      for (const k of keys) { let s = 0; for (const w of run) { const v = w.n === k ? 1 : lev(k, w.n); if (v > s) s = v } total += s }
      const s = total / keys.length
      if (s > perKey) perKey = s
    }
  }
  return Math.max(best, perKey)
}

const ids = [...whisper.keys()]
const rows = []
for (let i = 0; i < ids.length; i += 25) {
  const chunk = ids.slice(i, i + 25)
  const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=in.(${chunk.join(',')})&select=id,title,plain_lyrics,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr,duration`, {
    headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
  })
  rows.push(...(await r.json()))
}

const results = []
for (const row of rows) {
  const wrec = whisper.get(row.id)
  if (!wrec) continue
  const fails = []
  const dur = Number(row.duration)
  const te = parseSrtTimeline(row.synced_lyrics || '')
  const en = parseSrtTimeline(row.synced_lyrics_en || '')
  const tr = parseSrtTimeline(row.synced_lyrics_en_tr || '')

  if (!te.length) { fails.push('no timeline'); results.push({ title: row.title, fails }); continue }
  let gaps = 0, zero = 0, blank = 0
  const starts = new Set()
  for (let i = 0; i < te.length; i++) {
    if (te[i].end <= te[i].start) zero++
    if (!te[i].text.trim()) blank++
    starts.add(te[i].start)
    if (i > 0 && Math.abs(te[i].start - te[i - 1].end) > 0.011) gaps++
  }
  if (te[0].start !== 0) fails.push('does not start at 0')
  if (Math.abs(te[te.length - 1].end - dur) > 0.05) fails.push('does not end at duration')
  if (gaps) fails.push(`${gaps} gap/overlap`)
  if (zero) fails.push(`${zero} zero-length`)
  if (blank) fails.push(`${blank} blank`)
  if (te.length - starts.size) fails.push(`${te.length - starts.size} duplicate start`)

  if (te.length !== en.length || te.length !== tr.length) fails.push('column cue count differs')
  else {
    let drift = 0
    for (let i = 0; i < te.length; i++) {
      for (const o of [en[i], tr[i]]) {
        if (Math.abs(o.start - te[i].start) > 1e-3 || Math.abs(o.end - te[i].end) > 1e-3) drift++
        if ((o.text.trim() === MUSIC_LABEL) !== (te[i].text.trim() === MUSIC_LABEL)) drift++
      }
    }
    if (drift) fails.push(`${drift} column drift`)
  }

  const lines = splitLyricLines(row.plain_lyrics).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
  const lineChars = lines.map((l) => l.split(/\s+/).map(normaliseWord).filter(Boolean).join(''))
  const sung = te.filter((c) => c.text.trim() !== MUSIC_LABEL)
  const banners = te.filter((c) => c.text.trim() === MUSIC_LABEL)
  const lineSet = new Set(lines)
  const unknown = sung.filter((c) => !lineSet.has(c.text.trim()))
  if (unknown.length) fails.push(`${unknown.length} cue not an exact plain line`)
  const cued = new Set(sung.map((c) => c.text.trim()))
  const absent = lines.filter((l) => !cued.has(l))
  if (absent.length) fails.push(`${absent.length}/${lines.length} lines untimed`)

  const words = wrec.words.map((w) => ({ n: normaliseWord(w.word), start: w.start }))
  let suspect = 0
  const ags = []
  for (const c of sung) {
    const spanWords = words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end)
    const span = spanWords.map((w) => w.n).join('')
    const li = lines.indexOf(c.text.trim())
    const covOwn = li >= 0 ? cov(lineChars[li], span) : 0
    let alt = 0
    for (let k = 0; k < lineChars.length; k++) { if (k === li) continue; const s = cov(lineChars[k], span); if (s > alt) alt = s }
    if (!spanWords.length || (alt >= 0.6 && alt > covOwn + 0.15) || covOwn < 0.5) suspect++
    ags.push(agreement(c.text, spanWords))
  }
  if (suspect) fails.push(`${suspect} suspect cue(s)`)

  let hiding = 0
  for (const b of banners) {
    const inside = words.filter((w) => w.start >= b.start && w.start < b.end)
    if (!inside.length) continue
    let top = 0
    for (let li = 0; li < lineChars.length; li++) {
      for (let a = 0; a < inside.length; a++) {
        for (let len = 1; len <= 9 && a + len <= inside.length; len++) {
          const s = cov(lineChars[li], inside.slice(a, a + len).map((w) => w.n).join(''))
          if (s > top) top = s
        }
      }
    }
    if (top >= 0.6) hiding++
  }
  if (hiding) fails.push(`${hiding} banner hides a lyric`)

  const worst = ags.length ? Math.min(...ags) : 0
  const weak = ags.filter((a) => a < 0.5).length
  if (worst < 0.35) fails.push(`worst agreement ${worst.toFixed(2)}`)
  if (weak >= 2) fails.push(`${weak} weak cues`)

  results.push({ title: row.title, fails, sung: sung.length, banners: banners.length, lines: lines.length })
}

const perfect = results.filter((r) => r.fails.length === 0)
console.log(`tracks certified            : ${perfect.length} / ${results.length}`)
console.log(`tracks with any finding     : ${results.length - perfect.length}`)
const reasons = {}
for (const r of results) for (const f of r.fails) {
  const k = f.replace(/^\d+/, 'N')
  reasons[k] = (reasons[k] || 0) + 1
}
console.log('\nfinding frequency (a track can have several):')
for (const [k, v] of Object.entries(reasons).sort((a, b) => b[1] - a[1])) console.log(`  ${String(v).padStart(3)}  ${k}`)

console.log(`\nfailed tracks (${results.length - perfect.length}):`)
for (const r of results.filter((x) => x.fails.length).sort((a, b) => a.fails.length - b.fails.length)) {
  console.log(`  ${r.title.slice(0, 30).padEnd(32)} ${r.fails.join('; ')}`)
}
fs.writeFileSync('_certify-all.json', JSON.stringify(results, null, 1), 'utf8')
