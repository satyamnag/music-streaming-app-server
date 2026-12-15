// Tests for the country pricing table (server/country_pricing.mjs), the server's
// twin of the web app's libs/pricing.ts. Both are generated from the same
// workbook, so this pins the anchors the API relies on.
import assert from 'node:assert/strict'
import test from 'node:test'

import {
  BASE_COUNTRY,
  COUNTRY_PRICING,
  DEFAULT_VISITOR_COUNTRY,
  normaliseCountryCode,
  planSlugForPrice,
  priceForCountry,
} from '../country_pricing.mjs'
import { planSlugForPlanId, totalCountForPlan } from '../razorpay.mjs'

test('the table has every workbook country and the anchors', () => {
  assert.equal(Object.keys(COUNTRY_PRICING).length, 102)
  assert.equal(BASE_COUNTRY, 'US')
  assert.equal(DEFAULT_VISITOR_COUNTRY, 'IN')
})

test('India is INR 120 = 12000 paise, on the long-standing yearly plan', () => {
  const entry = priceForCountry('IN')
  assert.equal(entry.currency, 'INR')
  assert.equal(entry.units, 120)
  assert.equal(entry.subunits, 12000)
  assert.equal(entry.decimals, 0)
  // 'yearly' maps to RAZORPAY_PLAN_YEARLY, the existing Rs 120 plan: no new plan.
  assert.equal(planSlugForPrice(entry), 'yearly')
})

test('the US keeps the established yearly_usd slug at USD 10.00 = 1000 cents', () => {
  const entry = priceForCountry('US')
  assert.equal(entry.currency, 'USD')
  assert.equal(entry.subunits, 1000)
  assert.equal(planSlugForPrice(entry), 'yearly_usd')
})

test('another country gets its own plan slug', () => {
  const entry = priceForCountry('GB')
  assert.equal(entry.currency, 'GBP')
  assert.equal(entry.subunits, 933)
  assert.equal(planSlugForPrice(entry), 'yearly_gbp_933')
})

test('a USD-priced country other than the US gets its own USD slug', () => {
  // Bahrain is billed in USD with 10% tax: USD 11.00 = 1100 cents.
  const entry = priceForCountry('BH')
  assert.equal(entry.currency, 'USD')
  assert.equal(entry.subunits, 1100)
  assert.equal(planSlugForPrice(entry), 'yearly_usd_1100')
})

test('an unknown country falls back to the base USD entry', () => {
  assert.equal(priceForCountry('ZZ').currency, 'USD')
  assert.equal(priceForCountry('ZZ').subunits, 1000)
  assert.equal(priceForCountry(null).subunits, 1000)
  assert.equal(priceForCountry('').subunits, 1000)
})

test('country codes are normalised; junk is rejected', () => {
  assert.equal(normaliseCountryCode(' us '), 'US')
  assert.equal(normaliseCountryCode('USA'), null)
  assert.equal(normaliseCountryCode(null), null)
})

test('every entry is a sane price in a supported three-letter currency', () => {
  for (const [code, entry] of Object.entries(COUNTRY_PRICING)) {
    assert.match(code, /^[A-Z]{2}$/, code)
    assert.match(entry.currency, /^[A-Z]{3}$/, code)
    assert.ok(entry.units > 0, code)
    assert.ok(Number.isInteger(entry.subunits) && entry.subunits > 0, code)
    assert.ok(entry.decimals >= 0 && entry.decimals <= 3, code)
  }
})

test('yearly slugs take the 10-cycle cap and reverse-resolve, including dynamic ones', () => {
  assert.equal(totalCountForPlan('yearly'), 10)
  assert.equal(totalCountForPlan('yearly_usd'), 10)
  assert.equal(totalCountForPlan('yearly_gbp_933'), 10)
  assert.equal(totalCountForPlan('monthly'), 120)
  const plans = { monthly: 'plan_m', yearly: 'plan_y', yearly_usd: 'plan_usd', yearly_gbp_933: 'plan_gbp' }
  assert.equal(planSlugForPlanId(plans, 'plan_gbp'), 'yearly_gbp_933')
  assert.equal(planSlugForPlanId(plans, 'plan_usd'), 'yearly_usd')
  assert.equal(planSlugForPlanId(plans, 'plan_missing'), null)
})
