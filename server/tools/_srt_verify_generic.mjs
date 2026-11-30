// Independent read-back verification of an SRT that had {{ Music }} cues inserted.
// Parses both files from disk with fresh parsers and trusts nothing the writer said.
//
//   node _srt_verify_generic.mjs <current.srt> <original.srt> <spec.json> [expectedOriginalSha256]
import fs from 'node:fs'
import crypto from 'node:crypto'

const [, , CUR, ORIG, SPEC, EXPECTED_SHA] = process.argv
if (!CUR || !ORIG || !SPEC) { console.error('usage: node _srt_verify_generic.mjs <current.srt> <original.srt> <spec.json> [sha256]'); process.exit(2) }

const parse = (p) => {
  const raw = fs.readFileSync(p, 'utf8')
  const eol = raw.includes('\r\n') ? '\r\n' : '\n'
  const bom = raw.charCodeAt(0) === 0xfeff
  const blocks = (bom ? raw.slice(1) : raw).trim().split(/\r?\n\r?\n/).filter((b) => b.trim())
  const cues = blocks.map((b, i) => {
    const l = b.split(/\r?\n/)
    const m = /^(\d+):(\d{2}):(\d{2}),(\d{3}) --> (\d+):(\d{2}):(\d{2}),(\d{3})$/.exec(l[1].trim())
    if (!m) throw new Error(`bad timecode in ${p} block ${i + 1}: ${JSON.stringify(l[1])}`)
    if (Number(l[0]) !== i + 1) throw new Error(`bad index in ${p} block ${i + 1}: ${l[0]}`)
    const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000
    return { s: t(1), e: t(5), text: l.slice(2).join('\n') }
  })
  return { raw, eol, bom, cues }
}

const spec = JSON.parse(fs.readFileSync(SPEC, 'utf8'))
const duration = spec.duration
const cur = parse(CUR)
const org = parse(ORIG)
const MUSIC = /^\{\{.*\}\}$/
const chars = (t) => [...t.replace(/\s+/g, ' ').trim()].length

let fail = 0
const check = (ok, label, detail = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? '   [' + detail + ']' : ''}`)
  if (!ok) fail++
}

console.log(`original : ${org.cues.length} cues, ${org.eol === '\r\n' ? 'CRLF' : 'LF'}, bom=${org.bom}`)
console.log(`current  : ${cur.cues.length} cues, ${cur.eol === '\r\n' ? 'CRLF' : 'LF'}, bom=${cur.bom}\n`)

check(cur.eol === org.eol, 'line endings preserved')
check(cur.bom === org.bom, 'BOM state preserved')
check(cur.raw.endsWith(cur.eol) && !cur.raw.endsWith(cur.eol + cur.eol), 'file ends with exactly one newline')

const lyricCur = cur.cues.filter((c) => !MUSIC.test(c.text))
const musicCur = cur.cues.filter((c) => MUSIC.test(c.text))

check(lyricCur.length === org.cues.length, `every original line survives`, `${lyricCur.length} vs ${org.cues.length}`)
let textBad = 0, extBad = 0, earlyBad = 0
const movedStarts = [], carved = []
for (let i = 0; i < Math.min(lyricCur.length, org.cues.length); i++) {
  if (lyricCur[i].text !== org.cues[i].text) { textBad++; console.log(`   text differs at ${i + 1}: ${JSON.stringify(org.cues[i].text)} -> ${JSON.stringify(lyricCur[i].text)}`) }
  if (lyricCur[i].e > org.cues[i].e + 0.0005) extBad++
  if (lyricCur[i].s < org.cues[i].s - 0.0005) earlyBad++
  if (Math.abs(lyricCur[i].s - org.cues[i].s) > 0.0005) movedStarts.push({ i: i + 1, from: org.cues[i].s, to: lyricCur[i].s })
  if (Math.abs(lyricCur[i].e - org.cues[i].e) > 0.0005 || Math.abs(lyricCur[i].s - org.cues[i].s) > 0.0005) {
    carved.push({ i: i + 1, s: lyricCur[i].s, e: lyricCur[i].e, text: lyricCur[i].text, rate: chars(lyricCur[i].text) / (lyricCur[i].e - lyricCur[i].s) })
  }
}
check(textBad === 0, 'lyric TEXT byte-identical at every row', `${textBad} changed`)
check(extBad === 0, 'no lyric cue end extended', `${extBad}`)
check(earlyBad === 0, 'no lyric cue start moved earlier', `${earlyBad}`)
check(movedStarts.length <= 1, 'at most one start moved (the reported head carve)', `${movedStarts.length}`)
for (const m of movedStarts) console.log(`      start moved: cue ${m.i}  ${m.from.toFixed(3)} -> ${m.to.toFixed(3)}`)

const badRate = carved.filter((c) => c.rate > 8.0001)
check(badRate.length === 0, 'every carved cue stays singable (<= 8.0 chars/s)', carved.map((c) => `${c.i}:${c.rate.toFixed(2)}`).join(' '))
check(musicCur.every((c) => c.text === '{{ Music }}'), 'every music cue is exactly "{{ Music }}"')

let overlap = 0
for (let i = 1; i < cur.cues.length; i++) if (cur.cues[i].s < cur.cues[i - 1].e - 0.0005) overlap++
check(overlap === 0, 'no overlapping cues', `${overlap}`)
check(cur.cues[0].s === 0, 'timeline starts at 0', `${cur.cues[0].s}`)
check(Math.abs(cur.cues[cur.cues.length - 1].e - duration) < 0.0005, `timeline ends at ${duration}`, `${cur.cues[cur.cues.length - 1].e}`)

// every measured region must be covered by music, allowing the documented clips
let worst = { frac: 1, r: null }
for (const r of spec.music) {
  const covered = musicCur.filter((m) => m.s < r.end - 1e-6 && m.e > r.start + 1e-6)
  const cov = covered.reduce((a, m) => a + Math.max(0, Math.min(m.e, r.end) - Math.max(m.s, r.start)), 0)
  const frac = cov / (r.end - r.start)
  if (frac < worst.frac) worst = { frac, r }
}
check(worst.frac >= 0.9, 'every measured region is covered by a music cue (>= 90%)',
  worst.r ? `worst ${worst.r.start}-${worst.r.end} at ${(worst.frac * 100).toFixed(1)}%` : '')

// music must not sit on top of a sung line: no music cue may contain a lyric cue
const swallowed = musicCur.filter((m) => cur.cues.some((c) => !MUSIC.test(c.text) && c.s >= m.s - 0.0005 && c.e <= m.e + 0.0005))
check(swallowed.length === 0, 'no music cue contains a lyric cue', `${swallowed.length}`)

const musicTotal = musicCur.reduce((a, c) => a + (c.e - c.s), 0)
console.log(`\nlyric cues ${lyricCur.length} | music cues ${musicCur.length} | total ${cur.cues.length}`)
console.log(`music total ${musicTotal.toFixed(3)}s = ${(musicTotal / duration * 100).toFixed(1)}% of ${duration}s`)
console.log(`carved cues: ${carved.map((c) => `${c.i}(${(c.e - c.s).toFixed(2)}s)`).join(' ')}`)

if (EXPECTED_SHA) {
  const h = crypto.createHash('sha256').update(org.raw).digest('hex').toUpperCase()
  check(h === EXPECTED_SHA.toUpperCase(), 'the original file is the untouched input I was given', h.slice(0, 16) + '…')
}

console.log(`\n${fail ? fail + ' PROBLEM(S)' : 'VERIFIED: read-back matches the original line for line.'}`)
process.exitCode = fail ? 1 : 0
