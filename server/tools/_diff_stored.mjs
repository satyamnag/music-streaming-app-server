// Scratch (uncommitted): is the stored Telugu timeline byte-identical to a locally
// re-derived one? Read-only; prints no secrets.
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

const [trackId, localFile] = process.argv.slice(2)
const H = { apikey: key, Authorization: `Bearer ${key}` }
const [row] = await (await fetch(`${url}/rest/v1/tracks?id=eq.${encodeURIComponent(trackId)}&select=title,synced_lyrics`, { headers: H })).json()
const stored = String(row.synced_lyrics || '').replace(/\r\n/g, '\n').trim()
const local = fs.readFileSync(localFile, 'utf8').replace(/\r\n/g, '\n').trim()
console.log(`${row.title}: stored ${(stored.match(/-->/g) || []).length} cues, local ${(local.match(/-->/g) || []).length} cues`)
console.log(`byte-identical: ${stored === local}`)
if (stored !== local) {
  const a = stored.split(/\n\n+/), b = local.split(/\n\n+/)
  for (let i = 0; i < Math.max(a.length, b.length); i++) {
    if ((a[i] || '') !== (b[i] || '')) {
      console.log(`  first difference at cue ${i + 1}:`)
      console.log(`    stored: ${JSON.stringify((a[i] || '').replace(/\n/g, ' | '))}`)
      console.log(`    local : ${JSON.stringify((b[i] || '').replace(/\n/g, ' | '))}`)
      break
    }
  }
}
