// Build the final SRT for Ramudu Vachadu Baala from the already-verified 44-cue file,
// applying ONLY time edits, so no lyric character is ever re-typed.
//
//   node _ramudu_build_final.mjs <src.srt> <out.srt>
//
// Edits, each asserted against the row's text before it is touched:
//   * close every gap the owner closed by extending a cue, but where that extension
//     ran the {{Music}} banner INTO the next sung word, move the LYRIC START back to
//     the measured voice onset instead, so the file stays contiguous AND no banner
//     covers singing.
//   * write the banner as the canonical MUSIC_LABEL.
import fs from 'node:fs'
import { MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const [, , SRC, OUT] = process.argv
if (!SRC || !OUT) { console.error('usage: node _ramudu_build_final.mjs <src.srt> <out.srt>'); process.exit(2) }

const raw = fs.readFileSync(SRC, 'utf8')
const eol = raw.includes('\r\n') ? '\r\n' : '\n'
const blocks = raw.trim().split(/\r?\n\r?\n/).filter((b) => b.trim())
const cues = blocks.map((b) => {
  const l = b.split(/\r?\n/)
  const m = /^(\d+):(\d+):(\d+),(\d+)\s*-->\s*(\d+):(\d+):(\d+),(\d+)$/.exec(l[1].trim())
  if (!m) throw new Error('bad timecode: ' + l[1])
  const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000
  return { s: t(1), e: t(5), text: l.slice(2).join('\n') }
})

const fail = (m) => { console.error('FAIL: ' + m); process.exit(1) }
const f3 = (n) => n.toFixed(3)
if (cues.length !== 44) fail(`expected 44 cues, got ${cues.length}`)

// row -> { start? , end? }  (1-based), with the text that row must carry
const EDITS = [
  [2, { s: 15.84 }, 'రాముడు వచ్చాడు, బాల'],
  [5, { e: 32.633 }, 'రాముడు వచ్చాడు.'],
  [7, { e: 40.85 }, 'అయోధ్యకు వచ్చాడు.'],
  [11, { s: 64.36 }, 'క్రూర రక్కసుల కోరలు త్రెంచి,'],
  [22, { e: 133.962 }, 'అయోధ్యకు వచ్చాడు, అందరికై వచ్చాడు.'],
  [30, { s: 173.665 }, 'రాముడు వచ్చాడు, బాల'],
  [33, { s: 189.78 }, 'బాలరాముడు, భక్తవరదుడు,'],
  [39, { s: 211.78 }, 'రాముడు వచ్చాడు, బాల'],
]
const before = cues.map((c) => ({ ...c }))
for (const [row, edit, text] of EDITS) {
  const c = cues[row - 1]
  if (!c) fail(`row ${row} does not exist`)
  if (c.text.trim() !== text) fail(`row ${row} text is ${JSON.stringify(c.text.trim())}, expected ${JSON.stringify(text)}`)
  if (edit.s !== undefined) { if (c.s === edit.s) fail(`row ${row} start already ${f3(edit.s)}`); c.s = edit.s }
  if (edit.e !== undefined) { if (c.e === edit.e) fail(`row ${row} end already ${f3(edit.e)}`); c.e = edit.e }
}

// banner -> canonical label
let banners = 0
for (const c of cues) if (/^\{\{.*\}\}$/.test(c.text.trim())) { c.text = MUSIC_LABEL; banners++ }

// ------------------------------------------------------------------ assertions
const MUSIC = /^\{\{.*\}\}$/
for (const [i, c] of cues.entries()) {
  if (c.e <= c.s) fail(`cue ${i + 1} has non-positive duration`)
  if (i && Math.abs(c.s - cues[i - 1].e) > 0.0005) fail(`cue ${i + 1} not contiguous: previous ends ${f3(cues[i - 1].e)}, this starts ${f3(c.s)}`)
}
if (cues[0].s !== 0) fail(`starts at ${cues[0].s}`)
if (Math.abs(cues[43].e - 234) > 0.0005) fail(`ends at ${cues[43].e}`)
const lyric = cues.filter((c) => !MUSIC.test(c.text))
if (lyric.length !== 35) fail(`expected 35 lyric cues, got ${lyric.length}`)
if (banners !== 9) fail(`expected 9 banners, got ${banners}`)
// text must be byte-identical to the source for every row
for (const [i, c] of cues.entries()) {
  const b = before[i]
  const wasMusic = /^\{\{.*\}\}$/.test(b.text.trim())
  if (wasMusic) { if (!MUSIC.test(c.text)) fail(`row ${i + 1} lost its banner`); continue }
  if (c.text !== b.text) fail(`row ${i + 1} TEXT CHANGED`)
}
// singability: only the rows this tool moved must be singable. Rows the owner
// already timed are left exactly as they are, even when they are fast.
for (const [row] of EDITS) {
  const c = cues[row - 1]
  const ch = [...c.text.replace(/\s+/g, ' ').trim()].length
  const r = ch / (c.e - c.s)
  if (r > 8.0001) fail(`edited row ${row} is ${r.toFixed(2)} chars/s`)
}
const stillFast = cues.map((c, i) => ({ i: i + 1, c, r: [...c.text.replace(/\s+/g, ' ').trim()].length / (c.e - c.s) }))
  .filter((x) => !MUSIC.test(x.c.text) && x.r > 8.0001)
if (stillFast.length) {
  console.log('\nnote: rows left as the owner timed them, faster than 8 chars/s:')
  for (const x of stillFast) console.log(`  row ${x.i}  ${x.r.toFixed(1)} chars/s over ${(x.c.e - x.c.s).toFixed(2)}s  ${x.c.text.slice(0, 30)}`)
}

// ------------------------------------------------------------------- report
console.log(`source ${SRC}  (${cues.length} cues, ${eol === '\r\n' ? 'CRLF' : 'LF'})`)
console.log('\ntime edits applied (text verified before each):')
for (const [row, edit, text] of EDITS) {
  const b = before[row - 1], a = cues[row - 1]
  const what = [edit.s !== undefined ? `start ${f3(b.s)} -> ${f3(a.s)}` : '', edit.e !== undefined ? `end ${f3(b.e)} -> ${f3(a.e)}` : ''].filter(Boolean).join(', ')
  console.log(`  row ${String(row).padStart(2)}  ${what.padEnd(28)} ${(a.e - a.s).toFixed(2).padStart(5)}s  ${text.slice(0, 26)}`)
}
console.log(`\nbanner text: ${JSON.stringify(MUSIC_LABEL)} x${banners}`)
console.log('timeline: contiguous 0.000 -> 234.000, 35 lyric + 9 music')
console.log('every lyric character identical to the source')

const out = cues.map((c, i) => `${i + 1}${eol}${fmt(c.s)} --> ${fmt(c.e)}${eol}${c.text}`).join(eol + eol) + eol
function fmt(t) {
  const ms = Math.round(t * 1000)
  const p = (n, w = 2) => String(n).padStart(w, '0')
  return `${p(Math.floor(ms / 3600000))}:${p(Math.floor((ms % 3600000) / 60000))}:${p(Math.floor((ms % 60000) / 1000))},${p(ms % 1000, 3)}`
}
fs.writeFileSync(OUT, out, 'utf8')
console.log(`\nwrote ${OUT}  (${Buffer.byteLength(out)} bytes)`)
