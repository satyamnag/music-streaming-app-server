// Scratch: does a given window contain voice? Compares three cheap, robust cues
// against reference windows whose nature is already known (sung vs instrumental):
//   * mean RMS level
//   * envelope coefficient of variation (syllables chop the level)
//   * fraction of envelope modulation energy in the 2-8 Hz syllable band
// Usage: node _voice_probe.mjs <wav> <label:s-e> [<label:s-e> ...]
import { execFileSync } from 'node:child_process'

const WAV = process.argv[2]
const wins = process.argv.slice(3).map((a) => {
  const m = /^(.+):([\d.]+)-([\d.]+)$/.exec(a)
  if (!m) { console.error('bad window: ' + a); process.exit(2) }
  return { label: m[1], s: Number(m[2]), e: Number(m[3]) }
})

const buf = execFileSync('ffmpeg', ['-v', 'error', '-nostdin', '-i', WAV, '-ac', '1', '-ar', '16000', '-f', 'f32le', '-'], { maxBuffer: 1024 * 1024 * 512 })
const pcm = new Float32Array(buf.buffer, buf.byteOffset, Math.floor(buf.byteLength / 4))
const HOP = 160 // 10 ms

const envelope = (s, e) => {
  const a = Math.floor(s * 16000), b = Math.min(pcm.length, Math.floor(e * 16000))
  const n = Math.floor((b - a) / HOP)
  const env = new Float64Array(n)
  for (let i = 0; i < n; i++) {
    let acc = 0
    for (let j = 0; j < HOP; j++) { const v = pcm[a + i * HOP + j]; acc += v * v }
    env[i] = Math.sqrt(acc / HOP)
  }
  return env
}
// energy of the envelope's own spectrum in a band, via a coarse DFT
const modBand = (env, lo, hi) => {
  const n = env.length
  if (n < 16) return 0
  const mean = env.reduce((a, b) => a + b, 0) / n
  const d = Array.from(env, (v) => v - mean)
  let band = 0, total = 0
  const fs = 100 // envelope sample rate (Hz)
  for (let k = 1; k < n / 2; k++) {
    const f = (k * fs) / n
    if (f < 0.5) continue
    let re = 0, im = 0
    for (let i = 0; i < n; i++) {
      const th = (2 * Math.PI * k * i) / n
      re += d[i] * Math.cos(th); im -= d[i] * Math.sin(th)
    }
    const p = re * re + im * im
    total += p
    if (f >= lo && f <= hi) band += p
  }
  return total > 0 ? band / total : 0
}

console.log('window                 meanRMS   envCV   2-8Hz modulation share')
const rows = []
for (const w of wins) {
  const env = envelope(w.s, w.e)
  const mean = env.reduce((a, b) => a + b, 0) / env.length
  const sd = Math.sqrt(env.reduce((a, b) => a + (b - mean) ** 2, 0) / env.length)
  const share = modBand(env, 2, 8)
  rows.push({ ...w, mean, cv: sd / mean, share })
  console.log(`${w.label.padEnd(22)} ${mean.toFixed(4)}  ${(sd / mean).toFixed(3)}   ${(share * 100).toFixed(1)}%`)
}

const sung = rows.filter((r) => /sung/i.test(r.label))
const music = rows.filter((r) => /music/i.test(r.label))
const test = rows.filter((r) => /test|unknown/i.test(r.label))
const avg = (a, k) => a.reduce((s, r) => s + r[k], 0) / (a.length || 1)
if (sung.length && music.length && test.length) {
  console.log('\nreference averages:')
  console.log(`  sung    meanRMS ${avg(sung, 'mean').toFixed(4)}  envCV ${avg(sung, 'cv').toFixed(3)}  share ${(avg(sung, 'share') * 100).toFixed(1)}%`)
  console.log(`  music   meanRMS ${avg(music, 'mean').toFixed(4)}  envCV ${avg(music, 'cv').toFixed(3)}  share ${(avg(music, 'share') * 100).toFixed(1)}%`)
  console.log('\nverdict (closer to which reference on envCV + modulation share):')
  for (const t of test) {
    const ds = Math.abs(t.cv - avg(sung, 'cv')) + Math.abs(t.share - avg(sung, 'share'))
    const dm = Math.abs(t.cv - avg(music, 'cv')) + Math.abs(t.share - avg(music, 'share'))
    console.log(`  ${t.label}: distance to sung ${ds.toFixed(3)}, to music ${dm.toFixed(3)} -> looks like ${ds < dm ? 'SUNG' : 'MUSIC'}`)
  }
}
