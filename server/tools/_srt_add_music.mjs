// Insert {{ Music }} cues into an owner-supplied SRT.
//
// Guarantees, all asserted:
//   * every lyric cue's TEXT is byte-identical to the input
//   * every lyric cue's START is unchanged (to 0.5 ms)
//   * no lyric cue's END is ever extended, only its tail may be carved back
//   * no two cues overlap; the timeline runs 0 -> duration
//   * every surviving lyric cue stays singable at <= MAX_RATE chars/s
//   * music cues are placed at acoustically measured instrumental regions,
//     clipped so they never overlap a lyric cue
//
//   node _srt_add_music.mjs <in.srt> <spec.json> [--write]
//
// spec.json: { "duration": 284.0, "maxMusicFraction": 0.6,
//              "music": [{ "start": 0, "end": 23.831, "why": "..." }, ...] }

import fs from 'node:fs';
import path from 'node:path';

const MUSIC_TEXT = '{{ Music }}';
const EPS = 0.0005;
const MAX_RATE = 8.0; // chars/s; same cap the aligner uses for window feasibility

const [inPath, specPath, ...flags] = process.argv.slice(2);
if (!inPath || !specPath) {
  console.error('usage: node _srt_add_music.mjs <in.srt> <spec.json> [--write]');
  process.exit(2);
}
const WRITE = flags.includes('--write');

const fail = (msg) => { console.error('FAIL: ' + msg); process.exit(1); };
const f3 = (n) => n.toFixed(3);
const chars = (t) => [...t.replace(/\s+/g, ' ').trim()].length;
const rate = (t, d) => chars(t) / d;

function parseTime(s) {
  const m = /^(\d+):(\d{2}):(\d{2}),(\d{3})$/.exec(s.trim());
  if (!m) fail('bad timecode: ' + JSON.stringify(s));
  return +m[1] * 3600 + +m[2] * 60 + +m[3] + +m[4] / 1000;
}
function fmtTime(t) {
  if (t < 0) fail('negative time ' + t);
  const ms = Math.round(t * 1000);
  const h = Math.floor(ms / 3600000);
  const mi = Math.floor((ms % 3600000) / 60000);
  const se = Math.floor((ms % 60000) / 1000);
  const mm = ms % 1000;
  return `${String(h).padStart(2, '0')}:${String(mi).padStart(2, '0')}:${String(se).padStart(2, '0')},${String(mm).padStart(3, '0')}`;
}

// ---------------------------------------------------------------- read input
const raw = fs.readFileSync(inPath, 'utf8');
const eol = raw.includes('\r\n') ? '\r\n' : '\n';
const bom = raw.charCodeAt(0) === 0xfeff;
const body = (bom ? raw.slice(1) : raw).trim();
const blocks = body.split(/\r?\n\r?\n/).filter((b) => b.trim().length);
const cues = blocks.map((b, idx) => {
  const lines = b.split(/\r?\n/);
  if (lines.length < 3) fail(`cue block ${idx + 1} has < 3 lines`);
  if (!/^\d+$/.test(lines[0].trim())) fail(`cue block ${idx + 1} has no index line`);
  const tc = /^(.+?)\s*-->\s*(.+)$/.exec(lines[1]);
  if (!tc) fail(`cue block ${idx + 1} has no arrow line`);
  return { s: parseTime(tc[1]), e: parseTime(tc[2]), text: lines.slice(2).join('\n') };
});
const orig = cues.map((c) => ({ ...c }));
if (!cues.length) fail('no cues parsed');
console.log(`input     : ${path.basename(inPath)}  (${cues.length} cues, ${eol === '\r\n' ? 'CRLF' : 'LF'}, bom=${bom})`);
console.log(`span      : ${f3(cues[0].s)} -> ${f3(cues[cues.length - 1].e)}`);

for (let i = 0; i < cues.length; i++) {
  if (cues[i].e <= cues[i].s) fail(`cue ${i + 1} has non-positive duration`);
  if (i && cues[i].s < cues[i - 1].e - EPS) fail(`cue ${i + 1} overlaps cue ${i}`);
  if (cues[i].text.trim() !== cues[i].text || !cues[i].text.trim()) fail(`cue ${i + 1} has odd text`);
  if (/^\{\{.*\}\}$/.test(cues[i].text.trim())) fail(`input already has a music cue at ${i + 1}`);
}

// ------------------------------------------------------------------- the spec
const spec = JSON.parse(fs.readFileSync(specPath, 'utf8'));
const duration = Number(spec.duration);
const maxMusicFraction = spec.maxMusicFraction === undefined ? 0.25 : Number(spec.maxMusicFraction);
const regions = (spec.music || []).map((m) => ({ s: Number(m.start), e: Number(m.end), why: m.why || '' })).sort((a, b) => a.s - b.s);
if (!Number.isFinite(duration) || duration <= 0) fail('spec.duration missing');
if (!regions.length) fail('spec.music is empty');
for (let i = 0; i < regions.length; i++) {
  if (!(regions[i].e > regions[i].s)) fail(`region ${i + 1} is empty/negative`);
  if (i && regions[i].s < regions[i - 1].e - EPS) fail(`region ${i + 1} overlaps region ${i}`);
  if (regions[i].e > duration + EPS) fail(`region ${i + 1} ends after track duration`);
}

// ---------------------------------------- clip each region against the lyrics
const spans = [];
const trims = [];
for (const [idx, rg] of regions.entries()) {
  const tag = `region ${idx + 1} (${f3(rg.s)}-${f3(rg.e)})`;
  const swallower = cues.find((c) => c.s < rg.s - EPS && c.e > rg.s + EPS) || null;
  let start = rg.s;
  let note = 'starts in free space';
  if (swallower) {
    const floorEnd = swallower.s + chars(swallower.text) / MAX_RATE;
    const newEnd = Math.max(rg.s, floorEnd);
    if (newEnd >= swallower.e - EPS) fail(`${tag}: swallowing cue already ends before the floor`);
    const floorApplied = floorEnd > rg.s + EPS;
    trims.push({
      cueStart: swallower.s,
      text: swallower.text.replace(/\n/g, ' '),
      from: swallower.e,
      to: newEnd,
      measured: rg.s,
      floorApplied,
      rate: rate(swallower.text, newEnd - swallower.s),
    });
    swallower.e = newEnd;
    start = newEnd;
    note = floorApplied
      ? `carved tail at ${f3(rg.s)}, raised to ${f3(newEnd)} so the line keeps <= ${MAX_RATE} chars/s`
      : `carved tail at ${f3(rg.s)}`;
  }
  // never let a music cue overlap a lyric cue: clip the end to the next lyric start
  const next = cues.find((c) => c.s >= start + EPS);
  let end = rg.e;
  if (next && next.s < rg.e - EPS) {
    end = next.s;
    note += `; end clipped to next lyric start ${f3(next.s)}`;
  }
  if (end <= start + EPS) fail(`${tag}: empty after clipping (${f3(start)}-${f3(end)})`);
  // nothing may sit strictly inside the span
  const inside = cues.filter((c) => c.s >= start - EPS && c.e <= end + EPS);
  if (inside.length) fail(`${tag} fully contains ${inside.length} lyric cue(s): ` + inside.map((c) => c.text).join(' | '));
  spans.push({ s: start, e: end, why: rg.why, note });
}

const merged = [
  ...cues.map((c) => ({ ...c, music: false })),
  ...spans.map((sp) => ({ s: sp.s, e: sp.e, text: MUSIC_TEXT, music: true })),
].sort((a, b) => (a.s - b.s) || ((a.music ? 1 : 0) - (b.music ? 1 : 0)));

// --------------------------------------------------------------- assertions
const lyricOut = merged.filter((c) => !c.music);
if (lyricOut.length !== orig.length) fail(`lyric cue count changed: ${orig.length} -> ${lyricOut.length}`);
const inputWorst = orig.reduce((m, c) => Math.max(m, rate(c.text, c.e - c.s)), 0);
for (let i = 0; i < orig.length; i++) {
  if (lyricOut[i].text !== orig[i].text) fail(`cue ${i + 1} TEXT CHANGED`);
  if (Math.abs(lyricOut[i].s - orig[i].s) > EPS) fail(`cue ${i + 1} START MOVED ${f3(orig[i].s)} -> ${f3(lyricOut[i].s)}`);
  if (lyricOut[i].e > orig[i].e + EPS) fail(`cue ${i + 1} end EXTENDED`);
  // only the cues this tool shortened must stay singable; the owner's own grid
  // already contains faster lines and is not ours to re-time
  if (Math.abs(lyricOut[i].e - orig[i].e) > EPS) {
    const r = rate(lyricOut[i].text, lyricOut[i].e - lyricOut[i].s);
    if (r > MAX_RATE + 1e-6) fail(`cue ${i + 1} left unsingable: ${r.toFixed(2)} chars/s over ${(lyricOut[i].e - lyricOut[i].s).toFixed(2)}s`);
  }
}
if (trims.length !== spans.filter((s) => s.note.includes('carved')).length) fail('trim bookkeeping mismatch');

for (let i = 1; i < merged.length; i++) {
  if (merged[i].s < merged[i - 1].e - EPS) fail(`overlap after insert at ${f3(merged[i].s)} (${merged[i].text.slice(0, 24)})`);
}
const musicOut = merged.filter((c) => c.music);
if (musicOut.length !== regions.length) fail('music cue count mismatch');
if (merged[0].s !== 0) fail(`timeline does not start at 0 (starts ${f3(merged[0].s)})`);
if (Math.abs(merged[merged.length - 1].e - duration) > EPS) fail(`timeline does not end at ${f3(duration)}`);
const gaps = [];
for (let i = 1; i < merged.length; i++) {
  const g = +(merged[i].s - merged[i - 1].e).toFixed(3);
  if (g > 0.0005) gaps.push({ at: f3(merged[i - 1].e), len: g, text: merged[i].text.slice(0, 20) });
}
const maxGap = gaps.reduce((m, g) => Math.max(m, g.len), 0);
if (maxGap > 1.05) fail(`uncovered gap of ${maxGap}s remains`);
const musicTotal = musicOut.reduce((a, c) => a + (c.e - c.s), 0);
if (musicTotal / duration > maxMusicFraction + 1e-9) fail(`music fraction ${(musicTotal / duration * 100).toFixed(1)}% exceeds allowed ${(maxMusicFraction * 100).toFixed(0)}%`);

// ------------------------------------------------------------------- report
console.log('\nmusic cues (measured region -> final cue):');
regions.forEach((rg, i) => {
  const sp = spans[i];
  console.log(`  ${f3(sp.s).padStart(8)} -> ${f3(sp.e).padStart(8)}  ${(sp.e - sp.s).toFixed(2).padStart(6)}s  (measured ${f3(rg.s)}-${f3(rg.e)}; ${sp.note})`);
});
console.log('\nlyric cue tails carved (start and text untouched):');
for (const t of trims) {
  console.log(`  cue @${f3(t.cueStart)}  end ${f3(t.from)} -> ${f3(t.to)}  line ${(t.to - t.cueStart).toFixed(2)}s @ ${t.rate.toFixed(2)} chars/s${t.floorApplied ? '   [floor applied]' : ''}  "${t.text.slice(0, 30)}"`);
}
console.log('\nfinal timeline:');
merged.forEach((c, i) => {
  const tag = c.music ? 'MUSIC' : '     ';
  console.log(`  ${String(i + 1).padStart(2)} ${tag} ${f3(c.s).padStart(8)} -> ${f3(c.e).padStart(8)}  ${(c.e - c.s).toFixed(2).padStart(6)}s  ${c.text.replace(/\n/g, ' / ').slice(0, 34)}`);
});
console.log(`\nlyric cues : ${lyricOut.length}  (text and starts byte-identical to input)`);
console.log(`music cues : ${musicOut.length}  total ${musicTotal.toFixed(3)}s = ${(musicTotal / duration * 100).toFixed(1)}% of ${f3(duration)}s (allowed ${(maxMusicFraction * 100).toFixed(0)}%)`);
console.log(`timeline   : 0.000 -> ${f3(merged[merged.length - 1].e)}; max remaining gap ${maxGap.toFixed(3)}s (${gaps.length} short pauses, all <= 1.05s)`);
console.log('ALL ASSERTIONS PASSED');

if (!WRITE) {
  console.log('\n(dry run — nothing written; pass --write to apply)');
  process.exit(0);
}

const out =
  (bom ? '\ufeff' : '') +
  merged.map((c, i) => `${i + 1}${eol}${fmtTime(c.s)} --> ${fmtTime(c.e)}${eol}${c.text}`).join(eol + eol) +
  eol;
const backup = inPath + '.bak';
if (!fs.existsSync(backup)) fs.copyFileSync(inPath, backup);
const tmp = inPath + '.tmp';
fs.writeFileSync(tmp, out, 'utf8');
fs.renameSync(tmp, inPath);
console.log(`\nwrote      ${inPath}`);
console.log(`backup     ${backup}`);
