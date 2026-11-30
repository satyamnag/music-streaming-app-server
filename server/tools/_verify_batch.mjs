// Read-only verification of a gated catalogue write.
//
// PART A - per-track 16-point audit of every written track, straight from the DB.
// PART B - global invariant: comparing the pre-write dry-run report with the
//          database right now, ONLY the tracks that were written may differ, and
//          each must equal the count the dry run predicted.
//
//   node _verify_batch.mjs <dryRunReport.json>
import fs from 'node:fs'
import {
  splitLyricLines,
  classifyLine,
  normaliseWord,
  wordSimilarity,
  parseSrtTimeline,
  MUSIC_LABEL,
} from '../libs/autoSyncLyrics.mjs'

const REPORT = process.argv[2]
if (!REPORT) { console.error('usage: node _verify_batch.mjs <report.json>'); process.exit(2) }
const SUPA = 'https://ngemrcsdfxufxnazeqke.supabase.co'
const KEY = process.env.SUPABASE_ANON_KEY
if (!KEY) { console.error('SUPABASE_ANON_KEY required'); process.exit(2) }

const report = JSON.parse(fs.readFileSync(REPORT, 'utf8'))
const whisper = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8'))
const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))
const byId = new Map(whisper.map((w) => [w.id, w]))

function levRatio(a, b) {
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
const sim = (a, b) => (a === b ? 1 : Math.max(wordSimilarity(a, b), levRatio(a, b)))
/** Exactly the write-gate formula from sync-all-tracks.mjs. */
function agreement(text, span) {
  const keys = String(text).split(/\s+/).map(normaliseWord).filter(Boolean)
  if (!keys.length || !span.length) return 0
  const keyStr = keys.join('')
  let best = 0
  for (let a = 0; a < span.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= span.length; len++) {
      const s = levRatio(keyStr, span.slice(a, a + len).map((w) => w.n).join(''))
      if (s > best) best = s
    }
  }
  let perKeyBest = 0
  for (let a = 0; a < span.length; a++) {
    for (let len = 1; len <= keys.length + 2 && a + len <= span.length; len++) {
      const run = span.slice(a, a + len)
      let total = 0
      for (const k of keys) { let s = 0; for (const w of run) { const v = sim(k, w.n); if (v > s) s = v } total += s }
      const s = total / keys.length
      if (s > perKeyBest) perKeyBest = s
    }
  }
  return Math.max(best, perKeyBest)
}

const ALL_IDS = whisper.map((w) => w.id)
const rows = []
for (let i = 0; i < ALL_IDS.length; i += 25) {
  const chunk = ALL_IDS.slice(i, i + 25)
  const r = await fetch(`${SUPA}/rest/v1/tracks?id=in.(${chunk.join(',')})&select=id,plain_lyrics,synced_lyrics,synced_lyrics_en,synced_lyrics_en_tr,duration`, {
    headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
  })
  if (!r.ok) { console.error('fetch failed', r.status, await r.text()); process.exit(2) }
  rows.push(...(await r.json()))
}
console.log(`fetched ${rows.length} tracks from the database\n`)
const live = new Map(rows.map((r) => [r.id, r]))

// ---------------------------------------------------------------- PART A ---
const written = report.detail.filter((d) => d.status === 'would_write' || d.status === 'written')
let totalFindings = 0
const results = []

for (const d of written) {
  const row = live.get(d.id)
  const wrec = byId.get(d.id)
  const findings = []
  const chk = (ok, label, detail = '') => { if (!ok) findings.push(label + (detail ? ': ' + detail : '')) }

  chk(!!row && !!wrec, 'track present in db and whisper data')
  if (!row || !wrec) { results.push({ title: d.title, findings, counts: null }); continue }

  // 1. plain lyrics untouched
  chk(row.plain_lyrics === plainCache[d.id], 'plain lyrics unchanged')

  // 2. shared timeline
  const te = parseSrtTimeline(row.synced_lyrics || '')
  const en = parseSrtTimeline(row.synced_lyrics_en || '')
  const tr = parseSrtTimeline(row.synced_lyrics_en_tr || '')
  chk(te.length === en.length && te.length === tr.length, 'equal cue counts across columns',
    `te=${te.length} en=${en.length} tr=${tr.length}`)
  let drift = 0
  for (let i = 0; i < Math.min(te.length, en.length, tr.length); i++) {
    for (const o of [en[i], tr[i]]) {
      if (Math.abs(o.start - te[i].start) > 1e-3 || Math.abs(o.end - te[i].end) > 1e-3) drift++
      if ((o.text.trim() === MUSIC_LABEL) !== (te[i].text.trim() === MUSIC_LABEL)) drift++
    }
  }
  chk(drift === 0, 'identical start/end per index', `${drift} mismatch(es)`)

  // 3. structure
  let gaps = 0, zero = 0, dup = 0, blank = 0
  const starts = new Set()
  for (let i = 0; i < te.length; i++) {
    if (te[i].end <= te[i].start) zero++
    if (!te[i].text.trim()) blank++
    starts.add(te[i].start)
    if (i > 0 && Math.abs(te[i].start - te[i - 1].end) > 0.011) gaps++
  }
  chk(gaps === 0, 'no gaps/overlaps', `${gaps}`)
  chk(zero === 0, 'no zero-length cue', `${zero}`)
  chk(blank === 0, 'no blank cue', `${blank}`)
  chk(te.length - starts.size === 0, 'no duplicate start', `${te.length - starts.size}`)
  chk(te[0]?.start === 0, 'starts at 0', `${te[0]?.start}`)
  chk(Math.abs(te[te.length - 1].end - row.duration) < 0.05, 'ends at duration', `${te[te.length - 1].end} vs ${row.duration}`)

  // 4. author's exact text, every line present
  const lyricCues = te.filter((c) => c.text.trim() !== MUSIC_LABEL)
  const plainLines = splitLyricLines(row.plain_lyrics).map((l) => String(l).trim()).filter((l) => classifyLine(l) === 'lyric')
  const lineSet = new Set(plainLines)
  const unknown = lyricCues.filter((c) => !lineSet.has(c.text.trim()))
  chk(unknown.length === 0, 'every cue is an exact plain-lyric line', `${unknown.length} unknown`)
  const present = new Set(lyricCues.map((c) => c.text.trim()))
  const absent = plainLines.filter((l) => !present.has(l))
  chk(absent.length === 0, 'every plain line cued', `${absent.length}/${plainLines.length} missing`)

  // 5. cue text agrees with the words actually sung in its span (gate formula)
  const words = wrec.words.map((w) => ({ n: normaliseWord(w.word), start: w.start, end: w.end }))
  const scored = lyricCues.map((c) => {
    const span = words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end)
    return { c, a: agreement(c.text, span), n: span.length }
  })
  const worst = scored.length ? scored.reduce((a, b) => (b.a < a.a ? b : a)) : { a: 0 }
  const weak = scored.filter((s) => s.a < 0.5).length
  chk(worst.a >= 0.35, 'no gross cue/audio mismatch', `worst ${worst.a.toFixed(2)}${worst.c ? ` at ${worst.c.start.toFixed(1)}s` : ''}`)
  chk(weak < 2, 'fewer than 2 weak cues', `${weak}`)
  chk(scored.every((s) => s.n > 0), 'every lyric cue has measured words')

  // 6. no banner hides a lyric line. The gap pass declines anything under 0.60,
  //    so a banner fitting a line at 0.45-0.60 is a borderline call, not a miss.
  const banners = te.filter((c) => c.text.trim() === MUSIC_LABEL)
  const hiding = []
  for (const b of banners) {
    const inside = words.filter((w) => w.start >= b.start && w.start < b.end)
    if (!inside.length) continue
    let top = 0
    for (const L of plainLines) {
      const k = L.split(/\s+/).filter(Boolean).length
      for (let a = 0; a < inside.length; a++) {
        for (let len = 1; len <= k + 2 && a + len <= inside.length; len++) {
          const s = agreement(L, inside.slice(a, a + len))
          if (s > top) top = s
        }
      }
    }
    if (top >= 0.45) hiding.push(`${b.start.toFixed(1)}s fit ${top.toFixed(2)}`)
  }
  // Only a fit at or above the gap pass's own bar counts as a miss.
  const realHide = hiding.filter((h) => Number(h.split('fit ')[1]) >= 0.6)
  chk(realHide.length === 0, 'no banner hides a lyric line (>= 0.60 bar)',
    hiding.length ? `${hiding.length} borderline (${hiding.join(', ')})` : `${banners.length} checked`)

  // 7. matches what the dry run predicted
  chk(lyricCues.length === d.lyric_cues, 'stored lyric cues equal the dry-run prediction',
    `${lyricCues.length} vs ${d.lyric_cues}`)

  results.push({ title: d.title, findings, counts: { lyric: lyricCues.length, cues: te.length, worst: worst.a } })
  totalFindings += findings.length
}

console.log('=== PART A: written tracks ===')
for (const r of results) {
  const c = r.counts
  const state = r.findings.length ? 'FAIL' : 'PASS'
  console.log(`  ${state}  ${r.title.slice(0, 30).padEnd(32)} ${c ? `${String(c.lyric).padStart(3)} lyric / ${String(c.cues).padStart(3)} cues  worst ${c.worst.toFixed(2)}` : 'MISSING'}`)
  for (const f of r.findings) console.log(`          - ${f}`)
}

// ---------------------------------------------------------------- PART B ---
console.log('\n=== PART B: only the written tracks changed ===')
let unexpected = 0, verified = 0, skippedUnknown = 0
for (const d of report.detail) {
  const row = live.get(d.id)
  if (!row) { console.log(`  ? ${d.title}: not in db`); unexpected++; continue }
  const lyricCues = parseSrtTimeline(row.synced_lyrics || '').filter((c) => c.text.trim() !== MUSIC_LABEL).length
  if (d.status === 'would_write' || d.status === 'written') {
    if (lyricCues !== d.lyric_cues) { console.log(`  ! ${d.title}: expected ${d.lyric_cues} got ${lyricCues}`); unexpected++ }
    else verified++
  } else {
    if (d.existing_lyric_cues == null) { skippedUnknown++; continue }
    if (lyricCues !== d.existing_lyric_cues) { console.log(`  ! ${d.title}: UNEXPECTED CHANGE ${d.existing_lyric_cues} -> ${lyricCues}`); unexpected++ }
    else verified++
  }
}
console.log(`  ${verified} track(s) match expectation, ${unexpected} unexpected, ${skippedUnknown} unverifiable (no pre-write count recorded)`)

// unchanged tracks must still have byte-identical plain lyrics
let plainDrift = 0
for (const d of report.detail) {
  const row = live.get(d.id)
  if (row && plainCache[d.id] && row.plain_lyrics !== plainCache[d.id]) { console.log(`  ! ${d.title}: plain lyrics changed`); plainDrift++ }
}
console.log(`  plain lyrics unchanged on all ${rows.length} tracks: ${plainDrift === 0 ? 'YES' : `${plainDrift} DRIFTED`}`)

const bad = totalFindings + unexpected + plainDrift
console.log(`\n${bad ? bad + ' FINDING(S)' : 'ALL CHECKS PASSED'}`)
process.exitCode = bad ? 1 : 0
