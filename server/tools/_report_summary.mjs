import fs from 'node:fs'
const r = JSON.parse(fs.readFileSync('../../sync-dry/sync-out/sync-all-report.json', 'utf8'))
const by = (s) => r.detail.filter((d) => d.status === s)
for (const s of ['would_write', 'keep', 'skip', 'error']) {
  console.log(`\n=== ${s.toUpperCase()} (${by(s).length}) ===`)
  for (const d of by(s)) {
    if (s === 'would_write' || s === 'skip' || s === 'error') {
      console.log(`  ${d.title.slice(0, 30).padEnd(32)} ${String(d.existing_lyric_cues ?? '?').padStart(3)} -> ${String(d.lyric_cues).padStart(3)}   ${d.reason || ''}`)
    }
  }
}
const gains = by('would_write').map((d) => ({
  t: d.title, from: d.existing_lyric_cues, to: d.lyric_cues, d: d.lyric_cues - (d.existing_lyric_cues ?? 0),
}))
console.log('\ntotal new lyric cues if written:', gains.reduce((a, b) => a + b.d, 0))
console.log('missing lines across would_write tracks:', by('would_write').reduce((a, b) => a + (b.missing_lines || 0), 0))
