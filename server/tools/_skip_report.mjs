import fs from 'node:fs'
const a = JSON.parse(fs.readFileSync('_skip-audit.json', 'utf8'))
const wc = a.filter((x) => x.currScore !== null)
const diff = wc.filter((x) => x.currText !== x.chosenText)
const same = wc.filter((x) => x.currText === x.chosenText)
const noise = a.filter((x) => x.currScore === null)
console.log('total skips', a.length)
console.log('  noise (nothing matched at w)     ', noise.length)
console.log('  same line, chosen starts later   ', same.length)
console.log('  DIFFERENT line abandoned         ', diff.length)
console.log('\n--- DIFFERENT-line skips (a distinct sung line is skipped) ---')
for (const x of diff.sort((p, q) => (p.chosenScore - p.currScore) - (q.chosenScore - q.currScore))) {
  const d = (x.chosenScore - x.currScore).toFixed(2)
  console.log(`  d=${d} gap=${String(x.gapSec).padStart(6)}s ${x.skipWords}w ${x.title.slice(0, 24).padEnd(26)} @${x.wTime.toFixed(1)} | chose "${x.chosenText}" over "${x.currText}"`)
}
console.log('\n--- same-line skips with a LARGE time gap (span truncation) ---')
for (const x of same.sort((p, q) => q.gapSec - p.gapSec).slice(0, 12)) {
  console.log(`  gap=${String(x.gapSec).padStart(6)}s ${x.skipWords}w ${x.title.slice(0, 24).padEnd(26)} @${x.wTime.toFixed(1)} "${x.currText}"`)
}
