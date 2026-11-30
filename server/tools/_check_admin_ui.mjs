import fs from 'node:fs'

const h = fs.readFileSync('server/admin.html', 'utf8')
const open = (h.match(/<script/g) || []).length
const close = (h.match(/<\/script>/g) || []).length
console.log(`script tags open/close: ${open}/${close}`)
console.log(`has </body>: ${h.includes('</body>')}   has </html>: ${h.includes('</html>')}`)

const ids = [
  'buildFromSrtPanel', 'buildFromSrtModal', 'buildFromSrtOpen', 'buildFromSrtClose',
  'buildFromSrtTrack', 'buildFromSrtFile', 'buildFromSrtShift', 'buildFromSrtMusicGap',
  'buildFromSrtStatus', 'buildFromSrtSubmit', 'buildFromSrtCancel',
]
let bad = 0
for (const id of ids) {
  const n = h.split(`id="${id}"`).length - 1
  if (n !== 1) { console.log(`  PROBLEM ${id}: appears ${n} time(s)`); bad++ }
}
console.log(bad === 0 ? 'all modal element ids present exactly once' : `${bad} element id problem(s)`)

// the injected script must not reference ids that do not exist
const scriptStart = h.indexOf('id="buildFromSrtScript"')
const scriptBody = h.slice(scriptStart, h.indexOf('</script>', scriptStart))
const referenced = new Set()
for (const m of scriptBody.matchAll(/byId\('([A-Za-z]+)'\)/g)) referenced.add(m[1])
for (const m of scriptBody.matchAll(/getElementById\('([A-Za-z]+)'\)/g)) referenced.add(m[1])
const missing = [...referenced].filter((id) => !h.includes(`id="${id}"`))
console.log(`script references ${referenced.size} ids; missing from markup: ${missing.length ? missing.join(', ') : 'none'}`)

// insertion points: the new panel must sit BEFORE the pre-existing Auto-Sync panel
const iNew = h.indexOf('id="buildFromSrtPanel"')
const iOld = h.indexOf('id="autoSyncPanel"')
console.log(`new panel at ${iNew}, existing autoSyncPanel at ${iOld}, new-before-old: ${iNew > 0 && iNew < iOld}`)

// no existing element ids were removed: compare against git HEAD
const { execSync } = await import('node:child_process')
const head = execSync('git show HEAD:server/admin.html', { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })
const idsOf = (s) => new Set([...s.matchAll(/id="([A-Za-z0-9_-]+)"/g)].map((m) => m[1]))
const before = idsOf(head)
const after = idsOf(h)
const removed = [...before].filter((x) => !after.has(x))
const added = [...after].filter((x) => !before.has(x))
console.log(`ids before ${before.size}, after ${after.size}; added ${added.length}, removed ${removed.length}`)
if (removed.length) console.log('  REMOVED:', removed.join(', '))
console.log(removed.length === 0 ? 'NO existing element id was removed' : 'REGRESSION: element ids were removed')

process.exitCode = bad === 0 && removed.length === 0 && missing.length === 0 ? 0 : 1
