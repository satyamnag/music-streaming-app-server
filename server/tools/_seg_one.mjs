// Read-only harness: run the REAL whisper-segment-sync.mjs for one track from the
// cached words + plain lyrics, so a change to the segmenter can be measured
// without touching the database.
//
//   node _seg_one.mjs "Gopala Baala" [outfile]
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'

const TITLE = process.argv[2]
const OUT = process.argv[3] || null
const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))
const whisper = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8'))
const tr = whisper.find((x) => x.title === TITLE)
if (!tr) { console.error('no such track: ' + TITLE); process.exit(2) }
const plain = plainCache[tr.id]
if (!plain) { console.error('no plain lyrics cached for ' + TITLE); process.exit(2) }

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'seg1-'))
const wFile = path.join(tmp, 'words.txt')
const pFile = path.join(tmp, 'plain.txt')
const oFile = path.join(tmp, 'out.srt')
fs.writeFileSync(wFile, tr.words.map((w) => `${w.start.toFixed(2)} -> ${w.end.toFixed(2)} ${w.word} (p=${w.confidence.toFixed(4)})`).join('\n') + '\n', 'utf8')
fs.writeFileSync(pFile, plain, 'utf8')

const out = execFileSync(process.execPath, [
  'whisper-segment-sync.mjs',
  '--words', wFile, '--plain', pFile,
  '--duration', String(tr.duration),
  '--out', oFile,
], { encoding: 'utf8' })
console.log(out)
const srt = fs.readFileSync(oFile, 'utf8')
if (OUT) fs.writeFileSync(OUT, srt, 'utf8')
else console.log(srt)
fs.rmSync(tmp, { recursive: true, force: true })
