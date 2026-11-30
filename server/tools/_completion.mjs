import fs from 'node:fs'

const r = JSON.parse(fs.readFileSync(process.env.TEMP + '/sb-post/sync-out/sync-all-report.json', 'utf8'))
const d = r.detail
const n = d.length

const zeroMissing = d.filter((x) => (x.missing_lines ?? 0) === 0)
const allLines = d.filter((x) => x.missing_lines != null)
const gateOk = d.filter((x) => x.worst_cue_match != null && x.worst_cue_match >= 0.35 && (x.weak_cues ?? 0) < 2)
const perfect = d.filter((x) => (x.missing_lines ?? 0) === 0 && x.worst_cue_match != null && x.worst_cue_match >= 0.35 && (x.weak_cues ?? 0) < 2)

const st = {}
for (const x of d) st[x.status] = (st[x.status] || 0) + 1

console.log(`catalogue tracks            : ${n}`)
console.log(`pipeline statuses           : ${JSON.stringify(st)}`)
console.log('')
console.log(`every plain line timed      : ${zeroMissing.length} / ${n}`)
console.log(`cue/audio gate satisfied    : ${gateOk.length} / ${n}`)
console.log(`BOTH (fully timed + gate)   : ${perfect.length} / ${n}`)
console.log('')
console.log(`total untimed lines         : ${d.reduce((a, x) => a + (x.missing_lines ?? 0), 0)}`)

const stillMissing = d.filter((x) => (x.missing_lines ?? 0) > 0)
console.log(`\ntracks with untimed lines (${stillMissing.length}):`)
for (const x of stillMissing.sort((a, b) => a.missing_lines - b.missing_lines)) {
  console.log(`  ${String(x.missing_lines).padStart(2)} untimed  ${x.title.slice(0, 30).padEnd(32)} lyric cues ${x.lyric_cues}  worst ${x.worst_cue_match}  [${x.status}]`)
}

const blocked = d.filter((x) => x.status === 'skip')
console.log(`\nblocked entirely (${blocked.length}):`)
const byReason = {}
for (const x of blocked) {
  const k = /line-parallel|empty sung/.test(x.reason || '') ? 'translation not line-parallel'
    : /agreement too low/.test(x.reason || '') ? 'cue/audio agreement too low'
      : /outside every cue/.test(x.reason || '') ? 'sung text does not match the lyrics'
        : 'other'
  ;(byReason[k] = byReason[k] || []).push(x.title)
}
for (const [k, v] of Object.entries(byReason)) console.log(`  ${k} (${v.length}): ${v.join(', ')}`)
