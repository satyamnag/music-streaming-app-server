import fs from 'node:fs'
const base = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'))
const now = JSON.parse(fs.readFileSync(process.argv[3], 'utf8'))
const b = new Map(base.detail.map((d) => [d.id, d]))
const rows = []
for (const d of now.detail) {
  const o = b.get(d.id)
  if (!o) continue
  // baseline lyric count: the dry run's projection for that track
  const from = o.status === 'would_write' ? o.lyric_cues : (o.existing_lyric_cues ?? o.lyric_cues)
  rows.push({
    title: d.title,
    status: d.status,
    was: from,
    now: d.lyric_cues,
    d: d.lyric_cues - from,
    missWas: o.missing_lines ?? 0,
    missNow: d.missing_lines ?? 0,
    worstWas: o.worst_cue_match,
    worstNow: d.worst_cue_match,
    reason: d.reason || '',
  })
}
const sum = (k) => rows.reduce((a, r) => a + r[k], 0)
console.log(`tracks compared: ${rows.length}`)
console.log(`total lyric cues: ${sum('was')} -> ${sum('now')}   (${sum('d') >= 0 ? '+' : ''}${sum('d')})`)
console.log(`total missing lines: ${sum('missWas')} -> ${sum('missNow')}`)

const worse = rows.filter((r) => r.d < 0)
console.log(`\ntracks that would LOSE lyric cues under the new scoring: ${worse.length}`)
for (const r of worse.sort((a, b2) => a.d - b2.d)) console.log(`  ${String(r.d).padStart(4)}  ${r.title.slice(0, 30).padEnd(32)} ${r.was} -> ${r.now}   [${r.status}] ${r.reason}`)

const better = rows.filter((r) => r.d > 0)
console.log(`\ntracks that GAIN lyric cues: ${better.length}`)
for (const r of better.sort((a, b2) => b2.d - a.d)) console.log(`  +${String(r.d).padStart(3)}  ${r.title.slice(0, 30).padEnd(32)} ${r.was} -> ${r.now}   missing ${r.missWas}->${r.missNow}`)

const missWorse = rows.filter((r) => r.missNow > r.missWas)
console.log(`\ntracks with MORE uncued lines: ${missWorse.length}`)
for (const r of missWorse) console.log(`  ${r.title.slice(0, 30).padEnd(32)} missing ${r.missWas} -> ${r.missNow}   lyric ${r.was} -> ${r.now}`)

const agreeWorse = rows.filter((r) => (r.worstNow ?? 1) < (r.worstWas ?? 1) - 0.05)
console.log(`\ntracks whose worst cue/audio agreement dropped by >0.05: ${agreeWorse.length}`)
for (const r of agreeWorse) console.log(`  ${r.title.slice(0, 30).padEnd(32)} ${r.worstWas} -> ${r.worstNow}`)

const skips = now.detail.filter((d) => d.status === 'skip')
console.log(`\nskipped (blocked) now: ${skips.length}`)
for (const d of skips) console.log(`  ${d.title.slice(0, 30).padEnd(32)} ${d.reason}`)
