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
