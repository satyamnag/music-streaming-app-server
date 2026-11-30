#!/usr/bin/env node
// Scratch (uncommitted): independent audit of an aligned timeline, run locally on
// the workflow artifacts. Adds the three things the pipeline itself cannot assert:
//
//   1. REPETITION INTEGRITY - every supplied occurrence got its own cue, in order,
//      with distinct timestamps (the reason this track needs a monotone script).
//   2. ASR AGREEMENT       - how much of each line the independent Whisper words
//      inside its cue actually explain, plus where a better fit exists.
//   3. MUSIC EVIDENCE      - the {{Music}} cues must sit where the aligner saw no
//      singing (mean 1 - p(blank) well below a sung cue's).
//
//   node _audit_aligned.mjs --aligned final.srt --words whisper-words.json \
//        --align-report whisperx-align-report.json --supplied inputs/X.source.srt \
//        --duration 398
import fs from 'node:fs'

const arg = (n, d = null) => {
  const i = process.argv.indexOf(`--${n}`)
  return i === -1 ? d : process.argv[i + 1]
}
const MUSIC = '{{Music}}'

const parseSrt = (text) => text.replace(/\r\n/g, '\n').trim().split(/\n\n+/).map((b) => {
  const lines = b.split('\n').filter((l) => l.trim())
  const ti = lines.findIndex((l) => l.includes('-->'))
  if (ti === -1) return null
  const m = /(\d+):(\d+):(\d+),(\d+) --> (\d+):(\d+):(\d+),(\d+)/.exec(lines[ti])
  return {
    start: +m[1] * 3600 + +m[2] * 60 + +m[3] + +m[4] / 1000,
    end: +m[5] * 3600 + +m[6] * 60 + +m[7] + +m[8] / 1000,
    text: lines.slice(ti + 1).join(' ').trim(),
  }
}).filter(Boolean)

const norm = (s) => String(s).replace(/[^\p{L}\p{N}]/gu, '').toLowerCase()

/** Semiglobal: whole `line` against any substring of `span`. */
function coverage(line, span) {
  if (!line || !span) return 0
  if (span.includes(line)) return 1
  const n = line.length, m = span.length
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
  let best = prev[0]
  for (let j = 1; j <= m; j++) if (prev[j] < best) best = prev[j]
  return Math.max(0, 1 - best / n)
}

/** Anchored-start coverage: leading junk is penalised, a free end is allowed. */
function onsetCoverage(line, span) {
  if (!line || !span) return 0
  if (span.startsWith(line)) return 1
  const n = line.length, m = span.length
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
  for (let j = 1; j < m; j++) if (prev[j] < best) best = prev[j]
  return Math.max(0, 1 - best / n)
}

const ALIGNED = arg('aligned')
const WORDS = arg('words')
const ALIGN_REPORT = arg('align-report')
const SUPPLIED = arg('supplied')
const DURATION = Number(arg('duration'))
if (!ALIGNED) { console.error('--aligned required'); process.exit(2) }

const cues = parseSrt(fs.readFileSync(ALIGNED, 'utf8'))
const lyric = cues.filter((c) => c.text !== MUSIC)
const music = cues.filter((c) => c.text === MUSIC)
const words = WORDS && fs.existsSync(WORDS) ? JSON.parse(fs.readFileSync(WORDS, 'utf8')) : []
const align = ALIGN_REPORT && fs.existsSync(ALIGN_REPORT) ? JSON.parse(fs.readFileSync(ALIGN_REPORT, 'utf8')) : null

let fail = 0
const check = (ok, label, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`)
  if (!ok) fail++
}
const pct = (arr, p) => {
  if (!arr.length) return NaN
  const s = [...arr].sort((a, b) => a - b)
  return s[Math.min(s.length - 1, Math.max(0, Math.round((p / 100) * (s.length - 1))))]
}

console.log(`timeline: ${cues.length} cues (${lyric.length} sung, ${music.length} music), ` +
  `${cues[0].start.toFixed(3)} -> ${cues[cues.length - 1].end.toFixed(3)}`)
check(cues[0].start === 0, 'starts at 0', cues[0].start)
check(Math.abs(cues[cues.length - 1].end - DURATION) < 0.05, 'ends at the duration',
  `${cues[cues.length - 1].end} vs ${DURATION}`)
let gaps = 0
for (let i = 1; i < cues.length; i++) if (Math.abs(cues[i].start - cues[i - 1].end) > 1e-6) gaps++
check(gaps === 0, 'contiguous, no gap or overlap', String(gaps))
check(cues.every((c) => c.end > c.start), 'no zero-length cue')

// ---------------------------------------------------------------- 1. repetitions
console.log('\n--- repetition integrity ---')
const byLine = new Map()
lyric.forEach((c, i) => {
  if (!byLine.has(c.text)) byLine.set(c.text, [])
  byLine.get(c.text).push({ i: i + 1, start: c.start, end: c.end })
})
let suppliedCounts = null
if (SUPPLIED && fs.existsSync(SUPPLIED)) {
  const sup = parseSrt(fs.readFileSync(SUPPLIED, 'utf8')).filter((c) => c.text !== MUSIC)
  suppliedCounts = new Map()
  for (const c of sup) suppliedCounts.set(c.text, (suppliedCounts.get(c.text) || 0) + 1)
}
let countMismatch = 0
let clustered = 0
for (const [line, occ] of [...byLine].sort((a, b) => b[1].length - a[1].length)) {
  const want = suppliedCounts ? suppliedCounts.get(line) : occ.length
  const ok = want === occ.length
  if (!ok) countMismatch++
  // a repeated line must occupy distinct, increasing, non-degenerate spans
  const distinct = occ.every((o, k) => k === 0 || o.start > occ[k - 1].start)
  const nonZero = occ.every((o) => o.end - o.start >= 0.2)
  if (!distinct || !nonZero) clustered++
  console.log(`  ${ok ? 'ok  ' : 'DIFF'} ${String(occ.length).padStart(2)}x (supplied ${want})  ` +
    `${occ.map((o) => o.start.toFixed(1)).join(', ')}   ${line.slice(0, 30)}`)
}
check(countMismatch === 0, 'every line has exactly the supplied number of occurrences', `${countMismatch} differ`)
check(clustered === 0, 'repeated lines sit at distinct, non-degenerate spans', `${clustered} bad`)

// ------------------------------------------------------- 1b. supplied timestamps
if (SUPPLIED && fs.existsSync(SUPPLIED)) {
  const sup = parseSrt(fs.readFileSync(SUPPLIED, 'utf8')).filter((c) => c.text !== MUSIC)
  const placeholders = sup.length > 1 && sup[0].end - sup[0].start < 1.01 && sup[1].end - sup[1].start < 1.01
  if (placeholders) {
    console.log('\n--- supplied timestamps: placeholders only, nothing to compare ---')
  } else if (sup.length === lyric.length) {
    console.log('\n--- supplied timestamps vs the audio ---')
    const d = lyric.map((c, i) => c.start - sup[i].start)
    const abs = d.map((x) => Math.abs(x))
    const order = lyric.every((c, i) => i === 0 || c.start > lyric[i - 1].start)
    console.log(`  start delta (audio - supplied): median ${pct(d, 50).toFixed(2)}s  ` +
      `p10 ${pct(d, 10).toFixed(2)}s  p90 ${pct(d, 90).toFixed(2)}s  ` +
      `|max| ${Math.max(...abs).toFixed(2)}s`)
    console.log(`  lines off by more than 2s: ${abs.filter((x) => x > 2).length}  ` +
      `more than 10s: ${abs.filter((x) => x > 10).length}`)
    check(abs.filter((x) => x > 10).length <= sup.length * 0.5,
      'the supplied grid is at least in the right place', `${abs.filter((x) => x > 10).length} lines >10s off`)
    if (!order) console.log('  (the produced timeline is not monotone - that would be a defect)')
    const worst = d.map((x, i) => ({ i: i + 1, d: x, t: lyric[i].text }))
      .sort((a, b) => Math.abs(b.d) - Math.abs(a.d)).slice(0, 8)
    console.log('  largest corrections:')
    for (const w of worst) console.log(`    line ${String(w.i).padStart(2)}: ${w.d >= 0 ? '+' : ''}${w.d.toFixed(2)}s  ${w.t.slice(0, 34)}`)
  }
}

// ---------------------------------------------------------------- 2. ASR agreement
if (words.length) {
  console.log('\n--- independent Whisper agreement ---')
  const inSpan = [], onset = [], flagged = []
  const startDelta = [], endDelta = []
  lyric.forEach((c, i) => {
    const line = norm(c.text)
    const inside = words.filter((w) => w.start >= c.start - 0.05 && w.start < c.end)
    const span = inside.map((w) => norm(w.word || w.n || '')).join('')
    const cov = coverage(line, span)
    const onc = onsetCoverage(line, span)
    inSpan.push(cov); onset.push(onc)
    if (inside.length) {
      startDelta.push(c.start - inside[0].start)
      endDelta.push(inside[inside.length - 1].end - c.end)
    }
    // A "better fit elsewhere" is only suspicious when the better window is nowhere near
    // this cue AND the text is not a repeated line. With a refrain that occurs 8x, an
    // identical text match always exists at the other occurrences - that is ambiguity
    // inherent to the TEXT, not evidence that the cue is misplaced.
    let best = cov, where = null
    if (cov < 0.6) {
      const k = Math.max(2, Math.round(line.length / 5))
      for (let a = 0; a < words.length; a++) {
        for (let ln = Math.max(1, k - 3); ln <= k + 3 && a + ln <= words.length; ln++) {
          const s = coverage(line, words.slice(a, a + ln).map((w) => norm(w.word || w.n || '')).join(''))
          if (s > best) { best = s; where = [words[a].start, words[a + ln - 1].end] }
        }
      }
    }
    if (where && best >= 0.6 && best > cov + 0.15 && Math.abs(where[0] - c.start) > 1.5) {
      const overlapsCue = where[0] <= c.end + 0.3 && where[1] >= c.start - 0.3
      // An identical text match at ANOTHER occurrence of the same line is inherent to a
      // refrain: the ASR cannot tell occurrence 1 from occurrence 8, so the best window
      // legitimately lands on a sibling.
      const repeatHit = (byLine.get(c.text) || []).some((o) => o.start !== c.start &&
        o.start <= where[1] + 0.5 && o.end >= where[0] - 0.5)
      // A DIFFERENT line elsewhere in the song can explain most of this line's text too
      // when the two share a phrase (measured: "మించు మధుర రామ నామము," vs the refrain
      // "రామ నామము మధురము,"). If the better window sits inside another cue, it is that
      // cue's words, not evidence that this cue is misplaced.
      const otherCue = lyric.some((o) => o !== c &&
        o.start <= where[1] + 0.5 && o.end >= where[0] - 0.5)
      const kind = overlapsCue ? 'contained' : (repeatHit || otherCue) ? 'other' : 'suspect'
      flagged.push({ i: i + 1, cov, best, where, text: c.text, kind })
    }
  })
  const mean = (a) => a.reduce((x, y) => x + y, 0) / Math.max(1, a.length)
  console.log(`  words: ${words.length}`)
  console.log(`  in-span coverage : mean ${mean(inSpan).toFixed(3)}  median ${pct(inSpan, 50).toFixed(3)}  ` +
    `p10 ${pct(inSpan, 10).toFixed(3)}  min ${Math.min(...inSpan).toFixed(3)}`)
  console.log(`  onset coverage   : mean ${mean(onset).toFixed(3)}  median ${pct(onset, 50).toFixed(3)}  ` +
    `p10 ${pct(onset, 10).toFixed(3)}`)
  console.log(`  cue.start - first ASR word : median ${pct(startDelta, 50).toFixed(2)}s  ` +
    `p10 ${pct(startDelta, 10).toFixed(2)}s  p90 ${pct(startDelta, 90).toFixed(2)}s  (n=${startDelta.length})`)
  console.log(`  last ASR word end - cue.end: median ${pct(endDelta, 50).toFixed(2)}s  ` +
    `p10 ${pct(endDelta, 10).toFixed(2)}s  p90 ${pct(endDelta, 90).toFixed(2)}s`)
  console.log(`  lines whose best fit is elsewhere (>1.5s away): ${flagged.length}`)
  for (const f of flagged) {
    console.log(`    [${f.kind}] line ${f.i}: in-span ${f.cov.toFixed(2)} vs best ${f.best.toFixed(2)} ` +
      `at ${f.where[0].toFixed(2)}-${f.where[1].toFixed(2)}  ${f.text.slice(0, 36)}`)
  }
  const suspects = flagged.filter((f) => f.kind === 'suspect')
  console.log(`    of which genuine misplacement suspects: ${suspects.length} ` +
    `(contained ${flagged.filter((f) => f.kind === 'contained').length}, ` +
    `sibling/other cue ${flagged.filter((f) => f.kind === 'other').length})`)
  check(suspects.length === 0, 'no line is genuinely better explained somewhere else')
  check(mean(inSpan) >= 0.6, 'mean in-span coverage >= 0.60', mean(inSpan).toFixed(3))
} else {
  console.log('\n(no words file - ASR agreement skipped)')
}

// ---------------------------------------------------------------- 3. music evidence
if (align?.singing_evidence_per_second) {
  const ev = align.singing_evidence_per_second
  const meanOver = (a, b) => {
    const from = Math.max(0, Math.floor(a)), to = Math.min(ev.length, Math.ceil(b))
    if (to <= from) return NaN
    let s = 0
    for (let i = from; i < to; i++) s += ev[i]
    return s / (to - from)
  }
  console.log('\n--- singing evidence (1 - p(blank)) ---')
  const musicEv = music.map((c) => meanOver(c.start, c.end))
  const sungEv = lyric.map((c) => meanOver(c.start, c.end))
  const avg = (a) => a.reduce((x, y) => x + y, 0) / Math.max(1, a.length)
  music.forEach((c, i) => console.log(`  music ${c.start.toFixed(2)}-${c.end.toFixed(2)} ` +
    `(${(c.end - c.start).toFixed(1)}s)  evidence ${musicEv[i].toFixed(2)}`))
  console.log(`  mean evidence: music ${avg(musicEv).toFixed(3)}  sung ${avg(sungEv).toFixed(3)}`)
  check(avg(musicEv) < avg(sungEv), 'music cues carry less singing evidence than sung cues',
    `${avg(musicEv).toFixed(3)} < ${avg(sungEv).toFixed(3)}`)
}

// ---------------------------------------------------------------- 4. aligner view
if (align?.lines) {
  const scored = align.lines.filter((l) => l.start !== null && l.start !== undefined)
  const sc = scored.map((l) => l.score)
  const placed = align.lines.filter((l) => l.start === null || l.start === undefined).length
  console.log('\n--- WhisperX per-line posterior ---')
  if (align.windowed) {
    const c = align.source_counts || {}
    console.log(`  mode: WINDOWED (${(align.segments_from || '').split('/').pop()})`)
    console.log(`  placements: ${c.window || 0} windowed, ${c.region || 0} in a regional group, ` +
      `${c.supplied || 0} kept at the supplied time, ${c.global || 0} global, ${c.unplaced || 0} unplaced`)
    const kept = align.lines.filter((l) => l.source === 'supplied')
    if (kept.length) {
      console.log('  lines the acoustics did NOT support (kept at the supplied time):')
      for (let i = 0; i < align.lines.length; i++) {
        const l = align.lines[i]
        if (l.source !== 'supplied') continue
        console.log(`    line ${i + 1}: ${l.start?.toFixed(2)}-${l.end?.toFixed(2)}  ${l.text.slice(0, 34)}`)
      }
    }
  }
  console.log(`  lines placed: ${scored.length}/${align.lines.length} (unplaced ${placed})`)
  console.log(`  score: median ${pct(sc, 50).toFixed(3)}  p10 ${pct(sc, 10).toFixed(3)}  ` +
    `min ${Math.min(...sc).toFixed(3)}  >=0.5: ${sc.filter((x) => x >= 0.5).length}`)
  check(placed === 0, 'every supplied line was placed by the aligner', `${placed} unplaced`)
  const weak = sc.filter((x) => x < 0.3).length
  console.log(`  weak lines (score < 0.3): ${weak} (reported separately, not a failure)`)
}

console.log('\n' + (fail ? `${fail} FINDING(S)` : 'ALL AUDIT CHECKS PASSED'))
process.exitCode = fail ? 1 : 0
