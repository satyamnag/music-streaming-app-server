// Independent read-back check of the written SRT against the original backup.
// Reads both files from disk with fresh parsers; trusts nothing from the writer.
import fs from 'node:fs';
import crypto from 'node:crypto';

const CUR = 'C:/Users/SATYAM NAG/OneDrive/Documents/Rama Naamamu Madhuramu.srt';
const BAK = CUR + '.bak';

const parse = (p) => {
  const raw = fs.readFileSync(p, 'utf8');
  const eol = raw.includes('\r\n') ? '\r\n' : '\n';
  const bom = raw.charCodeAt(0) === 0xfeff;
  const blocks = (bom ? raw.slice(1) : raw).trim().split(/\r?\n\r?\n/).filter((b) => b.trim());
  const cues = blocks.map((b, i) => {
    const l = b.split(/\r?\n/);
    const m = /^(\d+):(\d{2}):(\d{2}),(\d{3}) --> (\d+):(\d{2}):(\d{2}),(\d{3})$/.exec(l[1].trim());
    if (!m) throw new Error(`bad timecode in ${p} block ${i + 1}: ${l[1]}`);
    if (Number(l[0]) !== i + 1) throw new Error(`bad index in ${p} block ${i + 1}: ${l[0]}`);
    const t = (a) => +m[a] * 3600 + +m[a + 1] * 60 + +m[a + 2] + +m[a + 3] / 1000;
    return { s: t(1), e: t(5), text: l.slice(2).join('\n') };
  });
  return { raw, eol, bom, cues };
};

const cur = parse(CUR);
const bak = parse(BAK);
const problems = [];
const ok = (cond, msg) => { if (!cond) problems.push(msg); };

console.log(`original : ${bak.cues.length} cues, ${bak.eol === '\r\n' ? 'CRLF' : 'LF'}, bom=${bak.bom}, sha256 ${crypto.createHash('sha256').update(bak.raw).digest('hex').slice(0, 16)}`);
console.log(`written  : ${cur.cues.length} cues, ${cur.eol === '\r\n' ? 'CRLF' : 'LF'}, bom=${cur.bom}, sha256 ${crypto.createHash('sha256').update(cur.raw).digest('hex').slice(0, 16)}`);

ok(cur.eol === bak.eol, 'line endings changed');
ok(cur.bom === bak.bom, 'BOM changed');
ok(cur.raw.endsWith(cur.eol) && !cur.raw.endsWith(cur.eol + cur.eol), 'file does not end with exactly one newline');

const lyricCur = cur.cues.filter((c) => !/^\{\{.*\}\}$/.test(c.text.trim()));
const musicCur = cur.cues.filter((c) => /^\{\{.*\}\}$/.test(c.text.trim()));

// 1. every original line survives, in order, with identical text
ok(lyricCur.length === bak.cues.length, `lyric count ${lyricCur.length} != original ${bak.cues.length}`);
for (let i = 0; i < Math.min(lyricCur.length, bak.cues.length); i++) {
  ok(lyricCur[i].text === bak.cues[i].text, `lyric ${i + 1} text differs:\n  was ${JSON.stringify(bak.cues[i].text)}\n  now ${JSON.stringify(lyricCur[i].text)}`);
  ok(Math.abs(lyricCur[i].s - bak.cues[i].s) < 0.0005, `lyric ${i + 1} start moved ${bak.cues[i].s} -> ${lyricCur[i].s}`);
  ok(lyricCur[i].e <= bak.cues[i].e + 0.0005, `lyric ${i + 1} end extended ${bak.cues[i].e} -> ${lyricCur[i].e}`);
}

// 2. music cues are exactly the agreed label
for (const [i, m] of musicCur.entries()) ok(m.text === '{{ Music }}', `music cue ${i + 1} text is ${JSON.stringify(m.text)}`);

// 3. timeline integrity
for (let i = 1; i < cur.cues.length; i++) ok(cur.cues[i].s >= cur.cues[i - 1].e - 0.0005, `overlap at cue ${i + 1}`);
ok(cur.cues[0].s === 0, `timeline starts at ${cur.cues[0].s}`);
ok(Math.abs(cur.cues[cur.cues.length - 1].e - 284.0) < 0.0005, `timeline ends at ${cur.cues[cur.cues.length - 1].e}`);

// 4. nothing but the four intended tails moved
const moved = bak.cues.map((c, i) => ({ i: i + 1, from: c.e, to: lyricCur[i]?.e })).filter((x) => x.to !== undefined && Math.abs(x.to - x.from) > 0.0005);
console.log(`\nends changed: ${moved.length}  ->  ${moved.map((m) => `cue ${m.i}: ${m.from.toFixed(3)}->${m.to.toFixed(3)}`).join(', ')}`);
ok(moved.length === 4, `expected exactly 4 carved tails, got ${moved.length}`);
for (const m of moved) {
  const cue = lyricCur[m.i - 1];
  const r = [...cue.text.replace(/\s+/g, ' ').trim()].length / (cue.e - cue.s);
  ok(r <= 8.0001, `carved cue ${m.i} is ${r.toFixed(2)} chars/s`);
  ok(m.to < m.from, `cue ${m.i} end moved later`);
}

// 5. music cues sit on the measured regions
const want = [[0, 23.711], [47.074, 71.26], [101.789, 133.036], [150.997, 157.643], [187.437, 219.239], [267.02, 284.0]];
ok(musicCur.length === want.length, `music count ${musicCur.length} != ${want.length}`);
want.forEach(([s, e], i) => {
  const m = musicCur[i];
  if (!m) return;
  ok(Math.abs(m.s - s) < 0.001 && Math.abs(m.e - e) < 0.001, `music ${i + 1} is ${m.s}-${m.e}, expected ${s}-${e}`);
});

// 6. backup is byte-identical to the file we started from
const bakHash = crypto.createHash('sha256').update(bak.raw).digest('hex').toUpperCase();
ok(bakHash === '9E64811A379B83E87C87F06A0D446521E238116B956F839CAD70CAA27474EB3B', `backup hash ${bakHash} is not the original`);

console.log(`\nlyric cues ${lyricCur.length}  |  music cues ${musicCur.length}  |  total ${cur.cues.length}`);
console.log(`music total ${musicCur.reduce((a, c) => a + (c.e - c.s), 0).toFixed(3)}s`);
if (problems.length) {
  console.log('\nPROBLEMS:');
  problems.forEach((p) => console.log('  - ' + p));
  process.exit(1);
}
console.log('\nVERIFIED: read-back matches the original line for line.');
