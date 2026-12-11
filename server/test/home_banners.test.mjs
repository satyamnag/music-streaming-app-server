// Tests for the home-banner setting (server/home_banners.mjs).
//
// The parse side is the safety-critical half: the home page reads whatever is in
// app_settings, so a corrupt or hand-edited value must degrade to "no banners"
// rather than throw, and an image URL from a third-party host must never be
// published through the site. These pin that without a database.
//
// Run: node --test server/test/home_banners.test.mjs
import assert from 'node:assert/strict'
import test from 'node:test'

import {
  HOME_BANNERS_KEY,
  MAX_BANNERS,
  isAllowedBannerUrl,
  parseHomeBanners,
  serialiseHomeBanners,
} from '../home_banners.mjs'

const R2 = 'https://pub-abc123.r2.dev/images/1700000000000-banner.webp'
const SUPABASE = 'https://zxvdbaujbjkkaifkbfqg.supabase.co/storage/v1/object/public/thumbnails/images/x.webp'

test('the setting key is stable', () => {
  // Changing this silently would orphan the uploaded banners.
  assert.equal(HOME_BANNERS_KEY, 'home_banners')
  assert.ok(MAX_BANNERS >= 1 && MAX_BANNERS <= 20)
})

test('only https URLs on this project storage hosts are accepted', () => {
  assert.equal(isAllowedBannerUrl(R2), true)
  assert.equal(isAllowedBannerUrl(SUPABASE), true)
  // Everything a crafted admin request might try.
  assert.equal(isAllowedBannerUrl('http://pub-abc123.r2.dev/x.webp'), false, 'http is rejected')
  assert.equal(isAllowedBannerUrl('https://evil.example.com/x.webp'), false)
  assert.equal(isAllowedBannerUrl('javascript:alert(1)'), false)
  assert.equal(isAllowedBannerUrl('https://pub-abc123.r2.dev.evil.com/x.webp'), false)
  assert.equal(isAllowedBannerUrl(''), false)
  assert.equal(isAllowedBannerUrl(null), false)
  assert.equal(isAllowedBannerUrl(undefined), false)
})

test('an absent or unreadable setting means no banners, never a throw', () => {
  for (const raw of [null, undefined, '', 'not json', '{}', '[]', '{"banners":null}', '{"banners":{}}', 42]) {
    assert.deepEqual(parseHomeBanners(raw), [], String(raw))
  }
})

test('a stored list round-trips through serialise and parse', () => {
  const banners = [
    { id: 'a1', url: R2, path: 'images/1700000000000-banner.webp', alt: 'Temple at sunrise', added_at: '2026-12-11T10:00:00.000Z' },
    { id: 'b2', url: SUPABASE, path: '', alt: '', added_at: '2026-12-11T10:05:00.000Z' },
  ]
  const parsed = parseHomeBanners(serialiseHomeBanners(banners))
  assert.deepEqual(parsed, banners)
})

test('entries with a disallowed URL are dropped, not served', () => {
  const stored = JSON.stringify({
    version: 1,
    banners: [
      { id: 'ok', url: R2, path: '', alt: '', added_at: '' },
      { id: 'bad', url: 'https://evil.example.com/x.webp', path: '', alt: '', added_at: '' },
      { id: 'javascript', url: 'javascript:alert(1)', path: '', alt: '', added_at: '' },
    ],
  })
  const parsed = parseHomeBanners(stored)
  assert.equal(parsed.length, 1)
  assert.equal(parsed[0].id, 'ok')
})

test('the list is capped and fields are trimmed', () => {
  const many = Array.from({ length: MAX_BANNERS + 5 }, (_, index) => ({
    id: 'id' + index,
    url: R2 + '?v=' + index,
    path: 'p'.repeat(500),
    alt: 'a'.repeat(500),
    added_at: '',
  }))
  const parsed = parseHomeBanners(JSON.stringify({ banners: many }))
  assert.equal(parsed.length, MAX_BANNERS)
  assert.ok(parsed[0].path.length <= 400)
  assert.ok(parsed[0].alt.length <= 200)
})

test('extra stored fields are not passed through', () => {
  const parsed = parseHomeBanners(JSON.stringify({ banners: [{ id: 'x', url: R2, evil: '<script>' }] }))
  assert.equal(parsed.length, 1)
  assert.equal('evil' in parsed[0], false)
})
