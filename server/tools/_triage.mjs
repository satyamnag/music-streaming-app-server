import fs from 'node:fs'
const res = JSON.parse(fs.readFileSync('_certify-all.json', 'utf8'))
const fail = res.filter((r) => r.fails.length)

const structural = fail.filter((r) => r.fails.some((f) => /does not end at duration|column cue count differs|does not start at 0|gap\/overlap|zero-length|blank|duplicate start|no timeline/.test(f)))
const banner = fail.filter((r) => r.fails.some((f) => /banner hides/.test(f)))
const suspect = fail.filter((r) => r.fails.some((f) => /suspect/.test(r.fails.join(';'))))
const untimed = fail.filter((r) => r.fails.some((f) => /lines untimed/.test(f)))
const emptySpan = fail.filter((r) => r.fails.some((f) => /worst agreement 0\.00/.test(f)))

console.log(`certified ${res.length - fail.length}/${res.length}`)
console.log(`findings: structural ${structural.length}, banner-hides-lyric ${banner.length}, suspect ${suspect.length}, untimed ${untimed.length}, empty-span/agreement0 ${emptySpan.length}\n`)

console.log('=== STRUCTURAL failures (fixable by rebuilding the timeline) ===')
for (const r of structural) console.log(`  ${r.title.slice(0, 30).padEnd(32)} sung ${String(r.sung).padStart(3)}  ${r.fails.filter((f) => /end at duration|column|start at 0|gap|zero|blank|duplicate|no timeline/.test(f)).join('; ')}`)

console.log('\n=== BANNER HIDES A LYRIC (a sung line sits inside a music banner) ===')
for (const r of banner) console.log(`  ${r.title.slice(0, 30).padEnd(32)} ${r.fails.join('; ')}`)

console.log('\n=== SUSPECT cues (wrong / unexplained line for that span) ===')
for (const r of suspect) console.log(`  ${r.title.slice(0, 30).padEnd(32)} sung ${String(r.sung).padStart(3)}  ${r.fails.join('; ')}`)

const clean = fail.filter((r) => !structural.includes(r) && !banner.includes(r) && !suspect.includes(r))
console.log(`\n=== only untimed / agreement findings (content, not fixable) : ${clean.length} ===`)
for (const r of clean) console.log(`  ${r.title.slice(0, 30).padEnd(32)} ${r.fails.join('; ')}`)
