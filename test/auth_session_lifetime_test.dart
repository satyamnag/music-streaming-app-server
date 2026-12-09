import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Owner's round-5 item 29: the account was signing itself out after inactivity.
///
/// The cause is a Clerk session-lifetime setting (documented in
/// `docs/AUTH-SESSIONS.md`), not app logic. These guards pin the two app-side
/// facts that must stay true for that diagnosis to remain valid, and for the
/// mitigation to keep working:
///
///  1. the app NEVER signs a user out on its own — the only sign-out calls are
///     the two explicit user actions;
///  2. a foreground resume refreshes the session token, which is what Clerk's
///     documentation defines as "being active".
void main() {
  group('the app never signs a user out by itself', () {
    /// Files allowed to call `signOut()`: both are explicit user actions
    /// ("Sign out" in the profile popup, and the same item in the auth view).
    const allowed = {
      'lib/provider/auth/clerk_auth_provider.dart', // the bridge method itself
      'lib/pages/profile/profile.dart', // the profile menu item
      'lib/modules/auth/clerk_auth_view.dart', // the auth view button
    };

    test('signOut is called from the user-facing menus only', () {
      final offenders = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final path = entity.path.replaceAll(r'\', '/');
        if (path.contains('/l10n/')) continue; // generated translations
        final source = entity.readAsStringSync();
        if (!source.contains('.signOut(')) continue;
        if (allowed.contains(path)) continue;
        offenders.add(path);
      }

      expect(
        offenders,
        isEmpty,
        reason: 'an automatic sign-out anywhere else is exactly the bug the '
            'owner reported; only the two menus may call it',
      );
    });

    test('the native bridge has no automatic sign-out path', () {
      final source = File(
        'android/app/src/main/kotlin/com/sangeet/app/ClerkBridge.kt',
      ).readAsStringSync();

      // One handler, reached only from the `signOut` method-channel call.
      expect(
        RegExp(r'Clerk\.auth\.signOut\(\)').allMatches(source).length,
        1,
        reason: 'the app has exactly one native sign-out, driven by the UI',
      );
      expect(
        source.contains('"signOut" ->'),
        isTrue,
        reason: 'it must still be reachable as an explicit user action',
      );
    });
  });

  group('the session is kept active while the app is used', () {
    test('resuming the app mints a fresh session token', () {
      final source = File('lib/main.dart').readAsStringSync();

      expect(
        source.contains('keepSessionActive()'),
        isTrue,
        reason: 'Clerk defines "inactive" as having stopped refreshing the '
            'token, so a resume must refresh it',
      );
      expect(
        source.contains('onResume: () {'),
        isTrue,
        reason: 'the refresh belongs on the resume callback',
      );
    });

    test('the keep-alive is bounded and never throws', () {
      final source = File(
        'lib/services/clerk/clerk_session_token.dart',
      ).readAsStringSync();

      expect(
        source.contains('Future<void> keepSessionActive()'),
        isTrue,
      );
      expect(
        source.contains('.timeout(_keepAliveTimeout)'),
        isTrue,
        reason: 'a stalled native fetch must not leave a pending future forever',
      );
      expect(
        source.contains('catch (_)'),
        isTrue,
        reason: 'a keep-alive failure may never break startup or playback',
      );
    });
  });

  group('the documented root cause stays documented', () {
    test('AUTH-SESSIONS.md names both Clerk mechanisms', () {
      final doc = File('docs/AUTH-SESSIONS.md');
      expect(doc.existsSync(), isTrue);

      final text = doc.readAsStringSync();
      expect(text.contains('Inactivity timeout'), isTrue);
      expect(text.contains('Maximum lifetime'), isTrue);
      expect(
        text.contains('Native sessions'),
        isTrue,
        reason: 'the Android app is a native session, which is the whole cause',
      );
      expect(
        text.contains('dashboard.clerk.com'),
        isTrue,
        reason: 'the fix is a Dashboard setting; the owner needs the link',
      );
    });
  });
}
