import crypto from 'node:crypto'
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { parseSrtTimeline, MUSIC_LABEL } from '../libs/autoSyncLyrics.mjs'

const id = process.argv[2]
const title = process.argv[3]
const KEY = process.env.SUPABASE_ANON_KEY
const file = `sync-out/${id}.te.srt`
const sha = (p) => crypto.createHash('sha256').update(fs.readFileSync(p)).digest('hex')

const first = sha(file)
// re-run the pipeline from the committed inputs
execFileSync(process.execPath, ['sync-all-tracks.mjs', '--ids', id, '--refine'], {
  encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'],
  env: { ...process.env, SUPABASE_ANON_KEY: KEY, SUPABASE_URL: 'https://ngemrcsdfxufxnazeqke.supabase.co' },
})
const second = sha(file)
console.log(`determinism: run 1 sha256 ${first.slice(0, 16)}…  run 2 sha256 ${second.slice(0, 16)}…  identical: ${first === second}`)

const r = await fetch(`https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${id}&select=synced_lyrics`, {
  headers: { apikey: KEY, Authorization: `Bearer ${KEY}` },
})
const [row] = await r.json()
const dbSha = crypto.createHash('sha256').update(row.synced_lyrics).digest('hex')
const fileSha = crypto.createHash('sha256').update(fs.readFileSync(file, 'utf8')).digest('hex')
console.log(`database equals pipeline output: ${dbSha === fileSha}`)

const cues = parseSrtTimeline(row.synced_lyrics).filter((c) => c.text.trim() !== MUSIC_LABEL)
console.log(`\nsung cues: ${cues.length}`)
console.log('first three and last three:')
for (const c of [...cues.slice(0, 3), ...cues.slice(-3)]) {
  console.log(`  ${c.start.toFixed(2).padStart(7)} - ${c.end.toFixed(2).padStart(7)}   ${c.text.trim().slice(0, 40)}`)
}
