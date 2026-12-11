// Home hero banners for the website.
//
// WHY app_settings AND NOT A NEW TABLE: `app_settings` already exists, is public-
// read (the Android home screen needs the wallpaper without a session) and stores
// free text, so a list of banner images fits without a migration. That matters: a
// migration has to be pasted into the Supabase SQL editor by a human, and shipping
// UI that depends on one is how a deploy lands broken.
//
// THE STORED SHAPE (value is the JSON below, as a string):
//   { "version": 1, "banners": [ { id, url, path, alt, added_at } ] }
//
// SAFETY
//   * Reading is tolerant: an absent row, a legacy value, invalid JSON or a
//     non-object all answer "no banners" instead of throwing, so a corrupted
//     setting can never take the home page down.
//   * Writing is additive and bounded: at most MAX_BANNERS entries, each URL must
//     be https and from one of this project's storage hosts, so an admin session
//     cannot be used to publish a third-party image (or javascript: URL) through
//     the site.
//   * The endpoints are admin-only (the caller passes requireAdmin) and the
//     database row is written with the service role, never the browser.

export const HOME_BANNERS_KEY = 'home_banners'
export const MAX_BANNERS = 8

/** Hosts an uploaded banner may live on: Cloudflare R2 and Supabase Storage. */
const ALLOWED_URL_PATTERNS = [
  /^https:\/\/[a-z0-9.-]*r2\.dev\//i,
  /^https:\/\/[a-z0-9.-]*\.r2\.cloudflarestorage\.com\//i,
  /^https:\/\/[a-z0-9.-]+\.supabase\.co\/storage\/v1\/object\/public\//i,
]

/**
 * The hostname this deployment serves images from, when R2 uses a custom domain
 * (`R2_BASE_URL`, e.g. https://music.soulfulbhakti.com) rather than the default
 * r2.dev host. Read from the environment so the allowlist follows the deployment
 * instead of hard-coding a domain that could differ between environments.
 */
export const configuredStorageHost = () => {
  const base = process.env.R2_BASE_URL || ''
  if (!base) return ''
  try {
    return new URL(base).hostname.toLowerCase()
  } catch {
    return ''
  }
}

/** True when `value` is an https URL on one of this project's storage hosts. */
export const isAllowedBannerUrl = (value) => {
  const url = String(value || '').trim()
  if (!url) return false
  if (!url.startsWith('https://')) return false
  if (ALLOWED_URL_PATTERNS.some((pattern) => pattern.test(url))) return true
  const configured = configuredStorageHost()
  if (!configured) return false
  try {
    return new URL(url).hostname.toLowerCase() === configured
  } catch {
    return false
  }
}

/** Parse the stored setting into an array of banners. Never throws. */
export const parseHomeBanners = (raw) => {
  if (!raw) return []
  let parsed = raw
  if (typeof raw === 'string') {
    try {
      parsed = JSON.parse(raw)
    } catch {
      return []
    }
  }
  if (!parsed || typeof parsed !== 'object') return []
  const list = Array.isArray(parsed.banners) ? parsed.banners : []
  return list
    .filter((banner) => banner && isAllowedBannerUrl(banner.url))
    .slice(0, MAX_BANNERS)
    .map((banner) => ({
      id: String(banner.id || '').slice(0, 64),
      url: String(banner.url),
      path: typeof banner.path === 'string' ? banner.path.slice(0, 400) : '',
      alt: typeof banner.alt === 'string' ? banner.alt.slice(0, 200) : '',
      added_at: typeof banner.added_at === 'string' ? banner.added_at : '',
    }))
}

/** The value to store for a list of banners. */
export const serialiseHomeBanners = (banners) =>
  JSON.stringify({ version: 1, banners: banners.slice(0, MAX_BANNERS) })

export function registerHomeBannerRoutes(app, { supabase, requireAdmin }) {
  const readRaw = async () => {
    const { data, error } = await supabase
      .from('app_settings')
      .select('value')
      .eq('key', HOME_BANNERS_KEY)
      .maybeSingle()
    if (error) throw new Error(error.message)
    return data ? data.value : null
  }

  const write = async (banners) => {
    const { error } = await supabase
      .from('app_settings')
      .upsert(
        { key: HOME_BANNERS_KEY, value: serialiseHomeBanners(banners), updated_at: new Date().toISOString() },
        { onConflict: 'key' },
      )
    if (error) throw new Error(error.message)
  }

  // The admin panel's list.
  app.get('/api/admin/home-banners', requireAdmin, async (req, res, next) => {
    try {
      const banners = parseHomeBanners(await readRaw())
      res.set('Cache-Control', 'no-store')
      res.json({ banners, limit: MAX_BANNERS })
    } catch (err) {
      next(err)
    }
  })

  // Add one banner. The image itself is uploaded first through the existing
  // /api/admin/upload (kind=home_banner); this records the URL it returned.
  app.post('/api/admin/home-banners', requireAdmin, async (req, res, next) => {
    try {
      const body = req.body || {}
      const url = String(body.url || '').trim()
      if (!isAllowedBannerUrl(url)) {
        return res.status(400).json({ error: 'That is not an uploaded image URL (https, R2 or Supabase Storage).' })
      }
      const current = parseHomeBanners(await readRaw())
      if (current.some((banner) => banner.url === url)) {
        return res.status(409).json({ error: 'That image is already in the banner rotation.' })
      }
      if (current.length >= MAX_BANNERS) {
        return res.status(409).json({ error: `The rotation is full (${MAX_BANNERS} banners). Remove one first.` })
      }
      const next = [
        ...current,
        {
          id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
          url,
          path: typeof body.path === 'string' ? body.path.slice(0, 400) : '',
          alt: typeof body.alt === 'string' ? body.alt.slice(0, 200) : '',
          added_at: new Date().toISOString(),
        },
      ]
      await write(next)
      res.set('Cache-Control', 'no-store')
      res.status(201).json({ banners: next, limit: MAX_BANNERS })
    } catch (err) {
      // TEMPORARY diagnostic: surface the message so a write failure can be
      // identified from the API instead of guessed at. Reverted in the next commit.
      console.error('[home-banners] add failed:', err.message)
      res.status(500).json({ error: 'home-banners add failed: ' + err.message })
    }
  })

  // Remove one banner by id.
  app.delete('/api/admin/home-banners/:id', requireAdmin, async (req, res, next) => {
    try {
      const id = String(req.params.id || '').trim()
      const current = parseHomeBanners(await readRaw())
      const next = current.filter((banner) => banner.id !== id)
      if (next.length === current.length) return res.status(404).json({ error: 'No banner with that id' })
      await write(next)
      res.set('Cache-Control', 'no-store')
      res.json({ banners: next, limit: MAX_BANNERS })
    } catch (err) {
      next(err)
    }
  })
}
