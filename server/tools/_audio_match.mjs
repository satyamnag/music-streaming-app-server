// Scratch: is the supplied WAV the same recording as the audio the app serves?
// Decodes both with ffmpeg to mono 16 kHz f32, compares duration and the RMS
// envelope (Pearson correlation), so a re-edit or a different master cannot pass.
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'

const WAV = process.argv[2]
const URL = process.argv[3]

const decode = (input) => {
  const buf = execFileSync('ffmpeg', [
    '-v', 'error', '-nostdin',
    '-i', input,
    '-ac', '1', '-ar', '16000', '-f', 'f32le', '-',
  ], { maxBuffer: 1024 * 1024 * 512 })
  return new Float32Array(buf.buffer, buf.byteOffset, Math.floor(buf.byteLength / 4))
}
const envelope = (pcm, hop = 320) => {
  const n = Math.floor(pcm.length / hop)
  const env = new Float64Array(n)
  for (let i = 0; i < n; i++) {
    let s = 0
    const base = i * hop
    for (let j = 0; j < hop; j++) { const v = pcm[base + j]; s += v * v }
    env[i] = Math.sqrt(s / hop)
  }
  return env
}
const correlate = (a, b) => {
  const n = Math.min(a.length, b.length)
  let sa = 0, sb = 0
  for (let i = 0; i < n; i++) { sa += a[i]; sb += b[i] }
  const ma = sa / n, mb = sb / n
  let num = 0, da = 0, db = 0
  for (let i = 0; i < n; i++) {
    const x = a[i] - ma, y = b[i] - mb
    num += x * y; da += x * x; db += y * y
  }
  return num / Math.sqrt(da * db)
}

console.log(`wav : ${WAV}`)
console.log(`serv: ${URL.slice(0, 80)}…`)
const a = decode(WAV)
const b = decode(URL)
console.log(`\nduration  wav ${(a.length / 16000).toFixed(3)}s   served ${(b.length / 16000).toFixed(3)}s   delta ${((a.length - b.length) / 16000).toFixed(3)}s`)

const ea = envelope(a), eb = envelope(b)
const n = Math.min(ea.length, eb.length)
console.log(`envelope frames ${n} (20 ms hop)`)
const r = correlate(ea.subarray(0, n), eb.subarray(0, n))
console.log(`envelope correlation over the whole track: ${r.toFixed(4)}`)

// a local re-edit would show up as a lag: scan +-3 s
let best = { lag: 0, r: -2 }
for (let lag = -150; lag <= 150; lag++) {
  const s = Math.max(0, lag), t = Math.max(0, -lag)
  const m = n - Math.abs(lag)
  if (m < 100) continue
  const c = correlate(ea.subarray(s, s + m), eb.subarray(t, t + m))
  if (c > best.r) best = { lag, r: c }
}
console.log(`best correlation ${best.r.toFixed(4)} at lag ${(best.lag * 20)} ms`)

const ok = Math.abs(a.length - b.length) / 16000 < 0.05 && best.r > 0.99 && best.lag === 0
console.log(ok
  ? '\nSAME RECORDING: identical length, envelope correlation ~1.0 at zero lag.'
  : '\nDIFFERENT: do not transfer timings between these two files.')
process.exitCode = ok ? 0 : 1
