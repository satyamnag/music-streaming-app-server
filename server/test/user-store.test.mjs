// Unit tests for the Signed-up users "Store" decision (server/user_store.mjs).
//
// The resolver is the whole rule, so these pin every input combination: Play
// evidence wins over web evidence, an app record alone is enough for Play, and a
// Razorpay row with no Play record is the only *positive* web signal. The last case
// - nothing recorded anywhere - resolves to web with the no_app_record label, and
// that label is asserted so the admin table can never quietly claim stronger
// evidence than it has.
//
// Run: node --test server/test/user-store.test.mjs
import assert from 'node:assert/strict'
import test from 'node:test'

import {
  STORE_EVIDENCE,
  STORE_PLAY,
  STORE_WEB,
  resolveUserStore,
  storeLabel,
} from '../user_store.mjs'

test('a Play subscription is Play, whatever else is present', () => {
  const only = resolveUserStore({ hasPlaySubscription: true })
  assert.deepEqual(only, { store: STORE_PLAY, evidence: STORE_EVIDENCE.playSubscription })

  // Even with a Razorpay row and app records, Play wins: the account exists on Play.
  assert.equal(
    resolveUserStore({ hasPlaySubscription: true, hasWebSubscription: true, hasAppRecord: true }).store,
    STORE_PLAY,
  )
})

test('any Android-app record is Play', () => {
  assert.deepEqual(resolveUserStore({ hasAppRecord: true }), {
    store: STORE_PLAY,
    evidence: STORE_EVIDENCE.appRecord,
  })
  // App records still beat a web subscription row: the account has been on Play.
  assert.equal(resolveUserStore({ hasAppRecord: true, hasWebSubscription: true }).store, STORE_PLAY)
})

test('a web subscription with no Play record is Web, and says so', () => {
  assert.deepEqual(resolveUserStore({ hasWebSubscription: true }), {
    store: STORE_WEB,
    evidence: STORE_EVIDENCE.webSubscription,
  })
})

test('nothing recorded anywhere is Web, labelled no_app_record', () => {
  // This is the free web sign-up, and the label is the honest part: the row is Web
  // because there is no Play-side record, not because the web was observed.
  assert.deepEqual(resolveUserStore({}), {
    store: STORE_WEB,
    evidence: STORE_EVIDENCE.noAppRecord,
  })
  assert.deepEqual(resolveUserStore(), { store: STORE_WEB, evidence: STORE_EVIDENCE.noAppRecord })
})

test('a native Clerk session (no browserName) is Play, and says so', () => {
  assert.deepEqual(resolveUserStore({ hasClerkAppSession: true }), {
    store: STORE_PLAY,
    evidence: STORE_EVIDENCE.clerkAppSession,
  })
  // It still beats a web subscription: the account was signed in from the app.
  assert.equal(resolveUserStore({ hasClerkAppSession: true, hasWebSubscription: true }).store, STORE_PLAY)
  // A Play subscription or an app record is the stronger label when present.
  assert.equal(
    resolveUserStore({ hasClerkAppSession: true, hasAppRecord: true }).evidence,
    STORE_EVIDENCE.appRecord,
  )
})

test('every combination returns exactly one store and one known evidence label', () => {
  const known = new Set(Object.values(STORE_EVIDENCE))
  for (const hasPlaySubscription of [false, true]) {
    for (const hasWebSubscription of [false, true]) {
      for (const hasAppRecord of [false, true]) {
        for (const hasClerkAppSession of [false, true]) {
          const result = resolveUserStore({ hasPlaySubscription, hasWebSubscription, hasAppRecord, hasClerkAppSession })
          assert.ok([STORE_PLAY, STORE_WEB].includes(result.store), JSON.stringify(result))
          assert.ok(known.has(result.evidence), JSON.stringify(result))
          // Play must never be claimed without Play-side evidence.
          if (result.store === STORE_PLAY) {
            assert.ok(
              hasPlaySubscription || hasAppRecord || hasClerkAppSession,
              JSON.stringify({ hasPlaySubscription, hasWebSubscription, hasAppRecord, hasClerkAppSession }),
            )
          }
        }
      }
    }
  }
})

test('labels are the two words the admin table shows', () => {
  assert.equal(storeLabel(STORE_PLAY), 'Play')
  assert.equal(storeLabel(STORE_WEB), 'Web')
})
