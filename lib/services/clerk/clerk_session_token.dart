import 'package:flutter/services.dart';

/// Method channel shared with the native Clerk bridge
/// (`android/app/src/main/kotlin/com/sangeet/app/ClerkBridge.kt`).
///
/// Declared here rather than imported from the auth provider so a service that
/// only needs a token does not have to depend on the whole auth notifier.
const MethodChannel _clerkChannel = MethodChannel('com.soulfulbhakti.app/clerk');

/// Returns a short-lived Clerk session JWT for the signed-in user, or null.
///
/// The token is minted on demand by the native SDK and expires in about a
/// minute; it is never stored. The server verifies it on every request, so a
/// leaked token has a very small blast radius and a short life.
///
/// Returns null (never throws) when:
///  - the platform has no Clerk bridge (desktop, iOS, tests);
///  - the user is signed out;
///  - the token fetch failed.
///
/// Callers must treat null as "not authenticated" and must NOT grant access.
Future<String?> clerkSessionToken() async {
  try {
    final token = await _clerkChannel.invokeMethod<String>('getToken');
    if (token == null || token.isEmpty) return null;
    return token;
  } on MissingPluginException {
    // No native bridge on this platform (desktop/iOS/web/test).
    return null;
  } on PlatformException {
    // The native side reported a failure; the caller treats it as signed out.
    return null;
  }
}

/// How long the resume-time refresh may take before it is abandoned.
///
/// A keep-alive is best effort; if the native SDK cannot mint a token in this
/// window the session is simply left as it was.
const Duration _keepAliveTimeout = Duration(seconds: 10);

/// Keeps the signed-in session ACTIVE while the app is being used.
///
/// ## Why this exists (owner's round-5 item 29)
/// The owner reported being signed out "after so many days of inactivity", in
/// both the app and the web app. Clerk's own documentation names the two
/// mechanisms (`clerk.com/docs/guides/secure/session-options`):
///
///  * **Inactivity timeout** — "a user is considered inactive when the
///    application is closed or **stops refreshing the token**";
///  * **Maximum lifetime** — an absolute cap, 7 days by default on a new
///    instance, which no client activity can extend.
///
/// Native (Android) sessions follow the WEB settings unless the instance gives
/// them their own maximum lifetime, which is a Dashboard setting — so the
/// absolute cap can only be raised there (see `docs/AUTH-SESSIONS.md` for the
/// exact steps). This function addresses the OTHER half, which is a client
/// behaviour: minting a session token on every resume is exactly the "keeps
/// refreshing the token" the documentation says makes a user active, so a
/// listener who opens the app regularly is never treated as idle.
///
/// Best effort and bounded: it never throws and never blocks the UI, and a null
/// result (signed out, no bridge, fetch failed) is simply ignored.
Future<void> keepSessionActive() async {
  try {
    await clerkSessionToken().timeout(_keepAliveTimeout);
  } catch (_) {
    // Signed out, no bridge, or the native fetch stalled: leave the session as
    // it is. Nothing here may affect playback, navigation or the first frame.
  }
}
