import fs from 'node:fs'
const r = JSON.parse(fs.readFileSync(process.env.TEMP + '/sb-upd/sync-out/sync-all-report.json', 'utf8'))
console.log('mode', r.mode, '| tracks', r.tracks, '| would_write', r.would_write, '| keep', r.skipped, '| errors', r.errors)
const w = r.detail.filter((d) => d.status === 'would_write')
const gains = w.filter((d) => !d.refined)
const refines = w.filter((d) => d.refined)

console.log(`\nstrict cue GAINS: ${gains.length}`)
for (const d of gains) console.log(`  ${d.title}: ${d.existing_lyric_cues} -> ${d.lyric_cues}`)

console.log(`\nREFINEMENTS (same cue count, better measured boundaries): ${refines.length}`)
let ok = 0
for (const d of refines.slice().sort((a, b) => a.title.localeCompare(b.title))) {
  const worseSuspect = d.new_suspect > d.existing_suspect
  const betterOnset = d.new_onset > d.existing_onset + 0.005
  const sameCount = d.new_lyric_cues === d.existing_lyric_cues
  const good = !worseSuspect && betterOnset && sameCount
  if (good) ok++
  console.log(`  ${good ? 'OK  ' : 'BAD '} ${d.title.slice(0, 30).padEnd(32)} cues ${d.existing_lyric_cues}->${d.new_lyric_cues}  onset ${d.existing_onset} -> ${d.new_onset} (+${(d.new_onset - d.existing_onset).toFixed(4)})  suspect ${d.existing_suspect} -> ${d.new_suspect}  worst ${d.worst_cue_match}  missing ${d.missing_lines}  id ${d.id}`)
}
console.log(`\n${ok}/${refines.length} refinements satisfy: same count, onset +>0.005, suspects not worse`)

fs.writeFileSync(process.env.TEMP + '/sb-upd/ids.txt', w.map((d) => d.id).join(','))
fs.writeFileSync(process.env.TEMP + '/sb-upd/ids.json', JSON.stringify({ ids: w.map((d) => d.id), titles: w.map((d) => d.title) }, null, 1))
console.log(`\nwrite set: ${w.length} tracks, ids written to ids.txt`)
