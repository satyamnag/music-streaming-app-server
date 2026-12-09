// Tests for the large-audio upload rules (server/upload_limits.mjs).
//
// WHY THIS MATTERS
// The admin panel is served from Vercel, whose Functions reject any request body
// over 4.5 MB at the platform edge. A full-length ringtone source is a whole song
// (the owner's is 13.64 MB), so it can only get to Cloudflare R2 in slices that
// are joined afterwards. Every rule that decides whether a join is allowed lives
// in upload_limits.mjs, and a mistake here corrupts audio silently - so each test
// below names the corruption it prevents.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'

import {
  SELF_HOSTED_UPLOAD_CAP_BYTES,
  UPLOAD_MAX_PARTS,
  UPLOAD_MAX_TOTAL_BYTES,
  UPLOAD_PART_MAX_BYTES,
  VERCEL_UPLOAD_CAP_BYTES,
  audioUploadType,
  hostUploadCapBytes,
  sanitizeUploadFilename,
  sliceCountFor,
  uploadPartKey,
  validatePartKeys,
} from '../upload_limits.mjs'

const TOKEN = 'abc123def456abc123def456abc123de'

test('a Vercel deployment is told the platform ceiling, a self-hosted one the multer limit', () => {
  assert.equal(hostUploadCapBytes({ VERCEL: '1' }), VERCEL_UPLOAD_CAP_BYTES)
  assert.equal(VERCEL_UPLOAD_CAP_BYTES, 4_500_000)
  assert.equal(hostUploadCapBytes({}), SELF_HOSTED_UPLOAD_CAP_BYTES)
  assert.equal(SELF_HOSTED_UPLOAD_CAP_BYTES, 110 * 1024 * 1024)
})

test('an explicit cap wins, so a new host needs no code change', () => {
  assert.equal(hostUploadCapBytes({ VERCEL: '1', ADMIN_UPLOAD_CAP_BYTES: '8000000' }), 8_000_000)
  // Garbage is ignored rather than turning into NaN or 0, which would make every
  // upload look too large.
  assert.equal(hostUploadCapBytes({ VERCEL: '1', ADMIN_UPLOAD_CAP_BYTES: 'nope' }), VERCEL_UPLOAD_CAP_BYTES)
  assert.equal(hostUploadCapBytes({ ADMIN_UPLOAD_CAP_BYTES: '-5' }), SELF_HOSTED_UPLOAD_CAP_BYTES)
  assert.equal(hostUploadCapBytes(null), SELF_HOSTED_UPLOAD_CAP_BYTES)
})

test('the owner\'s 13.64 MB ringtone source needs several slices, not one request', () => {
  const size = Math.round(13.64 * 1024 * 1024)
  const slices = sliceCountFor(size, 3.5 * 1024 * 1024)
  assert.ok(slices > 1, 'one request could not have carried it')
  assert.ok(slices <= UPLOAD_MAX_PARTS, 'and it must still be within the slice ceiling')
  // Every slice except the last must fit under Vercel's cap.
  assert.ok(3.5 * 1024 * 1024 < VERCEL_UPLOAD_CAP_BYTES)
})

test('sliceCountFor is defensive', () => {
  assert.equal(sliceCountFor(0, 1024), 0)
  assert.equal(sliceCountFor(1024, 0), 0)
  assert.equal(sliceCountFor(1024, 1024), 1)
  assert.equal(sliceCountFor(1025, 1024), 2)
})

test('the ringtone SOURCE kind is accepted, which it was not before this fix', () => {
  // Android's RingtoneManager cannot use .opus, so both ringtone files are MP3.
  assert.equal(audioUploadType('song.mp3', 'ringtone'), 'audio/mpeg')
  assert.equal(audioUploadType('song-full.mp3', 'ringtone_source'), 'audio/mpeg')
  assert.equal(audioUploadType('original.opus', undefined), 'audio/ogg')
  assert.equal(audioUploadType('original.OPUS', 'anything'), 'audio/ogg')
})

test('an .mp3 that is not a ringtone kind is still refused', () => {
  assert.equal(audioUploadType('song.mp3', null), null)
  assert.equal(audioUploadType('song.mp3', 'audio'), null)
  assert.equal(audioUploadType('song.mp3', 'track_thumb'), null)
  assert.equal(audioUploadType('', 'ringtone'), null)
})

test('a filename cannot escape into another R2 prefix', () => {
  assert.equal(sanitizeUploadFilename('../../secrets.mp3'), 'secrets.mp3')
  assert.equal(sanitizeUploadFilename('a\\b\\song.mp3'), 'song.mp3')
  assert.equal(sanitizeUploadFilename('song\u0000.mp3'), 'song.mp3')
  assert.equal(sanitizeUploadFilename('   '), '')
  assert.equal(sanitizeUploadFilename(null), '')
  assert.ok(sanitizeUploadFilename('x'.repeat(400) + '.mp3').length <= 120)
})

test('a part key is derived from the token and the index, never from the client', () => {
  assert.equal(uploadPartKey(TOKEN, 0), `_upload-tmp/${TOKEN}-0.part`)
  assert.equal(uploadPartKey(TOKEN, 12), `_upload-tmp/${TOKEN}-12.part`)
})

test('contiguous slices of one upload are joined', () => {
  const parts = [uploadPartKey(TOKEN, 0), uploadPartKey(TOKEN, 1), uploadPartKey(TOKEN, 2)]
  const result = validatePartKeys(parts)
  assert.equal(result.error, undefined)
  assert.equal(result.token, TOKEN)
  assert.deepEqual(result.keys, parts)
})

test('slices are joined in INDEX order even when the keys arrive shuffled', () => {
  const parts = [uploadPartKey(TOKEN, 2), uploadPartKey(TOKEN, 0), uploadPartKey(TOKEN, 1)]
  const result = validatePartKeys(parts)
  assert.equal(result.error, undefined)
  // Getting this wrong would silently reorder the audio.
  assert.deepEqual(result.keys, [
    uploadPartKey(TOKEN, 0),
    uploadPartKey(TOKEN, 1),
    uploadPartKey(TOKEN, 2),
  ])
})

test('a missing slice is refused instead of joined', () => {
  const result = validatePartKeys([uploadPartKey(TOKEN, 0), uploadPartKey(TOKEN, 2)])
  assert.match(String(result.error), /slice 1 is missing/)
})

test('a duplicate slice is refused', () => {
  const result = validatePartKeys([uploadPartKey(TOKEN, 0), uploadPartKey(TOKEN, 0)])
  assert.match(String(result.error), /duplicate/)
})

test('slices from two different uploads cannot be mixed', () => {
  const other = 'ffffffffffffffffffffffffffffffff'
  const result = validatePartKeys([uploadPartKey(TOKEN, 0), uploadPartKey(other, 1)])
  assert.match(String(result.error), /one upload/)
})

test('a key the upload never created is refused', () => {
  for (const bad of [
    'images/some-cover.webp',
    '1234-song.mp3',
    '_upload-tmp/../escape-0.part',
    '_upload-tmp/ABC123-0.part', // upper case is not a token we issue
    '_upload-tmp/short-0.part',
    '_upload-tmp/abc123-0.part.bak',
    '',
    null,
  ]) {
    const result = validatePartKeys([bad])
    assert.equal(result.error, 'invalid slice key', `should refuse: ${String(bad)}`)
  }
})

test('the slice count is bounded', () => {
  const many = Array.from({ length: UPLOAD_MAX_PARTS + 1 }, (_, i) => uploadPartKey(TOKEN, i))
  assert.match(String(validatePartKeys(many).error), /at most/)
  assert.equal(validatePartKeys([]).error, 'parts is required')
  assert.equal(validatePartKeys(null).error, 'parts is required')
})

test('the limits are coherent with each other', () => {
  // A slice must fit in one request, or the sliced path is pointless.
  assert.ok(UPLOAD_PART_MAX_BYTES < VERCEL_UPLOAD_CAP_BYTES)
  // The memory bound must be smaller than the most slices could theoretically be.
  assert.ok(UPLOAD_MAX_TOTAL_BYTES < UPLOAD_MAX_PARTS * UPLOAD_PART_MAX_BYTES)
  // And it must still be far above any song.
  assert.ok(UPLOAD_MAX_TOTAL_BYTES > 60 * 1024 * 1024)
})

// ---------------------------------------------------------------------------
// Wiring guards. The rules above are only useful if the two files actually use
// them, and these are the two regressions a later edit is most likely to cause.
// ---------------------------------------------------------------------------
const appSource = fs.readFileSync(new URL('../app.js', import.meta.url), 'utf8')
const adminHtml = fs.readFileSync(new URL('../admin.html', import.meta.url), 'utf8')

test('the upload route accepts the ringtone SOURCE kind', () => {
  // This was the second defect behind the owner's report: even a SMALL .mp3 was
  // refused, because only kind 'ringtone' was allowed.
  assert.match(appSource, /req\.body\.kind === 'ringtone_source'/)
  assert.match(appSource, /isMp3Ringtone \? 'audio\/mpeg' : 'audio\/ogg'/)
  assert.match(appSource, /if \(isAudio \|\| isMp3Ringtone\) \{/)
})

test('the slice and join routes are admin-only and use the shared rules', () => {
  for (const route of ['/api/admin/upload-part', '/api/admin/upload-compose']) {
    const at = appSource.indexOf(`'${route}'`)
    assert.ok(at > 0, `${route} is missing`)
    assert.match(
      appSource.slice(at, at + 300),
      /requireAdmin/,
      `${route} must require an admin session`,
    )
  }
  assert.match(appSource, /validatePartKeys\(body\.parts\)/)
  assert.match(appSource, /uploadPartKey\(token, index\)/)
  assert.match(appSource, /audioUploadType\(finalName, body\.kind\)/)
})

test('the server injects the host upload cap into the panel', () => {
  assert.match(appSource, /data-upload-cap="\$\{HOST_UPLOAD_CAP_BYTES\}"/)
  assert.match(appSource, /const HOST_UPLOAD_CAP_BYTES = hostUploadCapBytes\(process\.env\)/)
})

test('the admin panel sends large audio through the sliced path', () => {
  assert.match(adminHtml, /async function uploadAudioFile/)
  assert.match(adminHtml, /async function uploadAudioInSlices/)
  assert.match(adminHtml, /function payloadCapBytes\(\)/)
  // The ringtone source is the upload that is a whole song.
  assert.match(adminHtml, /uploadAudioFile\(file, 'ringtone_source'/)
  assert.match(adminHtml, /uploadAudioFile\(file, 'ringtone'/)
  // The client slice size must stay under Vercel's cap or the retry cannot help.
  const slice = /const UPLOAD_SLICE_BYTES = ([\d.]+) \* 1024 \* 1024/.exec(adminHtml)
  assert.ok(slice, 'the slice size must be declared')
  assert.ok(Number(slice[1]) * 1024 * 1024 < VERCEL_UPLOAD_CAP_BYTES)
})

test('a 413 is recoverable rather than fatal for audio', () => {
  // The old code turned every 413 into a dead end. Audio can be re-sent in
  // slices, so the error is tagged and the uploader reacts to it.
  assert.match(adminHtml, /err\.code = 'PAYLOAD_TOO_LARGE'/)
  assert.match(adminHtml, /e\.code !== 'PAYLOAD_TOO_LARGE'/)
})

test('the owner\'s file survives slicing and joining byte for byte', async () => {
  // The end-to-end property that matters: what comes out of the join must be
  // the EXACT bytes that went in. A re-encode or a reordered slice would still
  // "work" and would still play - and would still be wrong - so this compares a
  // hash of a real 13.64 MB payload, not a toy one.
  const crypto = await import('node:crypto')
  const size = Math.round(13.64 * 1024 * 1024)
  const original = crypto.randomBytes(size)
  const sliceBytes = 3.5 * 1024 * 1024

  // What the browser produces.
  const total = sliceCountFor(size, sliceBytes)
  const sent = []
  for (let i = 0; i < total; i++) {
    const start = i * sliceBytes
    sent.push({
      key: uploadPartKey(TOKEN, i),
      bytes: original.subarray(start, Math.min(start + sliceBytes, size)),
    })
  }
  // Every slice must be small enough for the host that cannot take the whole file.
  for (const part of sent) {
    assert.ok(part.bytes.length < VERCEL_UPLOAD_CAP_BYTES, 'a slice exceeded the host cap')
  }

  // What the server validates, with the keys arriving in a deliberately odd order.
  const validated = validatePartKeys([...sent].reverse().map((part) => part.key))
  assert.equal(validated.error, undefined)

  // What the server joins: index order, from the stored slices.
  const stored = new Map(sent.map((part) => [part.key, part.bytes]))
  const joined = Buffer.concat(validated.keys.map((key) => stored.get(key)))

  assert.equal(joined.length, original.length)
  const digest = (buffer) => crypto.createHash('sha256').update(buffer).digest('hex')
  assert.equal(digest(joined), digest(original))
})


