// Find video->song offset for a recording by raw-audio FFT cross-correlation.
// Usage: node _offset_for.mjs <trackId> <videoPath> <workDir>
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'

const FF = 'C:\\Users\\SATYAM NAG\\AppData\\Roaming\\Python\\Python313\\site-packages\\imageio_ffmpeg\\binaries\\ffmpeg-win-x86_64-v7.1.exe'
const KEY = process.env.SUPABASE_ANON_KEY
const [trackId, videoPath, workDir] = process.argv.slice(2)
const SR = 4000

fs.mkdirSync(workDir, { recursive: true })

const r = await fetch(
  `https://ngemrcsdfxufxnazeqke.supabase.co/rest/v1/tracks?id=eq.${trackId}&select=title,duration,storage_path`,
  { headers: { apikey: KEY, Authorization: `Bearer ${KEY}` } },
)
const [t] = await r.json()
console.log(`track: ${t.title}  ${t.duration}s`)
const url = `https://music.soulfulbhakti.com/${String(t.storage_path).split('/').map(encodeURIComponent).join('/')}`
const opus = path.join(workDir, 'track.opus')
if (!fs.existsSync(opus)) {
  fs.writeFileSync(opus, Buffer.from(await (await fetch(url)).arrayBuffer()))
}

function decode(src, dst) {
  execFileSync(FF, ['-hide_banner', '-loglevel', 'error', '-y', '-i', src, '-vn', '-ac', '1', '-ar', String(SR), '-f', 'wav', dst])
}
const vw = path.join(workDir, 'v.wav')
const tw = path.join(workDir, 't.wav')
if (!fs.existsSync(vw)) decode(videoPath, vw)
if (!fs.existsSync(tw)) decode(opus, tw)

// Minimal WAV reader for 16-bit PCM mono.
function readPcm(p) {
  const b = fs.readFileSync(p)
  let off = 12
  let dataOff = -1
  let dataLen = 0
  while (off + 8 <= b.length) {
    const id = b.toString('ascii', off, off + 4)
    const sz = b.readUInt32LE(off + 4)
    if (id === 'data') { dataOff = off + 8; dataLen = sz; break }
    off += 8 + sz + (sz % 2)
  }
  const n = Math.floor(dataLen / 2)
  const out = new Float32Array(n)
  for (let i = 0; i < n; i++) out[i] = b.readInt16LE(dataOff + i * 2) / 32768
  return out
}
const v = readPcm(vw)
const tr = readPcm(tw)
console.log(`video ${(v.length / SR).toFixed(1)}s  track ${(tr.length / SR).toFixed(1)}s`)

// mean-remove
const mean = (a) => { let s = 0; for (let i = 0; i < a.length; i++) s += a[i]; const m = s / a.length; for (let i = 0; i < a.length; i++) a[i] -= m }

// FFT (iterative radix-2)
function fft(re, im, inv) {
  const n = re.length
  for (let i = 1, j = 0; i < n; i++) {
    let bit = n >> 1
    for (; j & bit; bit >>= 1) j ^= bit
    j ^= bit
    if (i < j) { [re[i], re[j]] = [re[j], re[i]];[im[i], im[j]] = [im[j], im[i]] }
  }
  for (let len = 2; len <= n; len <<= 1) {
    const ang = (2 * Math.PI / len) * (inv ? 1 : -1)
    const wr = Math.cos(ang), wi = Math.sin(ang)
    for (let i = 0; i < n; i += len) {
      let cr = 1, ci = 0
      for (let k = 0; k < len / 2; k++) {
        const ur = re[i + k], ui = im[i + k]
        const vr = re[i + k + len / 2] * cr - im[i + k + len / 2] * ci
        const vi = re[i + k + len / 2] * ci + im[i + k + len / 2] * cr
        re[i + k] = ur + vr; im[i + k] = ui + vi
        re[i + k + len / 2] = ur - vr; im[i + k + len / 2] = ui - vi
        const ncr = cr * wr - ci * wi
        ci = cr * wi + ci * wr
        cr = ncr
      }
    }
  }
  if (inv) for (let i = 0; i < n; i++) { re[i] /= n; im[i] /= n }
}

const results = []
for (const segStart of [20, 90, 180, 300, 400]) {
  const a = segStart * SR
  const segLen = Math.min(25 * SR, v.length - a)
  if (segLen < 5 * SR) continue
  const seg = v.slice(a, a + segLen)
  mean(seg)
  const n = 1 << Math.ceil(Math.log2(tr.length + segLen))
  const ar = new Float64Array(n), ai = new Float64Array(n)
  const br = new Float64Array(n), bi = new Float64Array(n)
  for (let i = 0; i < tr.length; i++) { ar[i] = tr[i]; }
  for (let i = 0; i < segLen; i++) { br[i] = seg[i]; }
  fft(ar, ai, false); fft(br, bi, false)
  // cc = irfft(A * conj(B))
  const cr = new Float64Array(n), ci = new Float64Array(n)
  for (let i = 0; i < n; i++) {
    cr[i] = ar[i] * br[i] + ai[i] * bi[i]
    ci[i] = ai[i] * br[i] - ar[i] * bi[i]
  }
  fft(cr, ci, true)
  let bestK = 0, bestV = -Infinity
  for (let k = 0; k <= tr.length - segLen; k++) {
    const val = Math.abs(cr[k])
    if (val > bestV) { bestV = val; bestK = k }
  }
  const off = (bestK - a) / SR
  results.push({ segStart, trackPos: bestK / SR, off })
  console.log(`chunk @video ${segStart}s -> track ${(bestK / SR).toFixed(2)}s   offset ${off >= 0 ? '+' : ''}${off.toFixed(2)}s`)
}
const offs = results.map((r) => r.off).sort((x, y) => x - y)
const med = offs[Math.floor(offs.length / 2)]
console.log(`\nMEDIAN OFFSET: ${med.toFixed(2)}s  =>  song = video + ${med.toFixed(2)}`)
fs.writeFileSync(path.join(workDir, 'offset.json'), JSON.stringify({ offset: med, results }, null, 2))
