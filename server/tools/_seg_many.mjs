// Generate the segmenter's proposed SRT for every track in a status list, so the
// per-cue review can compare PROPOSED vs STORED. Read-only: writes only files.
//
//   node _seg_many.mjs <report.json> <status> <outDir>
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'

const REPORT = process.argv[2]
const STATUS = process.argv[3] || 'skip'
const OUT_DIR = process.argv[4] || 'sync-new'
fs.mkdirSync(OUT_DIR, { recursive: true })

const report = JSON.parse(fs.readFileSync(REPORT, 'utf8'))
const ids = report.detail.filter((d) => d.status === STATUS).map((d) => d.id)
const whisper = JSON.parse(fs.readFileSync('whisper-words.json', 'utf8'))
const plainCache = JSON.parse(fs.readFileSync('_plain-cache.json', 'utf8'))

for (const id of ids) {
  const tr = whisper.find((w) => w.id === id)
  const plain = plainCache[id]
  if (!tr || !plain) { console.log(`skip ${id} (no data)`); continue }
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'segm-'))
  const wFile = path.join(tmp, 'words.txt')
  const pFile = path.join(tmp, 'plain.txt')
  const oFile = path.join(OUT_DIR, `${id}.srt`)
  fs.writeFileSync(wFile, tr.words.map((w) => `${w.start.toFixed(2)} -> ${w.end.toFixed(2)}   ${w.word}  (p=${(w.confidence ?? 0).toFixed(3)})`).join('\n') + '\n', 'utf8')
  fs.writeFileSync(pFile, plain, 'utf8')
  try {
    const out = execFileSync(process.execPath, [
      'whisper-segment-sync.mjs',
      '--words', wFile, '--plain', pFile,
      '--duration', String(tr.duration), '--out', oFile,
    ], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] })
    const cues = (out.match(/^cues: .*$/m) || [''])[0]
    const warn = /never matched/.test(out) ? '  [lines never matched]' : ''
    console.log(`${tr.title.slice(0, 32).padEnd(34)} ${cues}${warn}`)
  } catch (e) {
    console.log(`${tr.title.slice(0, 32).padEnd(34)} FAILED: ${String(e.stderr || e.message).split('\n')[0]}`)
  }
  fs.rmSync(tmp, { recursive: true, force: true })
}
console.log(`\nwrote SRTs to ${OUT_DIR}`)
