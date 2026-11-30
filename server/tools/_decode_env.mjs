// Decode lib/collections/env.g.dart (envied obfuscation: XOR of two int arrays, then
// base64) to recover the real API base URL the app talks to.
import fs from 'node:fs'

const src = fs.readFileSync('lib/collections/env.g.dart', 'utf8')

function arrays(name) {
  // matches:  static const List<int> _envied<key|data>NAME = <int>[ 1, 2, ... ];
  const re = new RegExp(`_envied(key|data)(${name})\\s*=\\s*<int>\\[([^\\]]*)\\]`, 'g')
  const out = {}
  let m
  while ((m = re.exec(src))) {
    const which = m[1]
    const nums = m[3].split(',').map((s) => s.trim()).filter(Boolean).map(Number)
    out[which] = nums
  }
  return out
}

const names = new Set()
for (const m of src.matchAll(/_envied(?:key|data)([A-Za-z0-9_]+)/g)) names.add(m[1])

console.log(`found ${names.size} env fields\n`)
for (const name of [...names].sort()) {
  const a = arrays(name)
  if (!a.key || !a.data) continue
  const n = Math.min(a.key.length, a.data.length)
  const bytes = Array.from({ length: n }, (_, i) => a.key[i] ^ a.data[i])
  let value = Buffer.from(bytes).toString('utf8')
  try {
    const b64 = value
    if (/^[A-Za-z0-9+/=]+$/.test(b64)) value = Buffer.from(b64, 'base64').toString('utf8')
  } catch { /* keep raw */ }
  const flag = /onrender|https?:\/\/|soulfulbhakti/i.test(value) ? '  <-- URL' : ''
  console.log(`${name.padEnd(24)} ${value.slice(0, 100)}${flag}`)
}
