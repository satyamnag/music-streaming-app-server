import fs from 'node:fs'
const rows = JSON.parse(fs.readFileSync('_untimed-classification.json', 'utf8'))
const report = JSON.parse(fs.readFileSync(process.env.TEMP + '/sb-post/sync-out/sync-all-report.json', 'utf8'))
const byId = new Map(report.detail.map((d) => [d.title, d]))

const byTrack = new Map()
for (const r of rows) {
  if (!byTrack.has(r.title)) byTrack.set(r.title, {})
  const t = byTrack.get(r.title)
  t[r.verdict] = (t[r.verdict] || 0) + 1
}

const V = ['NOT_IN_AUDIO', 'VARIANT_CONTENT', 'BLOCKED_OVERLAP', 'RECOVERABLE_STRADDLE', 'RECOVERABLE_NOT_PLACED']
console.log('track                            status  total  ' + V.map((v) => v.slice(0, 10).padStart(11)).join(''))
const keepTails = []
const skipTails = []
for (const [title, t] of [...byTrack.entries()].sort((a, b) => a[0].localeCompare(b[0]))) {
  const total = Object.values(t).reduce((a, b) => a + b, 0)
  const d = byId.get(title)
  const status = d?.status ?? '?'
  console.log(`${title.slice(0, 30).padEnd(32)} ${status.padEnd(7)} ${String(total).padStart(5)}  ` + V.map((v) => String(t[v] || 0).padStart(11)).join(''))
  if (status === 'keep') keepTails.push({ title, total })
  if (status === 'skip') skipTails.push({ title, total })
}
console.log(`\nkeep (pipeline already at its ceiling) : ${keepTails.length} tracks, ${keepTails.reduce((a, b) => a + b.total, 0)} untimed lines`)
console.log(`skip (blocked, cannot be written)      : ${skipTails.length} tracks, ${skipTails.reduce((a, b) => a + b.total, 0)} untimed lines`)

// non-lyric markers that are being counted as lyric lines
const markers = rows.filter((r) => /^(రాగం|పల్లవి|అనుపల్లవి|రామం)/.test(r.line) || r.line.length <= 8 && /[:.]/.test(r.line))
console.log(`\nlines that are SECTION/RAGA MARKERS, not lyrics (${markers.length}):`)
for (const m of markers) console.log(`  ${m.title.slice(0, 28).padEnd(30)} "${m.line}"`)
