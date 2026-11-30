import fs from 'node:fs'

const txt = fs.readFileSync('_catalogue-now.txt', 'utf8').replace(/^\uFEFF/, '')
const problems = txt.split(/\r?\n/).slice(txt.split(/\r?\n/).findIndex((l) => l.includes('PROBLEMS:')) + 1).filter((l) => l.trim())
const q = JSON.parse(fs.readFileSync('_quality-audit.json', 'utf8'))
const qById = new Map(q.map((r) => [r.title, r]))

const rows = problems.map((l) => {
  const t = l.trim()
  const title = t.split(/\s{2,}/)[0]
  const issues = t.slice(title.length).trim()
  const untimed = (issues.match(/(\d+)\/\d+ lines untimed/) || [])[1]
  const tr = /plain_lyrics_en(_tr)?.*line-parallel|empty sung line/.test(issues)
  const drift = /timeline drift/.test(issues)
  const qq = qById.get(title)
  return { title, untimed: untimed ? +untimed : 0, tr, drift, best: qq?.bestFit ?? null, issues }
})

const group = (name, pred) => {
  const g = rows.filter(pred)
  console.log(`\n### ${name} (${g.length})\n`)
  for (const r of g) {
    console.log(`| ${r.title} | ${r.untimed} | ${r.best != null ? r.best.toFixed(2) : '—'} | ${r.issues} |`)
  }
  return g
}

console.log('| track | untimed / total | best lyric fit | detailed issues |')
console.log('| --- | --- | --- | --- |')
group('A. translations not line-parallel (content fix required)', (r) => r.tr)
group('B. sung text does not match the plain lyrics', (r) => !r.tr && r.best != null && r.best < 0.55)
group('C. blocked by cue/audio agreement only', (r) => !r.tr && r.best >= 0.55 && /agreement too low|word\(s\) outside/.test(r.issues))
group('D. untimed lines only (variants / ambiguity)', (r) => !r.tr && r.best >= 0.55 && !/agreement too low|word\(s\) outside/.test(r.issues))
