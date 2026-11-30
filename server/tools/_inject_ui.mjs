import fs from 'node:fs'

const p = 'server/admin.html'
let html = fs.readFileSync(p, 'utf8')
const MARK = 'id="buildFromSrtScript"'
if (html.includes(MARK)) {
  console.log('ALREADY INJECTED - nothing to do')
  process.exit(0)
}
const js = fs.readFileSync('server/tools/_build-from-srt.ui.js', 'utf8')
const block = `<script ${MARK}>\n${js}</script>\n`
if (!html.includes('</body>')) {
  console.error('no </body> tag found - refusing')
  process.exit(1)
}
html = html.replace('</body>', block + '</body>')
fs.writeFileSync(p, html, 'utf8')
console.log(`injected; admin.html now ${html.length} chars`)
