# Auth sessions: why the app was signing users out, and what fixes it

Owner's round-5 item 29: *"after so many days of inactivity whether in our android
app or web app the account is automatically signing out. fix this issue so that
this types of issues will not occur in future again. also check the auth process
is 100% bug-free or not."*

This document records the root cause with the official documentation that defines
it, the one change only the owner can make, the app-side change that was made,
and the audit of the sign-in/sign-out paths.

---

## 1. Root cause (official documentation, not inference)

Source: **Clerk — Session options**, <https://clerk.com/docs/guides/secure/session-options>

Clerk defines **two independent** expiry mechanisms:

| Mechanism | What it means | Default |
|---|---|---|
| **Inactivity timeout** | "the duration after which a session expires if the user hasn't been active… A user is considered inactive when the application is closed or **stops refreshing the token**." | Disabled |
| **Maximum lifetime** | "the duration after which a session expires **regardless of the user's activity**." | **7 days** on a newly created instance |

And, decisively for this app:

> **Native sessions** … By default, native sessions use the web browser settings
> for both **Inactivity timeout** and **Maximum lifetime**.

An Android app is a native session. So the app was inheriting the instance's
**7-day maximum lifetime**: seven days after signing in, the session died no
matter how the app was used, and the SDK correctly reported signed-out. That is
exactly "after so many days of inactivity the account is automatically signing
out", in **both** the app and the web app, because both read the same setting.

**No app code can extend the maximum lifetime.** It is enforced server-side by
Clerk, and the Backend API's `PATCH /v1/instance` (`instances.update`) does not
expose it either — verified against
<https://clerk.com/docs/reference/backend/instance/update> and the Backend
`Instance` object (<https://clerk.com/docs/reference/backend/types/backend-instance>),
whose only fields are `id`, `environmentType`, and `allowedOrigins`.

---

## 2. The fix that removes the cap — OWNER ACTION (Clerk Dashboard)

On a paid Clerk plan, native sessions can be given their own maximum lifetime
between 5 minutes and **10 years**. When they have one, the web settings —
**including the inactivity timeout** — stop applying to them.

1. Open <https://dashboard.clerk.com/~/sessions>.
2. Under **Native sessions**, select **Custom maximum lifetime**.
3. Set the longest value offered (e.g. **10 years**).
4. **Save**.

Checked on 2026-12-09: the instance is `production` (`environment_type=production`,
read through the Backend API), so this is a production-instance setting, not a
development one.

**Note on existing sessions:** Clerk's documentation states that a lifetime change
"only affect[s] sessions created after you save the change… Existing sessions keep
the maximum lifetime and inactivity timeout they were created with." So any
session created before the change still expires on its old schedule; the user
signs in once more after the change and is then covered.

If the plan does not include custom native lifetimes, the alternative is to raise
the **web** maximum lifetime (same page, **Web browser sessions**), which native
sessions then inherit. That also extends web sessions, which is the same outcome
the owner asked for.

---

## 3. What the app does (already shipped, plus this round)

| Behaviour | Where | Why it matters here |
|---|---|---|
| The app **never signs a user out by itself**. The only two `signOut()` calls are the explicit "Sign out" menu items in the profile popup and the auth view. | `lib/pages/profile/profile.dart`, `lib/modules/auth/clerk_auth_view.dart` | Proves the sign-out was Clerk's session expiry, not app logic. |
| A **foreground resume mints a fresh session token** (`keepSessionActive()`), bounded at 10 s and never throwing. | `lib/services/clerk/clerk_session_token.dart`, `lib/main.dart` | The documentation defines "inactive" as *stops refreshing the token*; refreshing on every resume means a listener who opens the app regularly is never treated as idle. |
| Signing in **restores the account's likes** and re-reads the entitlement, so a returning user is immediately themselves again. | `ClerkAuthNotifier._syncThirdPartyIdentity`, `lib/services/sync/*` | A re-sign-in after an expiry is a single tap with no lost data. |
| **Signing out never deletes local data.** Only "Delete account" clears the device database. | `ClerkAuthNotifier.signOut` vs `deleteAccount` | An expired session therefore costs nothing but a re-authentication. |
| Identity is bound to the account, not the device: entitlement, likes and history are keyed by **Clerk user id**. | round-3/round-5 work | An account switch cannot inherit the previous user's state (`EntitlementSignal.expectUser`). |

---

## 4. Auth audit — what was checked, and what was found

Every path the app can take through authentication, and its verdict:

| Path | Verdict | Evidence |
|---|---|---|
| Cold start with a valid session | OK | `ClerkBridge` streams `signedIn=true` from `combine(Clerk.isInitialized, Clerk.userFlow)`; `ClerkAuthNotifier.build()` re-reads `getState` after handing the publishable key to the SDK. |
| Cold start with an expired session | Expected | The SDK reports signed-out; the app shows the signed-out UI. Local library/history untouched. This is the symptom item 29 fixes at the source. |
| Google sign-in | OK | Native OAuth flow with the cancellation path distinguished from a real failure (`ClerkBridge` `OAuthOutcome`). |
| Sign-in cancelled | OK | `cancelled` status closes the dialog with no error shown. |
| Sign-out | OK | Explicit user action only; clears the web-rail claim via `EntitlementSignal.expectUser(null)` so the next user cannot inherit it. |
| Account deletion | OK | Clerk backend delete + local cleanup + third-party identity reset. |
| Token minting (`getToken`) | OK | Never persisted, null (not an error) when signed out, and the 401 path on the server keeps the previous entitlement rather than wiping it. |
| Publishable key source | OK | Both `BuildConfig.CLERK_PUBLISHABLE_KEY` and `.env` carry the **production** (`pk_live_…`) instance, so a build cannot silently split users across two Clerk instances. |

**One known non-blocking limitation, stated honestly:** the app has no distinct
"your session expired, please sign in again" message — an expired session looks
like a normal signed-out state. That is deliberate (a scary banner on every
long-idle launch is worse UX than a quiet signed-out profile), and the fix above
removes the expiry itself. If the owner wants an explicit "session expired"
prompt later, it needs a persisted `wasSignedIn` flag; it is not part of item 29.

---

## 5. How to verify item 29 after the dashboard change

1. Sign in on the device; note the date.
2. Do not open the app for longer than the old maximum lifetime (7 days by
   default) — or, faster, check the session's expiry in the Clerk Dashboard
   (**Users → the user → Sessions**: the new session's expiry should be the
   custom native lifetime, not `created + 7 days`).
3. Open the app: the profile popup still shows the account, **My Bhakti** still
   shows the account's listening data, and playback of a paid track is still
   allowed without re-authenticating.
