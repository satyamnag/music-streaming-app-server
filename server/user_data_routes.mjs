/**
 * Customer listening data: the consented sync API.
 *
 * WHAT THIS IS
 *   The server half of "store what the app used to keep only on the device":
 *   likes, per-track play events, playlists, preferences, and the aggregates the
 *   My Bhakti screen and the per-track counter need.
 *
 * THE ONE RULE THAT MATTERS
 *   Nothing is written unless the listener has consented. Every route here goes
 *   through [registerUserDataRoutes]'s gate, which reads `user_consent` on the
 *   server - not a header the client can assert - and answers 403 when the answer
 *   is no. Withdrawing consent deletes what was stored, inside the same RPC.
 *
 * IDENTITY
 *   `req.clerkUserId` comes from requireClerkUser; there is no way for a caller to
 *   act on another user's data because the id is never read from the body.
 *
 * SHAPE
 *   Track ids only. Titles and covers stay in the catalogue, so there is no
 *   second copy of content to drift, and no PII beyond the Clerk id the account
 *   already has.
 */

/** Rejects with 403 unless the stored consent says yes. */
async function requireConsent(supabase, userId, res) {
  const { data, error } = await supabase.rpc('user_consent_get', { p_user_id: userId })
  if (error) {
    console.error('[me] consent read failed:', error.message)
    res.status(503).json({ error: 'consent unavailable' })
    return false
  }
  if (data !== true) {
    res.status(403).json({ error: 'consent required' })
    return false
  }
  return true
}

/**
 * True when PostgREST says `user_content_preferences` does not exist, i.e.
 * migration 062 has not been run yet. Answered with a named 503 instead of a raw
 * database error, matching the codebase's convention for unrun migrations.
 *
 * PostgREST reports a missing table as `PGRST205` /
 * "Could not find the table 'public.…' in the schema cache", not as the raw
 * Postgres `42P01`, so every shape is matched.
 */
function isMissingContentLanguageTable(error) {
  const message = String((error && error.message) || '')
  return (
    (error && error.code === '42P01') ||
    (error && error.code === 'PGRST205') ||
    message.includes('schema cache') ||
    message.includes('user_content_preferences') ||
    message.includes('does not exist')
  )
}

const CONTENT_LANGUAGE_MIGRATION_HINT =
  'Content language is not available yet: run server/migrations/062_user_content_preferences.sql in Supabase once.'

/** Bounded list of ids from an untrusted body. */
function trackIds(value, limit = 500) {
  if (!Array.isArray(value)) return []
  const seen = new Set()
  for (const raw of value) {
    const id = String(raw ?? '').trim()
    if (id) seen.add(id)
    if (seen.size >= limit) break
  }
  return [...seen]
}

/**
 * Normalizes a content-language value: `null` for "All languages", the trimmed
 * name otherwise, or **undefined** when the value is unacceptable.
 *
 * `undefined` (rather than null) is what lets the PUT route tell "clear the
 * preference" apart from "the client sent rubbish" - the first is valid, the
 * second is a 400. Mirrors `normalizeContentLanguage` in the app
 * (`lib/services/content_language/content_language_sync.dart`).
 */
function cleanContentLanguage(value) {
  if (value === null || value === undefined) return null
  if (typeof value !== 'string') return undefined
  const trimmed = value.trim()
  if (!trimmed) return null
  if (trimmed.length > 40) return undefined
  // A language name has no control characters; anything that does would only
  // become an unreadable option in the picker.
  for (let i = 0; i < trimmed.length; i += 1) {
    const code = trimmed.charCodeAt(i)
    if (code < 0x20 || code === 0x7f) return undefined
  }
  return trimmed
}

export function registerUserDataRoutes(app, { supabase, requireClerkUser }) {
  // ----- consent: the only endpoint that works before consent -----
  app.post('/api/me/consent', requireClerkUser, async (req, res, next) => {
    try {
      const granted = req.body?.analytics === true
      const { data, error } = await supabase.rpc('user_consent_set', {
        p_user_id: req.clerkUserId,
        p_analytics: granted,
      })
      if (error) return res.status(500).json({ error: error.message })
      res.set('Cache-Control', 'no-store')
      res.json({ analytics: data === true })
    } catch (err) { next(err) }
  })

  app.get('/api/me/consent', requireClerkUser, async (req, res, next) => {
    try {
      const { data, error } = await supabase.rpc('user_consent_get', {
        p_user_id: req.clerkUserId,
      })
      if (error) return res.status(500).json({ error: error.message })
      res.set('Cache-Control', 'no-store')
      res.json({ analytics: data === true })
    } catch (err) { next(err) }
  })

  // ----- plays -----
  // The body may carry one event or a drained queue; both are the same shape.
  app.post('/api/me/plays', requireClerkUser, async (req, res, next) => {
    try {
      if (!(await requireConsent(supabase, req.clerkUserId, res))) return
      const events = Array.isArray(req.body?.events) ? req.body.events.slice(0, 200) : []
      let stored = 0
      for (const event of events) {
        const trackId = String(event?.trackId ?? '').trim()
        if (!trackId) continue
        const { data, error } = await supabase.rpc('user_record_play', {
          p_user_id: req.clerkUserId,
          p_play_id: String(event?.playId ?? ''),
          p_track_id: trackId,
          p_played_at: event?.playedAt ? String(event.playedAt) : null,
          p_seconds: Number(event?.seconds) || 0,
          p_completed: event?.completed === true,
        })
        if (error) {
          console.warn('[me] play not stored:', error.message)
          continue
        }
        if (data === true) stored++
      }
      res.set('Cache-Control', 'no-store')
      res.json({ stored })
    } catch (err) { next(err) }
  })

  // ----- likes -----
  app.post('/api/me/likes', requireClerkUser, async (req, res, next) => {
    try {
      if (!(await requireConsent(supabase, req.clerkUserId, res))) return
      const trackId = String(req.body?.trackId ?? '').trim()
      if (!trackId) return res.status(400).json({ error: 'trackId required' })
      const { error } = await supabase.rpc('user_set_like', {
        p_user_id: req.clerkUserId,
        p_track_id: trackId,
        p_liked: req.body?.liked === true,
      })
      if (error) return res.status(500).json({ error: error.message })
      res.set('Cache-Control', 'no-store')
      res.json({ ok: true })
    } catch (err) { next(err) }
  })

  // ----- likes: back-fill in one round trip -----
  //
  // Same consent gate as the single-like route above, deliberately: nothing here is
  // ever written for a listener who has not enabled analytics.
  //
  // WHY IT EXISTS. An app-side like is written locally first and mirrored to the
  // account only when consent is ON. So a listener who liked songs while consent was
  // off had those likes on their device but not on their account, and enabling
  // analytics later left them behind. Uploading them one POST at a time would be a
  // round trip per like; this accepts the whole set and loops the same idempotent
  // `user_set_like` RPC here, so one request catches a device up.
  //
  // Only the ADMIN-style "like" direction is supported: this route never unlikes,
  // because a back-fill must not be able to delete anything on the account.
  app.post('/api/me/likes/bulk', requireClerkUser, async (req, res, next) => {
    try {
      if (!(await requireConsent(supabase, req.clerkUserId, res))) return
      const raw = Array.isArray(req.body?.trackIds) ? req.body.trackIds : []
      const ids = []
      const seen = new Set()
      for (const value of raw.slice(0, 2000)) {
        const id = String(value ?? '').trim()
        if (!id || seen.has(id)) continue
        seen.add(id)
        ids.push(id)
      }
      if (!ids.length) {
        res.set('Cache-Control', 'no-store')
        return res.json({ stored: 0, failed: 0 })
      }

      let stored = 0
      let failed = 0
      for (const trackId of ids) {
        const { error } = await supabase.rpc('user_set_like', {
          p_user_id: req.clerkUserId,
          p_track_id: trackId,
          p_liked: true,
        })
        if (error) {
          // A track that no longer exists must not abort the whole back-fill.
          failed++
          continue
        }
        stored++
      }
      res.set('Cache-Control', 'no-store')
      res.json({ stored, failed })
    } catch (err) { next(err) }
  })

  // ----- recently played (READ) -----
  //
  // The write side already existed (`POST /api/me/plays` -> `user_record_play`,
  // which stores rows in `track_plays`). There was no READ, so the Android app's
  // Recently Played shelf could only ever show the history held in that device's
  // local database - a fresh install showed nothing at all, while the web app
  // showed the account's real history because it reads the table directly.
  //
  // Returns the account's DISTINCT tracks, most recently played first, which is
  // exactly the ordering the owner asked for (round-5 items 11 and 12).
  //
  // Not behind requireConsent, deliberately: consent gates COLLECTION. If the
  // listener declined analytics nothing was ever stored, so this simply returns an
  // empty list; refusing to read back data the account already owns would make
  // their own Recently Played vanish the moment they reconsidered the toggle.
  app.get('/api/me/recent-plays', requireClerkUser, async (req, res, next) => {
    try {
      const limit = Math.min(Math.max(Number(req.query.limit) || 20, 1), 50)
      // Over-fetch a little: several plays of one track collapse below, and the
      // response must still be able to fill `limit` distinct tracks.
      const fetchLimit = Math.min(limit * 5, 500)
      const { data, error } = await supabase
        .from('track_plays')
        .select('track_id, played_at')
        .eq('user_id', req.clerkUserId)
        .order('played_at', { ascending: false })
        .limit(fetchLimit)
      if (error) return res.status(500).json({ error: error.message })

      const seen = new Set()
      const plays = []
      for (const row of Array.isArray(data) ? data : []) {
        const trackId = String(row.track_id ?? '').trim()
        if (!trackId || seen.has(trackId)) continue
        seen.add(trackId)
        plays.push({ trackId, playedAt: row.played_at ?? null })
        if (plays.length >= limit) break
      }

      res.set('Cache-Control', 'no-store')
      res.json({
        trackIds: plays.map((p) => p.trackId),
        plays,
      })
    } catch (err) { next(err) }
  })

  app.get('/api/me/likes', requireClerkUser, async (req, res, next) => {
    try {
      if (!(await requireConsent(supabase, req.clerkUserId, res))) return
      const { data, error } = await supabase
        .from('user_likes')
        .select('track_id, liked_at')
        .eq('user_id', req.clerkUserId)
        .order('liked_at', { ascending: false })
        .limit(2000)
      if (error) return res.status(500).json({ error: error.message })
      res.set('Cache-Control', 'no-store')
      res.json({ likes: (data || []).map((row) => row.track_id) })
    } catch (err) { next(err) }
  })

  // ----- playlists: full replace, so the app never merges by hand -----
  app.put('/api/me/playlists', requireClerkUser, async (req, res, next) => {
    try {
      if (!(await requireConsent(supabase, req.clerkUserId, res))) return
      const playlists = Array.isArray(req.body?.playlists) ? req.body.playlists.slice(0, 100) : []
      const payload = playlists.map((pl) => ({
        name: String(pl?.name ?? 'Playlist').slice(0, 200),
        trackIds: trackIds(pl?.trackIds, 1000),
      }))
      const { error } = await supabase.rpc('user_replace_playlists', {
        p_user_id: req.clerkUserId,
        p_playlists: payload,
      })
      if (error) return res.status(500).json({ error: error.message })
      res.set('Cache-Control', 'no-store')
      res.json({ ok: true, playlists: payload.length })
    } catch (err) { next(err) }
  })

  app.get('/api/me/playlists', requireClerkUser, async (req, res, next) => {
    try {
      if (!(await requireConsent(supabase, req.clerkUserId, res))) return
      const { data, error } = await supabase
        .from('user_playlists')
        .select('id, name, user_playlist_tracks(track_id, position)')
        .eq('user_id', req.clerkUserId)
        .order('name')
      if (error) return res.status(500).json({ error: error.message })
      const playlists = (data || []).map((row) => ({
        name: row.name,
        trackIds: (row.user_playlist_tracks || [])
          .slice()
          .sort((a, b) => (a.position ?? 0) - (b.position ?? 0))
          .map((t) => t.track_id),
      }))
      res.set('Cache-Control', 'no-store')
      res.json({ playlists })
    } catch (err) { next(err) }
  })

  // ----- preferences / queue state -----
  app.put('/api/me/preferences', requireClerkUser, async (req, res, next) => {
    try {
      if (!(await requireConsent(supabase, req.clerkUserId, res))) return
      const data = req.body?.data
      if (data == null || typeof data !== 'object') {
        return res.status(400).json({ error: 'data object required' })
      }
      const { error } = await supabase.from('user_preferences').upsert(
        { user_id: req.clerkUserId, data, updated_at: new Date().toISOString() },
        { onConflict: 'user_id' },
      )
      if (error) return res.status(500).json({ error: error.message })
      res.set('Cache-Control', 'no-store')
      res.json({ ok: true })
    } catch (err) { next(err) }
  })

  app.get('/api/me/preferences', requireClerkUser, async (req, res, next) => {
    try {
      if (!(await requireConsent(supabase, req.clerkUserId, res))) return
      const { data, error } = await supabase
        .from('user_preferences')
        .select('data')
        .eq('user_id', req.clerkUserId)
        .maybeSingle()
      if (error) return res.status(500).json({ error: error.message })
      res.set('Cache-Control', 'no-store')
      res.json({ data: data?.data ?? {} })
    } catch (err) { next(err) }
  })

  // ----- content language: an account preference, NOT analytics data -----
  //
  // Deliberately NOT behind requireConsent. The listener's analytics consent
  // governs listening data (plays, likes, playlists, the preferences blob); which
  // catalogue language they want to see is app functionality, the same kind of
  // fact as their display name, so a listener who declined analytics must still
  // keep their chosen language on their account.
  //
  // Stored in the dedicated `user_content_preferences` table (migration 062),
  // keyed by the CLERK user id, so it cannot be wiped by a consent withdrawal or
  // by another client replacing the preferences blob.
  //
  // Why not `user_profiles` (which migration 061 extended): that table's `id` is
  // a UUID, and Clerk ids look like `user_3HyLFq...`, so an upsert there fails
  // with `invalid input syntax for type uuid` for every real account.
  app.get('/api/me/content-language', requireClerkUser, async (req, res, next) => {
    try {
      const { data, error } = await supabase
        .from('user_content_preferences')
        .select('content_language')
        .eq('user_id', req.clerkUserId)
        .maybeSingle()
      if (error) {
        if (isMissingContentLanguageTable(error)) {
          return res.status(503).json({ error: CONTENT_LANGUAGE_MIGRATION_HINT })
        }
        return res.status(500).json({ error: error.message })
      }
      res.set('Cache-Control', 'no-store')
      res.json({ contentLanguage: cleanContentLanguage(data?.content_language) })
    } catch (err) { next(err) }
  })

  app.put('/api/me/content-language', requireClerkUser, async (req, res, next) => {
    try {
      const value = cleanContentLanguage(req.body?.contentLanguage)
      // A value the server refuses (too long, control characters) is a client
      // bug, not a reason to silently store something else.
      if (value === undefined) {
        return res.status(400).json({ error: 'invalid contentLanguage' })
      }
      const { error } = await supabase.from('user_content_preferences').upsert(
        {
          user_id: req.clerkUserId,
          content_language: value,
          updated_at: new Date().toISOString(),
        },
        { onConflict: 'user_id' },
      )
      if (error) {
        if (isMissingContentLanguageTable(error)) {
          return res.status(503).json({ error: CONTENT_LANGUAGE_MIGRATION_HINT })
        }
        return res.status(500).json({ error: error.message })
      }
      res.set('Cache-Control', 'no-store')
      res.json({ contentLanguage: value })
    } catch (err) { next(err) }
  })

  // ----- per-track play counts (the number shown on a track) -----
  // Public aggregate, but still behind auth so it cannot be scraped anonymously.
  app.post('/api/me/play-counts', requireClerkUser, async (req, res, next) => {
    try {
      const ids = trackIds(req.body?.trackIds, 300)
      if (!ids.length) return res.json({ counts: {} })
      const { data, error } = await supabase.rpc('track_play_totals', { p_track_ids: ids })
      if (error) return res.status(500).json({ error: error.message })
      const counts = {}
      for (const row of data || []) counts[row.track_id] = Number(row.plays) || 0
      res.set('Cache-Control', 'no-store')
      res.json({ counts })
    } catch (err) { next(err) }
  })

  // ----- My Bhakti aggregates -----
  // ----- My Bhakti: the account's OWN detail, not just totals -----
  //
  // The My Bhakti screen ("My Bhakti Journey") is built from playback history. That
  // history is already recorded per user (`track_plays`, written by `user_record_play`
  // with consent), but the screen reads the DEVICE's local history, so a second
  // device or a reinstall showed an empty journey while the account held the plays.
  //
  // This returns the per-day and per-track detail the screen needs, aggregated from
  // the account's own rows. Consent-gated like every other reading of that data: with
  // analytics off nothing was ever stored, so there is nothing to return.
  //
  // Reads rows with a bounded window (last 180 days, at most 20000 rows) rather than
  // aggregating in SQL, so it needs NO migration and cannot be slow for a heavy
  // listener. All aggregation happens here, which keeps the app's parsing trivial.
  app.get('/api/me/stats/detail', requireClerkUser, async (req, res, next) => {
    try {
      if (!(await requireConsent(supabase, req.clerkUserId, res))) return
      const since = new Date(Date.now() - 180 * 24 * 60 * 60 * 1000).toISOString()
      const { data, error } = await supabase
        .from('track_plays')
        .select('track_id, played_at, seconds')
        .eq('user_id', req.clerkUserId)
        .gte('played_at', since)
        .order('played_at', { ascending: false })
        .limit(20000)
      if (error) return res.status(500).json({ error: error.message })

      const daily = new Map() // 'YYYY-MM-DD' -> {plays, seconds}
      const perTrack = new Map() // trackId -> {plays, seconds}
      const days = new Set()
      let totalPlays = 0
      let totalSeconds = 0

      for (const row of Array.isArray(data) ? data : []) {
        const trackId = String(row.track_id ?? '').trim()
        if (!trackId) continue
        const seconds = Number(row.seconds) || 0
        const playedAt = row.played_at ? new Date(row.played_at) : null
        totalPlays++
        totalSeconds += seconds

        if (playedAt && !Number.isNaN(playedAt.getTime())) {
          const day = playedAt.toISOString().slice(0, 10)
          days.add(day)
          const d = daily.get(day) || { plays: 0, seconds: 0 }
          d.plays++
          d.seconds += seconds
          daily.set(day, d)
        }

        const t = perTrack.get(trackId) || { plays: 0, seconds: 0 }
        t.plays++
        t.seconds += seconds
        perTrack.set(trackId, t)
      }

      const dailyRows = [...daily.entries()]
        .map(([date, v]) => ({ date, plays: v.plays, seconds: Math.round(v.seconds) }))
        .sort((a, b) => a.date.localeCompare(b.date))

      const topTracks = [...perTrack.entries()]
        .map(([trackId, v]) => ({
          trackId,
          plays: v.plays,
          seconds: Math.round(v.seconds),
        }))
        .sort((a, b) => b.plays - a.plays || a.trackId.localeCompare(b.trackId))
        .slice(0, 50)

      res.set('Cache-Control', 'no-store')
      res.json({
        totalPlays,
        totalSeconds: Math.round(totalSeconds),
        distinctTracks: perTrack.size,
        activeDays: days.size,
        daily: dailyRows,
        topTracks,
      })
    } catch (err) { next(err) }
  })

  // ----- optional contact phone (READ + WRITE) -----
//
// NOT analytics-consent gated on purpose: the number is typed by the listener into
// their own Profile and is contact data, not listening data. Every other route in
// this file protects analytics; this one protects a phone number, which the listener
// chose to give us for their account.
app.get('/api/me/phone', requireClerkUser, async (req, res, next) => {
  try {
    const { data, error } = await supabase
      .from('user_phone')
      .select('country_code, phone')
      .eq('user_id', req.clerkUserId)
      .maybeSingle()
    if (error) return res.status(500).json({ error: error.message })
    res.set('Cache-Control', 'no-store')
    res.json({
      countryCode: data?.country_code || '+91',
      phone: data?.phone || '',
    })
  } catch (err) { next(err) }
})

app.put('/api/me/phone', requireClerkUser, async (req, res, next) => {
  try {
    const rawCode = typeof req.body?.countryCode === 'string' ? req.body.countryCode.trim() : '+91'
    const countryCode = /^\+\d{1,4}$/.test(rawCode) ? rawCode : '+91'
    // digits only, International Telecommunication Union maximum of 15
    const digits = String(req.body?.phone ?? '').replace(/\D/g, '').slice(0, 15)
    if (digits.length === 0) {
      // the field is OPTIONAL: clearing it removes the row
      const { error } = await supabase.from('user_phone').delete().eq('user_id', req.clerkUserId)
      if (error) return res.status(500).json({ error: error.message })
      return res.json({ countryCode: '+91', phone: '' })
    }
    const { error } = await supabase.from('user_phone').upsert(
      {
        user_id: req.clerkUserId,
        country_code: countryCode,
        phone: digits,
        updated_at: new Date().toISOString(),
      },
      { onConflict: 'user_id' },
    )
    if (error) return res.status(500).json({ error: error.message })
    res.json({ countryCode, phone: digits })
  } catch (err) { next(err) }
})
app.get('/api/me/stats', requireClerkUser, async (req, res, next) => {
    try {
      if (!(await requireConsent(supabase, req.clerkUserId, res))) return
      const { data, error } = await supabase.rpc('user_listening_stats', {
        p_user_id: req.clerkUserId,
      })
      if (error) return res.status(500).json({ error: error.message })
      const row = Array.isArray(data) ? data[0] : data
      res.set('Cache-Control', 'no-store')
      res.json({
        totalPlays: Number(row?.total_plays) || 0,
        totalSeconds: Number(row?.total_seconds) || 0,
        distinctTracks: Number(row?.distinct_tracks) || 0,
        activeDays: Number(row?.active_days) || 0,
        currentStreak: Number(row?.current_streak) || 0,
        lastPlayedAt: row?.last_played_at ?? null,
      })
    } catch (err) { next(err) }
  })
}
