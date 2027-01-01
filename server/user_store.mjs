// Where a signed-up account belongs: the web app or the Play app.
//
// WHY THIS IS DERIVED RATHER THAN STORED
//   Clerk is the identity provider for BOTH surfaces and does not record which
//   client created an account, and neither client writes a "signed up here" flag
//   (checked: no Clerk metadata is set anywhere in either app, and no column in
//   this database records a signup platform). What the two surfaces leave behind
//   is asymmetric, and one direction of that asymmetry is conclusive:
//
//   * The Android app is the only client that writes the per-user tables -
//     `user_consent`, `user_content_preferences`, `user_preferences`,
//     `user_playlists` (the web keeps likes and playlists in the browser) - and
//     the only one that produces rows in `play_subscriptions`.
//   * The web app is the only client that produces `razorpay_subscriptions` rows,
//     because Razorpay runs only on the web checkout.
//
//   So: any Play/app-side record => the account lives on Play. No app-side record
//   at all => the account has only ever been seen on the web. The evidence label
//   says which of those decided it, so an operator can always see WHY a row says
//   what it says (and the CSV carries it too).
//
//   The honest limitation is the free web signup that has never done anything:
//   it is labelled web on the basis of "no app record", not on positive evidence.
//   That is the only claim the data supports, and inventing a stronger one would
//   be worse than saying which evidence was used.
//
// Pure and import-free so it can be unit-tested without a browser, a database or
// the server's module graph (test/user-store.test.mjs).
export const STORE_PLAY = 'play'
export const STORE_WEB = 'web'

/** The evidence that decided a row, in decision order. */
export const STORE_EVIDENCE = {
  /** A row in play_subscriptions: the account bought through Play. */
  playSubscription: 'play_subscription',
  /** One of the Android-app-only per-user tables has a row for this account. */
  appRecord: 'app_record',
  /** A Clerk session created with no browserName: signed in from the Android app's native SDK. */
  clerkAppSession: 'clerk_app_session',
  /** A Razorpay row (web checkout) and no Play-side record at all. */
  webSubscription: 'web_subscription',
  /** Nothing recorded on either surface: treated as web, on the "no app record" rule. */
  noAppRecord: 'no_app_record',
}

/**
 * Decide the store for one account.
 *
 * Inputs are booleans so the caller stays in charge of the database reads and this
 * function stays trivially testable.
 */
export const resolveUserStore = ({
  hasPlaySubscription = false,
  hasWebSubscription = false,
  hasAppRecord = false,
  hasClerkAppSession = false,
} = {}) => {
  if (hasPlaySubscription) return { store: STORE_PLAY, evidence: STORE_EVIDENCE.playSubscription }
  if (hasAppRecord) return { store: STORE_PLAY, evidence: STORE_EVIDENCE.appRecord }
  // A Clerk session without a browserName was created by the Android app's
  // native SDK, not by a web browser (see server/app.js lookupClerkAppSessions).
  if (hasClerkAppSession) return { store: STORE_PLAY, evidence: STORE_EVIDENCE.clerkAppSession }
  if (hasWebSubscription) return { store: STORE_WEB, evidence: STORE_EVIDENCE.webSubscription }
  return { store: STORE_WEB, evidence: STORE_EVIDENCE.noAppRecord }
}

/** Human label for the admin table: "Play" | "Web". */
export const storeLabel = (store) => (store === STORE_PLAY ? 'Play' : 'Web')
