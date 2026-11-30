// Scratch (uncommitted): run render-variant-sync.mjs locally with the app's public anon
// key, so a re-segmented Telugu timeline can be rendered and inspected before any write.
//   node server/tools/_local_render.mjs <track_id> [out-dir]
import fs from 'node:fs'

const src = fs.readFileSync('lib/collections/env.g.dart', 'utf8')
function arrays(name) {
  const re = new RegExp(`_envied(key|data)(${name})\\s*=\\s*<int>\\[([^\\]]*)\\]`, 'g')
  const o = {}
  let m
  while ((m = re.exec(src))) o[m[1]] = m[3].split(',').map((s) => s.trim()).filter(Boolean).map(Number)
  return o
}
const names = new Set()
for (const m of src.matchAll(/_envied(?:key|data)([A-Za-z0-9_]+)/g)) names.add(m[1])
let url = null, key = null
for (const n of names) {
  const a = arrays(n)
  if (!a.key || !a.data) continue
  const k = Math.min(a.key.length, a.data.length)
  let v = Buffer.from(Array.from({ length: k }, (_, i) => a.key[i] ^ a.data[i])).toString('utf8')
  try { if (/^[A-Za-z0-9+/=]+$/.test(v)) v = Buffer.from(v, 'base64').toString('utf8') } catch { /* raw */ }
  if (/^https?:\/\/[a-z0-9]+\.supabase\.co$/i.test(v)) url = v
  else if (/^eyJ[\w-]+\.[\w-]+\.[\w-]+$/.test(v)) key = v
}
if (!url || !key) { console.error('could not decode credentials'); process.exit(1) }

const [track, outDir = 'out_local'] = process.argv.slice(2)
if (!track) { console.error('usage: _local_render.mjs <track_id> [out-dir]'); process.exit(2) }
process.env.SUPABASE_URL = url
process.env.SUPABASE_ANON_KEY = key
process.argv = ['node', 'render-variant-sync.mjs', '--track', track, '--cols', 'en,en_tr',
  '--out-dir', outDir, '--emit-payload']
await import('./render-variant-sync.mjs')
