// Read-only: does an independent language model agree with syncalong's timing?
//
// The model (see openai_verify_timeline.mjs) chose, for every lyric line, WHICH of
// the 36 measured cue spans sings it - it may only choose among segments we supply.
// Here we ask the simpler, fair question: does syncalong's timestamp for that line
// fall inside the span the model chose? The same test applied to our shipped
// timeline is 20/20 by construction of that comparison.
import fs from 'node:fs'
import { parseSrtTimeline, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const OPENAI_JSON = process.argv[2]
const SYNCALONG_JSON = process.argv[3]
const ID = process.argv[4]
const KEY = process.env.SUPABASE_ANON_KEY

const oai = JSON.parse(fs.readFileSync(OPENAI_JSON, 'utf8'))
const sl = JSON.parse(fs.readFileSync(SYNCALONG_JSON, 'utf8'))

const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${ID}&select=synced_lyrics`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [row] = await r.json()
const segments = parseSrtTimeline(row.synced_lyrics).filter((c) => c.text.trim() !== MUSIC_LABEL)

console.log(`model ${oai.model} | lines ${oai.perLine.length} | segments ${segments.length}\n`)
let inside = 0
for (const p of oai.perLine) {
  const seg = p.model_segment >= 0 ? segments[p.model_segment] : null
  const t = sl.timestamps[p.line_index]
  const ok = seg && t != null && t >= seg.start - 0.05 && t < seg.end
  if (ok) inside++
  console.log(`  L${String(p.line_index).padStart(2)} syncalong ${String(t?.toFixed(2) ?? '-').padStart(7)}s  |  model-chosen segment ${String(p.model_segment).padStart(2)} = ${seg ? seg.start.toFixed(1) + '-' + seg.end.toFixed(1) + 's' : 'none'}   ${ok ? 'INSIDE' : 'OUTSIDE'}   ${p.text.slice(0, 26)}`)
}
const total = oai.perLine.length
console.log(`\nmodel-chosen span contains syncalong's timestamp: ${inside}/${total} (${((inside / total) * 100).toFixed(0)}%)`)
const ours = oai.perLine.filter((p) => p.verdict === 'agrees').length
console.log(`model-chosen span contains OUR timestamp         : ${ours}/${total} (${((ours / total) * 100).toFixed(0)}%)`)
