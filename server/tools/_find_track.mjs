#!/usr/bin/env node
// Scratch (uncommitted): locate a track row by a substring of its title or plain
// lyrics, using the SAME public credentials the app itself ships in
// lib/collections/env.g.dart. Read-only GET; prints no secrets.
//
// Run from the repo root:  node server/tools/_find_track.mjs "Darshanamu"
import fs from 'node:fs'

const needle = process.argv[2]
if (!needle) { console.error('usage: node _find_track.mjs <title substring>'); process.exit(2) }

// ---- decode envied (XOR of two int arrays, then base64) ----------------------
const src = fs.readFileSync('lib/collections/env.g.dart', 'utf8')
function arrays(name) {
  const re = new RegExp(`_envied(key|data)(${name})\\s*=\\s*<int>\\[([^\\]]*)\\]`, 'g')
  const out = {}
  let m
  while ((m = re.exec(src))) {
    out[m[1]] = m[3].split(',').map((s) => s.trim()).filter(Boolean).map(Number)
  }
  return out
}
const names = new Set()
for (const m of src.matchAll(/_envied(?:key|data)([A-Za-z0-9_]+)/g)) names.add(m[1])
const fields = []
for (const name of names) {
  const a = arrays(name)
  if (!a.key || !a.data) continue
  const n = Math.min(a.key.length, a.data.length)
  const bytes = Array.from({ length: n }, (_, i) => a.key[i] ^ a.data[i])
  let value = Buffer.from(bytes).toString('utf8')
  try {
    if (/^[A-Za-z0-9+/=]+$/.test(value)) value = Buffer.from(value, 'base64').toString('utf8')
  } catch { /* keep raw */ }
  fields.push({ name, value })
}

const url = fields.find((f) => /^https?:\/\/[a-z0-9]+\.supabase\.co$/i.test(f.value))?.value
const key = fields.find((f) => /^eyJ[\w-]+\.[\w-]+\.[\w-]+$/.test(f.value))?.value
if (!url || !key) {
  console.error('could not locate the supabase url / anon key in env.g.dart')
  console.error(fields.map((f) => `${f.name}: len=${f.value.length} ${/^https?:/.test(f.value) ? 'url' : /^eyJ/.test(f.value) ? 'jwt' : 'other'}`).join('\n'))
  process.exit(1)
}
console.log(`endpoint: ${url.replace(/^https?:\/\//, '')}  (anon key length ${key.length})`)

const H = { apikey: key, Authorization: `Bearer ${key}` }
const q = (qs) => fetch(`${url}/rest/v1/tracks?${qs}`, { headers: H }).then((r) => r.json())

const select = 'id,title,duration,storage_path,plain_lyrics,synced_lyrics'
const enc = encodeURIComponent
let rows = await q(`select=${select}&title=ilike.*${enc(needle)}*`)
if (!Array.isArray(rows)) { console.error('query failed:', JSON.stringify(rows).slice(0, 300)); process.exit(1) }
if (!rows.length) {
  rows = await q(`select=${select}&plain_lyrics=ilike.*${enc(needle)}*`)
}
if (!Array.isArray(rows)) { console.error('query failed:', JSON.stringify(rows).slice(0, 300)); process.exit(1) }
console.log(`matches: ${rows.length}\n`)
for (const r of rows) {
  const plainLines = String(r.plain_lyrics || '').split('\n').filter((l) => l.trim() && !/^\{.*\}$/.test(l.trim()))
  const cues = (String(r.synced_lyrics || '').match(/-->/g) || []).length
  console.log(`${r.id}  ${r.duration}s  cues=${cues}  plainLines=${plainLines.length}  ${r.title}`)
  console.log(`   storage_path: ${r.storage_path}`)
}
