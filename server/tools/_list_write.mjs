import fs from 'node:fs'
const r = JSON.parse(fs.readFileSync(process.env.TEMP + '/sb-cov/sync-out/sync-all-report.json', 'utf8'))
const c = {}
for (const d of r.detail) c[d.status] = (c[d.status] || 0) + 1
console.log('status counts:', JSON.stringify(c), 'total', r.detail.length)
const w = r.detail.filter((d) => d.status === 'would_write')
fs.writeFileSync(process.env.TEMP + '/sb-cov/ids.txt', w.map((d) => d.id).join(''))
console.log(`\nwould_write: ${w.length}\n`)
w.slice().sort((a, b) => a.title.localeCompare(b.title)).forEach((d) => {
  console.log(`  ${d.title.slice(0, 30).padEnd(32)} ${String(d.existing_lyric_cues ?? '?').padStart(3)} -> ${String(d.lyric_cues).padStart(3)}   missing ${d.missing_lines}  worst ${d.worst_cue_match}  cues ${d.cues}`)
})
