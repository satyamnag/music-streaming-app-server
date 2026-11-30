// Scratch (uncommitted): interleave a timeline's cues with the independent ASR words so
// a boundary can be judged directly.
//   node _cues_vs_words.mjs <final.srt> <whisper-words.json> <from> <to>
import fs from 'node:fs'

const [srtPath, wordsPath, from, to] = process.argv.slice(2)
const a = Number(from), b = Number(to)
const MUSIC = '{{Music}}'
const TIME = /(\d+):(\d+):(\d+),(\d+) --> (\d+):(\d+):(\d+),(\d+)/

function parseSrt(text) {
  const out = []
  for (const blk of text.replace(/\r\n/g, '\n').trim().split(/\n\n+/)) {
    const ls = blk.split('\n').filter((x) => x.trim())
    const ti = ls.findIndex((x) => x.indexOf('-->') >= 0)
    if (ti < 0) continue
    const m = TIME.exec(ls[ti])
    if (!m) continue
    out.push({
      start: +m[1] * 3600 + +m[2] * 60 + +m[3] + +m[4] / 1000,
      end: +m[5] * 3600 + +m[6] * 60 + +m[7] + +m[8] / 1000,
      text: ls.slice(ti + 1).join(' ').trim(),
    })
  }
  return out
}

const cues = parseSrt(fs.readFileSync(srtPath, 'utf8')).filter((c) => c.end > a && c.start < b)
const words = JSON.parse(fs.readFileSync(wordsPath, 'utf8')).filter((w) => w.end > a && w.start < b)

const events = []
for (const c of cues) events.push({ t: c.start, kind: 'cue', c })
for (const w of words) events.push({ t: w.start, kind: 'word', w })
events.sort((x, y) => x.t - y.t)

let lastCue = null
for (const e of events) {
  if (e.kind === 'cue') {
    lastCue = e.c
    const tag = e.c.text === MUSIC ? 'MUSIC' : 'cue  '
    console.log(`${String(e.t.toFixed(2)).padStart(8)}  ${tag}  ${e.c.end.toFixed(2).padStart(7)} ` +
      `(${(e.c.end - e.c.start).toFixed(2).padStart(5)}s)  ${e.c.text.slice(0, 34)}`)
  } else {
    console.log(`${String(e.t.toFixed(2)).padStart(8)}     word ${e.w.end.toFixed(2).padStart(7)} ` +
      `(p=${(e.w.p ?? 0).toFixed(2)})  ${String(e.w.word).slice(0, 30)}`)
  }
}
void lastCue
