// Limits and validation for LARGE audio uploads, kept in one module so the rules
// can be tested without booting Express, Supabase or R2.
//
// WHY THIS EXISTS
// The admin panel is served from Vercel, and Vercel Functions reject any request
// body over 4.5 MB at the platform edge, before Express (official:
// https://vercel.com/docs/functions/limitations -> "Request body size"). A
// full-length ringtone source is a whole song - the one the owner tried is
// 13.64 MB - so /api/admin/upload can never carry it, however multer is
// configured.
//
// Both textbook escapes are closed:
//   * R2 multipart requires every part except the last to be at least 5 MiB
//     (official: https://developers.cloudflare.com/r2/objects/upload-objects ->
//     "Part size limits"), which is larger than the cap we may send;
//   * a presigned browser -> R2 PUT needs a bucket CORS rule for this origin,
//     which cannot be read or set from this repository - a fix that depends on an
//     unverified external setting is not a fix.
//
// So the browser cuts the file into slices that each fit, every slice is stored
// as a temporary R2 object, and one small JSON request joins them BYTE FOR BYTE.
// The result is a single object key, exactly as before, and no re-encode.

export const UPLOAD_TMP_PREFIX = '_upload-tmp/'

/** One request must stay under every host's cap: 4 MiB of the 4.29 MiB Vercel allows. */
export const UPLOAD_PART_MAX_BYTES = 4 * 1024 * 1024

/** Bounded so a join cannot exhaust a function's memory or a host's patience. */
export const UPLOAD_MAX_PARTS = 40

/** Absolute ceiling on a joined object (memory bound), well over any song. */
export const UPLOAD_MAX_TOTAL_BYTES = 100 * 1024 * 1024

/** Vercel Functions reject bodies over 4.5 MB at the edge. */
export const VERCEL_UPLOAD_CAP_BYTES = 4_500_000

/** What multer is configured for on a host of our own (Render). */
export const SELF_HOSTED_UPLOAD_CAP_BYTES = 110 * 1024 * 1024

/**
 * The temporary key a slice is stored under.
 *
 * Lower-case hex tokens only: the key is later re-derived from the token and the
 * index when the parts are joined, so it must be unambiguous and path-free.
 */
export function uploadPartKey(token, index) {
  return `${UPLOAD_TMP_PREFIX}${token}-${index}.part`
}

/**
 * The largest request body THIS host will accept, in bytes.
 *
 * `ADMIN_UPLOAD_CAP_BYTES` wins so a future host needs no code change. Otherwise
 * a Vercel deployment (`VERCEL=1`, set by the platform at build AND runtime -
 * https://vercel.com/docs/environment-variables/system-environment-variables)
 * gets the platform's 4.5 MB, and anything else gets what multer allows.
 */
export function hostUploadCapBytes(env = process.env) {
  const configured = Number(env && env.ADMIN_UPLOAD_CAP_BYTES)
  if (Number.isFinite(configured) && configured > 0) return Math.floor(configured)
  if (env && env.VERCEL) return VERCEL_UPLOAD_CAP_BYTES
  return SELF_HOSTED_UPLOAD_CAP_BYTES
}

/**
 * Audio content type for a FINAL filename, or null when the pair is not allowed.
 *
 * Mirrors /api/admin/upload exactly: .opus is a track original (any kind), and
 * .mp3 is only a ringtone or a ringtone source - Android's RingtoneManager cannot
 * use .opus, and the app cuts custom ringtones by walking MPEG frames.
 */
export function audioUploadType(filename, kind) {
  const ext = String(filename || '').split('.').pop().toLowerCase()
  if (ext === 'opus') return 'audio/ogg'
  if (ext === 'mp3' && (kind === 'ringtone' || kind === 'ringtone_source')) {
    return 'audio/mpeg'
  }
  return null
}

/**
 * A safe object-key filename: no directory parts, no control characters, no R2
 * key separators, bounded length. Returns '' when nothing usable is left.
 */
export function sanitizeUploadFilename(name) {
  const base = String(name || '').split(/[\\/]/).pop().trim()
  if (!base) return ''
  return base
    .replace(/[\u0000-\u001f\u007f"<>|]/g, '')
    .trim()
    .slice(0, 120)
}

/**
 * Validates the slice keys a join was asked for.
 *
 * Every key must be one of OUR temporary keys, all from the SAME upload, and
 * numbered 0..n-1 with no gaps and no duplicates. A gap would silently corrupt the
 * audio, and a foreign key would let the join endpoint read bucket content it
 * never created, so both are refused rather than tolerated.
 *
 * Returns `{ error }` or `{ token, keys }` with the keys in slice order.
 */
export function validatePartKeys(parts, { maxParts = UPLOAD_MAX_PARTS } = {}) {
  if (!Array.isArray(parts) || parts.length === 0) return { error: 'parts is required' }
  if (parts.length > maxParts) return { error: `at most ${maxParts} slices` }

  const seen = new Map()
  let token = null
  for (const raw of parts) {
    const key = String(raw || '')
    const match = /^_upload-tmp\/([a-z0-9]{8,64})-(\d{1,3})\.part$/.exec(key)
    if (!match) return { error: 'invalid slice key' }
    const [, keyToken, indexText] = match
    const index = Number(indexText)
    if (token === null) token = keyToken
    if (keyToken !== token) return { error: 'all slices must belong to one upload' }
    if (seen.has(index)) return { error: 'duplicate slice' }
    seen.set(index, key)
  }
  for (let i = 0; i < parts.length; i++) {
    if (!seen.has(i)) return { error: `slice ${i} is missing` }
  }
  const keys = []
  for (let i = 0; i < parts.length; i++) keys.push(seen.get(i))
  return { token, keys }
}

/** How many slices a file of `size` bytes needs, given a slice size. */
export function sliceCountFor(size, sliceBytes) {
  const bytes = Number(size) || 0
  const slice = Number(sliceBytes) || 0
  if (bytes <= 0 || slice <= 0) return 0
  return Math.ceil(bytes / slice)
}
