#!/usr/bin/env node
// Scratch (uncommitted): run prepare_srt_job.mjs locally with the app's public
// credentials so a bad --srt-file is caught BEFORE a workflow run. Prints no secrets.
import fs from 'node:fs'

const src = fs.readFileSync('lib/collections/env.g.dart', 'utf8')
function arrays(name) {
  const re = new RegExp(`_envied(key|data)(${name})\\s*=\\s*<int>\\[([^\\]]*)\\]`, 'g')
  const out = {}
  let m
  while ((m = re.exec(src))) out[m[1]] = m[3].split(',').map((s) => s.trim()).filter(Boolean).map(Number)
  return out
}
const names = new Set()
for (const m of src.matchAll(/_envied(?:key|data)([A-Za-z0-9_]+)/g)) names.add(m[1])
let url = null, key = null
for (const name of names) {
  const a = arrays(name)
  if (!a.key || !a.data) continue
  const n = Math.min(a.key.length, a.data.length)
  let v = Buffer.from(Array.from({ length: n }, (_, i) => a.key[i] ^ a.data[i])).toString('utf8')
  try { if (/^[A-Za-z0-9+/=]+$/.test(v)) v = Buffer.from(v, 'base64').toString('utf8') } catch { /* raw */ }
  if (/^https?:\/\/[a-z0-9]+\.supabase\.co$/i.test(v)) url = v
  else if (/^eyJ[\w-]+\.[\w-]+\.[\w-]+$/.test(v)) key = v
}

const [track, srtFile, outDir = 'out_local'] = process.argv.slice(2)
if (!track || !srtFile) { console.error('usage: _dry_prepare.mjs <track_id> <srt-file|DB> [out-dir]'); process.exit(2) }

process.env.SUPABASE_URL = url
process.env.SUPABASE_ANON_KEY = key
process.env.R2_BASE_URL = process.env.R2_BASE_URL || 'https://music.soulfulbhakti.com'
process.argv = srtFile === 'DB'
  ? ['node', 'prepare_srt_job.mjs', '--track', track, '--out-dir', outDir]
  : ['node', 'prepare_srt_job.mjs', '--track', track, '--srt-file', srtFile, '--out-dir', outDir]
await import('./prepare_srt_job.mjs')
