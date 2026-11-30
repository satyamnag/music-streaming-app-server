// Strict SRT syntax validator. Checks the format rules a subtitle parser relies on,
// independently of any timing judgement.
//   node _srt_syntax_check.mjs <file.srt>
import fs from 'node:fs'

const P = process.argv[2]
if (!P) { console.error('usage: node _srt_syntax_check.mjs <file.srt>'); process.exit(2) }

const bytes = fs.readFileSync(P)
const raw = bytes.toString('utf8')

let fail = 0
const bad = (m) => { fail++; console.log('  FAIL  ' + m) }
const good = (m) => console.log('  ok    ' + m)

console.log(`${P}   ${bytes.length} bytes\n`)

// ---------------------------------------------------------------- byte level
const bom = bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf
good(`no UTF-8 BOM${bom ? ' (FOUND ONE)' : ''}`)
if (bom) bad('file starts with a UTF-8 BOM')
try { new TextDecoder('utf-8', { fatal: true }).decode(bytes); good('valid UTF-8') } catch { bad('not valid UTF-8') }
const hasCR = raw.includes('\r')
if (hasCR) bad('contains CR (CRLF line endings)'); else good('LF line endings only')
if (raw.includes('\t')) bad('contains tab characters') ; else good('no tab characters')
if (raw.includes('\uFFFD')) bad('contains U+FFFD replacement characters') ; else good('no replacement characters')

const endsNL = raw.endsWith('\n')
const endsDouble = raw.endsWith('\n\n')
if (!endsNL) bad('file does not end with a newline')
else if (endsDouble) bad('file ends with a blank line (two newlines)')
else good('ends with exactly one newline')

// ---------------------------------------------------------------- line level
const lines = raw.replace(/\r/g, '').split('\n')
if (lines[lines.length - 1] === '') lines.pop()

const trailing = []
lines.forEach((l, i) => { if (/[ \t]+$/.test(l)) trailing.push(i + 1) })
if (trailing.length) bad(`trailing whitespace on line(s) ${trailing.join(', ')}`)
else good('no trailing whitespace on any line')

// ---------------------------------------------------------------- block level
const blocks = raw.replace(/\r/g, '').replace(/\n+$/, '').split(/\n{2,}/)
console.log(`\nblocks: ${blocks.length}`)

const TC = /^(\d{2}):(\d{2}):(\d{2}),(\d{3}) --> (\d{2}):(\d{2}):(\d{2}),(\d{3})$/
const cues = []
let structural = 0
for (const [i, b] of blocks.entries()) {
  const l = b.split('\n')
  const n = i + 1
  if (l.length < 3) { bad(`block ${n}: only ${l.length} line(s), needs index + timecode + text`); structural++; continue }
  if (!/^\d+$/.test(l[0])) { bad(`block ${n}: first line is not an index: ${JSON.stringify(l[0])}`); structural++ }
  else if (Number(l[0]) !== n) { bad(`block ${n}: index is ${l[0]}, expected ${n}`); structural++ }
  const m = TC.exec(l[1])
  if (!m) { bad(`block ${n}: timecode does not match HH:MM:SS,mmm --> HH:MM:SS,mmm: ${JSON.stringify(l[1])}`); structural++; continue }
  const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000
  const s = t(1), e = t(5)
  for (const [k, v, max] of [[1, +m[1], 99], [2, +m[2], 59], [3, +m[3], 59], [5, +m[5], 99], [6, +m[6], 59], [7, +m[7], 59]]) {
    if (v > max) { bad(`block ${n}: field ${k} = ${v} out of range`); structural++ }
  }
  const text = l.slice(2)
  if (text.length === 0) { bad(`block ${n}: empty text`); structural++ }
  if (text.some((x) => x.trim() === '')) { bad(`block ${n}: blank line inside the cue text`); structural++ }
  cues.push({ n, s, e, text: text.join('\n') })
}
if (!structural) good(`all ${blocks.length} blocks: index sequential 1..${blocks.length}, timecode shape and field ranges valid, non-empty single-paragraph text`)

// ---------------------------------------------------------------- timing rules
console.log(`\ncues parsed: ${cues.length}`)
let zero = 0, overlap = 0, backwards = 0, gaps = []
for (const [i, c] of cues.entries()) {
  if (c.e <= c.s) { bad(`cue ${c.n}: end is not after start (${c.s} -> ${c.e})`); zero++ }
  if (i) {
    const prev = cues[i - 1]
    if (c.s < prev.e - 1e-9) { bad(`cue ${c.n}: starts ${(prev.e - c.s).toFixed(3)}s BEFORE the previous cue ends`); overlap++ }
    if (c.e < c.s) backwards++
    const g = +(c.s - prev.e).toFixed(3)
    if (g > 0.0005) gaps.push({ after: prev.n, gap: g })
  }
}
if (!zero) good('every cue has a positive duration')
if (!overlap) good('no overlapping cues (each start >= previous end)')
if (!gaps.length) good('fully contiguous: no gap between any two cues')
else console.log(`  info  ${gaps.length} gap(s): ` + gaps.map((g) => `${g.gap}s after cue ${g.after}`).join(', '))
good(`timeline ${cues[0].s.toFixed(3)} -> ${cues[cues.length - 1].e.toFixed(3)}`)

// ---------------------------------------------------------------- per-cue dump
console.log('\ncue  start      end      dur   chars  c/s   text')
for (const c of cues) {
  const d = c.e - c.s
  const ch = [...c.text.replace(/\s+/g, ' ').trim()].length
  console.log(`${String(c.n).padStart(3)}  ${c.s.toFixed(3).padStart(8)} ${c.e.toFixed(3).padStart(8)} ${d.toFixed(2).padStart(5)}  ${String(ch).padStart(5)}  ${(ch / d).toFixed(1).padStart(4)}  ${c.text.slice(0, 30)}`)
}

console.log(`\n${fail ? fail + ' SYNTAX PROBLEM(S)' : 'SYNTAX: no problems found.'}`)
process.exitCode = fail ? 1 : 0
